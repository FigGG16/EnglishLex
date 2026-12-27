"""Compare two closed, isolated EnglishLex databases without logging user records."""

import hashlib
from pathlib import Path
import sqlite3
import sys


def digest(path):
    uri = Path(path).resolve(strict=True).as_uri() + "?mode=ro"
    db = sqlite3.connect(uri, uri=True)
    try:
        if db.execute("PRAGMA integrity_check").fetchone() != ("ok",):
            raise ValueError("integrity_check failed")
        version = db.execute("PRAGMA user_version").fetchone()[0]
        rows = {
            (kind, key): hashlib.sha256(body).digest()
            for kind, key, body in db.execute("SELECT kind,id,body FROM records")
        }
        return version, rows
    finally:
        db.close()


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("compare-migration.py baseline migrated [backup ...]")
    v, source = digest(sys.argv[1])
    for path in sys.argv[2:]:
        version, target = digest(path)
        changed = sum(target.get(k) != val for k, val in source.items())
        added = len(target.keys() - source.keys())
        print(f"v{v} -> v{version}, original={len(source)}, changed/missing={changed}, added={added}")
        if changed or added:
            sys.exit(1)
