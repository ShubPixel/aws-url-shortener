#!/usr/bin/env python3
"""Local development server for the URL Shorter project.

Zero third-party dependencies. It mimics the AWS API (API Gateway + Lambda +
DynamoDB) so the frontend can be developed and demoed in Chrome before it is
deployed to AWS.

Run:   python local_server.py
Open:  http://localhost:8000
"""

from __future__ import annotations

import json
import mimetypes
import os
import secrets
import sqlite3
import string
import sys
from contextlib import contextmanager
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

ROOT = os.path.dirname(os.path.abspath(__file__))
FRONTEND_DIR = os.path.join(ROOT, "frontend")
DATA_DIR = os.path.join(ROOT, "data")
DB_PATH = os.path.join(DATA_DIR, "shortener.db")

HOST = os.environ.get("HOST", "127.0.0.1")
PORT = int(os.environ.get("PORT", "8000"))
ALPHABET = string.ascii_letters + string.digits  # base62
CODE_LENGTH = 5
MAX_URL_LENGTH = 2048

STATIC_FILES = {
    "/": "index.html",
    "/index.html": "index.html",
    "/styles.css": "styles.css",
    "/alpine.css": "alpine.css",
    "/manrope.ttf": "manrope.ttf",
    "/lake.jpg": "lake.jpg",
    "/aws-logo.png": "aws-logo.png",
    "/app.js": "app.js",
    "/config.js": "config.js",
}


# --------------------------------------------------------------------------- #
# Database helpers
# --------------------------------------------------------------------------- #
@contextmanager
def db():
    conn = sqlite3.connect(DB_PATH, timeout=5)
    conn.row_factory = sqlite3.Row
    try:
        yield conn
        conn.commit()
    finally:
        conn.close()


