import sqlite3, sys, json, base64, hashlib
from pathlib import Path

db = sqlite3.connect(Path(sys.argv[1]).as_uri() + "?mode=ro", uri=True)
assert db.execute("pragma quick_check").fetchone()[0] == "ok"
out = []
for b in range(1, 5):
    key = f"nce.b{b:02}"
    rows = db.execute(
        "select id,body from records where kind='lessons' and id like ?", [key + ".%"]
    ).fetchall()
    nums = []
    count = 0
    for ident, data in rows:
        l = json.loads(data)
        nums += l["lessonNumbers"]
        count += len(l["sentences"])
        media = db.execute(
            "select body from records where kind='media' and id=?",
            [key + "|" + l["audio"]],
        ).fetchone()[0]
        assert (
            hashlib.sha256(base64.b64decode(json.loads(media))).hexdigest()
            == Path(l["audio"]).stem
        )
        assert (
            db.execute("select count(*) from search where id=?", [ident]).fetchone()[0]
            == 1
        )
    assert sorted(nums) == list(range(1, [144, 96, 60, 48][b - 1] + 1))
    out.append([b, len(nums), len(rows), count])
print(out)
