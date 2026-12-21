import json
import logging
import trafilatura
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import Request, urlopen

LISTEN_PORT = int("@listenPort@")
FLARESOLVERR_URL = "@flaresolverrUrl@"

MAX_TIMEOUT_MS = 1000 * 30
REQUEST_TIMEOUT_SECONDS = MAX_TIMEOUT_MS // 1000 + 15
MAX_PARALLEL_PAGES = 3

logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")

executor = ThreadPoolExecutor(max_workers=MAX_PARALLEL_PAGES)


def fetch_html(url):
    request = Request(
        FLARESOLVERR_URL,
        data=json.dumps(
            {"cmd": "request.get", "url": url, "maxTimeout": MAX_TIMEOUT_MS}
        ).encode(),
        headers={"Content-Type": "application/json"},
    )

    with urlopen(request, timeout=REQUEST_TIMEOUT_SECONDS) as response:
        body = json.load(response)

    if body["status"] != "ok":
        raise ValueError(f"{body['status']} {body.get('message')}")

    solution = body["solution"]

    if not 200 <= solution["status"] < 300:
        raise ValueError(f"upstream status {solution['status']}")

    return solution["response"]


def load_page(url):
    try:
        html = fetch_html(url)
        text = trafilatura.extract(
            html, url=url, favor_recall=True, include_comments=False
        )

        if not text:
            raise ValueError("no extractable content")

        metadata = trafilatura.extract_metadata(html)

        return {
            "page_content": text,
            "metadata": {
                "source": url,
                "title": (metadata.title if metadata else None) or url,
            },
        }
    except Exception as error:
        logging.warning("Skipping %s: %s", url, error)

        return None


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", 0))
            urls = json.loads(self.rfile.read(length))["urls"]

            if not isinstance(urls, list):
                raise TypeError("urls must be a list")
        except (ValueError, KeyError, TypeError):
            self.send_error(400)
            return

        pages = [page for page in executor.map(load_page, urls) if page]
        payload = json.dumps(pages).encode()

        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


ThreadingHTTPServer(("127.0.0.1", LISTEN_PORT), Handler).serve_forever()
