import json, zipfile, re, hashlib
from pathlib import Path

root = Path("private/nce")
report = []
for b in range(1, 5):
    pack = root / f"nce.b{b:02}.r2.zip"
    with zipfile.ZipFile(pack) as z:
        meta = json.loads(z.read("manifest.json"))
        sums = json.loads(z.read("checksums.json"))
        total = 0
        ms = 0
        nums = []
        matched = 0
        for name, sha in sums.items():
            data = z.read(name)
            assert hashlib.sha256(data).hexdigest() == sha
            if not name.startswith("lessons/"):
                continue
            l = json.loads(data)
            lines = l["sentences"]
            n = l["lessonNumbers"][0]
            nums += l["lessonNumbers"]
            raw = [
                line
                for line in (root / f"NCE{b}/{b}-{n:03}.lrc").read_text().splitlines()
                if re.match(r"^\[\d", line)
            ]
            assert len(lines) == len(raw), (name, len(lines), len(raw))
            for line, text in zip(lines, raw):
                original = text.split("]", 1)[1].split("|")[0].strip()
                assert line["text"] == original, (name, line["id"])
                assert line["zh"].strip() and line["startMs"] < line["endMs"]
                matched += 1
            ms += lines[-1]["endMs"]
            total += len(lines)
        assert sorted(nums) == list(range(1, [144, 96, 60, 48][b - 1] + 1))
        row = dict(
            book=b,
            lessons=len(meta["mapping"]),
            numbers=len(nums),
            lines=total,
            matched=matched,
            ms=ms,
            bytes=pack.stat().st_size,
            sha256=hashlib.file_digest(pack.open("rb"), "sha256").hexdigest(),
        )
        report.append(row)
        print(row)
(root / "pack-verification.json").write_text(json.dumps(report, indent=2))
