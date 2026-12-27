import hashlib
import json
import re
import zipfile
from pathlib import Path


def encode(x):
    return json.dumps(x, ensure_ascii=False, sort_keys=True, indent=2).encode()


def digest(x):
    return hashlib.sha256(x).hexdigest()


def pack(lessons, root, out, pid, revision):
    from parse import annotate
    from quality import process

    annotate(lessons)
    files, details = process(lessons, root, out, pid, revision, encode, digest)
    files["checksums.json"] = encode({k: digest(v) for k, v in files.items()})
    with zipfile.ZipFile(out, "w") as z:
        for k, v in files.items():
            z.writestr(k, v)
    print(out, out.stat().st_size, "bytes")
    details.update(bytes=out.stat().st_size, diskBytes=out.stat().st_blocks * 512)
    out.with_suffix(".report.json").write_bytes(encode(details))


if __name__ == "__main__":
    import argparse
    import shutil

    from parse import parse

    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path)
    parser.add_argument("--id", required=True)
    parser.add_argument("--revision", type=int, default=1)
    parser.add_argument("--book", type=int, default=2)
    parser.add_argument("--ocr", action="store_true")
    parser.add_argument("--build", action="store_true")
    args = parser.parse_args()
    folder = args.folder
    paths = sorted(
        p
        for p in folder.iterdir()
        if p.suffix.lower() in [".txt", ".lrc", ".json", ".pdf", ".mp3", ".m4a"]
        and not p.name.startswith("_")
    )
    print(
        [(p.name, p.stat().st_size) for p in paths],
        "估算工作空间",
        sum(p.stat().st_size for p in paths) * 3,
        "可用",
        shutil.disk_usage(folder).free,
    )
    draft = folder / "_preview.json"
    if args.build:
        pack(
            json.loads(draft.read_text()),
            folder,
            folder / "_course.zip",
            args.id,
            args.revision,
        )
    else:
        rows = []
        missing = {}
        for path in paths:
            if path.suffix.lower() in [".mp3", ".m4a"]:
                continue
            nums = re.findall(r"\d+", path.stem)
            lessons, pages = parse(
                path,
                args.book,
                int(nums[-1]) if nums else len(rows) + 1,
                args.id,
                args.ocr,
            )
            if pages:
                missing[path.name] = pages
            for l in lessons:
                for ext in [".mp3", ".m4a"]:
                    if path.with_suffix(ext).is_file() and not l.get("audio"):
                        l["audio"] = path.with_suffix(ext).name
            rows.extend(lessons)
        (folder / "_ocr.json").write_bytes(encode(missing))
        with draft.open("xb") as f:
            f.write(encode(rows))
        print("校对", draft, "待 OCR", missing)
