import hashlib
import json
import os
import posixpath
import psycopg2
import re
import sys
import xml.etree.ElementTree as ElementTree
import zipfile
from collections import Counter
from decimal import Decimal
from hindsight_common import Hindsight, load_json, save_json
from html.parser import HTMLParser
from urllib.parse import unquote

DATABASE_URL = "@databaseUrl@"
HINDSIGHT_API_URL = "@hindsightApiUrl@"

BANK = "books"
STRATEGY = {"retain_extraction_mode": "verbatim", "retain_chunk_size": 1500}
STRATEGY_NAME = "book"
TAGS = ["bookorbit"]
MIN_SECTION_CHARS = 100
MIN_BOOK_CHARS = 1000
REQUEST_TIMEOUT_SECONDS = 60 * 5
PAGE_REFRESH_INTERVAL_SECONDS = 60 * 30
STATE_FILE = "synced-books.json"
HINDSIGHT = Hindsight(HINDSIGHT_API_URL, BANK, REQUEST_TIMEOUT_SECONDS)

HTML_MEDIA_TYPES = ("application/xhtml+xml", "text/html")
NCX_MEDIA_TYPE = "application/x-dtbncx+xml"
BLOCK_TAGS = frozenset(
    "p div h1 h2 h3 h4 h5 h6 li blockquote tr section article pre".split()
)
IGNORED_TAGS = frozenset("script style head svg".split())
HEADING_TAGS = frozenset("h1 h2 h3".split())

PAGES = {
    "Chapter Summaries": json.loads(r'''@chapterSummariesQuery@'''),
    "Characters": json.loads(r'''@charactersQuery@'''),
    "Factions": json.loads(r'''@factionsQuery@'''),
    "Glossary": json.loads(r'''@glossaryQuery@'''),
    "Locations": json.loads(r'''@locationsQuery@'''),
    "Open Questions": json.loads(r'''@openQuestionsQuery@'''),
    "Relationships": json.loads(r'''@relationshipsQuery@'''),
    "Rules and Systems": json.loads(r'''@rulesQuery@'''),
    "Summary": json.loads(r'''@summaryQuery@'''),
    "Takeaways": json.loads(r'''@takeawaysQuery@'''),
    "Themes": json.loads(r'''@themesQuery@'''),
    "Timeline": json.loads(r'''@timelineQuery@'''),
}
SERIES_PAGES = {
    name: query + "\n\n" + json.loads(r'''@seriesNote@''')
    for name, query in PAGES.items()
}
PLACEMENT_KEYS = ("folder_id", "folder_name", "series_id", "series_folder_id")

# Books of a series share its pages, so each page is looked up once per run
SERIES_PAGE_IDS = {}
PRUNED_SERIES_FOLDERS = set()

BOOKS_QUERY = """
              SELECT
                  b.id,
                  m.title,
                  COALESCE(json_agg(json_build_array(a.id, a.name) ORDER BY ba.display_order) FILTER (WHERE a.id IS NOT NULL), '[]'::json),
                  COALESCE((
                      SELECT
                          json_agg(json_build_array(s.id, s.name, s.series_index)
                      ORDER BY s.id)
                      FROM ( SELECT DISTINCT ON (u.id)
                              u.id, u.name, u.series_index
                          FROM (
                              SELECT
                                  bs.id, bs.name, sm.series_index, 0 AS source
                              FROM book_series_memberships sm
                              JOIN book_series bs ON bs.id = sm.series_id
                          WHERE
                              sm.book_id = b.id
                          UNION ALL
                          SELECT
                              bs.id, bs.name, m.series_index, 1
                          FROM book_series bs
                      WHERE
                          bs.id = m.series_id) u ORDER BY u.id, (u.series_index IS NULL), u.source) s), '[]'::json),
                  f.absolute_path,
                  COALESCE(f.file_hash, f.size_bytes::text || ':' || f.mtime::text)
              FROM
                  books b
                  JOIN LATERAL (
                      SELECT
                          id,
                          absolute_path,
                          file_hash,
                          size_bytes,
                          mtime
                      FROM
                          book_files
                      WHERE
                          book_id = b.id
                          AND role = 'content'
                          AND format = 'epub'
                      ORDER BY
                          (id = b.primary_file_id) DESC,
                          sort_order NULLS LAST,
                          id
                      LIMIT 1) f ON TRUE
                  LEFT JOIN book_metadata m ON m.book_id = b.id
                  LEFT JOIN book_authors ba ON ba.book_id = b.id
                  LEFT JOIN authors a ON a.id = ba.author_id
              WHERE
                  b.status = 'present'
                  AND (b.id = ANY (%(synced_ids)s)
                      OR EXISTS (
                          SELECT
                              1
                          FROM
                              user_book_status s
                              JOIN users u ON u.id = s.user_id
                                  AND u.active
                          WHERE
                              s.book_id = b.id
                              AND s.status IN ('reading', 'rereading')))
              GROUP BY
                  b.id,
                  m.title,
                  m.series_id,
                  m.series_index,
                  f.absolute_path,
                  f.file_hash,
                  f.size_bytes,
                  f.mtime
              ORDER BY
                  b.id
              """

