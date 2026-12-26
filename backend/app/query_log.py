"""In-memory log of the SQL statements the API runs, shown on the officer's Database Reports page.

Only the statement text is kept, never the bound values. Long string literals are masked, the buffer
holds the newest few hundred statements and is lost on restart. Logging can never fail a query.
"""

import itertools
import re
import time
from collections import deque
from contextvars import ContextVar
from datetime import UTC, datetime

import psycopg

MAX_ENTRIES = 300
MAX_SQL_CHARS = 1500
LOG_PATH = "/api/database-reports/query-log"
ORIGIN: ContextVar[str] = ContextVar("sql_origin", default="background")

_entries: deque[dict] = deque(maxlen=MAX_ENTRIES)
_ids = itertools.count(1)
_LONG_LITERAL = re.compile(r"'[^']{41,}'")


def origin_label(method: str, path: str) -> str:
    """Return 'GET /api/fields/:id' style text: identifier-like path parts are masked."""
    parts = [":id" if re.search(r"\d", part) or len(part) > 24 else part for part in path.split("/")]
    return f"{method} {'/'.join(parts)}"


def statement_text(query, connection=None) -> str:
    if isinstance(query, bytes):
        text = query.decode("utf-8", "replace")
    elif isinstance(query, str):
        text = query
    else:
        try:
            text = query.as_string(connection)
        except Exception:  # noqa: BLE001 - any rendering failure falls back to str()
            text = str(query)
    text = _LONG_LITERAL.sub("'…'", " ".join(text.split()))
    return text if len(text) <= MAX_SQL_CHARS else text[:MAX_SQL_CHARS] + " …"


def record(query, started: float, rows: int, ok: bool, connection=None) -> None:
    origin = ORIGIN.get()
    if LOG_PATH in origin:
        return
    text = statement_text(query, connection)
    _entries.append({
        "id": next(_ids),
        "at": datetime.now(UTC).isoformat(timespec="milliseconds"),
        "origin": origin,
        "kind": (text.split(" ", 1)[0] or "?").upper(),
        "sql": text,
        "duration_ms": round((time.perf_counter() - started) * 1000, 2),
        "rows": rows if rows >= 0 else None,
        "ok": ok,
    })


def entries(origin: str = "api", kind: str = "all", limit: int = 100) -> list[dict]:
    """Newest first. origin is 'api' (HTTP requests), 'background' (jobs) or 'all'."""
    found = []
    for item in reversed(list(_entries)):
        if origin == "api" and item["origin"] == "background":
            continue
        if origin == "background" and item["origin"] != "background":
            continue
        if kind != "all" and item["kind"] != kind.upper():
            continue
        found.append(item)
        if len(found) >= limit:
            break
    return found


def clear() -> None:
    _entries.clear()


class LoggingCursor(psycopg.Cursor):
    """A normal psycopg cursor that also notes each executed statement."""

    def execute(self, query, params=None, **kwargs):
        started = time.perf_counter()
        ok = True
        try:
            return super().execute(query, params, **kwargs)
        except Exception:
            ok = False
            raise
        finally:
            try:
                record(query, started, self.rowcount, ok, self.connection)
            except Exception:  # noqa: BLE001,S110 - logging must never change the outcome of a query
                pass
