"""Independent OAuth 2.1 authorization server provider for EnglishLex MCP."""
from __future__ import annotations

import argparse
import fcntl
import hashlib
import hmac
import html
import json
import os
import secrets
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlparse

from mcp.server.auth.provider import (
    AccessToken,
    AuthorizationCode,
    AuthorizationParams,
    OAuthAuthorizationServerProvider,
    RefreshToken,
    construct_redirect_uri,
)
from mcp.shared.auth import OAuthClientInformationFull, OAuthToken
from starlette.requests import Request
from starlette.responses import HTMLResponse, RedirectResponse, Response

ACCESS_TTL_SECONDS = 24 * 3600
REFRESH_TTL_SECONDS = 90 * 24 * 3600
CODE_TTL_SECONDS = 300
PENDING_TTL_SECONDS = 300
MAX_LOGIN_ATTEMPTS = 5
SUBJECT = "englishlex-owner"
DEFAULT_SCOPE = "englishlex"


def _atomic_write_json(path: Path, data: dict) -> None:
    payload = json.dumps(data, ensure_ascii=False, indent=2).encode("utf-8")
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        try:
            os.chmod(tmp.name, 0o600)
            tmp.write(payload)
            tmp.flush()
            os.fsync(tmp.fileno())
            os.replace(tmp.name, path)
        finally:
            Path(tmp.name).unlink(missing_ok=True)


def hash_passphrase(passphrase: str, salt_hex: str | None = None) -> dict[str, str]:
    salt = bytes.fromhex(salt_hex) if salt_hex else secrets.token_bytes(16)
    digest = hashlib.scrypt(passphrase.encode("utf-8"), salt=salt, n=2**14, r=8, p=1, dklen=32)
    return {"algorithm": "scrypt", "salt": salt.hex(), "hash": digest.hex()}


def verify_passphrase(passphrase: str, record: dict[str, str]) -> bool:
    if record.get("algorithm") != "scrypt" or not record.get("salt") or not record.get("hash"):
        return False
    check = hash_passphrase(passphrase, record["salt"])
    return hmac.compare_digest(check["hash"], record["hash"])


def ensure_secret_file(state_dir: Path, passphrase: str | None = None) -> tuple[Path, str | None]:
    """Ensure <state_dir>/oauth_secret.json exists. Returns (path, generated_plain_or_None)."""
    secret_path = state_dir / "oauth_secret.json"
    if passphrase:
        _atomic_write_json(secret_path, hash_passphrase(passphrase))
        return secret_path, None
    if secret_path.exists():
        return secret_path, None
    generated = secrets.token_urlsafe(18)
    _atomic_write_json(secret_path, hash_passphrase(generated))
    return secret_path, generated


def ensure_sync_token(state_dir: Path, token: str | None = None) -> tuple[Path, str | None]:
    """Ensure <state_dir>/sync_secret.json exists for read-only iOS vocabulary pull."""
    secret_path = state_dir / "sync_secret.json"
    if token:
        _atomic_write_json(secret_path, hash_passphrase(token))
        return secret_path, None
    if secret_path.exists():
        return secret_path, None
    generated = "elx_sync_" + secrets.token_urlsafe(24)
    _atomic_write_json(secret_path, hash_passphrase(generated))
    return secret_path, generated


def verify_sync_token(state_dir: Path, candidate: str) -> bool:
    if not candidate:
        return False
    env_tok = os.environ.get("ENGLISHLEX_SYNC_TOKEN")
    if env_tok:
        return hmac.compare_digest(candidate, env_tok)
    secret_path = state_dir / "sync_secret.json"
    if not secret_path.exists():
        return False
    record = json.loads(secret_path.read_bytes())
    return verify_passphrase(candidate, record)


@dataclass
class _PendingAuth:
    client: OAuthClientInformationFull
    params: AuthorizationParams
    csrf: str
    expires_at: float
    attempts: int = 0


