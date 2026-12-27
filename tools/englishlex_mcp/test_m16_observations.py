"""M16 / T12 isolated end-to-end tests for submit_learning_observations & GET /api/observations."""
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
import zipfile
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import httpx
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
from mcp.client.streamable_http import streamablehttp_client

from observations import PAGE_VALIDATOR, ObservationError, ObservationStore

FIXTURES = Path(__file__).resolve().parents[2] / "fixtures" / "observations"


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


def test_store_fixtures() -> None:
    with tempfile.TemporaryDirectory() as folder:
        store = ObservationStore(Path(folder) / "observations.sqlite")

        # Empty DB pagination
        empty = store.list_page()
        PAGE_VALIDATOR.validate(empty)
        assert empty == {"schema_version": 1, "batches": [], "next_cursor": None, "has_more": False}

        # Positive sample-a, duplicate, conflict, free
        sample_a = json.loads((FIXTURES / "sample-a.json").read_bytes())
        r1 = store.submit(sample_a)
        assert r1["created"] == 3 and r1["duplicate"] == 0 and r1["session_id"] == sample_a["session_id"]

        dup = json.loads((FIXTURES / "duplicate.json").read_bytes())
        r2 = store.submit(dup)
        assert r2["created"] == 0 and r2["duplicate"] == 3

        conf = json.loads((FIXTURES / "conflict.json").read_bytes())
        try:
            store.submit(conf)
            raise AssertionError("Expected conflict")
        except ObservationError as exc:
            assert exc.code == "conflict"
            assert "Another answer." not in str(exc)

        # Negative fixtures
        for bad_name in (
            "bad-confidence",
            "duplicate-id",
            "forbidden",
            "invalid",
            "no-transcript",
            "too-long",
            "wrong-sentence",
            "wrong-version",
        ):
            bad = json.loads((FIXTURES / f"{bad_name}.json").read_bytes())
            try:
                store.submit(bad)
                raise AssertionError(f"Expected failure for {bad_name}")
            except ObservationError as exc:
                expected = "unsupported_version" if bad_name == "wrong-version" else "invalid_input"
                assert exc.code == expected, (bad_name, exc)

        # Oversized batch > 256 KiB
        big = json.loads((FIXTURES / "free.json").read_bytes())
        big["session_id"] = "big-batch-test"
        big["items"] = [
            dict(big["items"][0], item_id=f"b{i}", explanation_zh="x" * 1000, observed="y" * 1000, target="z" * 1000)
            for i in range(50)
        ]
        # 50 items * ~3KB = ~150KB (under limit), add 5 alternatives * 1000 chars -> ~400KB (over 256 KiB)
        for it in big["items"]:
            it["alternatives"] = ["a" * 1000] * 5
        try:
            store.submit(big)
            raise AssertionError("Expected 256 KiB rejection")
        except ObservationError as exc:
            assert exc.code == "invalid_input"

        # Session immutability check
        bad_session = json.loads((FIXTURES / "sample-a.json").read_bytes())
        bad_session["occurred_at"] = "2026-12-27T20:00:00+08:00"
        try:
            store.submit(bad_session)
            raise AssertionError("Expected session occurred_at conflict")
        except ObservationError as exc:
            assert exc.code == "conflict"

        # Second batch (free.json) & pagination
        free = json.loads((FIXTURES / "free.json").read_bytes())
        r3 = store.submit(free)
        assert r3["created"] == 1 and r3["duplicate"] == 0

        p1 = store.list_page(limit=1)
        PAGE_VALIDATOR.validate(p1)
        assert len(p1["batches"]) == 1 and p1["has_more"] is True and p1["next_cursor"] == "v1.1"

        p2 = store.list_page(limit=1, cursor=p1["next_cursor"])
        PAGE_VALIDATOR.validate(p2)
        assert len(p2["batches"]) == 1 and p2["has_more"] is False and p2["next_cursor"] == "v1.2"

        p3 = store.list_page(limit=1, cursor=p2["next_cursor"])
        PAGE_VALIDATOR.validate(p3)
        assert p3["batches"] == [] and p3["has_more"] is False and p3["next_cursor"] == "v1.2"

        # Invalid cursor
        for bad_cur in ("garbage", "v1.999"):
            try:
                store.list_page(cursor=bad_cur)
                raise AssertionError(f"Expected invalid_cursor for {bad_cur}")
            except ObservationError as exc:
                assert exc.code == "invalid_cursor"
    print("PASS ObservationStore fixtures, 256 KiB, conflict, session immutability, pagination")


