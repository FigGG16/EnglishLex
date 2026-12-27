import json
import subprocess
import tempfile
import wave
from pathlib import Path

from content import pack


def run(*args):
    subprocess.run(args, check=True)


def generate(limit=3):
    lessons = []
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for i, row in enumerate(json.load(open("fixtures/demo.json"))[:limit], 1):
            title, kind, phrase, zh, word, meaning, *body = row
            sentences = []
            data = b""
            for n in range(3):
                text = body[2 * n]
                run(
                    "say", "-v", "Samantha", "-r", "145", "-o", root / "line.aiff", text
                )
                run(
                    "ffmpeg",
                    "-loglevel",
                    "error",
                    "-y",
                    "-i",
                    root / "line.aiff",
                    "-ar",
                    "24000",
                    "-ac",
                    "1",
                    root / "line.wav",
                )
                start = len(data) // 48
                with wave.open(str(root / "line.wav")) as w:
                    data += w.readframes(w.getnframes()) + bytes(14400)
                sentences.append(
                    dict(
                        id=f"s{n + 1}",
                        text=text,
                        zh=body[2 * n + 1],
                        startMs=start,
                        endMs=len(data) // 48,
                        speaker=["A", "B", "A"][n] if i == 1 else "N",
                    )
                )
            audio = f"{i}.m4a"
            run(
                "ffmpeg",
                "-loglevel",
                "error",
                "-y",
                "-f",
                "s16le",
                "-ar",
                "24000",
                "-ac",
                "1",
                "-i",
                save(root, data),
                root / audio,
            )
            points = [
                dict(
                    id="p1", type="phrase", value=phrase, meaningZh=zh, evidence=["s2"]
                ),
                dict(
                    id="p2",
                    type="grammar",
                    value=sentences[1]["text"],
                    meaningZh=body[-2],
                    evidence=["s2"],
                ),
                dict(
                    id="p3",
                    type="word",
                    value=word,
                    meaningZh=meaning,
                    evidence=[["s1", "s3", "s2"][i - 1]],
                ),
            ]
            lessons.append(
                dict(
                    lessonId=f"demo.b02.l00{i}",
                    book=2,
                    title=title,
                    lessonNumbers=[i],
                    audio=audio,
                    sentences=sentences,
                    points=points,
                    prompt=body[-1],
                    dictionary=({"s2:if": {"pos": "conjunction"}} if i == 1 else {}),
                    exercises=[
                        dict(
                            question=[
                                "We arrived ___ to catch the bus.",
                                "I met Mia ___ home.",
                                "The lights went out ___ dinner.",
                            ][i - 1],
                            choices=["in time", "on the way", "just before"],
                            answer=phrase,
                            evidence=["s2"],
                            mistake=[
                                "in time 表示来得及，on time 强调准时。",
                                "home 作副词时前面不加 to。",
                                "just before 后接时间或事件。",
                            ][i - 1],
                            retell=[
                                "Explain why the two friends had to hurry.",
                                "How did the wallet get back to its owner?",
                                "What went wrong and how did the team respond?",
                            ][i - 1],
                            transfer=body[-1],
                        )
                    ],
                    source=kind + " · 原创样课 · 合成语音",
                    checked=True,
                )
            )
        pack(lessons, root, Path("fixtures/demo.zip"), "demo", 2)


def save(root, data):
    (root / "raw").write_bytes(data)
    return root / "raw"


if __name__ == "__main__":
    import sys

    generate(int(sys.argv[1]) if len(sys.argv) > 1 else 3)
