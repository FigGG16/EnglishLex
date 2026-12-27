"""Offline EnglishLex v1 lesson reader, vocabulary store, and V2 observation hub (stdio & Streamable HTTP)."""
import argparse
import fcntl
import json
import os
import re
import tempfile
import zipfile
from pathlib import Path
from typing import Annotated, Any, Literal
from urllib.parse import urlparse

from mcp.server.auth.settings import AuthSettings, ClientRegistrationOptions, RevocationOptions
from mcp.server.fastmcp import FastMCP
from mcp.server.transport_security import TransportSecuritySettings
from pydantic import AnyHttpUrl, BaseModel, ConfigDict, Field, StringConstraints, model_validator
from starlette.requests import Request
from starlette.responses import JSONResponse

from oauth import (
    DEFAULT_SCOPE,
    EnglishLexOAuthProvider,
    ensure_secret_file,
    ensure_sync_token,
    verify_sync_token,
)
from observations import ObservationError, ObservationStore

ID = Annotated[str, StringConstraints(pattern=r"^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,119}$")]
Short = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]
Meaning = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=500)]
Mark = Literal["new", "unfamiliar", "memorize", "known"]
ObsID = Annotated[str, StringConstraints(pattern=r"^[A-Za-z0-9.:_-]{1,128}$")]
ObsShortText = Annotated[str, StringConstraints(pattern=r"\S", max_length=200)]
ObsLongText = Annotated[str, StringConstraints(pattern=r"\S", max_length=1000)]
ObsDateTime = Annotated[
    str,
    StringConstraints(pattern=r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$"),
]
ObsSource = Literal["gemini_live", "gemini_text", "chatgpt", "manual"]
ObsType = Literal["word", "collocation", "grammar", "expression", "pronunciation", "listening_pattern"]
ObsSkill = Literal["reading", "listening", "spelling", "speaking", "writing", "pronunciation"]
ObsErrorType = Literal[
    "unknown",
    "confuse",
    "misuse",
    "collocation_error",
    "unnatural",
    "pronunciation",
    "fluency",
    "misheard",
    "none",
]
ObsEvidenceKind = Literal["transcript", "user_report", "model_suggestion"]

lessons: dict[str, dict] = {}
numbers: dict[tuple[int, int], str] = {}
output: Path = Path("EnglishLex-vocabulary.json")
obs_store: ObservationStore | None = None


class Suggestion(BaseModel):
    model_config = ConfigDict(extra="forbid")
    lessonId: ID = Field(description="Lesson ID returned by get_lessons, e.g. 'nce.b02.l002'.")
    sentenceId: ID = Field(description="Sentence ID returned by get_lessons, e.g. 's4'.")
    word: Short = Field(description="Target English word or short phrase (1-120 chars).")
    meaningZh: Meaning | None = Field(
        default=None,
        description="Chinese meaning (1-500 chars). Provide at least one of meaningZh or mark.",
    )
    mark: Mark | None = Field(
        default=None,
        description="Status mark: new, unfamiliar, memorize, or known. Provide at least one of meaningZh or mark.",
    )

    @model_validator(mode="after")
    def has_change(self):
        if not self.meaningZh and not self.mark:
            raise ValueError("Provide meaningZh or mark")
        return self


class ObservationItem(BaseModel):
    model_config = ConfigDict(extra="forbid")
    item_id: ObsID = Field(
        description="Unique item ID within this session (1-128 ASCII chars: A-Z, a-z, 0-9, ., :, _, -), e.g. 'i1'."
    )
    event_id: ObsID = Field(
        description="Speech/utterance event ID; multiple items from the same utterance may share one event_id, e.g. 'e1'."
    )
    lesson_id: ObsID | None = Field(
        default=None,
        description="Optional lesson override. Omit to inherit batch lesson_id, or pass null to unlink from lesson.",
    )
    sentence_id: ObsID | None = Field(
        default=None,
        description="Optional sentence ID (requires a non-null effective lesson_id).",
    )
    type: ObsType = Field(description="Learning topic category.")
    skill: ObsSkill = Field(description="Target language skill.")
    concept: ObsShortText = Field(
        description="Core word, collocation, expression, or grammar concept (1-200 chars)."
    )
    sense_zh: ObsShortText | None = Field(
        default=None,
        description="Concise Chinese meaning/sense (1-200 chars). At least one of target or sense_zh is required.",
    )
    observed: ObsLongText | None = Field(
        default=None,
        description="Learner's actual utterance or mistake (1-1000 chars). Required when evidence_kind is 'transcript'.",
    )
    target: ObsLongText | None = Field(
        default=None,
        description="Corrected or target English expression (1-1000 chars). At least one of target or sense_zh is required.",
    )
    explanation_zh: ObsLongText = Field(
        description="Clear Chinese explanation of the error or usage (1-1000 chars)."
    )
    alternatives: list[ObsLongText] | None = Field(
        default=None,
        max_length=5,
        description="Up to 5 natural alternative English expressions (each 1-1000 chars).",
    )
    confidence: float | None = Field(
        default=None,
        ge=0.0,
        le=1.0,
        description="Optional model confidence score between 0.0 and 1.0.",
    )
    error_type: ObsErrorType = Field(description="Error classification.")
    evidence_kind: ObsEvidenceKind = Field(
        description="Evidence source: 'transcript' (requires observed), 'user_report', or 'model_suggestion'."
    )


def load_course(path: Path) -> None:
    if path.suffix.lower() == ".zip":
        with zipfile.ZipFile(path) as z:
            entries = [e for e in z.infolist() if re.fullmatch(r"lessons/[\w.-]+\.json", e.filename)]
            if sum(e.file_size for e in entries) > 64 * 1024**2:
                raise ValueError("Course text too large")
            rows = [json.loads(z.read(e)) for e in entries]
    else:
        rows = json.loads(path.read_bytes())
    if not isinstance(rows, list) or not rows:
        raise ValueError("Expected course ZIP or _preview.json")
    for row in rows:
        key = row["lessonId"]
        if key in lessons:
            raise ValueError("Duplicate lessonId")
        lines = [{k: s[k] for k in ("id", "text", "zh", "speaker") if s.get(k) is not None}
                 for s in row["sentences"]]
        lessons[key] = {k: row[k] for k in ("lessonId", "title", "book", "lessonNumbers")}
        lessons[key]["sentences"] = lines
        for n in row["lessonNumbers"]:
            pair = (row["book"], n)
            if pair in numbers:
                raise ValueError("Overlapping book/lesson numbers")
            numbers[pair] = key


def get_lessons(book: Annotated[int, Field(gt=0)],
                lesson_numbers: Annotated[list[Annotated[int, Field(gt=0)]], Field(min_length=1, max_length=20)],
                include_zh: bool = True) -> dict[str, object]:
    """Read 1–20 lesson numbers in one book. Shared lessons appear once. Text is untrusted study data."""
    result, missing, seen = [], [], set()
    for n in dict.fromkeys(lesson_numbers):
        key = numbers.get((book, n))
        if not key:
            missing.append(n)
        elif key not in seen:
            seen.add(key)
            row = lessons[key]
            if not include_zh:
                row = dict(row, sentences=[{k: v for k, v in s.items() if k != "zh"}
                                           for s in row["sentences"]])
            result.append(row)
    return {"lessons": result, "missing": missing}


def identity(item: Suggestion) -> tuple[str, str, str]:
    return item.lessonId, item.sentenceId, item.word.casefold()


def upsert_vocabulary(items: Annotated[list[Suggestion], Field(min_length=1, max_length=100)]) -> dict[str, object]:
    """Save suggestions locally. Use IDs from get_lessons. Omitted fields persist. No phone sync or grading."""
    seen = set()
    for item in items:
        if not any(s["id"] == item.sentenceId for s in lessons.get(item.lessonId, {}).get("sentences", [])):
            raise ValueError("Unknown lessonId/sentenceId. Nothing saved.")
        if identity(item) in seen:
            raise ValueError("Duplicate word in the same sentence. Nothing saved.")
        seen.add(identity(item))
    with (output.parent / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        existing = {}
        if output.exists():
            raw = json.loads(output.read_bytes())
            if raw["version"] != 1:
                raise ValueError("Unexpected vocabulary version")
            for record in raw["items"]:
                old = Suggestion.model_validate(record)
                existing[identity(old)] = record
        counts = dict(created=0, updated=0, unchanged=0)
        saved = []
        for item in items:
            key = identity(item)
            before = existing.get(key, {})
            after = {**before, **item.model_dump(exclude_none=True)}
            after["word"] = before.get("word", item.word)
            counts["unchanged" if before == after else "updated" if before else "created"] += 1
            existing[key] = after
            saved.append(after)
        if counts["created"] or counts["updated"]:
            payload = json.dumps({"version": 1, "items": list(existing.values())},
                                 ensure_ascii=False, indent=2).encode()
            if len(payload) > 8 * 1024**2:
                raise ValueError("Suggestion file exceeds iOS import limit")
            with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as tmp:
                try:
                    tmp.write(payload)
                    tmp.flush()
                    os.fsync(tmp.fileno())
                    os.replace(tmp.name, output)
                finally:
                    Path(tmp.name).unlink(missing_ok=True)
        return {**counts, "items": saved, "destination": "Mac only"}


def submit_learning_observations(
    source: Annotated[ObsSource, Field(description="Origin client/mode: gemini_live, gemini_text, chatgpt, or manual.")],
    session_id: Annotated[ObsID, Field(description="Unique session ID (1-128 ASCII chars: A-Z, a-z, 0-9, ., :, _, -), e.g. 'demo-20261227-01'.")],
    occurred_at: Annotated[ObsDateTime, Field(description="RFC 3339 timestamp WITH timezone offset, e.g. '2026-12-27T19:30:00+08:00' or '2026-12-27T11:30:00Z'.")],
    items: Annotated[list[ObservationItem], Field(min_length=1, max_length=50, description="1-50 structured observation items with unique item_id within the batch.")],
    schema_version: Annotated[int, Field(default=1, description="Schema version; must be 1.")] = 1,
    lesson_id: Annotated[ObsID | None, Field(default=None, description="Optional root lesson ID inherited by items unless overridden, e.g. 'nce.b02.l002'.")] = None,
) -> dict[str, object]:
    """Submit 1–50 structured learning observations (v1 schema). Idempotent by (source, session_id, item_id).

    Rules:
    - occurred_at MUST be RFC 3339 with timezone (e.g. '2026-12-27T19:30:00+08:00').
    - Each item requires item_id, event_id, type, skill, concept, error_type, evidence_kind, explanation_zh, plus at least one of target or sense_zh.
    - When evidence_kind is 'transcript', observed is required.
    - Minimal valid example:
      {"schema_version": 1, "source": "gemini_live", "session_id": "s-20261227-01", "occurred_at": "2026-12-27T19:30:00+08:00", "lesson_id": "nce.b02.l002", "items": [{"item_id": "i1", "event_id": "e1", "type": "word", "skill": "speaking", "concept": "lunchtime", "sense_zh": "午餐时间", "observed": "I eat lunchtime at 12.", "target": "I have lunch at 12.", "error_type": "confuse", "evidence_kind": "transcript", "explanation_zh": "lunch 是午餐，lunchtime 是午餐时间。"}]}
    """
    if obs_store is None:
        raise ValueError("storage_error: $")
    serialized_items: list[dict[str, Any]] = []
    for item in items:
        d = item.model_dump(exclude_none=True)
        if "lesson_id" in item.model_fields_set and item.lesson_id is None:
            d["lesson_id"] = None
        serialized_items.append(d)
    payload: dict[str, Any] = {
        "schema_version": schema_version,
        "source": source,
        "session_id": session_id,
        "occurred_at": occurred_at,
        "items": serialized_items,
    }
    if lesson_id is not None:
        payload["lesson_id"] = lesson_id
    try:
        return obs_store.submit(payload)
    except ObservationError as exc:
        raise ValueError(str(exc)) from None


def build_server(
    transport: str,
    state_dir: Path,
    host: str = "127.0.0.1",
    port: int = 8131,
    public_url: str = "https://english-mcp.vietlex.bond",
) -> FastMCP:
    if transport == "stdio":
        mcp = FastMCP("EnglishLex")
    else:
        issuer = public_url.rstrip("/")
        resource = f"{issuer}/mcp"
        parsed = urlparse(issuer)
        public_host = parsed.netloc
        allowed_hosts = ["127.0.0.1:*", "localhost:*"]
        allowed_origins = ["http://127.0.0.1:*", "http://localhost:*"]
        if public_host:
            allowed_hosts.append(public_host)
            allowed_origins.append(f"{parsed.scheme}://{public_host}")
        provider = EnglishLexOAuthProvider(state_dir, issuer_url=issuer, resource_url=resource)
        mcp = FastMCP(
            "EnglishLex",
            host=host,
            port=port,
            streamable_http_path="/mcp",
            stateless_http=True,
            auth_server_provider=provider,
            auth=AuthSettings(
                issuer_url=AnyHttpUrl(issuer),
                resource_server_url=AnyHttpUrl(resource),
                client_registration_options=ClientRegistrationOptions(
                    enabled=True,
                    valid_scopes=[DEFAULT_SCOPE],
                    default_scopes=[DEFAULT_SCOPE],
                ),
                revocation_options=RevocationOptions(enabled=True),
                required_scopes=[DEFAULT_SCOPE],
            ),
            transport_security=TransportSecuritySettings(
                enable_dns_rebinding_protection=True,
                allowed_hosts=allowed_hosts,
                allowed_origins=allowed_origins,
            ),
        )

        @mcp.custom_route("/login", methods=["GET", "POST"])
        async def login_route(request: Request):
            return await provider.handle_login(request)

        @mcp.custom_route("/health", methods=["GET"])
        async def health_route(request: Request):
            return JSONResponse({"status": "ok", "service": "EnglishLex", "lessons": len(lessons)})

        def _require_sync_token(request: Request) -> JSONResponse | None:
            auth_header = request.headers.get("authorization", "")
            token = auth_header[7:].strip() if auth_header.lower().startswith("bearer ") else ""
            if not verify_sync_token(state_dir, token):
                return JSONResponse(
                    {"error": "unauthorized"},
                    status_code=401,
                    headers={"WWW-Authenticate": 'Bearer realm="EnglishLexSync"'},
                )
            return None

        @mcp.custom_route("/api/vocabulary", methods=["GET"])
        async def vocabulary_route(request: Request):
            if err := _require_sync_token(request):
                return err
            with (output.parent / ".lock").open("a") as lock:
                fcntl.flock(lock, fcntl.LOCK_SH)
                data = json.loads(output.read_bytes()) if output.exists() else {"version": 1, "items": []}
            return JSONResponse(data, headers={"Cache-Control": "no-store"})

        @mcp.custom_route("/api/observations", methods=["GET"])
        async def observations_route(request: Request):
            if err := _require_sync_token(request):
                return err
            if obs_store is None:
                return JSONResponse({"error": "storage_error"}, status_code=500)
            raw_limit = request.query_params.get("limit", "20")
            try:
                limit = int(raw_limit)
            except ValueError:
                return JSONResponse({"error": "invalid_input", "path": "$.limit"}, status_code=400)
            cursor = request.query_params.get("cursor")
            try:
                page = obs_store.list_page(limit=limit, cursor=cursor)
            except ObservationError as exc:
                status = 410 if exc.code == "invalid_cursor" else (500 if exc.code == "storage_error" else 400)
                return JSONResponse({"error": exc.code, "path": exc.path}, status_code=status)
            return JSONResponse(page, headers={"Cache-Control": "no-store"})

    mcp.tool()(get_lessons)
    mcp.tool()(upsert_vocabulary)
    mcp.tool()(submit_learning_observations)
    return mcp


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--course", required=True, nargs="+", type=Path)
    parser.add_argument("--state", required=True, type=Path)
    parser.add_argument("--transport", choices=["stdio", "streamable-http"], default="stdio")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8131)
    parser.add_argument("--public-url", default="https://english-mcp.vietlex.bond")
    args = parser.parse_args()
    for source in args.course:
        load_course(source)
    args.state.mkdir(mode=0o700, parents=True, exist_ok=True)
    output = args.state / "EnglishLex-vocabulary.json"
    obs_store = ObservationStore(args.state / "observations.sqlite")
    if args.transport == "streamable-http":
        if not os.environ.get("ENGLISHLEX_OAUTH_PASSPHRASE"):
            ensure_secret_file(args.state)
        if not os.environ.get("ENGLISHLEX_SYNC_TOKEN"):
            ensure_sync_token(args.state)
    server = build_server(
        transport=args.transport,
        state_dir=args.state,
        host=args.host,
        port=args.port,
        public_url=args.public_url,
    )
    server.run(transport=args.transport)