async def test_http_and_stdio_t12() -> None:
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        course = root / "course.zip"
        row = dict(
            book=2,
            lessonNumbers=[2],
            lessonId="nce.b02.l002",
            title="Breakfast or Lunch",
            audio="media/private.mp3",
            points=[],
            sentences=[dict(id="s4", text="I sometimes stay in bed until lunchtime.", zh="我有时会一直睡到午饭时间。", startMs=1)],
        )
        with zipfile.ZipFile(course, "w") as z:
            z.writestr("media/private.mp3", b"NO MEDIA")
            z.writestr("lessons/nce.b02.l002.json", json.dumps(row))

        port = free_port()
        base_url = f"http://127.0.0.1:{port}"
        passphrase = "m16-test-passphrase"
        sync_token = "elx_sync_m16_readonly_token"
        server_script = Path(__file__).with_name("server.py")
        env = dict(
            os.environ,
            ENGLISHLEX_OAUTH_PASSPHRASE=passphrase,
            ENGLISHLEX_SYNC_TOKEN=sync_token,
        )

        # 1. Verify stdio mode exposes all 3 tools
        stdio_params = StdioServerParameters(
            command=sys.executable,
            args=[str(server_script), "--course", str(course), "--state", str(root)],
            env=env,
        )
        async with stdio_client(stdio_params) as streams, ClientSession(*streams) as client:
            await client.initialize()
            tools = sorted(t.name for t in (await client.list_tools()).tools)
            assert tools == ["get_lessons", "submit_learning_observations", "upsert_vocabulary"], tools
            sample_a = json.loads((FIXTURES / "sample-a.json").read_bytes())
            r = await client.call_tool("submit_learning_observations", sample_a)
            assert not r.isError and r.structuredContent["created"] == 3
        print("PASS stdio 3-tool discovery & submit_learning_observations")

        # 2. Start Streamable HTTP server on same state dir (restart persistence!)
        def start_http() -> subprocess.Popen:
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

        proc = start_http()
        try:
            await wait_health(base_url, proc)
            async with httpx.AsyncClient(follow_redirects=False) as http:
                # OAuth login to get write-capable MCP access token
                meta = (await http.get(f"{base_url}/.well-known/oauth-authorization-server")).json()
                redirect_uri = "https://gemini.google.com/oauth/callback"
                reg = (
                    await http.post(
                        meta["registration_endpoint"],
                        json={
                            "client_name": "M16 Test",
                            "redirect_uris": [redirect_uri],
                            "grant_types": ["authorization_code", "refresh_token"],
                            "response_types": ["code"],
                            "token_endpoint_auth_method": "none",
                        },
                    )
                ).json()
                verifier, challenge = pkce_pair()
                auth_r = await http.get(
                    meta["authorization_endpoint"],
                    params={
                        "response_type": "code",
                        "client_id": reg["client_id"],
                        "redirect_uri": redirect_uri,
                        "code_challenge": challenge,
                        "code_challenge_method": "S256",
                        "scope": "englishlex",
                        "state": "s1",
                    },
                )
                login_page = await http.get(auth_r.headers["location"])
                req_id = re.search(r'name="req" value="([^"]+)"', login_page.text).group(1)
                csrf = re.search(r'name="csrf" value="([^"]+)"', login_page.text).group(1)
                ok_r = await http.post(
                    f"{base_url}/login",
                    data={"req": req_id, "csrf": csrf, "passphrase": passphrase, "action": "approve"},
                )
                code = parse_qs(urlparse(ok_r.headers["location"]).query)["code"][0]
                tok = (
                    await http.post(
                        meta["token_endpoint"],
                        data={
                            "grant_type": "authorization_code",
                            "code": code,
                            "redirect_uri": redirect_uri,
                            "client_id": reg["client_id"],
                            "code_verifier": verifier,
                        },
                    )
                ).json()
                access_token = tok["access_token"]

                # Permission separation: Sync Token CANNOT write via /mcp; OAuth Token CANNOT read /api/observations
                sync_to_mcp = await http.post(
                    f"{base_url}/mcp",
                    headers={"Authorization": f"Bearer {sync_token}"},
                    json={"jsonrpc": "2.0", "id": 1, "method": "initialize"},
                )
                assert sync_to_mcp.status_code == 401, sync_to_mcp.status_code

                oauth_to_obs = await http.get(
                    f"{base_url}/api/observations",
                    headers={"Authorization": f"Bearer {access_token}"},
                )
                assert oauth_to_obs.status_code == 401, oauth_to_obs.status_code

                noauth_obs = await http.get(f"{base_url}/api/observations")
                assert noauth_obs.status_code == 401

                # Invalid cursor -> 410 Gone
                bad_cur = await http.get(
                    f"{base_url}/api/observations?cursor=v1.999",
                    headers={"Authorization": f"Bearer {sync_token}"},
                )
                assert bad_cur.status_code == 410, bad_cur.status_code

                # Read page 1 (already persisted from stdio!)
                p1 = await http.get(
                    f"{base_url}/api/observations?limit=1",
                    headers={"Authorization": f"Bearer {sync_token}"},
                )
                assert p1.status_code == 200, p1.text
                p1_json = p1.json()
                PAGE_VALIDATOR.validate(p1_json)
                assert len(p1_json["batches"]) == 1 and p1_json["next_cursor"] == "v1.1" and not p1_json["has_more"]
                print("PASS permission separation (Sync vs OAuth), 410 invalid cursor, stdio->HTTP persistence")

            # 3. Concurrent retries over Streamable HTTP (T12)
            free = json.loads((FIXTURES / "free.json").read_bytes())

            async def submit_once():
                async with streamablehttp_client(
                    f"{base_url}/mcp",
                    headers={"Authorization": f"Bearer {access_token}"},
                ) as (rs, ws, _):
                    async with ClientSession(rs, ws) as sess:
                        await sess.initialize()
                        res = await sess.call_tool("submit_learning_observations", free)
                        assert not res.isError, res.content
                        return res.structuredContent

            results = await asyncio.gather(*(submit_once() for _ in range(5)))
            assert sum(r["created"] for r in results) == 1, results
            assert sum(r["duplicate"] for r in results) == 4, results

            # Incremental pull from cursor v1.1 should return ONLY the 1 new batch (v1.2)
            async with httpx.AsyncClient() as http:
                p2 = await http.get(
                    f"{base_url}/api/observations?limit=20&cursor=v1.1",
                    headers={"Authorization": f"Bearer {sync_token}"},
                )
                assert p2.status_code == 200, p2.text
                p2_json = p2.json()
                PAGE_VALIDATOR.validate(p2_json)
                assert len(p2_json["batches"]) == 1 and p2_json["next_cursor"] == "v1.2" and not p2_json["has_more"]
                assert p2_json["batches"][0]["session_id"] == free["session_id"]
            print("PASS T12 concurrent retries (1 created, 4 duplicate) & incremental cursor pagination")
        finally:
            proc.terminate()
            proc.wait(timeout=5)


if __name__ == "__main__":
    test_store_fixtures()
    asyncio.run(test_http_and_stdio_t12())
