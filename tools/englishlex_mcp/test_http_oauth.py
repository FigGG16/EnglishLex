"""End-to-end local verification for EnglishLex MCP Streamable HTTP + OAuth 2.1."""
import asyncio
import base64
import hashlib
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import httpx
from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def pkce_pair() -> tuple[str, str]:
    verifier = base64.urlsafe_b64encode(os.urandom(32)).rstrip(b"=").decode()
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    return verifier, challenge


async def wait_health(base_url: str, proc: subprocess.Popen) -> None:
    async with httpx.AsyncClient() as http:
        for _ in range(50):
            if proc.poll() is not None:
                raise RuntimeError(f"Server exited early with code {proc.returncode}")
            try:
                r = await http.get(f"{base_url}/health", timeout=1.0)
                if r.status_code == 200:
                    return
            except Exception:
                pass
            await asyncio.sleep(0.1)
    raise RuntimeError("Server did not become healthy in time")


async def run_test() -> None:
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        course = root / "course.zip"
        rows = [
            dict(
                book=2,
                lessonNumbers=[1],
                lessonId="nce.b02.l001",
                title="A Private Conversation",
                audio="media/private.mp3",
                points=[],
                sentences=[
                    dict(
                        id="s1",
                        text="Why did the writer complain to the people behind him?",
                        zh="作者为什么要向他身后的人抱怨？",
                        startMs=1,
                    )
                ],
            )
        ]
        with zipfile.ZipFile(course, "w") as z:
            z.writestr("media/private.mp3", b"NO MEDIA")
            z.writestr("lessons/nce.b02.l001.json", json.dumps(rows[0]))

        port = free_port()
        base_url = f"http://127.0.0.1:{port}"
        passphrase = "test-englishlex-only-passphrase"
        sync_token = "elx_sync_test_token_123456"
        server_script = Path(__file__).with_name("server.py")
        env = dict(
            os.environ,
            ENGLISHLEX_OAUTH_PASSPHRASE=passphrase,
            ENGLISHLEX_SYNC_TOKEN=sync_token,
        )

        def start_server() -> subprocess.Popen:
            return subprocess.Popen(
                [
                    sys.executable,
                    str(server_script),
                    "--course",
                    str(course),
                    "--state",
                    str(root),
                    "--transport",
                    "streamable-http",
                    "--host",
                    "127.0.0.1",
                    "--port",
                    str(port),
                    "--public-url",
                    base_url,
                ],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )

        proc = start_server()
        try:
            await wait_health(base_url, proc)
            async with httpx.AsyncClient(follow_redirects=False) as http:
                # 1. Health check
                h = await http.get(f"{base_url}/health")
                assert h.status_code == 200 and h.json()["lessons"] == 1

                # 2. Unauthenticated /mcp -> 401 with WWW-Authenticate
                unauth = await http.post(f"{base_url}/mcp", json={"jsonrpc": "2.0", "id": 1, "method": "initialize"})
                assert unauth.status_code == 401, unauth.status_code
                www_auth = unauth.headers.get("www-authenticate", "")
                assert "bearer" in www_auth.lower(), www_auth
                m_rm = re.search(r'resource_metadata="([^"]+)"', www_auth)
                assert m_rm, www_auth

                # 3. OAuth discovery metadata (RFC 9728 + RFC 8414)
                prm = await http.get(m_rm.group(1))
                assert prm.status_code == 200, prm.text
                assert prm.json()["resource"].rstrip("/") == f"{base_url}/mcp"

                asm = await http.get(f"{base_url}/.well-known/oauth-authorization-server")
                assert asm.status_code == 200, asm.text
                meta = asm.json()
                assert meta["registration_endpoint"].endswith("/register")
                assert "S256" in meta["code_challenge_methods_supported"]
                print("PASS discovery & 401 challenge & host protection")

                # 4. Dynamic client registration (RFC 7591)
                redirect_uri = "https://gemini.google.com/oauth/callback"
                reg = await http.post(
                    meta["registration_endpoint"],
                    json={
                        "client_name": "Gemini Test Client",
                        "redirect_uris": [redirect_uri],
                        "grant_types": ["authorization_code", "refresh_token"],
                        "response_types": ["code"],
                        "token_endpoint_auth_method": "none",
                    },
                )
                assert reg.status_code == 201, reg.text
                reg_data = reg.json()
                client_id = reg_data["client_id"]
                client_secret = reg_data.get("client_secret")

                # 5. Authorize -> /login -> wrong passphrase rejected -> right passphrase issues code
                verifier, challenge = pkce_pair()
                auth_resp = await http.get(
                    meta["authorization_endpoint"],
                    params={
                        "response_type": "code",
                        "client_id": client_id,
                        "redirect_uri": redirect_uri,
                        "code_challenge": challenge,
                        "code_challenge_method": "S256",
                        "scope": "englishlex",
                        "state": "xyz123",
                    },
                )
                assert auth_resp.status_code == 302, auth_resp.text
                login_url = auth_resp.headers["location"]
                login_page = await http.get(login_url)
                assert login_page.status_code == 200
                req_id = re.search(r'name="req" value="([^"]+)"', login_page.text).group(1)
                csrf = re.search(r'name="csrf" value="([^"]+)"', login_page.text).group(1)

                wrong = await http.post(
                    f"{base_url}/login",
                    data={"req": req_id, "csrf": csrf, "passphrase": "wrong-password", "action": "approve"},
                )
                assert wrong.status_code == 200 and "口令不正确" in wrong.text

                ok_login = await http.post(
                    f"{base_url}/login",
                    data={"req": req_id, "csrf": csrf, "passphrase": passphrase, "action": "approve"},
                )
                assert ok_login.status_code == 302, ok_login.text
                cb = urlparse(ok_login.headers["location"])
                qs = parse_qs(cb.query)
                assert qs["state"] == ["xyz123"]
                code = qs["code"][0]

                # 6. Token exchange with PKCE
                tok_resp = await http.post(
                    meta["token_endpoint"],
                    data={
                        "grant_type": "authorization_code",
                        "code": code,
                        "redirect_uri": redirect_uri,
                        "client_id": client_id,
                        "code_verifier": verifier,
                    },
                )
                assert tok_resp.status_code == 200, tok_resp.text
                tokens = tok_resp.json()
                access_token = tokens["access_token"]
                refresh_token = tokens["refresh_token"]
                bad_host = await http.post(
                    f"{base_url}/mcp",
                    headers={"Host": "evil.example.com", "Authorization": f"Bearer {access_token}"},
                    json={"jsonrpc": "2.0", "id": 1, "method": "initialize"},
                )
                assert bad_host.status_code in (400, 403, 421), bad_host.status_code
                print("PASS DCR, passphrase login, PKCE code, token exchange & host protection")

            # 7. Real Streamable HTTP MCP client call with Bearer token
            async with streamablehttp_client(
                f"{base_url}/mcp",
                headers={"Authorization": f"Bearer {access_token}"},
            ) as (read_stream, write_stream, _):
                async with ClientSession(read_stream, write_stream) as session:
                    await session.initialize()
                    tools = sorted(t.name for t in (await session.list_tools()).tools)
                    assert tools == ["get_lessons", "submit_learning_observations", "upsert_vocabulary"], tools
                    r = await session.call_tool("get_lessons", {"book": 2, "lesson_numbers": [1]})
                    assert not r.isError and r.structuredContent["lessons"][0]["lessonId"] == "nce.b02.l001"
                    u = await session.call_tool(
                        "upsert_vocabulary",
                        {
                            "items": [
                                {
                                    "lessonId": "nce.b02.l001",
                                    "sentenceId": "s1",
                                    "word": "complain",
                                    "mark": "memorize",
                                    "meaningZh": "抱怨",
                                }
                            ]
                        },
                    )
                    assert not u.isError and u.structuredContent["created"] == 1
                    print("PASS Streamable HTTP MCP tools (get_lessons & upsert_vocabulary)")

            # 7b. Read-only /api/vocabulary pull with independent Sync Token
            async with httpx.AsyncClient() as http:
                v_noauth = await http.get(f"{base_url}/api/vocabulary")
                assert v_noauth.status_code == 401, v_noauth.status_code
                v_bad = await http.get(f"{base_url}/api/vocabulary", headers={"Authorization": "Bearer wrong"})
                assert v_bad.status_code == 401, v_bad.status_code
                v_ok = await http.get(
                    f"{base_url}/api/vocabulary",
                    headers={"Authorization": f"Bearer {sync_token}"},
                )
                assert v_ok.status_code == 200, v_ok.text
                body = v_ok.json()
                assert body["version"] == 1 and len(body["items"]) == 1 and body["items"][0]["word"] == "complain"
                print("PASS /api/vocabulary 401 guard & authenticated read")
        finally:
            proc.terminate()
            proc.wait(timeout=5)

        # 8. Restart server and verify persisted token + refresh + revoke
        proc2 = start_server()
        try:
            await wait_health(base_url, proc2)
            async with streamablehttp_client(
                f"{base_url}/mcp",
                headers={"Authorization": f"Bearer {access_token}"},
            ) as (read_stream, write_stream, _):
                async with ClientSession(read_stream, write_stream) as session:
                    await session.initialize()
                    u2 = await session.call_tool(
                        "upsert_vocabulary",
                        {
                            "items": [
                                {
                                    "lessonId": "nce.b02.l001",
                                    "sentenceId": "s1",
                                    "word": "complain",
                                    "mark": "memorize",
                                    "meaningZh": "抱怨",
                                }
                            ]
                        },
                    )
                    assert not u2.isError and u2.structuredContent["unchanged"] == 1

            async with httpx.AsyncClient() as http:
                ref = await http.post(
                    f"{base_url}/token",
                    data={
                        "grant_type": "refresh_token",
                        "refresh_token": refresh_token,
                        "client_id": client_id,
                    },
                )
                assert ref.status_code == 200, ref.text
                new_access = ref.json()["access_token"]

                rev_data = {"token": new_access, "client_id": client_id, "client_secret": client_secret or ""}
                rev = await http.post(f"{base_url}/revoke", data=rev_data)
                assert rev.status_code == 200, rev.text

                after_rev = await http.post(
                    f"{base_url}/mcp",
                    headers={"Authorization": f"Bearer {new_access}"},
                    json={"jsonrpc": "2.0", "id": 1, "method": "initialize"},
                )
                assert after_rev.status_code == 401, after_rev.status_code
                print("PASS restart persistence, refresh rotation, and revoke")
        finally:
            proc2.terminate()
            proc2.wait(timeout=5)


if __name__ == "__main__":
    asyncio.run(run_test())