class EnglishLexOAuthProvider(
    OAuthAuthorizationServerProvider[AuthorizationCode, RefreshToken, AccessToken]
):
    """Persistent OAuth 2.1 provider with independent passphrase login for EnglishLex."""

    def __init__(self, state_dir: Path, issuer_url: str, resource_url: str) -> None:
        self.state_dir = state_dir
        self.issuer_url = issuer_url.rstrip("/")
        self.resource_url = resource_url.rstrip("/")
        self.state_file = state_dir / "oauth_state.json"
        self.secret_file = state_dir / "oauth_secret.json"
        self.lock_file = state_dir / ".oauth.lock"
        self._pending: dict[str, _PendingAuth] = {}
        self._codes: dict[str, AuthorizationCode] = {}
        self._clients: dict[str, OAuthClientInformationFull] = {}
        self._access_tokens: dict[str, AccessToken] = {}
        self._refresh_tokens: dict[str, RefreshToken] = {}
        self._load_state()

    def _check_passphrase(self, candidate: str) -> bool:
        env_pass = os.environ.get("ENGLISHLEX_OAUTH_PASSPHRASE")
        if env_pass:
            return hmac.compare_digest(candidate, env_pass)
        if not self.secret_file.exists():
            return False
        record = json.loads(self.secret_file.read_bytes())
        return verify_passphrase(candidate, record)

    def _load_state(self) -> None:
        if not self.state_file.exists():
            return
        raw = json.loads(self.state_file.read_bytes())
        now = int(time.time())
        self._clients = {
            cid: OAuthClientInformationFull.model_validate(data)
            for cid, data in raw.get("clients", {}).items()
        }
        self._access_tokens = {
            tok: AccessToken.model_validate(data)
            for tok, data in raw.get("access_tokens", {}).items()
            if data.get("expires_at") is None or data["expires_at"] > now
        }
        self._refresh_tokens = {
            tok: RefreshToken.model_validate(data)
            for tok, data in raw.get("refresh_tokens", {}).items()
            if data.get("expires_at") is None or data["expires_at"] > now
        }

    def _save_state(self) -> None:
        self.state_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        now = int(time.time())
        data = {
            "version": 1,
            "clients": {
                cid: c.model_dump(mode="json", exclude_none=True)
                for cid, c in self._clients.items()
            },
            "access_tokens": {
                tok: t.model_dump(mode="json", exclude_none=True)
                for tok, t in self._access_tokens.items()
                if t.expires_at is None or t.expires_at > now
            },
            "refresh_tokens": {
                tok: t.model_dump(mode="json", exclude_none=True)
                for tok, t in self._refresh_tokens.items()
                if t.expires_at is None or t.expires_at > now
            },
        }
        with self.lock_file.open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            _atomic_write_json(self.state_file, data)

    def _prune_ephemeral(self) -> None:
        now = time.time()
        self._pending = {k: v for k, v in self._pending.items() if v.expires_at > now}
        self._codes = {k: v for k, v in self._codes.items() if v.expires_at > now}

    async def get_client(self, client_id: str) -> OAuthClientInformationFull | None:
        return self._clients.get(client_id)

    async def register_client(self, client_info: OAuthClientInformationFull) -> None:
        assert client_info.client_id is not None
        self._clients[client_info.client_id] = client_info
        self._save_state()

    async def authorize(
        self, client: OAuthClientInformationFull, params: AuthorizationParams
    ) -> str:
        self._prune_ephemeral()
        req_id = secrets.token_urlsafe(24)
        csrf = secrets.token_urlsafe(24)
        self._pending[req_id] = _PendingAuth(
            client=client,
            params=params,
            csrf=csrf,
            expires_at=time.time() + PENDING_TTL_SECONDS,
        )
        return f"{self.issuer_url}/login?req={req_id}"

    async def load_authorization_code(
        self, client: OAuthClientInformationFull, authorization_code: str
    ) -> AuthorizationCode | None:
        self._prune_ephemeral()
        code = self._codes.get(authorization_code)
        if not code or code.client_id != client.client_id:
            return None
        return code

    async def exchange_authorization_code(
        self, client: OAuthClientInformationFull, authorization_code: AuthorizationCode
    ) -> OAuthToken:
        self._codes.pop(authorization_code.code, None)
        assert client.client_id is not None
        scopes = authorization_code.scopes or [DEFAULT_SCOPE]
        now = int(time.time())
        access_str = "elx_at_" + secrets.token_urlsafe(32)
        refresh_str = "elx_rt_" + secrets.token_urlsafe(32)
        self._access_tokens[access_str] = AccessToken(
            token=access_str,
            client_id=client.client_id,
            scopes=scopes,
            expires_at=now + ACCESS_TTL_SECONDS,
            resource=authorization_code.resource or self.resource_url,
            subject=authorization_code.subject or SUBJECT,
        )
        self._refresh_tokens[refresh_str] = RefreshToken(
            token=refresh_str,
            client_id=client.client_id,
            scopes=scopes,
            expires_at=now + REFRESH_TTL_SECONDS,
            subject=authorization_code.subject or SUBJECT,
        )
        self._save_state()
        return OAuthToken(
            access_token=access_str,
            token_type="Bearer",
            expires_in=ACCESS_TTL_SECONDS,
            scope=" ".join(scopes),
            refresh_token=refresh_str,
        )

    async def load_refresh_token(
        self, client: OAuthClientInformationFull, refresh_token: str
    ) -> RefreshToken | None:
        tok = self._refresh_tokens.get(refresh_token)
        if not tok or tok.client_id != client.client_id:
            return None
        if tok.expires_at is not None and tok.expires_at < int(time.time()):
            self._refresh_tokens.pop(refresh_token, None)
            self._save_state()
            return None
        return tok

    async def exchange_refresh_token(
        self,
        client: OAuthClientInformationFull,
        refresh_token: RefreshToken,
        scopes: list[str],
    ) -> OAuthToken:
        assert client.client_id is not None
        self._refresh_tokens.pop(refresh_token.token, None)
        effective_scopes = scopes or refresh_token.scopes or [DEFAULT_SCOPE]
        now = int(time.time())
        access_str = "elx_at_" + secrets.token_urlsafe(32)
        new_refresh = "elx_rt_" + secrets.token_urlsafe(32)
        self._access_tokens[access_str] = AccessToken(
            token=access_str,
            client_id=client.client_id,
            scopes=effective_scopes,
            expires_at=now + ACCESS_TTL_SECONDS,
            resource=self.resource_url,
            subject=refresh_token.subject or SUBJECT,
        )
        self._refresh_tokens[new_refresh] = RefreshToken(
            token=new_refresh,
            client_id=client.client_id,
            scopes=effective_scopes,
            expires_at=now + REFRESH_TTL_SECONDS,
            subject=refresh_token.subject or SUBJECT,
        )
        self._save_state()
        return OAuthToken(
            access_token=access_str,
            token_type="Bearer",
            expires_in=ACCESS_TTL_SECONDS,
            scope=" ".join(effective_scopes),
            refresh_token=new_refresh,
        )

    async def load_access_token(self, token: str) -> AccessToken | None:
        tok = self._access_tokens.get(token)
        if not tok:
            return None
        if tok.expires_at is not None and tok.expires_at < int(time.time()):
            self._access_tokens.pop(token, None)
            self._save_state()
            return None
        return tok

    async def revoke_token(self, token: AccessToken | RefreshToken) -> None:
        removed = False
        if isinstance(token, AccessToken):
            removed = self._access_tokens.pop(token.token, None) is not None
        elif isinstance(token, RefreshToken):
            removed = self._refresh_tokens.pop(token.token, None) is not None
        if removed:
            self._save_state()

    def _render_login(self, req_id: str, pending: _PendingAuth, error: str = "") -> HTMLResponse:
        client_name = html.escape(pending.client.client_name or pending.client.client_id or "MCP Client")
        redirect_host = html.escape(urlparse(str(pending.params.redirect_uri)).netloc or "callback")
        err_html = f'<p class="err">{html.escape(error)}</p>' if error else ""
        page = f"""<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>EnglishLex MCP 授权</title>
<style>
body{{font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif;background:#0d1f22;color:#f3f7f6;margin:0;padding:24px;display:flex;justify-content:center;align-items:center;min-height:100vh;box-sizing:border-box}}
.card{{background:#142d31;border:1px solid #244a50;border-radius:16px;padding:24px;max-width:400px;width:100%;box-shadow:0 12px 32px rgba(0,0,0,.35)}}
h1{{margin:0 0 8px;font-size:20px}}
p{{margin:0 0 14px;font-size:14px;line-height:1.5;color:#bfd2d0}}
.meta{{background:#0d1f22;border-radius:10px;padding:12px;margin:14px 0;font-size:13px;color:#d8e7e5}}
label{{display:block;font-size:13px;margin-bottom:6px;color:#d8e7e5}}
input[type=password]{{width:100%;box-sizing:border-box;padding:12px;border-radius:10px;border:1px solid #2e5d64;background:#0b191c;color:#fff;font-size:16px;margin-bottom:16px}}
.row{{display:flex;gap:10px}}
button{{flex:1;padding:12px;border:none;border-radius:10px;font-size:15px;font-weight:600;cursor:pointer}}
.ok{{background:#2ec4b6;color:#072320}}
.no{{background:#243c40;color:#d8e7e5}}
.err{{color:#ff8a80;background:#3a1919;padding:10px;border-radius:8px;font-size:13px}}
</style>
</head>
<body>
<div class="card">
  <h1>EnglishLex MCP 授权</h1>
  <p>应用 <strong>{client_name}</strong>（回调域 <code>{redirect_host}</code>）请求访问你的 EnglishLex 课文与词汇建议。</p>
  <div class="meta">仅授权两项工具：<code>get_lessons</code>（读取课文）、<code>upsert_vocabulary</code>（保存词汇建议）。</div>
  {err_html}
  <form method="post" action="/login">
    <input type="hidden" name="req" value="{html.escape(req_id)}">
    <input type="hidden" name="csrf" value="{html.escape(pending.csrf)}">
    <label for="pw">EnglishLex 独立访问口令</label>
    <input id="pw" name="passphrase" type="password" autocomplete="current-password" required autofocus>
    <div class="row">
      <button class="no" type="submit" name="action" value="deny" formnovalidate>拒绝</button>
      <button class="ok" type="submit" name="action" value="approve">允许授权</button>
    </div>
  </form>
</div>
</body>
</html>"""
        return HTMLResponse(page, headers={"Cache-Control": "no-store"})

    async def handle_login(self, request: Request) -> Response:
        self._prune_ephemeral()
        if request.method == "GET":
            req_id = request.query_params.get("req", "")
            pending = self._pending.get(req_id)
            if not pending:
                return HTMLResponse("授权请求已过期，请返回客户端重新发起。", status_code=400)
            return self._render_login(req_id, pending)

        form = await request.form()
        req_id = str(form.get("req", ""))
        csrf = str(form.get("csrf", ""))
        action = str(form.get("action", "approve"))
        passphrase = str(form.get("passphrase", ""))
        pending = self._pending.get(req_id)
        if not pending or not hmac.compare_digest(csrf, pending.csrf):
            return HTMLResponse("授权请求无效或已过期，请返回客户端重新发起。", status_code=400)

        if action == "deny":
            self._pending.pop(req_id, None)
            uri = construct_redirect_uri(
                str(pending.params.redirect_uri),
                error="access_denied",
                state=pending.params.state,
            )
            return RedirectResponse(uri, status_code=302)

        if not self._check_passphrase(passphrase):
            pending.attempts += 1
            if pending.attempts >= MAX_LOGIN_ATTEMPTS:
                self._pending.pop(req_id, None)
                return HTMLResponse("口令错误次数过多，请返回客户端重新发起授权。", status_code=403)
            return self._render_login(req_id, pending, error="口令不正确，请重试。")

        self._pending.pop(req_id, None)
        code_str = "elx_code_" + secrets.token_urlsafe(24)
        scopes = pending.params.scopes or [DEFAULT_SCOPE]
        assert pending.client.client_id is not None
        self._codes[code_str] = AuthorizationCode(
            code=code_str,
            scopes=scopes,
            expires_at=time.time() + CODE_TTL_SECONDS,
            client_id=pending.client.client_id,
            code_challenge=pending.params.code_challenge,
            redirect_uri=pending.params.redirect_uri,
            redirect_uri_provided_explicitly=pending.params.redirect_uri_provided_explicitly,
            resource=pending.params.resource or self.resource_url,
            subject=SUBJECT,
        )
        uri = construct_redirect_uri(
            str(pending.params.redirect_uri),
            code=code_str,
            state=pending.params.state,
        )
        return RedirectResponse(uri, status_code=302)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Initialize or reset EnglishLex MCP OAuth passphrase or iOS sync token.")
    parser.add_argument("--state", required=True, type=Path)
    parser.add_argument("--reset", action="store_true", help="Rotate OAuth passphrase even if already initialized.")
    parser.add_argument("--sync-token", action="store_true", help="Initialize or print status of iOS read-only sync token.")
    parser.add_argument("--reset-sync", action="store_true", help="Rotate iOS read-only sync token.")
    args = parser.parse_args()
    args.state.mkdir(mode=0o700, parents=True, exist_ok=True)
    if args.sync_token or args.reset_sync:
        sync_file = args.state / "sync_secret.json"
        if args.reset_sync and sync_file.exists():
            sync_file.unlink()
        path, generated = ensure_sync_token(args.state)
        if generated:
            print(f"Initialized {path}")
            print(f"SyncToken: {generated}")
        else:
            print(f"Sync secret already exists at {path} (use --reset-sync to rotate)")
    else:
        secret_file = args.state / "oauth_secret.json"
        if args.reset and secret_file.exists():
            secret_file.unlink()
        path, generated = ensure_secret_file(args.state)
        if generated:
            print(f"Initialized {path}")
            print(f"Passphrase: {generated}")
        else:
            print(f"Secret already exists at {path} (use --reset to rotate)")
