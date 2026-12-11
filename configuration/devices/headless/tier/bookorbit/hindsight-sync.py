import json
import os
import posixpath
import re
import sys
import zipfile
import xml.etree.ElementTree as ElementTree
from decimal import Decimal
from collections import Counter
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
SESSION = requests.session()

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
             SELECT json_agg(json_build_array(s.id, s.name, s.series_index) ORDER BY s.id)
             FROM (
               SELECT DISTINCT ON (u.id) u.id, u.name, u.series_index FROM (
                 SELECT bs.id, bs.name, sm.series_index, 0 AS source FROM book_series_memberships sm JOIN book_series bs ON bs.id = sm.series_id WHERE sm.book_id = b.id
                 UNION ALL
                 SELECT bs.id, bs.name, m.series_index, 1 FROM book_series bs WHERE bs.id = m.series_id
               ) u ORDER BY u.id, (u.series_index IS NULL), u.source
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
    GROUP BY b.id, m.title, m.series_id, m.series_index, f.absolute_path, f.file_hash, f.size_bytes, f.mtime
    ORDER BY b.id
"""


def load_state(path):
    try:
        with open(path) as f:
            state = {
                key: value
                for key, value in json.load(f).items()
                if isinstance(value, dict)
            }
    except FileNotFoundError:
        return {}

    for value in state.values():
        if "characters" in value:
            old = value.pop("characters")
            value["folder_id"] = old["folder_id"] if old else None
            value["pages"] = {"Characters": old["page_id"]} if old else {}

    return state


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
    return f"book-id:{book_id}"


def format_series_index(series_index):
    """Two digit whole part so folders sort in series order; fractions are kept: 0.5 -> 00.5"""
    whole, _, fraction = format(Decimal(series_index).normalize(), "f").partition(".")
    return f"{whole:0>2}.{fraction}" if fraction else f"{whole:0>2}"


def book_tags(book_id, title, series):
    """The shared tag, the book id and title tags, and an id tag and a name tag per series the book is in"""
    names = sorted({" ".join(name.split()) for _, name, _ in series} - {""})
    return [
        *TAGS,
        book_tag(book_id),
        f"title:{' '.join(title.split())}",
        *(
            f"series-id:{series_id}"
            for series_id in sorted(series_id for series_id, _, _ in series)
        ),
        *(f"series:{name}" for name in names),
    ]


def book_scopes(book_id, series):
    """Observations are built per book and per series, so book pages and series pages each find their own"""
    return [
        [book_tag(book_id)],
        *([f"series-id:{series_id}"] for series_id in sorted(s[0] for s in series)),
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


def request(method, path, allow_missing=False, **kwargs):
    response = SESSION.request(
        method,
        f"{HINDSIGHT_API_URL}/v1/default/banks/{BANK}{path}",
        timeout=REQUEST_TIMEOUT_SECONDS,
        **kwargs,
    )
    if not (allow_missing and response.status_code == 404) and not response.ok:
        raise RuntimeError(
            f"{response.status_code} {response.reason}: {response.text[:1000]}"
        )
    return response


def ensure_strategy():
    response = request("GET", "/config", allow_missing=True)

    # A missing bank is created by the PATCH below
    existing = {}
    if response.status_code != 404:
        overrides = response.json().get("overrides") or {}
        existing = overrides.get("retain_strategies") or {}

    if existing.get(STRATEGY_NAME) == STRATEGY:
        return

    request(
        "PATCH",
        "/config",
        json={"updates": {"retain_strategies": {**existing, STRATEGY_NAME: STRATEGY}}},
    )


def document_id(book_id, number):
    return f"bookorbit-book-{book_id}-{number:04d}"


def update_tags(book_id, count, tags):
    for number in range(1, count + 1):
        # A 404 means the section is still queued; failing keeps the old tags in state so the next run retries
        request(
            "PATCH",
            f"/documents/{document_id(book_id, number)}",
            json={"tags": tags},
        )


def delete_documents(book_id, numbers):
    for number in numbers:
        # A section that was never stored is already gone
        request(
            "DELETE", f"/documents/{document_id(book_id, number)}", allow_missing=True
        )


def delete_pages(book_state):
    """Deletes the folder of a book, which removes its pages and their mental models, and its series folder once that is empty"""
    folder_id = book_state.get("folder_id")
    if folder_id:
        # A folder that was never created is already gone
        request("DELETE", f"/pages/nodes/{folder_id}", allow_missing=True)

    series_folder_id = book_state.get("series_folder_id")
    if series_folder_id:
        tree = request("GET", "/pages/tree").json()
        series_folder = find_node(tree["roots"], series_folder_id)
        if series_folder and not any(
            node["kind"] == "folder" for node in series_folder.get("children") or []
        ):
            request("DELETE", f"/pages/nodes/{series_folder_id}", allow_missing=True)


CHARACTERS_QUERY = """Write a comprehensive character guide to '{title}'.

Create a structured, detailed reference to the people and other significant figures in the book. The result should serve as an authoritative guide to who they are, what they do, and why they matter, not merely a list of names.

Organize the guide into the following sections:

## Overview

Briefly describe the cast as a whole: who the central figures are, how the characters are grouped (families, factions, allies, opponents), and what role the cast plays in the book's story or argument.

## Major Characters

Give each major character (protagonists, antagonists, and the most significant supporting characters) their own heading with their name, ordered by importance to the book. For each one cover:

- Who they are: background, personality, motivations, and desires.
- Their role in the plot and the key decisions and actions that shape events.
- How and why they change over the course of the book.
- What they represent in the book's themes.

## Supporting Characters

Cover the less central but still meaningful characters more briefly, each with a heading and a short account of who they are and what they contribute. Skip incidental or minor figures.

## Relationships and Dynamics

Explain the most important relationships between characters (alliances, rivalries, family ties, romances, mentorships, conflicts) and how those relationships begin, evolve, and end. Show how they drive the plot and reinforce or challenge the book's themes.

## Character Arcs and Turning Points

Identify the moments that most change a character or their relationships: key decisions, revelations, losses, and confrontations. Explain why each matters.

## Fates and Significance

Explain what happens to each major character by the end of the book, and what their outcome reveals about the book's meaning. Include ambiguities and alternative interpretations where appropriate.

## Guidelines

- Spoilers are expected. Cover the entire book, including major revelations and the ending.
- Be comprehensive but selective: prioritize characters and details essential to understanding the book.
- Ground explanations and interpretations in specific events, passages, or details from the book.
- Explain why things matter, not just what happens.
- Distinguish factual information explicitly stated in the book from interpretation and inference.
- Use only the retained text of this book. Do not introduce information from adaptations, sequels, other books, reviews, or external sources.
- Never invent details. Mark uncertain information and interpretations as such.
- Avoid repetition between sections. Each section should contribute something distinct.
- Use clear headings and well-organized prose.
- Adapt the structure appropriately for fiction, nonfiction, memoir, biography, and other book types; for books with few or no characters, focus on the real people, figures, or voices the book discusses.
"""

SUMMARY_QUERY = """Write a comprehensive book guide to '{title}'.

Create a structured, detailed overview that captures the book's complete narrative, central ideas, themes, and significance. The result should serve as an authoritative reference to the book, not merely a short synopsis.

Organize the guide into the following sections:

## Overview

Explain what the book is about, its premise, setting, central conflict, and overarching subject. Identify its genre and the kind of story or argument it presents. Give enough context for someone unfamiliar with the book to understand what follows.

## Plot Summary

Provide a detailed, chronological account of the entire book, from beginning to end.

- Cover all major events, turning points, conflicts, revelations, and developments.
- Explain how events connect and how earlier events influence later ones.
- Include important subplots and explain how they relate to the main narrative.
- Capture the buildup, climax, resolution, and ending.
- For nonfiction, replace the narrative chronology with a structured account of the major arguments, discoveries, and conclusions.

## Key Themes

Identify and explain the book's most important themes and recurring ideas.

- Explain what each theme means in the context of the book.
- Show how it develops throughout the book.
- Connect themes to specific events, characters, relationships, conflicts, or arguments.
- Explain how different themes relate to and reinforce or contradict one another.
- Distinguish central themes from minor or incidental observations.

## Major Ideas and Messages

Explain the central ideas, questions, messages, and insights the author explores. Describe what the book ultimately communicates, argues, or invites the reader to consider. Distinguish between explicit messages and reasonable interpretations.

## Structure and Narrative

Explain how the book is organized and how its structure contributes to its effect. Cover relevant aspects such as narrative perspective, chronology, framing devices, chapter organization, multiple storylines, changes in perspective, and significant structural techniques.

## Setting and World

Describe the important locations, historical periods, social environments, and broader context in which the book takes place. Explain how the setting influences the events, conflicts, atmosphere, and themes.

## Important Events and Turning Points

Identify the most consequential events in the book and explain why they matter. Focus on events that change the direction of the story, reveal important information, transform relationships, or advance the central ideas.

## Ending and Its Significance

Explain the ending in detail, including how the central conflicts are resolved or left unresolved. Discuss what the ending reveals about the book's characters, themes, and overall meaning. Include ambiguities and alternative interpretations where appropriate.

## Overall Interpretation

Bring together the book's narrative, themes, ideas, and ending. Explain what makes the book distinctive, what it ultimately explores, and how its different elements work together.

## Guidelines

- Spoilers are expected. Cover the entire book, including major revelations and the ending.
- Be comprehensive but selective: prioritize information essential to understanding the book.
- Ground explanations and interpretations in specific events, passages, arguments, or details from the book.
- Explain why things matter, not just what happens.
- Distinguish factual information explicitly stated in the book from interpretation and inference.
- Use only the retained text of this book. Do not introduce information from adaptations, sequels, other books, reviews, or external sources.
- Never invent details. Mark uncertain information and interpretations as such.
- Preserve the author's intended meaning and avoid oversimplifying complex or ambiguous ideas.
- Avoid repetition between sections. Each section should contribute something distinct.
- Use clear headings and well-organized prose.
- Adapt the structure appropriately for fiction, nonfiction, memoir, biography, philosophy, and other book types. Do not force narrative-specific sections onto books where they do not apply.
"""

PAGES = {"Characters": CHARACTERS_QUERY, "Summary": SUMMARY_QUERY}

SERIES_NOTE = """

## Series Scope

- This guide covers the whole book series, not a single book. The retained text consists of several books of the series; wherever these instructions say "the book", read "the series".
- The reader may not have finished the series and must be able to stop reading at the end of any book without being spoiled. Organize every section above so that its content is split into one sub-heading per book (`### Book <number>: <title>`), in reading order, and write everything about a book only under its own sub-heading.
- Never mention events, revelations, character fates, deaths, relationships, or changes that happen in a later book under an earlier book's sub-heading. Describe each character, relationship, and theme as it stands at the end of that book, and put later developments under the later book.
- Name the book of origin for every event or fact. Unnumbered or unnamed books must still be labelled by title.
- Anything that spans the whole series or reveals the ending of the final book (overall interpretation, final fates, series-wide themes) goes into the last sub-heading of the section, titled `### Whole Series (spoils all books)`.
- Spoilers are expected, but only for books at or before the sub-heading the reader is currently under.
"""

SERIES_PAGES = {name: query + SERIES_NOTE for name, query in PAGES.items()}
PLACEMENT_KEYS = ("folder_id", "folder_name", "series_id", "series_folder_id")


def page_query(queries, name, title):
    return queries[name].format(title=title)


def find_node(nodes, node_id):
    for node in nodes:
        if node["id"] == node_id:
            return node
        found = find_node(node.get("children") or [], node_id)
        if found:
            return found
    return None


def sync_page_query(queries, tag, title, name, page_id):
    """Points the page at the current query and scope tag and regenerates it when either differs"""
    query_text = page_query(queries, name, title)

    page = request("GET", f"/pages/{page_id}").json()
    if page.get("description") == query_text and page.get("tags") == [tag]:
        return False

    request(
        "PATCH",
        f"/pages/nodes/{page_id}",
        json={"source_query": query_text, "tags": [tag]},
    )

    tree = request("GET", "/pages/tree").json()
    node = find_node(tree["roots"], page_id)
    request(
        "POST",
        f"/mental-models/{node['mental_model_id']}/refresh",
        json={"mode": "full"},
    )
    print(f"updated {name} page of '{title}'", flush=True)
    return True


def create_page(queries, tag, title, name, folder_id):
    response = request(
        "POST",
        "/pages",
        json={
            "name": name,
            "parent_id": folder_id,
            "source_query": page_query(queries, name, title),
            # Scoped to one book or series only, so pages never mix
            "tags": [tag],
            "trigger": {
                "refresh_after_consolidation": True,
                "min_refresh_interval_seconds": PAGE_REFRESH_INTERVAL_SECONDS,
            },
        },
    )
    return response.json()["page_id"]


def ensure_series_pages(series_id, series_name, series_folder_id):
    """Creates the missing pages of a series in its folder and syncs the queries of the existing ones"""
    title = f"{' '.join(series_name.split())} (book series)"
    tree = request("GET", "/pages/tree").json()
    folder = find_node(tree["roots"], series_folder_id)
    existing = {
        node["name"]: node["id"]
        for node in (folder.get("children") or [])
        if node["kind"] == "page"
    }
    for name in SERIES_PAGES:
        if name in existing:
            sync_page_query(
                SERIES_PAGES, f"series-id:{series_id}", title, name, existing[name]
            )
        else:
            create_page(
                SERIES_PAGES, f"series-id:{series_id}", title, name, series_folder_id
            )
            print(f"created {name} page of '{title}'", flush=True)


def ensure_series_folder(series_id, series_name):
    name = f"{' '.join(series_name.split())} (#{series_id})"
    tree = request("GET", "/pages/tree").json()
    for node in tree["roots"]:
        if node["kind"] == "folder" and node["name"] == name:
            return node["id"]
    return request("POST", "/pages/folders", json={"name": name}).json()["id"]


def ensure_pages(book_id, title, series, previous):
    """Creates the missing pages of a book in a folder named after it, inside a folder of its series if it has one, and syncs the queries of the existing ones; returns the placement (folder ids and series id), the page ids by name and whether anything changed"""
    series_id, series_name, series_index = series[0] if series else (None, None, None)
    folder_name = f"{title} (#{book_id})"
    if series_index is not None:
        folder_name = f"{format_series_index(series_index)} - {folder_name}"
    changed_name = False
    placement = {
        "folder_id": previous.get("folder_id"),
        "series_id": series_id,
        "series_folder_id": previous.get("series_folder_id"),
        "folder_name": folder_name,
    }
    pages = dict(previous.get("pages") or {})

    # A book that changed series moves in place so its generated pages are kept; recreating is the fallback
    if placement["folder_id"] and previous.get("series_id") != series_id:
        old_series_folder_id = placement["series_folder_id"]
        try:
            placement["series_folder_id"] = (
                ensure_series_folder(series_id, series_name)
                if series_id is not None
                else None
            )
            request(
                "PATCH",
                f"/pages/nodes/{placement['folder_id']}",
                json={"parent_id": placement["series_folder_id"]},
            )
            delete_pages({"series_folder_id": old_series_folder_id})
        except Exception as e:
            print(
                f"failed to move book {book_id}, recreating its pages: {e}",
                file=sys.stderr,
                flush=True,
            )
            delete_pages(previous)
            placement.update(folder_id=None, series_folder_id=None)
            pages = {}

    if placement["folder_id"] and previous.get("folder_name") != folder_name:
        request(
            "PATCH",
            f"/pages/nodes/{placement['folder_id']}",
            json={"name": folder_name},
        )
        changed_name = True

    new_folder = placement["folder_id"] is None
    changed = new_folder or changed_name or previous.get("series_id") != series_id

    if new_folder:
        if series_id is not None:
            placement["series_folder_id"] = ensure_series_folder(series_id, series_name)
        # Folder names are unique, so two books with the same title must not collide
        placement["folder_id"] = request(
            "POST",
            "/pages/folders",
            json={
                "name": folder_name,
                "parent_id": placement["series_folder_id"],
            },
        ).json()["id"]

    if series_id is not None:
        ensure_series_pages(series_id, series_name, placement["series_folder_id"])

    try:
        for name in PAGES:
            if name in pages:
                changed |= sync_page_query(
                    PAGES, book_tag(book_id), title, name, pages[name]
                )
            else:
                pages[name] = create_page(
                    PAGES, book_tag(book_id), title, name, placement["folder_id"]
                )
                changed = True
    except Exception:
        # An empty folder would be duplicated by the retry
        if new_folder:
            delete_pages(placement)
        raise

    return placement, pages, changed


def retain(book_id, title, authors, tags, scopes, sections):
    # Async batches reject items sharing a document id, so each section is its own document; a stable id makes a retry replace it
    byline = f"Book '{title}' by {', '.join(authors)}" if authors else f"Book '{title}'"
    request(
        "POST",
        "/memories",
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
                    "observation_scopes": scopes,
                    "strategy": STRATEGY_NAME,
                }
                for number, (section_title, text) in enumerate(sections, start=1)
            ],
        },
    )


def remove_deleted_books(state, state_path, books):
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
            delete_documents(key, range(1, state[key]["sections"] + 1))
            delete_pages(state[key])
            del state[key]
            save_state(state_path, state)
            removed += 1
            print(f"removed deleted book {key}", flush=True)
        except Exception as e:
            failures += 1
            print(f"failed to remove book {key}: {e}", file=sys.stderr, flush=True)

    return removed, failures


def refresh_book(previous, book_id, title, series, tags):
    """Same file: the text is not re-processed, only changed tags and a missing page are fixed; returns the new state or None when nothing changed"""
    changed = previous.get("tags") != tags
    if changed:
        update_tags(book_id, previous["sections"], tags)
        print(f"updated tags of book {book_id}: {tags}", flush=True)

    placement = {key: previous.get(key) for key in PLACEMENT_KEYS}
    pages = previous.get("pages") or {}
    if previous["sections"]:
        placement, pages, page_changed = ensure_pages(book_id, title, series, previous)
        changed = changed or page_changed

    if not changed:
        return None
    return {**previous, "tags": tags, **placement, "pages": pages}


def index_book(
    previous, book_id, title, authors, series, tags, scopes, path, fingerprint
):
    sections = epub_sections(path)
    placement = {key: previous.get(key) for key in PLACEMENT_KEYS}
    pages = previous.get("pages") or {}

    if sum(len(text) for _, text in sections) < MIN_BOOK_CHARS:
        sections = []
        print(
            f"skipped book {book_id}: no readable text (DRM or image-only)",
            flush=True,
        )
    else:
        ensure_strategy()
        if previous.get("scopes") != scopes:
            # Retaining unchanged text is a metadata-only update that keeps the old observation scopes, so the documents are stored again from scratch
            delete_documents(book_id, range(1, previous.get("sections", 0) + 1))
        retain(book_id, title, authors, tags, scopes, sections)
        placement, pages, _ = ensure_pages(book_id, title, series, previous)
        print(
            f"retained book {book_id} '{title}' with tags {tags}: {len(sections)} sections",
            flush=True,
        )

    # Sections beyond the new count are left over from a longer earlier revision
    delete_documents(book_id, range(len(sections) + 1, previous.get("sections", 0) + 1))
    if not sections:
        delete_pages(previous)
        placement, pages = dict.fromkeys(PLACEMENT_KEYS), {}

    return {
        "fingerprint": fingerprint,
        "scopes": scopes,
        "tags": tags,
        "sections": len(sections),
        **placement,
        "pages": pages,
    }


def sync_book(state, state_path, row):
    """Returns "added", "updated" or None when the book is up to date"""
    book_id, title, authors, series, path, fingerprint = row

    key = str(book_id)
    previous = state.get(key, {})
    title = title or posixpath.splitext(posixpath.basename(path))[0]
    tags = book_tags(book_id, title, series)
    scopes = book_scopes(book_id, series)
    # A changed scope list only takes effect on newly retained text, so the book is retained again
    same_file = (
        previous.get("fingerprint") == fingerprint and previous.get("scopes") == scopes
    )

    if same_file and previous.get("tags") == tags and not previous.get("sections"):
        return None

    if same_file:
        new_state = refresh_book(previous, book_id, title, series, tags)
        if new_state is None:
            return None
    else:
        new_state = index_book(
            previous, book_id, title, authors, series, tags, scopes, path, fingerprint
        )

    state[key] = new_state
    save_state(state_path, state)
    return "updated" if previous else "added"


def main():
    state_path = os.path.join(os.environ["STATE_DIRECTORY"], STATE_FILE)
    state = load_state(state_path)

    rows = query(BOOKS_QUERY)
    removed, failures = remove_deleted_books(state, state_path, rows)
    outcomes = Counter()

    for row in rows:
        try:
            outcomes[sync_book(state, state_path, row)] += 1
        except Exception as e:
            failures += 1
            print(f"failed to retain book {row[0]}: {e}", file=sys.stderr, flush=True)

    print(
        f"sync finished: {len(rows)} books, {outcomes['added']} added, {outcomes['updated']} updated, {removed} removed, {failures} failed",
        flush=True,
    )

    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