METADATA_FIELDS = (
    ("library", "Library"),
    ("added", "Added"),
    ("subtitle", "Subtitle"),
    ("edition", "Edition"),
    ("publisher", "Publisher"),
    ("published", "Published"),
    ("original_published_year", "Originally published"),
    ("language", "Language"),
    ("page_count", "Pages"),
    ("duration_seconds", "Duration in seconds"),
    ("abridged", "Abridged"),
    ("isbn10", "ISBN-10"),
    ("isbn13", "ISBN-13"),
    ("rating", "Rating"),
    ("narrators", "Narrators"),
    ("genres", "Genres"),
    ("tags", "Tags"),
    ("formats", "Formats"),
)

METADATA_QUERY = """
              SELECT
                  b.id,
                  json_strip_nulls (json_build_object('library', l.name, 'added', b.added_at::date, 'subtitle', m.subtitle, 'edition', m.edition_name, 'publisher', m.publisher, 'published', COALESCE(m.published_date::text, m.published_year::text), 'original_published_year', m.original_published_year, 'language', m.language, 'page_count', m.page_count, 'duration_seconds', m.duration_seconds, 'abridged', m.abridged, 'isbn10', m.isbn10, 'isbn13', m.isbn13, 'rating', m.rating, 'narrators', (
                              SELECT
                                  json_agg(n.name ORDER BY bn.display_order)
                              FROM book_narrators bn
                              JOIN narrators n ON n.id = bn.narrator_id
                              WHERE
                                  bn.book_id = b.id), 'genres', (
                                  SELECT
                                      json_agg(g.name ORDER BY g.name)
                                  FROM book_genres bg
                                  JOIN genres g ON g.id = bg.genre_id
                                  WHERE
                                      bg.book_id = b.id), 'tags', (
                                      SELECT
                                          json_agg(t.name ORDER BY t.name)
                                      FROM book_tags bt
                                      JOIN tags t ON t.id = bt.tag_id
                                  WHERE
                                      bt.book_id = b.id), 'formats', (
                                      SELECT
                                          json_agg(bf.format ORDER BY bf.sort_order NULLS LAST, bf.id)
                                      FROM book_files bf
                                  WHERE
                                      bf.book_id = b.id
                                      AND bf.role = 'content'), 'provider_ids', json_build_object('Amazon', m.amazon_id, 'Aladin', m.aladin_id, 'Audible', m.audible_id, 'ComicVine', m.comicvine_id, 'Goodreads', m.goodreads_id, 'Google Books', m.google_books_id, 'Hardcover', m.hardcover_id, 'Hardcover edition', m.hardcover_edition_id, 'iTunes', m.itunes_id, 'Kobo', m.kobo_id, 'Libro.fm', m.librofm_id, 'Lubimyczytac', m.lubimyczytac_id, 'Open Library', m.open_library_id, 'RanobeDB', m.ranobedb_id), 'community_ratings', (
                                      SELECT
                                          json_agg(json_build_object('provider', r.provider, 'rating', r.rating, 'count', COALESCE(r.rating_count, 0))
                                          ORDER BY r.provider)
                                      FROM book_community_ratings r
                                  WHERE
                                      r.book_id = b.id
                                      AND r.rating IS NOT NULL), 'custom_fields', (
                                      SELECT
                                          json_agg(json_build_object('label', f.label, 'value', COALESCE(v.value_text, v.value_number::text, v.value_date::text, v.value_boolean::text))
                                          ORDER BY f.display_order, f.id)
                                      FROM book_custom_metadata_values v
                                      JOIN custom_metadata_fields f ON f.id = v.field_id
                                  WHERE
                                      v.book_id = b.id), 'description', m.description))
              FROM
                  books b
                  LEFT JOIN libraries l ON l.id = b.library_id
                  LEFT JOIN book_metadata m ON m.book_id = b.id
              WHERE
                  b.id = ANY (%(book_ids)s)
              """