def init_db() -> None:
    os.makedirs(DATA_DIR, exist_ok=True)
    with db() as conn:
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS links (
                short_code   TEXT PRIMARY KEY,
                original_url TEXT NOT NULL,
                created_at   TEXT NOT NULL,
                clicks       INTEGER NOT NULL DEFAULT 0
            )
            """
        )
        if "stats_id" not in {r["name"] for r in conn.execute("PRAGMA table_info(links)")}:
            conn.execute("ALTER TABLE links ADD COLUMN stats_id TEXT")


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def new_code() -> str:
    return "".join(secrets.choice(ALPHABET) for _ in range(CODE_LENGTH))


def validate_url(url) -> str | None:
    if not isinstance(url, str):
        return "url must be a string"
    url = url.strip()
    if not url:
        return "url is required"
    if len(url) > MAX_URL_LENGTH:
        return f"url must be at most {MAX_URL_LENGTH} characters"
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        return "url must be a valid http:// or https:// address"
    return None


# --------------------------------------------------------------------------- #
# HTTP handler
# --------------------------------------------------------------------------- #
class Handler(BaseHTTPRequestHandler):
    server_version = "UrlShorterLocal/1.0"

    # -- logging ---------------------------------------------------------- #
    def log_request(self, code="-", size="-"):
        # Request paths can contain short codes or private query parameters.
        sys.stdout.write(f"[{self.log_date_time_string()}] HTTP {code}\n")

    def log_error(self, fmt, *args):
        # BaseHTTPRequestHandler errors can include the raw request line.
        sys.stderr.write("HTTP request failed\n")

    # -- response helpers -------------------------------------------------- #
    def _cors_headers(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")

    def send_json(self, status: int, payload: dict) -> None:
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self._cors_headers()
        self.end_headers()
        self.wfile.write(body)

    def redirect_to(self, location: str) -> None:
        self.send_response(302)
        self.send_header("Location", location)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def serve_static(self, filename: str) -> None:
        path = os.path.join(FRONTEND_DIR, filename)
        if not os.path.isfile(path):
            self.send_json(404, {"error": "File not found"})
            return
        ctype, _ = mimetypes.guess_type(path)
        ctype = ctype or "application/octet-stream"
        with open(path, "rb") as fh:
            body = fh.read()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self._cors_headers()
        self.end_headers()
        self.wfile.write(body)

    def public_base(self) -> str:
        host = self.headers.get("Host") or f"{HOST}:{PORT}"
        return f"http://{host}".rstrip("/")

    # -- HTTP verbs -------------------------------------------------------- #
    def do_OPTIONS(self):  # noqa: N802
        self.send_response(204)
        self._cors_headers()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):  # noqa: N802
        path = urlparse(self.path).path

        if path in STATIC_FILES:
            self.serve_static(STATIC_FILES[path])
            return

        if path == "/api/health":
            self.send_json(200, {"status": "ok", "mode": "local"})
            return

        if path == "/api/links":
            self.handle_list_links()
            return

        # Everything else is treated as a short code.
        self.handle_redirect(path.lstrip("/"))

    def do_POST(self):  # noqa: N802
        path = urlparse(self.path).path
        if path == "/shorten":
            self.handle_shorten()
            return
        self.send_json(404, {"error": "Not found"})

    # -- API handlers ------------------------------------------------------ #
    def handle_shorten(self) -> None:
        try:
            length = int(self.headers.get("Content-Length") or 0)
            raw = self.rfile.read(length).decode("utf-8") if length else "{}"
            payload = json.loads(raw or "{}")
        except (ValueError, UnicodeDecodeError):
            self.send_json(400, {"error": "Invalid JSON body"})
            return

        url = payload.get("url")
        error = validate_url(url)
        if error:
            self.send_json(400, {"error": error})
            return
        url = url.strip()

        stats_id = secrets.token_hex(16)
        created_at = now_iso()
        for _ in range(5):
            code = new_code()
            try:
                with db() as conn:
                    conn.execute(
                        "INSERT INTO links (short_code, original_url, created_at, stats_id) "
                        "VALUES (?, ?, ?, ?)",
                        (code, url, created_at, stats_id),
                    )
                self.send_json(
                    201,
                    {
                        "short_url": f"{self.public_base()}/{code}",
                        "stats_id": stats_id,
                        "created_at": created_at,
                        "code": code,
                        "original_url": url,
                    },
                )
                return
            except sqlite3.IntegrityError:
                continue  # collision, try another code

        self.send_json(500, {"error": "Could not generate a unique code"})

    def handle_list_links(self) -> None:
        with db() as conn:
            rows = conn.execute(
                "SELECT stats_id, created_at, clicks "
                "FROM links ORDER BY created_at DESC LIMIT 20"
            ).fetchall()
            totals = conn.execute(
                "SELECT COUNT(*) AS links, COALESCE(SUM(clicks), 0) AS clicks FROM links"
            ).fetchone()

        items = [
            {
                "stats_id": row["stats_id"],
                "created_at": row["created_at"],
                "clicks": row["clicks"],
            }
            for row in rows
        ]
        self.send_json(
            200,
            {
                "items": items,
                "count": totals["links"],
                "total_clicks": totals["clicks"],
            },
        )

    def handle_redirect(self, code: str) -> None:
        if not code or "/" in code:
            self.send_json(404, {"error": "Short URL not found"})
            return

        with db() as conn:
            row = conn.execute(
                "SELECT original_url FROM links WHERE short_code = ?", (code,)
            ).fetchone()
            if row is None:
                self.send_json(404, {"error": "Short URL not found"})
                return
            conn.execute(
                "UPDATE links SET clicks = clicks + 1 WHERE short_code = ?", (code,)
            )

        self.redirect_to(row["original_url"])


def main() -> int:
    init_db()
    try:
        server = ThreadingHTTPServer((HOST, PORT), Handler)
    except OSError as exc:
        print(f"Could not start server on {HOST}:{PORT}: {exc}")
        print("Is another copy already running? Set PORT=8001 and retry.")
        return 1

    print("=" * 58)
    print("  URL Shorter - local server")
    print(f"  Open in Chrome:  http://localhost:{PORT}")
    print("  Database:        data/shortener.db")
    print("  Press Ctrl+C to stop.")
    print("=" * 58)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping server...")
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
