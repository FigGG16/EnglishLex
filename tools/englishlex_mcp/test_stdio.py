import asyncio
import json
import sys
import tempfile
import zipfile
from pathlib import Path
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client


async def verify():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        course = root / "course.zip"
        rows = [dict(book=2, lessonNumbers=nums, lessonId=str(i), title="Practice",
                     audio="media/private.mp3", points=[], sentences=[
                         dict(id="s1", text="Check the build.", zh="检查构建。", startMs=1)])
                for i, nums in enumerate([[1, 2], [3]])]
        with zipfile.ZipFile(course, "w") as z:
            z.writestr("media/private.mp3", b"NO MEDIA")
            for row in rows:
                z.writestr("lessons/" + row["lessonId"] + ".json", json.dumps(row))
        state = root / "EnglishLex-vocabulary.json"
        word = dict(lessonId="0", sentenceId="s1", word="build", mark="new")
        for restart in (False, True):
            if restart:
                course = root / "_preview.json"
                course.write_text(json.dumps(rows))
            params = StdioServerParameters(command=sys.executable, args=[
                str(Path(__file__).with_name("server.py")), "--course", str(course), "--state", folder])
            async with stdio_client(params) as streams, ClientSession(*streams) as client:
                await client.initialize()
                assert {t.name for t in (await client.list_tools()).tools} == {"get_lessons", "upsert_vocabulary", "submit_learning_observations"}

                async def call(name, fail=False, **args):
                    r = await client.call_tool(name, args)
                    assert r.isError == fail, r.content
                    return r.structuredContent

                read, write = "get_lessons", "upsert_vocabulary"
                if restart:
                    result = await call(write, items=[dict(word, mark="memorize")])
                    assert result["unchanged"] == 1 and result["items"][0]["meaningZh"] == "构建"
                    assert len(json.loads(state.read_bytes())["items"]) == 2
                    print("PASS restart, preview, persistence and idempotency")
                    continue
                one = await call(read, book=2, lesson_numbers=[1], include_zh=False)
                assert one["lessons"][0]["sentences"] == [{"id":"s1","text":"Check the build."}]
                many = await call(read, book=2, lesson_numbers=[3,1,2,99])
                assert [x["lessonId"] for x in many["lessons"]] == ["1","0"]
                assert many["missing"] == [99] and many["lessons"][0]["sentences"][0]["zh"]
                assert all(k not in str(many) for k in ["media", "audio", "startMs", "points"])
                await call(read, True, book=2, lesson_numbers=[])
                print("PASS discovery, single, batch, shared, missing, text only")
                assert (await call(write, items=[word, dict(word, word="deploy")]))["created"] == 2
                result = await call(write, items=[dict(lessonId="0", sentenceId="s1", word="BUILD", meaningZh="构建")])
                assert result["updated"] == 1 and result["items"][0]["mark"] == "new"
                assert (await call(write, items=[dict(word, mark="memorize")]))["updated"] == 1
                before = state.read_bytes()
                for invalid in [dict(word, sentenceId="missing"), dict(word, mark="bad"), word]:
                    await call(write, True, items=[word, invalid])
                    assert state.read_bytes() == before
                print("PASS create, partial update, duplicate, invalid batch rollback")


if __name__ == "__main__":
    asyncio.run(verify())