def load_state(path):
    state = {
        key: value for key, value in load_json(path).items() if isinstance(value, dict)
    }

    for value in state.values():
        if "characters" in value:
            old = value.pop("characters")
            value["folder_id"] = old["folder_id"] if old else None
            value["pages"] = {"Characters": old["page_id"]} if old else {}

    return state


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


def has_body_text(path):
    """Judges without the EPUB package and TextExtractor, so a bug in reading them does not pass as a book without text"""
    length = 0
    with zipfile.ZipFile(path) as archive:
        for name in archive.namelist():
            if name.lower().endswith((".xhtml", ".html", ".htm")):
                markup = archive.read(name).decode("utf-8", errors="replace")
                length += len(re.sub(r"(?s)<head\b.*?</head>|<[^>]*>|\s+", "", markup))
    # Image-only books still hold some text, such as a list of their pages
    return length >= MIN_BOOK_CHARS * 10


def book_tag(book_id):
    return f"book-id:{book_id}"


def format_series_index(series_index):
    """Two digit whole part so folders sort in series order; fractions are kept: 0.5 -> 00.5"""
    whole, _, fraction = format(Decimal(series_index).normalize(), "f").partition(".")
    return f"{whole:0>2}.{fraction}" if fraction else f"{whole:0>2}"


def book_tags(book_id, title, authors, series):
    """The shared tag, the book id and title tags, an id tag and a name tag per author, and an id tag and a name tag per series the book is in"""
    series_names = sorted({" ".join(name.split()) for _, name, _ in series} - {""})
    author_names = sorted({" ".join(name.split()) for _, name in authors} - {""})
    return [
        *TAGS,
        book_tag(book_id),
        f"title:{' '.join(title.split())}",
        *(
            f"author-id:{author_id}"
            for author_id in sorted(author_id for author_id, _ in authors)
        ),
        *(f"author:{name}" for name in author_names),
        *(
            f"series-id:{series_id}"
            for series_id in sorted(series_id for series_id, _, _ in series)
        ),
        *(f"series:{name}" for name in series_names),
    ]


def book_scopes(book_id, authors, series):
    """Observations are built per book, per author and per series, so book pages and series pages each find their own and shared universes link through the author"""
    return [
        [book_tag(book_id)],
        *([f"author-id:{author_id}"] for author_id in sorted(a[0] for a in authors)),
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


def document_id(book_id, number):
    return f"bookorbit-book-{book_id}-{number:04d}"


def metadata_document_id(book_id):
    return f"bookorbit-book-{book_id}-metadata"


def format_value(value):
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, list):
        return ", ".join(format_value(item) for item in value)
    return str(value)


def html_text(markup):
    extractor = TextExtractor()
    extractor.feed(markup)
    extractor.close()
    return extractor.text()


def metadata_text(title, authors, series, metadata):
    """Renders the BookOrbit metadata of a book; the text is stable, so its hash only changes when the metadata does"""
    lines = [f"Title: {title}"]
    if authors:
        lines.append(f"Authors: {', '.join(authors)}")
    if series:
        lines.append(
            "Series: "
            + ", ".join(
                f"{name} #{index}" if index else name for _, name, index in series
            )
        )
    for key, label in METADATA_FIELDS:
        if metadata.get(key) not in (None, "", []):
            lines.append(f"{label}: {format_value(metadata[key])}")
    if metadata.get("provider_ids"):
        lines.append(
            "Provider IDs: "
            + "; ".join(
                f"{name}: {value}" for name, value in metadata["provider_ids"].items()
            )
        )
    if metadata.get("community_ratings"):
        lines.append(
            "Community ratings: "
            + "; ".join(
                f"{rating['provider']}: {rating['rating']} ({rating['count']} ratings)"
                for rating in metadata["community_ratings"]
            )
        )
    for field in metadata.get("custom_fields") or []:
        if "value" in field:
            lines.append(f"{field['label']}: {field['value']}")
    if metadata.get("description"):
        lines.append(f"Description:\n{html_text(metadata['description'])}")
    return "\n".join(lines)


def metadata_digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def update_tags(book_id, count, tags):
    for number in range(1, count + 1):
        # A 404 means the section is still queued; failing keeps the old tags in state so the next run retries
        HINDSIGHT.set_document_tags(document_id(book_id, number), tags)


def delete_documents(book_id, numbers):
    for number in numbers:
        HINDSIGHT.delete_document(document_id(book_id, number))


