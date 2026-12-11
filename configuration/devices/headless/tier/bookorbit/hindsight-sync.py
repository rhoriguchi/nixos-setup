import json
import os
import posixpath
import re
import sys
import zipfile
import xml.etree.ElementTree as ElementTree
from html.parser import HTMLParser
from urllib.parse import unquote

import psycopg2
import requests

DATABASE_URL = "@databaseUrl@"
HINDSIGHT_API_URL = "@hindsightApiUrl@"

BANK = "books"
STRATEGY = json.loads(r"""@strategy@""")
STRATEGY_NAME = "book"
TAGS = ["bookorbit"]
MIN_SECTION_CHARS = 100
MIN_BOOK_CHARS = 1000
REQUEST_TIMEOUT_SECONDS = 60 * 5
PAGE_REFRESH_INTERVAL_SECONDS = 60 * 30
STATE_FILE = "synced-books.json"

HTML_MEDIA_TYPES = ("application/xhtml+xml", "text/html")
NCX_MEDIA_TYPE = "application/x-dtbncx+xml"
BLOCK_TAGS = frozenset(
    "p div h1 h2 h3 h4 h5 h6 li blockquote tr section article pre".split()
)
IGNORED_TAGS = frozenset("script style head svg".split())
HEADING_TAGS = frozenset("h1 h2 h3".split())

BOOKS_QUERY = """
    SELECT b.id, m.title,
           COALESCE(array_agg(a.name ORDER BY ba.display_order) FILTER (WHERE a.id IS NOT NULL), '{}'),
           COALESCE((
             SELECT json_agg(json_build_array(s.id, s.name) ORDER BY s.id)
             FROM (
               SELECT bs.id, bs.name FROM book_series_memberships sm JOIN book_series bs ON bs.id = sm.series_id WHERE sm.book_id = b.id
               UNION
               SELECT bs.id, bs.name FROM book_series bs WHERE bs.id = m.series_id
             ) s
           ), '[]'::json),
           f.absolute_path, COALESCE(f.file_hash, f.size_bytes::text || ':' || f.mtime::text)
    FROM books b
    JOIN LATERAL (
      SELECT id, absolute_path, file_hash, size_bytes, mtime FROM book_files
      WHERE book_id = b.id AND role = 'content' AND format = 'epub'
      ORDER BY (id = b.primary_file_id) DESC, sort_order NULLS LAST, id LIMIT 1
    ) f ON true
    LEFT JOIN book_metadata m ON m.book_id = b.id
    LEFT JOIN book_authors ba ON ba.book_id = b.id
    LEFT JOIN authors a ON a.id = ba.author_id
    WHERE b.status = 'present' AND EXISTS (
      SELECT 1 FROM user_book_status s JOIN users u ON u.id = s.user_id AND u.active
      WHERE s.book_id = b.id AND s.status IN ('reading', 'rereading')
    )
    GROUP BY b.id, m.title, m.series_id, f.absolute_path, f.file_hash, f.size_bytes, f.mtime
    ORDER BY b.id
"""


def load_state(path):
    try:
        with open(path) as f:
            return {
                key: value
                for key, value in json.load(f).items()
                if isinstance(value, dict)
            }
    except FileNotFoundError:
        return {}


def save_state(path, state):
    temporary_path = f"{path}.tmp"
    with open(temporary_path, "w") as f:
        json.dump(state, f)
    os.replace(temporary_path, path)


def local_name(tag):
    return tag.rsplit("}", 1)[-1]


def resolve(base_directory, href):
    href = unquote(href.split("#", 1)[0])
    if not href:
        return None
    return posixpath.normpath(posixpath.join(base_directory, href))


