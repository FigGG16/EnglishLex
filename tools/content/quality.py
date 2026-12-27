import json
import subprocess
from pathlib import Path

from jsonschema import Draft202012Validator

root = Path(__file__).resolve().parents[2]
lesson_schema, manifest_schema = [
    Draft202012Validator(json.loads((root / f"schemas/{k}-v1.json").read_bytes()))
    for k in ("lesson", "manifest")
]


def require(condition, msg):
    if not condition:
        raise ValueError(msg)


def duration(path):
    result = json.loads(
        subprocess.check_output(
            [
                "ffprobe",
                "-v",
                "error",
                "-select_streams",
                "a",
                "-show_entries",
                "stream=codec_name:format=duration",
                "-of",
                "json",
                path,
            ]
        )
    )
    require(result["streams"][0]["codec_name"] in ("aac", "mp3", "alac"), "codec")
    return int(float(result["format"]["duration"]) * 1000)


def validate(l, length):
    lesson_schema.validate(l)
    ids = set()
    pids = set()
    last = 0
    for s in l["sentences"]:
        require(s["id"] not in ids and "�" not in s["text"], "重复或乱码")
        ids.add(s["id"])
        a, b = s.get("startMs"), s.get("endMs")
        if a is not None or b is not None:
            require(length and None not in (a, b) and last <= a < b <= length, "时间轴")
            last = b
    for p in l["points"]:
        require(p["id"] not in pids and set(p["evidence"]) <= ids, "知识点引用")
        pids.add(p["id"])


def process(lessons, folder, out, pid, revision, encode, digest):
    files = {}
    mapping = {}
    used = set()
    errors = []
    report = {
        str(i): dict(
            covered=[],
            readable=0,
            playable=0,
            aligned=0,
            unchecked=[],
            failed=[],
            expected=n,
        )
        for i, n in enumerate([144, 96, 60, 48], 1)
    }
    for original in lessons:
        key = original.get("lessonId", "?")
        r = report.setdefault(
            str(original.get("book")),
            dict(
                covered=[],
                readable=0,
                playable=0,
                aligned=0,
                unchecked=[],
                failed=[],
                expected=0,
            ),
        )
        try:
            l = original.copy()
            require(key not in mapping, "duplicate id")
            length = None
            if l.get("audio"):
                path = (folder / l["audio"]).resolve()
                require(
                    path.is_relative_to(folder.resolve())
                    and path.suffix.lower() in [".mp3", ".m4a"],
                    "无效媒体路径",
                )
                length = duration(path)
                data = path.read_bytes()
                l["audio"] = "media/" + digest(data) + path.suffix.lower()
                files[l["audio"]] = data
                for i, s in enumerate(l["sentences"]):
                    if s.get("startMs") is not None and s.get("endMs") is None:
                        s["endMs"] = (
                            l["sentences"][i + 1].get("startMs")
                            if i + 1 < len(l["sentences"])
                            else length
                        )
            else:
                for s in l["sentences"]:
                    if "startMs" in s:
                        s["sourceMs"] = s.pop("startMs")
                    s.pop("endMs", None)
            validate(l, length)
            nums = {(l["book"], n) for n in l["lessonNumbers"]}
            require(not nums & used, "课号冲突")
            used.update(nums)
            mapping[key] = l["lessonNumbers"]
            r["covered"] += mapping[key]
            r["readable"] += 1
            r["playable"] += int(bool(length))
            r["aligned"] += int(all(s.get("endMs") for s in l["sentences"]))
            if not l.get("checked"):
                r["unchecked"].append(key)
            files[f"lessons/{key}.json"] = encode(l)
        except Exception as e:
            errors.append([key, str(e)[:300]])
            r["failed"].append(key)
    for r in report.values():
        r["missing"] = sorted(set(range(1, r["expected"] + 1)) - set(r["covered"]))
    details = dict(
        packId=pid,
        revision=revision,
        books=report,
        errors=errors,
        uniqueMedia=len([k for k in files if k.startswith("media/")]),
    )
    dest = out.with_suffix(".report.json")
    dest.write_bytes(encode(details))
    require(not errors, str(errors[:3]))
    m = dict(
        schemaVersion=1,
        packId=pid,
        revision=revision,
        edition=pid,
        source="local",
        mapping=mapping,
        files=sorted(files),
    )
    manifest_schema.validate(m)
    files["manifest.json"] = encode(m)
    return files, details
