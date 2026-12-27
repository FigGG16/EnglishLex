"""Transactional SQLite observation store and v1 contract validator for EnglishLex MCP."""
from __future__ import annotations

import json
import os
import re
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator, FormatChecker, ValidationError
from referencing import Registry, Resource

MAX_BATCH_BYTES = 262_144
MAX_PAGE_BYTES = 13 * 1024 * 1024
CURSOR_RE = re.compile(r"^v1\.(\d+)$")


class ObservationError(ValueError):
    """Sanitized protocol error that never echoes conversation text or credentials."""

    def __init__(self, code: str, path: str = "$", detail: str = "") -> None:
        self.code = code
        self.path = path
        self.detail = detail
        msg = f"{code}: {path}" + (f" ({detail})" if detail else "")
        super().__init__(msg)


def _schema_dir() -> Path:
    return Path(__file__).resolve().parents[2] / "schemas"


def _load_validators() -> tuple[Draft202012Validator, Draft202012Validator]:
    sdir = _schema_dir()
    batch_schema = json.loads((sdir / "observations-v1.json").read_bytes())
    page_schema = json.loads((sdir / "observation-page-v1.json").read_bytes())
    registry = Registry().with_resource(batch_schema["$id"], Resource.from_contents(batch_schema))
    return (
        Draft202012Validator(batch_schema, registry=registry, format_checker=FormatChecker()),
        Draft202012Validator(page_schema, registry=registry, format_checker=FormatChecker()),
    )


BATCH_VALIDATOR, PAGE_VALIDATOR = _load_validators()


def _format_path(err: ValidationError) -> str:
    parts = ["$"]
    for p in err.absolute_path:
        if isinstance(p, int):
            parts.append(f"[{p}]")
        else:
            parts.append(f".{p}")
    return "".join(parts)