class TextExtractor(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []
        self.ignored_depth = 0
        self.heading = None
        self.capturing_heading = None
        self.heading_parts = []

    def handle_starttag(self, tag, attrs):
        if tag in IGNORED_TAGS:
            self.ignored_depth += 1
        elif self.ignored_depth:
            return
        elif tag == "br":
            self.parts.append("\n")
        elif tag in BLOCK_TAGS:
            self.parts.append("\n\n")
            if tag in HEADING_TAGS and self.heading is None:
                self.heading_parts = []
                self.capturing_heading = tag

    def handle_endtag(self, tag):
        if tag in IGNORED_TAGS:
            self.ignored_depth = max(0, self.ignored_depth - 1)
        elif self.ignored_depth:
            return
        elif tag in BLOCK_TAGS:
            self.parts.append("\n\n")
            if self.capturing_heading == tag:
                self.capturing_heading = None
                text = " ".join("".join(self.heading_parts).split())
                if text:
                    self.heading = text

    def handle_data(self, data):
        if self.ignored_depth:
            return
        self.parts.append(re.sub(r"\s+", " ", data))
        if self.capturing_heading:
            self.heading_parts.append(data)

    def text(self):
        text = "".join(self.parts)
        text = re.sub(r" *\n *", "\n", text)
        return re.sub(r"\n{3,}", "\n\n", text).strip()


class NavExtractor(HTMLParser):
    """Collects (href, label) of the links inside the nav element of type toc"""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.links = []
        self.nav_depth = 0
        self.href = None
        self.label_parts = []

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag == "nav":
            if self.nav_depth:
                self.nav_depth += 1
            elif "toc" in (attributes.get("epub:type") or "").split():
                self.nav_depth = 1
        elif self.nav_depth and tag == "a" and attributes.get("href"):
            self.href = attributes["href"]
            self.label_parts = []

    def handle_endtag(self, tag):
        if tag == "nav" and self.nav_depth:
            self.nav_depth -= 1
        elif tag == "a" and self.href is not None:
            label = " ".join("".join(self.label_parts).split())
            if label:
                self.links.append((self.href, label))
            self.href = None

    def handle_data(self, data):
        if self.href is not None:
            self.label_parts.append(data)


def read_member(archive, path):
    try:
        return archive.read(path).decode("utf-8", errors="replace")
    except KeyError:
        return None


def toc_labels(archive, manifest):
    """Maps archive path of a content document to its first table of contents label"""
    labels = {}

    def add(base_directory, href, label):
        path = resolve(base_directory, href)
        if path and label:
            labels.setdefault(path, label)

    for item in manifest.values():
        if "nav" not in item["properties"]:
            continue
        markup = read_member(archive, item["path"])
        if markup is None:
            continue
        extractor = NavExtractor()
        extractor.feed(markup)
        for href, label in extractor.links:
            add(posixpath.dirname(item["path"]), href, label)

    if labels:
        return labels

    for item in manifest.values():
        if item["media_type"] != NCX_MEDIA_TYPE:
            continue
        markup = read_member(archive, item["path"])
        if markup is None:
            continue
        for point in ElementTree.fromstring(markup.encode("utf-8")).iter():
            if local_name(point.tag) != "navPoint":
                continue
            label = None
            source = None
            for child in point:
                name = local_name(child.tag)
                if name == "navLabel" and label is None:
                    label = " ".join("".join(child.itertext()).split())
                elif name == "content":
                    source = child.get("src")
            if source:
                add(posixpath.dirname(item["path"]), source, label)

    return labels


def epub_sections(path):
    """Returns the readable (title, text) sections of an EPUB in reading order"""
    with zipfile.ZipFile(path) as archive:
        container = ElementTree.fromstring(archive.read("META-INF/container.xml"))
        opf_path = next(
            element.get("full-path")
            for element in container.iter()
            if local_name(element.tag) == "rootfile" and element.get("full-path")
        )
        opf_directory = posixpath.dirname(opf_path)
        package = ElementTree.fromstring(archive.read(opf_path))

        manifest = {}
        spine = []
        for element in package.iter():
            name = local_name(element.tag)
            if name == "item" and element.get("id") and element.get("href"):
                item_path = resolve(opf_directory, element.get("href"))
                if item_path:
                    manifest[element.get("id")] = {
                        "path": item_path,
                        "media_type": element.get("media-type") or "",
                        "properties": (element.get("properties") or "").split(),
                    }
            elif name == "itemref" and element.get("idref"):
                spine.append(element)

        labels = toc_labels(archive, manifest)

        sections = []
        previous_title = None
        for number, itemref in enumerate(spine, start=1):
            item = manifest.get(itemref.get("idref"))
            if (
                item is None
                or itemref.get("linear") == "no"
                or item["media_type"] not in HTML_MEDIA_TYPES
                or "nav" in item["properties"]
            ):
                continue

            markup = read_member(archive, item["path"])
            if markup is None:
                continue

            extractor = TextExtractor()
            extractor.feed(markup)
            extractor.close()

            title = (
                labels.get(item["path"])
                or previous_title
                or extractor.heading
                or f"Section {number}"
            )
            previous_title = title

            text = extractor.text()
            if len(text) >= MIN_SECTION_CHARS:
                sections.append((title, text))

        return sections


def book_tag(book_id):
    return f"book:{book_id}"


def book_tags(book_id, series):
    """The shared tag, the per-book tag, and a name tag and an id tag per series the book is in"""
    names = sorted({" ".join(name.split()) for _, name in series} - {""})
    return [
        *TAGS,
        book_tag(book_id),
        *(f"series:{name}" for name in names),
        *(
            f"series-id:{series_id}"
            for series_id in sorted(series_id for series_id, _ in series)
        ),
    ]


def query(sql, parameters=None):
    connection = psycopg2.connect(DATABASE_URL)
    try:
        connection.set_session(readonly=True, autocommit=True)
        with connection.cursor() as cursor:
            cursor.execute("SET default_transaction_read_only = on")
            cursor.execute(sql, parameters)
            return cursor.fetchall()
    finally:
        connection.close()


def check_response(response):
    if not response.ok:
        raise RuntimeError(
            f"{response.status_code} {response.reason}: {response.text[:1000]}"
        )


def ensure_strategy(session, bank):
    url = f"{HINDSIGHT_API_URL}/v1/default/banks/{bank}/config"

    existing = {}
    response = session.get(url, timeout=REQUEST_TIMEOUT_SECONDS)
    # A missing bank is created by the PATCH below
    if response.status_code != 404:
        check_response(response)
        overrides = response.json().get("overrides") or {}
        existing = overrides.get("retain_strategies") or {}

    if existing.get(STRATEGY_NAME) == STRATEGY:
        return

    response = session.patch(
        url,
        json={"updates": {"retain_strategies": {**existing, STRATEGY_NAME: STRATEGY}}},
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    check_response(response)


def document_id(book_id, number):
    return f"bookorbit-book-{book_id}-{number:04d}"


def update_tags(session, bank, book_id, count, tags):
    for number in range(1, count + 1):
        response = session.patch(
            f"{HINDSIGHT_API_URL}/v1/default/banks/{bank}/documents/{document_id(book_id, number)}",
            json={"tags": tags},
            timeout=REQUEST_TIMEOUT_SECONDS,
        )
        # A 404 means the section is still queued; failing keeps the old tags in state so the next run retries
        check_response(response)


def delete_documents(session, bank, book_id, numbers):
    for number in numbers:
        response = session.delete(
            f"{HINDSIGHT_API_URL}/v1/default/banks/{bank}/documents/{document_id(book_id, number)}",
            timeout=REQUEST_TIMEOUT_SECONDS,
        )
        # A section that was never stored is already gone
        if response.status_code != 404:
            check_response(response)


def delete_characters_page(session, bank, characters):
    """Deletes the folder of a book, which removes its page and the page's mental model"""
    if not characters:
        return
    response = session.delete(
        f"{HINDSIGHT_API_URL}/v1/default/banks/{bank}/pages/nodes/{characters['folder_id']}",
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    # A folder that was never created is already gone
    if response.status_code != 404:
        check_response(response)


def characters_query(title):
    return (
        f"Write a character guide to the book '{title}'. "
        "Cover every major character: protagonists, antagonists and significant supporting characters; skip minor ones. "
        "Order them by importance to the story and give each one a heading with their name. "
        "For each character describe: who they are (background, personality, motivations); "
        "their role in the plot; their relationships to other characters and how those relationships change; "
        "their key decisions and actions; how and why they change over the course of the book; "
        "and what they represent in the book's themes. "
        "End with a short overview of the most important relationships between the characters and how they shape the story. "
        "Spoilers are expected: include revelations and the ending. "
        "Use only what the retained text of this book states; do not mix in film adaptations, sequels or other books, "
        "never invent details, and mark anything uncertain or interpretive as such. "
        "Be specific, tie claims to events in the book, and do not repeat information between sections."
    )


def find_node(nodes, node_id):
    for node in nodes:
        if node["id"] == node_id:
            return node
        found = find_node(node.get("children") or [], node_id)
        if found:
            return found
    return None


def sync_characters_query(session, bank, title, characters):
    """Points the page at the current query and regenerates it when the stored query differs"""
    base = f"{HINDSIGHT_API_URL}/v1/default/banks/{bank}"
    query_text = characters_query(title)

    response = session.get(
        f"{base}/pages/{characters['page_id']}", timeout=REQUEST_TIMEOUT_SECONDS
    )
    check_response(response)
    if response.json().get("description") == query_text:
        return False

    response = session.patch(
        f"{base}/pages/nodes/{characters['page_id']}",
        json={"source_query": query_text},
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    check_response(response)

    response = session.get(f"{base}/pages/tree", timeout=REQUEST_TIMEOUT_SECONDS)
    check_response(response)
    node = find_node(response.json()["roots"], characters["page_id"])
    response = session.post(
        f"{base}/mental-models/{node['mental_model_id']}/refresh",
        json={"mode": "full"},
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    check_response(response)
    print(f"updated characters page of '{title}'", flush=True)
    return True


def ensure_characters_page(session, bank, book_id, title, characters):
    """Creates the page that keeps a profile of every major character, in a folder named after the book; returns it and whether it changed"""
    if characters:
        return characters, sync_characters_query(session, bank, title, characters)

    url = f"{HINDSIGHT_API_URL}/v1/default/banks/{bank}/pages"
    # Folder names are unique, so two books with the same title must not collide
    response = session.post(
        f"{url}/folders",
        json={"name": f"{title} (#{book_id})"},
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    check_response(response)
    folder_id = response.json()["id"]

    try:
        response = session.post(
            url,
            json={
                "name": "Characters",
                "parent_id": folder_id,
                "source_query": characters_query(title),
                # Scoped to this book only, so pages of different books never mix
                "tags": [book_tag(book_id)],
                "trigger": {
                    "refresh_after_consolidation": True,
                    "min_refresh_interval_seconds": PAGE_REFRESH_INTERVAL_SECONDS,
                },
            },
            timeout=REQUEST_TIMEOUT_SECONDS,
        )
        check_response(response)
    except Exception:
        # An empty folder would be duplicated by the retry
        delete_characters_page(session, bank, {"folder_id": folder_id})
        raise

    return {"folder_id": folder_id, "page_id": response.json()["page_id"]}, True


def retain(session, bank, book_id, title, authors, tags, sections):
    # Async batches reject items sharing a document id, so each section is its own document; a stable id makes a retry replace it
    byline = f"Book '{title}' by {', '.join(authors)}" if authors else f"Book '{title}'"
    response = session.post(
        f"{HINDSIGHT_API_URL}/v1/default/banks/{bank}/memories",
        json={
            "async": True,
            "items": [
                {
                    "content": text,
                    "document_id": document_id(book_id, number),
                    "context": f"{byline}, section '{section_title}'",
                    "metadata": {
                        "book_id": str(book_id),
                        "title": title,
                        "section": section_title,
                    },
                    "timestamp": "unset",
                    "tags": tags,
                    "observation_scopes": [[book_tag(book_id)]],
                    "strategy": STRATEGY_NAME,
                }
                for number, (section_title, text) in enumerate(sections, start=1)
            ],
        },
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    check_response(response)


def remove_deleted_books(session, state, state_path, books):
    """Deletes the memories of books whose row is gone from BookOrbit"""
    removed = failures = 0
    current = {str(row[0]) for row in books}
    gone = [key for key in state if key not in current]
    if not gone:
        return removed, failures

    # A book that is no longer read, missing or not an EPUB keeps its row, so it keeps its memories
    existing = {
        str(row[0])
        for row in query(
            "SELECT id FROM books WHERE id = ANY(%s)", ([int(key) for key in gone],)
        )
    }

    for key in gone:
        if key in existing:
            continue
        try:
            delete_documents(session, BANK, key, range(1, state[key]["sections"] + 1))
            delete_characters_page(session, BANK, state[key].get("characters"))
            del state[key]
            save_state(state_path, state)
            removed += 1
            print(f"removed deleted book {key}", flush=True)
        except Exception as e:
            failures += 1
            print(f"failed to remove book {key}: {e}", file=sys.stderr, flush=True)

    return removed, failures


def main():
    state_path = os.path.join(os.environ["STATE_DIRECTORY"], STATE_FILE)
    state = load_state(state_path)
    session = requests.session()

    rows = query(BOOKS_QUERY)
    removed, failures = remove_deleted_books(session, state, state_path, rows)
    added = updated = 0

    for book_id, title, authors, series, path, fingerprint in rows:
        tags = book_tags(book_id, series)

        key = str(book_id)
        previous = state.get(key, {})
        title = title or posixpath.splitext(posixpath.basename(path))[0]
        if previous.get("fingerprint") == fingerprint and previous.get("tags") == tags:
            if not previous.get("sections"):
                continue

        try:
            if previous.get("fingerprint") == fingerprint:
                # Same file: the text is not re-processed, only changed tags and a missing characters page are fixed
                changed = previous.get("tags") != tags
                if changed:
                    update_tags(session, BANK, book_id, previous["sections"], tags)
                    print(f"updated tags of book {book_id}: {tags}", flush=True)
                characters = previous.get("characters")
                if previous["sections"]:
                    characters, page_changed = ensure_characters_page(
                        session, BANK, book_id, title, characters
                    )
                    changed = changed or page_changed
                if not changed:
                    continue
                state[key] = {**previous, "tags": tags, "characters": characters}
                save_state(state_path, state)
                updated += 1
                continue

            sections = epub_sections(path)
            characters = previous.get("characters")

            if sum(len(text) for _, text in sections) < MIN_BOOK_CHARS:
                sections = []
                print(
                    f"skipped book {book_id}: no readable text (DRM or image-only)",
                    flush=True,
                )
            else:
                ensure_strategy(session, BANK)
                retain(session, BANK, book_id, title, authors, tags, sections)
                characters, _ = ensure_characters_page(
                    session, BANK, book_id, title, characters
                )
                print(
                    f"retained book {book_id} '{title}' with tags {tags}: {len(sections)} sections",
                    flush=True,
                )

            # Sections beyond the new count are left over from a longer earlier revision
            delete_documents(
                session,
                BANK,
                book_id,
                range(len(sections) + 1, previous.get("sections", 0) + 1),
            )
            if not sections:
                delete_characters_page(session, BANK, characters)
                characters = None

            state[key] = {
                "fingerprint": fingerprint,
                "tags": tags,
                "sections": len(sections),
                "characters": characters,
            }
            save_state(state_path, state)
            if previous:
                updated += 1
            else:
                added += 1
        except Exception as e:
            failures += 1
            print(
                f"failed to retain book {book_id}: {e}",
                file=sys.stderr,
                flush=True,
            )

    print(
        f"sync finished: {len(rows)} books, {added} added, {updated} updated, {removed} removed, {failures} failed",
        flush=True,
    )

    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
