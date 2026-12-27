"""Inventory and resume only explicitly supplied resources."""

import argparse
import hashlib
import json
import shutil
import urllib.parse
import urllib.request
from pathlib import Path

from quality import duration, require


def verify(path, item):
    require(path.stat().st_size == item["bytes"], "size")
    with path.open("rb") as stream:
        require(
            hashlib.file_digest(stream, "sha256").hexdigest() == item["sha256"],
            "digest",
        )
    ext = path.suffix.lower()
    if ext in [".m4a", ".mp3"]:
        require(duration(path) > 0, "duration")
    elif ext == ".pdf":
        with path.open("rb") as f:
            require(f.read(5) == b"%PDF-", "PDF")
    elif ext == ".json":
        json.loads(path.read_bytes())
    elif ext in [".lrc", ".txt"]:
        require(path.read_text(encoding="utf-8-sig").strip(), "empty")
    else:
        raise ValueError("type")


def acquire(items, folder, apply=False):
    folder.mkdir(exist_ok=True, parents=True)
    total = 0
    for item in items:
        name = item["name"]
        require(
            Path(name).name == name
            and name not in ["", ".", ".."]
            and item["bytes"] > 0,
            "name/size",
        )
        dest = folder / name
        require(not dest.is_symlink(), "symlink")
        print(name, item["bytes"], "present" if dest.exists() else "missing")
        if not dest.exists():
            total += item["bytes"]
    print("bytes needed", total, "free", shutil.disk_usage(folder).free)
    if not apply:
        return
    require(total < shutil.disk_usage(folder).free, "disk")
    for item in items:
        dest = folder / item["name"]
        if dest.exists():
            verify(dest, item)
            continue
        tmp = folder / ("_partial_" + dest.name)
        require(not tmp.is_symlink(), "symlink")
        start = tmp.stat().st_size if tmp.exists() else 0
        if start < item["bytes"]:
            src = item["source"]
            if urllib.parse.urlsplit(src).scheme:
                require(src.startswith("https://"), "HTTPS required")
                stream = urllib.request.urlopen(
                    urllib.request.Request(src, headers={"Range": f"bytes={start}-"}),
                    timeout=30,
                )
                if stream.status != 206:
                    start = 0
            else:
                stream = open(src, "rb")
                stream.seek(start)
            with stream, tmp.open("ab" if start else "wb") as out:
                while chunk := stream.read(65536):
                    require(out.tell() + len(chunk) <= item["bytes"], "oversized")
                    out.write(chunk)
        verify(tmp, item)
        tmp.rename(dest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("inventory", type=Path)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    acquire(json.loads(args.inventory.read_bytes()), args.folder, args.apply)