def _canonical_item(item: dict[str, Any], root_lesson_id: str | None) -> str:
    effective_lesson = item["lesson_id"] if "lesson_id" in item else root_lesson_id
    norm: dict[str, Any] = {
        "item_id": item["item_id"],
        "event_id": item["event_id"],
        "lesson_id": effective_lesson,
        "type": item["type"],
        "skill": item["skill"],
        "concept": item["concept"],
        "error_type": item["error_type"],
        "evidence_kind": item["evidence_kind"],
        "explanation_zh": item["explanation_zh"],
    }
    for opt in ("sentence_id", "sense_zh", "observed", "target", "alternatives"):
        if opt in item and item[opt] is not None:
            norm[opt] = item[opt]
    if "confidence" in item and item["confidence"] is not None:
        norm["confidence"] = float(item["confidence"])
    return json.dumps(norm, ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def _describe_validation_error(err: ValidationError) -> tuple[str, str]:
    path = _format_path(err)
    v = err.validator
    if v == "required":
        m = re.search(r"'([^']+)' is a required property", err.message)
        if m:
            field = m.group(1)
            return f"{path}.{field}", "is required"
        return path, "missing required field"
    if v == "additionalProperties":
        return path, "unknown field is not allowed"
    if v == "enum":
        allowed = ", ".join(str(x) for x in (err.validator_value or []))
        return path, f"must be one of [{allowed}]"
    if v == "type":
        return path, f"must be of type {err.validator_value}"
    if v in ("minimum", "maximum", "minItems", "maxItems", "maxLength", "minLength"):
        return path, f"violates {v}={err.validator_value}"
    if v == "pattern":
        return path, "invalid format"
    if v == "anyOf":
        return path, "must satisfy at least one allowed schema (e.g. target or sense_zh)"
    return path, "invalid value"


def validate_batch_payload(payload: dict[str, Any]) -> None:
    if not isinstance(payload, dict):
        raise ObservationError("invalid_input", "$", "payload must be an object")
    if "schema_version" in payload and payload["schema_version"] != 1:
        raise ObservationError("unsupported_version", "$.schema_version", "must be 1")
    raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if len(raw) > MAX_BATCH_BYTES:
        raise ObservationError("invalid_input", "$", f"batch exceeds {MAX_BATCH_BYTES} UTF-8 bytes")
    try:
        BATCH_VALIDATOR.validate(payload)
    except ValidationError as exc:
        err_path, detail = _describe_validation_error(exc)
        raise ObservationError("invalid_input", err_path, detail) from None
    try:
        occ = payload["occurred_at"]
        dt = datetime.fromisoformat(occ.replace("Z", "+00:00"))
        if dt.tzinfo is None:
            raise ValueError("missing tz")
    except Exception:
        raise ObservationError(
            "invalid_input", "$.occurred_at", "must be valid RFC 3339 date-time with timezone"
        ) from None
    seen_ids: set[str] = set()
    for idx, item in enumerate(payload["items"]):
        iid = item["item_id"]
        if iid in seen_ids:
            raise ObservationError("invalid_input", f"$.items[{idx}].item_id", "duplicate item_id in batch")
        seen_ids.add(iid)


class ObservationStore:
    """SQLite-backed transactional store for learning observations (independent of iOS FSRS)."""

    def __init__(self, db_path: Path) -> None:
        self.db_path = db_path
        self.db_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        self._init_db()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10.0, isolation_level=None)
        conn.execute("PRAGMA busy_timeout = 5000")
        conn.execute("PRAGMA journal_mode = WAL")
        conn.execute("PRAGMA synchronous = NORMAL")
        return conn

    def _init_db(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS sessions (
                    source TEXT NOT NULL,
                    session_id TEXT NOT NULL,
                    occurred_at TEXT NOT NULL,
                    lesson_id TEXT,
                    created_at TEXT NOT NULL,
                    PRIMARY KEY (source, session_id)
                );
                CREATE TABLE IF NOT EXISTS batches (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    source TEXT NOT NULL,
                    session_id TEXT NOT NULL,
                    occurred_at TEXT NOT NULL,
                    lesson_id TEXT,
                    payload_json TEXT NOT NULL,
                    received_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS observation_items (
                    source TEXT NOT NULL,
                    session_id TEXT NOT NULL,
                    item_id TEXT NOT NULL,
                    canonical_json TEXT NOT NULL,
                    batch_seq INTEGER NOT NULL,
                    PRIMARY KEY (source, session_id, item_id)
                );
                """
            )
        try:
            os.chmod(self.db_path, 0o600)
        except OSError:
            pass

    def submit(self, payload: dict[str, Any]) -> dict[str, Any]:
        validate_batch_payload(payload)
        source = payload["source"]
        session_id = payload["session_id"]
        occurred_at = payload["occurred_at"]
        has_root_lesson = "lesson_id" in payload
        root_lesson_id = payload.get("lesson_id")
        received_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

        try:
            conn = self._connect()
        except sqlite3.Error:
            raise ObservationError("storage_error", "$") from None

        try:
            conn.execute("BEGIN IMMEDIATE")
            row = conn.execute(
                "SELECT occurred_at, lesson_id FROM sessions WHERE source = ? AND session_id = ?",
                (source, session_id),
            ).fetchone()
            if row is not None:
                if row[0] != occurred_at:
                    conn.execute("ROLLBACK")
                    raise ObservationError("conflict", "$.occurred_at")
                if row[1] != root_lesson_id:
                    conn.execute("ROLLBACK")
                    raise ObservationError("conflict", "$.lesson_id")

            new_items: list[tuple[dict[str, Any], str]] = []
            duplicates = 0
            for idx, item in enumerate(payload["items"]):
                canon = _canonical_item(item, root_lesson_id)
                existing = conn.execute(
                    "SELECT canonical_json FROM observation_items "
                    "WHERE source = ? AND session_id = ? AND item_id = ?",
                    (source, session_id, item["item_id"]),
                ).fetchone()
                if existing is not None:
                    if existing[0] != canon:
                        conn.execute("ROLLBACK")
                        raise ObservationError("conflict", f"$.items[{idx}]")
                    duplicates += 1
                else:
                    new_items.append((item, canon))

            if new_items:
                if row is None:
                    conn.execute(
                        "INSERT INTO sessions (source, session_id, occurred_at, lesson_id, created_at) "
                        "VALUES (?, ?, ?, ?, ?)",
                        (source, session_id, occurred_at, root_lesson_id, received_at),
                    )
                stored_batch: dict[str, Any] = {
                    "schema_version": 1,
                    "source": source,
                    "session_id": session_id,
                    "occurred_at": occurred_at,
                    "items": [it for it, _ in new_items],
                }
                if has_root_lesson:
                    stored_batch["lesson_id"] = root_lesson_id
                cur = conn.execute(
                    "INSERT INTO batches (source, session_id, occurred_at, lesson_id, payload_json, received_at) "
                    "VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        source,
                        session_id,
                        occurred_at,
                        root_lesson_id,
                        json.dumps(stored_batch, ensure_ascii=False, separators=(",", ":")),
                        received_at,
                    ),
                )
                batch_seq = int(cur.lastrowid)
                conn.executemany(
                    "INSERT INTO observation_items (source, session_id, item_id, canonical_json, batch_seq) "
                    "VALUES (?, ?, ?, ?, ?)",
                    [
                        (source, session_id, it["item_id"], canon, batch_seq)
                        for it, canon in new_items
                    ],
                )
            conn.execute("COMMIT")
        except ObservationError:
            raise
        except sqlite3.Error:
            try:
                conn.execute("ROLLBACK")
            except sqlite3.Error:
                pass
            raise ObservationError("storage_error", "$") from None
        finally:
            conn.close()

        return {
            "schema_version": 1,
            "session_id": session_id,
            "created": len(new_items),
            "duplicate": duplicates,
            "received": received_at,
        }

    def list_page(self, limit: int = 20, cursor: str | None = None) -> dict[str, Any]:
        if not isinstance(limit, int) or limit < 1 or limit > 50:
            raise ObservationError("invalid_input", "$.limit")
        after_seq = 0
        if cursor is not None:
            m = CURSOR_RE.fullmatch(cursor)
            if not m:
                raise ObservationError("invalid_cursor", "$.cursor")
            after_seq = int(m.group(1))

        try:
            conn = self._connect()
        except sqlite3.Error:
            raise ObservationError("storage_error", "$") from None

        try:
            max_row = conn.execute("SELECT COALESCE(MAX(seq), 0) FROM batches").fetchone()
            max_seq = int(max_row[0]) if max_row else 0
            if cursor is not None and after_seq > max_seq:
                raise ObservationError("invalid_cursor", "$.cursor")
            rows = conn.execute(
                "SELECT seq, payload_json FROM batches WHERE seq > ? ORDER BY seq ASC LIMIT ?",
                (after_seq, limit + 1),
            ).fetchall()
        except ObservationError:
            raise
        except sqlite3.Error:
            raise ObservationError("storage_error", "$") from None
        finally:
            conn.close()

        has_more = len(rows) > limit
        page_rows = rows[:limit]
        batches = [json.loads(payload) for _, payload in page_rows]
        if page_rows:
            next_cursor: str | None = f"v1.{page_rows[-1][0]}"
        elif cursor is not None:
            next_cursor = cursor
        else:
            next_cursor = None

        page = {
            "schema_version": 1,
            "batches": batches,
            "next_cursor": next_cursor,
            "has_more": has_more,
        }
        return page
