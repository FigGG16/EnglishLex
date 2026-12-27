import json
import re
import subprocess
import tempfile
import sys
import shutil
from collections import Counter
from pathlib import Path


def command(*args):
    return subprocess.check_output(args, text=True)


def pages(path, ocr=False):
    if path.suffix.lower() != ".pdf":
        return [(1, path.read_text(encoding="utf-8-sig"))]
    result = []
    for i, text in enumerate(
        command("pdftotext", "-layout", path, "-").rstrip("\n").split("\f")[:-1], 1
    ):
        if not text.strip() and ocr:
            with tempfile.TemporaryDirectory() as tmp:
                prefix = Path(tmp) / "page"
                command(
                    "pdftoppm",
                    "-singlefile",
                    "-png",
                    "-f",
                    str(i),
                    "-l",
                    str(i),
                    path,
                    prefix,
                )
                text = command(
                    "tesseract", prefix.with_suffix(".png"), "stdout", "-l", "eng"
                )
        result.append((i, text))
    return result


def split(text):
    text = re.sub(r"(?<=\w)-\s*\n\s*(?=[a-z])", "", text)
    text = re.sub(
        r"\b(?:Mr|Mrs|Dr|Ms|St|e\.g|i\.e|[A-Z])\.",
        lambda m: m[0].replace(".", "∯"),
        text,
    )
    return [
        s.replace("∯", ".").strip()
        for s in re.split(r'(?<=[.!?])\s+|(?<=[.!?][”"])\s+', text)
        if s.strip()
    ]


def parse(path, book, num, pid, ocr=False):
    if path.suffix.lower() == ".json":
        x = json.loads(path.read_text())
        return (x if isinstance(x, list) else [x]), []
    lessons = []
    missing = []
    current = None

    def start(n, title):
        x = dict(
            lessonId=f"{pid}.b{book:02}.l{n:03}",
            title=title or f"Lesson {n}",
            book=book,
            lessonNumbers=[n],
            sentences=[],
            points=[],
            source=path.name,
            checked=False,
        )
        lessons.append(x)
        return x

    for page, text in pages(path, ocr):
        if not text.strip():
            missing.append(page)
        for no, raw in enumerate(
            re.sub(r"(?<=\w)-\n[ \t]*(?=[a-z])", "", text).splitlines(), 1
        ):
            line = raw.strip()
            if not line:
                continue
            b = re.fullmatch(r"Book\s+(\d+)", line, re.I)
            if b:
                book = int(b[1])
                current = None
                continue
            h = re.match(r"Lesson\s+(\d+)\b[.: -]*(.*)", line, re.I)
            if h:
                current = start(int(h[1]), h[2])
                continue
            stamp = re.match(r"\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)", line)
            if not stamp and path.suffix.lower() == ".lrc":
                seconds = re.match(r"^\[(\d+\.\d+)\](.*)$", line)
                if seconds:
                    stamp = re.match(
                        r"\[(\d+):(\d+\.\d+)\]\s*(.*)",
                        "[00:" + seconds[1] + "]" + seconds[2],
                    )
            if path.suffix.lower() == ".lrc" and not stamp:
                continue
            if current is None:
                current = start(num, "")
            lines = current["sentences"]
            if stamp:
                ms = int(stamp[1]) * 60000 + round(float(stamp[2]) * 1000)
                line = stamp[3].strip()
                if not line:
                    continue
                if lines and lines[-1]["startMs"] == ms and re.search("[一-鿿]", line):
                    lines[-1]["zh"] = line
                    continue
            match = re.match(r"([A-Za-z ]{1,30}):\s*(.+)", line)
            if stamp and match and not re.fullmatch(r"[A-Z]{1,10}", match[1]):
                match = None
            if match:
                line = match[2]
            for s in [line] if stamp else split(line):
                parts = (
                    re.split(
                        r"\s*\|\s*" if "|" in s else r"\s*/\s*|\s+(?=[一-鿿])",
                        s,
                        maxsplit=1,
                    )
                    if stamp
                    else [s]
                )
                item = dict(
                    id=f"s{len(lines) + 1}",
                    text=parts[0],
                    raw=raw,
                    location=f"{page}:{no}",
                    paragraph=no,
                )
                if match:
                    item["speaker"] = match[1]
                if stamp:
                    item["startMs"] = ms
                if len(parts) > 1:
                    item["zh"] = parts[1]
                lines.append(item)
    return lessons, missing


def annotate(lessons):
    texts = [s["text"] for lesson in lessons for s in lesson["sentences"]]
    tags = [{} for _ in texts]
    if sys.platform == "darwin" and shutil.which("swift"):
        tags = json.loads(
            subprocess.check_output(
                ["swift", Path(__file__).with_name("tag.swift")],
                input=json.dumps(texts).encode(),
            )
        )
    by_sentence = iter(tags)
    full = Counter()
    books = Counter()
    for l in lessons:
        occurrences = []
        for s in l["sentences"]:
            text = s["text"]
            by_start = next(by_sentence)
            for match in re.finditer(r"[A-Za-z]+(?:['’][A-Za-z]+)*", text):
                form = match[0].lower()
                offset = len(text[: match.start()].encode("utf-16-le")) // 2
                hint = dict(by_start.get(str(offset), {}))
                if hint.get("pos") in ("pronoun", "determiner"):
                    hint["lemma"] = form
                if hint.get("pos") == "verb" and form in ("found", "saw"):
                    hint["lemma"] = {"found": "find", "saw": "see"}[form]
                hint.update(l.get("dictionary", {}).get(s["id"] + ":" + form, {}))
                lemma = hint.get(
                    "lemma",
                    {
                        "was": "be",
                        "is": "be",
                        "are": "be",
                        "found": "find",
                        "saw": "see",
                        "fixed": "fix",
                        "failed": "fail",
                        "called": "call",
                        "managed": "manage",
                    }.get(form, form),
                )
                pos = hint.get(
                    "pos",
                    "verb"
                    if lemma
                    in [
                        "be",
                        "find",
                        "see",
                        "fix",
                        "fail",
                        "call",
                        "manage",
                        "return",
                        "catch",
                    ]
                    else "unknown",
                )

                o = dict(
                    form=match[0],
                    lemma=lemma,
                    pos=pos,
                    sense=hint.get("sense", lemma + "#" + pos),
                    sentence=s["id"],
                    start=offset,
                    end=offset + len(match[0].encode("utf-16-le")) // 2,
                )
                occurrences.append(o)
                full[lemma] += 1
                books[l["book"], lemma] += 1
        l["occurrences"] = occurrences
        for p in l["points"]:
            p["spans"] = []
            for s in l["sentences"]:
                if s["id"] in p["evidence"]:
                    for m in re.finditer(re.escape(p["value"]), s["text"], re.I):
                        p["spans"].append(
                            [
                                s["id"],
                                *[
                                    len(s["text"][:i].encode("utf-16-le")) // 2
                                    for i in m.span()
                                ],
                            ]
                        )
    for l in lessons:
        for o in l["occurrences"]:
            o.update(bookCount=books[l["book"], o["lemma"]], total=full[o["lemma"]])
