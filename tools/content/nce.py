"""Map local NCE resources into independent, versioned EnglishLex books."""

import argparse
import hashlib
import json
import re
from pathlib import Path
from content import encode, pack
from parse import parse


def inventory(root, book):
    folder = root / f"NCE{book}"
    index = folder / "book.json"
    if not index.exists():
        index = root / "index" / f"{book}.json"
    units = json.loads(index.read_text(encoding="utf-8-sig"))["units"]
    expected = (144, 96, 60, 48)[book - 1]
    seen = set()
    records = []
    for unit in units:
        name = unit["filename"]
        match = re.fullmatch(r"(\d+(?:&\d+)*)\.(.+)", name)
        if not match or Path(name).name != name:
            raise ValueError("无效目录条目 " + name)
        numbers = list(map(int, match[1].split("&")))
        for n in numbers:
            if n in seen or not 1 <= n <= expected:
                raise ValueError(f"重复或超出范围 {book}/{n}")
            seen.add(n)

        def find(exts):
            matches = {
                p
                for base in (
                    name,
                    match[1],
                    f"{book}-{numbers[0]:03d}",
                    str(numbers[0]),
                )
                for ext in exts
                if (p := folder / (base + ext)).is_file()
            }
            if len(matches) > 1:
                raise ValueError(f"同课多份候选文件 {book}/{numbers}")
            return next(iter(matches)).name if matches else None

        records.append(
            dict(
                numbers=numbers,
                title=match[2],
                audio=find([".mp3", ".m4a"]),
                text=find([".lrc", ".txt"]),
            )
        )
    return dict(
        units=len(records),
        coverage=len(seen),
        missing=sorted(set(range(1, expected + 1)) - seen),
        paired=sum(bool(r["text"] and r["audio"]) for r in records),
        records=records,
    )


def build(root, book, records, revision, pilot):
    folder = root / f"NCE{book}"
    pid = f"nce.b{book:02}"
    selected = [r for r in records if not pilot or r["numbers"][0] <= 3]
    if pilot and sorted(r["numbers"] for r in selected) != [[1], [2], [3]]:
        raise ValueError("第二册试点需前三课")
    lessons = []
    for row in selected:
        if not row["text"] or not row["audio"]:
            raise ValueError(f"缺失音频或文本 {book}/{row['numbers']}")
        n = row["numbers"][0]
        rows, _ = parse(folder / row["text"], book, n, pid)
        if len(rows) != 1 or not rows[0]["sentences"]:
            raise ValueError(f"课文为空或含多课 {book}/{n}")
        l = rows[0]
        # Manual corrections apply only to the exact source that was checked.
        patch = folder / (row["text"] + ".corrections.json")
        if patch.exists():
            edits = json.loads(patch.read_bytes())
            if (
                edits["sha256"]
                != hashlib.sha256((folder / row["text"]).read_bytes()).hexdigest()
            ):
                raise ValueError("字幕版本已改变，请重新校对")
            lines = {s["id"]: s for s in l["sentences"]}
            for key, change in edits["changes"].items():
                if key not in lines or set(change) - {"zh", "startMs"}:
                    raise ValueError("无效字幕校对项")
                lines[key].update(change)
        if pilot and not all("startMs" in s for s in l["sentences"]):
            raise ValueError("逐句试点需要带时间的 LRC")
        l.update(
            lessonId=f"{pid}.l{n:03}",
            lessonNumbers=row["numbers"],
            book=book,
            title=row["title"],
            audio=row["audio"],
        )
        lessons.append(l)
    dest = root / (pid + (".pilot" if pilot else "") + f".r{revision}.zip")
    pack(lessons, folder, dest, pid, revision)
    return dest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--book", type=int, choices=range(1, 5))
    parser.add_argument("--build", action="store_true")
    parser.add_argument("--pilot", action="store_true")
    parser.add_argument("--revision", type=int)
    args = parser.parse_args()
    if args.pilot and args.book not in (None, 2):
        parser.error("试点仅用于第二册")
    books = [2] if args.pilot else [args.book] if args.book else range(1, 5)
    for b in books:
        info = inventory(args.root, b)
        (args.root / f"inventory-{b}.json").write_bytes(encode(info))
        print(b, {k: v for k, v in info.items() if k != "records"})
        if args.build:
            if info["missing"] and not args.pilot:
                raise ValueError("目录缺课")
            build(
                args.root,
                b,
                info["records"],
                args.revision or (1 if args.pilot else 2),
                args.pilot,
            )