def delete_pages(book_state):
    """Deletes the folder of a book, which removes its pages and their mental models, and its series folder once that is empty"""
    folder_id = book_state.get("folder_id")
    if folder_id:
        HINDSIGHT.delete_node(folder_id)

    series_folder_id = book_state.get("series_folder_id")
    if series_folder_id:
        HINDSIGHT.delete_folder_without_subfolders(series_folder_id)


def page_query(queries, name, title):
    return queries[name].format(title=title)


def sync_page(queries, tag, title, name, parent_id, page_id=None):
    """Creates the page or points it at the current query and scope tag, which scopes it to one book or series so pages never mix"""
    page_id, action = HINDSIGHT.sync_page(
        name,
        page_query(queries, name, title),
        PAGE_REFRESH_INTERVAL_SECONDS,
        parent_id=parent_id,
        tags=[tag],
        page_id=page_id,
    )
    if action:
        print(f"{action} {name} page of '{title}'", flush=True)
    return page_id, action


def prune_series_pages(series_folder_id):
    """Deletes the pages of a series folder that are no longer in SERIES_PAGES, once per run"""
    if series_folder_id in PRUNED_SERIES_FOLDERS:
        return
    for name in HINDSIGHT.delete_pages_except(SERIES_PAGES, series_folder_id):
        print(f"deleted {name} page of series folder {series_folder_id}", flush=True)
    PRUNED_SERIES_FOLDERS.add(series_folder_id)


def ensure_series_pages(series_id, series_name, series_folder_id):
    """Creates the missing pages of a series in its folder and syncs the queries of the existing ones"""
    title = f"{' '.join(series_name.split())} (book series)"
    prune_series_pages(series_folder_id)
    for name in SERIES_PAGES:
        key = (series_folder_id, name)
        SERIES_PAGE_IDS[key], _ = sync_page(
            SERIES_PAGES,
            f"series-id:{series_id}",
            title,
            name,
            series_folder_id,
            SERIES_PAGE_IDS.get(key),
        )


def ensure_series_folder(series_id, series_name):
    return HINDSIGHT.sync_folder(f"{' '.join(series_name.split())} (#{series_id})")[0]


def ensure_pages(book_id, title, series, previous):
    """Creates the missing pages of a book in a folder named after it, inside a folder of its series if it has one, and syncs the queries of the existing ones; returns the placement (folder ids and series id), the page ids by name and whether anything changed"""
    series_id, series_name, series_index = series[0] if series else (None, None, None)
    folder_name = f"{title} (#{book_id})"
    if series_index is not None:
        folder_name = f"{format_series_index(series_index)} - {folder_name}"
    placement = {
        "folder_id": previous.get("folder_id"),
        "series_id": series_id,
        "series_folder_id": previous.get("series_folder_id"),
        "folder_name": folder_name,
    }
    pages = dict(previous.get("pages") or {})
    series_changed = previous.get("series_id") != series_id

    # A book that changed series moves in place so its generated pages are kept; recreating is the fallback
    if placement["folder_id"] and (
        series_changed or previous.get("folder_name") != folder_name
    ):
        old_series_folder_id = placement["series_folder_id"]
        try:
            if series_changed:
                placement["series_folder_id"] = (
                    ensure_series_folder(series_id, series_name)
                    if series_id is not None
                    else None
                )
            HINDSIGHT.sync_folder(
                folder_name, placement["series_folder_id"], placement["folder_id"]
            )
            if series_changed:
                delete_pages({"series_folder_id": old_series_folder_id})
        except Exception as e:
            if not series_changed:
                raise
            print(
                f"failed to move book {book_id}, recreating its pages: {e}",
                file=sys.stderr,
                flush=True,
            )
            delete_pages(previous)
            placement.update(folder_id=None, series_folder_id=None)
            pages = {}

    new_folder = placement["folder_id"] is None
    changed = new_folder or series_changed or previous.get("folder_name") != folder_name
    created_folder = False

    if new_folder:
        if series_id is not None:
            placement["series_folder_id"] = ensure_series_folder(series_id, series_name)
        placement["folder_id"], action = HINDSIGHT.sync_folder(
            folder_name, placement["series_folder_id"]
        )
        created_folder = action == "created"

    for name in [name for name in pages if name not in PAGES]:
        HINDSIGHT.delete_node(pages.pop(name))
        changed = True
        print(f"deleted {name} page of '{title}'", flush=True)

    if series_id is not None:
        ensure_series_pages(series_id, series_name, placement["series_folder_id"])

    try:
        for name in PAGES:
            pages[name], action = sync_page(
                PAGES,
                book_tag(book_id),
                title,
                name,
                placement["folder_id"],
                pages.get(name),
            )
            changed = changed or action is not None
    except Exception:
        # An empty folder would be duplicated by the retry
        if created_folder:
            delete_pages(placement)
        raise

    return placement, pages, changed


def retain(book_id, title, authors, tags, scopes, documents):
    """documents are (document id, section title, text) triples"""
    # Async batches reject items sharing a document id, so each document is its own item; a stable id makes a retry replace it
    byline = f"Book '{title}' by {', '.join(authors)}" if authors else f"Book '{title}'"
    HINDSIGHT.ensure_retain_strategy(STRATEGY_NAME, STRATEGY)
    HINDSIGHT.retain(
        [
            {
                "content": text,
                "document_id": doc_id,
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
            for doc_id, section_title, text in documents
        ]
    )


def retain_metadata(book_id, title, authors, tags, scopes, text):
    retain(
        book_id,
        title,
        authors,
        tags,
        scopes,
        [(metadata_document_id(book_id), "Metadata", text)],
    )


def delete_metadata_document(book_id):
    HINDSIGHT.delete_document(metadata_document_id(book_id))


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
            delete_metadata_document(key)
            delete_pages(state[key])
            del state[key]
            save_json(state_path, state)
            removed += 1
            print(f"removed deleted book {key}", flush=True)
        except Exception as e:
            failures += 1
            print(f"failed to remove book {key}: {e}", file=sys.stderr, flush=True)

    return removed, failures


def refresh_book(previous, book_id, title, authors, series, tags, scopes, text):
    """Same file: the text is not re-processed, only changed tags, changed metadata and a missing page are fixed; returns the new state or None when nothing changed"""
    tags_changed = previous.get("tags") != tags
    changed = tags_changed
    metadata = previous.get("metadata")
    if tags_changed:
        update_tags(book_id, previous["sections"], tags)
        print(f"updated tags of book {book_id}: {tags}", flush=True)

    if previous["sections"]:
        digest = metadata_digest(text)
        if digest != metadata:
            retain_metadata(book_id, title, authors, tags, scopes, text)
            metadata = digest
            changed = True
            print(f"updated metadata of book {book_id}", flush=True)
        elif tags_changed:
            HINDSIGHT.set_document_tags(metadata_document_id(book_id), tags)

    placement = {key: previous.get(key) for key in PLACEMENT_KEYS}
    pages = previous.get("pages") or {}
    if previous["sections"]:
        placement, pages, page_changed = ensure_pages(book_id, title, series, previous)
        changed = changed or page_changed

    if not changed:
        return None
    return {**previous, "tags": tags, "metadata": metadata, **placement, "pages": pages}


def index_book(
    previous, book_id, title, authors, series, tags, scopes, text, path, fingerprint
):
    sections = epub_sections(path)
    placement = {key: previous.get(key) for key in PLACEMENT_KEYS}
    pages = previous.get("pages") or {}

    if sum(len(text) for _, text in sections) < MIN_BOOK_CHARS:
        # Raised before anything is deleted, so an indexed book keeps its memories
        if has_body_text(path):
            raise ValueError("no text extracted although the EPUB holds some")
        sections = []
        print(
            f"skipped book {book_id}: no readable text (DRM or image-only)",
            flush=True,
        )
    else:
        if previous.get("scopes") != scopes or previous.get("strategy") != STRATEGY:
            # Retaining unchanged text is a metadata-only update that keeps the old scopes and extraction, so the documents are stored again from scratch
            delete_documents(book_id, range(1, previous.get("sections", 0) + 1))
            delete_metadata_document(book_id)
        documents = [
            (document_id(book_id, number), section_title, section_text)
            for number, (section_title, section_text) in enumerate(sections, start=1)
        ]
        documents.append((metadata_document_id(book_id), "Metadata", text))
        retain(book_id, title, authors, tags, scopes, documents)
        placement, pages, _ = ensure_pages(book_id, title, series, previous)
        print(
            f"retained book {book_id} '{title}' with tags {tags}: {len(sections)} sections",
            flush=True,
        )

    # Sections beyond the new count are left over from a longer earlier revision
    delete_documents(book_id, range(len(sections) + 1, previous.get("sections", 0) + 1))
    if not sections:
        if previous.get("metadata"):
            delete_metadata_document(book_id)
        delete_pages(previous)
        placement, pages = dict.fromkeys(PLACEMENT_KEYS), {}

    return {
        "fingerprint": fingerprint,
        "scopes": scopes,
        "strategy": STRATEGY,
        "tags": tags,
        "sections": len(sections),
        "metadata": metadata_digest(text) if sections else None,
        **placement,
        "pages": pages,
    }


def restore_missing_documents(
    previous, book_id, title, authors, tags, scopes, text, path, stored
):
    """Retains again the documents of an indexed book that Hindsight does not hold, which are the ones whose retain failed; returns how many were sent"""
    if not previous.get("sections"):
        return 0
    missing = {
        doc_id
        for doc_id in (
            *(document_id(book_id, n) for n in range(1, previous["sections"] + 1)),
            metadata_document_id(book_id),
        )
        if doc_id not in stored
    }
    if not missing:
        return 0

    documents = [
        (document_id(book_id, number), section_title, section_text)
        for number, (section_title, section_text) in enumerate(
            epub_sections(path), start=1
        )
        if document_id(book_id, number) in missing
    ]
    if metadata_document_id(book_id) in missing:
        documents.append((metadata_document_id(book_id), "Metadata", text))
    retain(book_id, title, authors, tags, scopes, documents)
    print(
        f"retained again {len(documents)} missing documents of book {book_id} '{title}'",
        flush=True,
    )
    return len(documents)


def sync_book(state, state_path, row, metadata, stored):
    """Returns "added", "updated", "restored" or None when the book is up to date; stored is the set of document ids in Hindsight, or None when retains are still queued"""
    book_id, title, author_rows, series, path, fingerprint = row
    authors = [name for _, name in author_rows]

    key = str(book_id)
    previous = state.get(key, {})
    title = title or posixpath.splitext(posixpath.basename(path))[0]
    tags = book_tags(book_id, title, author_rows, series)
    scopes = book_scopes(book_id, author_rows, series)
    text = metadata_text(title, authors, series, metadata[book_id])
    # A changed scope list or strategy only takes effect on newly retained text, so the book is retained again
    same_file = (
        previous.get("fingerprint") == fingerprint
        and previous.get("scopes") == scopes
        and previous.get("strategy") == STRATEGY
    )

    if same_file and previous.get("tags") == tags and not previous.get("sections"):
        return None

    if same_file:
        new_state = refresh_book(
            previous, book_id, title, authors, series, tags, scopes, text
        )
        if new_state is None:
            if stored is not None and restore_missing_documents(
                previous, book_id, title, authors, tags, scopes, text, path, stored
            ):
                return "restored"
            return None
    else:
        new_state = index_book(
            previous,
            book_id,
            title,
            authors,
            series,
            tags,
            scopes,
            text,
            path,
            fingerprint,
        )

    state[key] = new_state
    save_json(state_path, state)
    return "updated" if previous else "added"


def prune_folders(state):
    """Deletes the folders no synced book refers to, which are left by failed or older runs; call only when no book failed, as a book that failed halfway has a folder that is not in the state yet"""
    folder_ids = {
        folder_id
        for book_state in state.values()
        for folder_id in (book_state.get("folder_id"), book_state.get("series_folder_id"))
        if folder_id
    }
    for name in HINDSIGHT.delete_folders_except(folder_ids):
        print(f"deleted unused folder '{name}'", flush=True)


def main():
    state_path = os.path.join(os.environ["STATE_DIRECTORY"], STATE_FILE)
    state = load_state(state_path)

    rows = query(BOOKS_QUERY, {"synced_ids": [int(key) for key in state]})
    metadata = dict(query(METADATA_QUERY, {"book_ids": [row[0] for row in rows]}))
    removed, failures = remove_deleted_books(state, state_path, rows)
    outcomes = Counter()
    # Retains are async and a failed one is never repeated, so once none is queued the stored documents show which are missing; while some are queued a missing document may still arrive
    stored = None if HINDSIGHT.has_active_retains() else HINDSIGHT.document_ids()

    for row in rows:
        try:
            outcomes[sync_book(state, state_path, row, metadata, stored)] += 1
        except Exception as e:
            failures += 1
            print(f"failed to retain book {row[0]}: {e}", file=sys.stderr, flush=True)

    if not failures:
        prune_folders(state)

    print(
        f"sync finished: {len(rows)} books, {outcomes['added']} added, {outcomes['updated']} updated, {outcomes['restored']} restored, {removed} removed, {failures} failed",
        flush=True,
    )

    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
