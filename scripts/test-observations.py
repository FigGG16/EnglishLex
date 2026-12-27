"""Pure contract checks. No running service or remote schema resolution."""

import json
from pathlib import Path
from jsonschema import Draft202012Validator, FormatChecker
from referencing import Registry, Resource


def load(path):
    return json.loads(path.read_bytes())


batch, page = [
    load(Path("schemas") / (n + "-v1.json"))
    for n in ["observations", "observation-page"]
]
registry = Registry().with_resource(batch["$id"], Resource.from_contents(batch))
for s in batch, page:
    Draft202012Validator.check_schema(s)


def validate(data):
    obj = json.loads(data)
    paged = "batches" in obj
    Draft202012Validator(
        page if paged else batch, registry=registry, format_checker=FormatChecker()
    ).validate(obj)
    for b in obj.get("batches", [obj]):
        raw = (
            json.dumps(b, ensure_ascii=False, separators=(",", ":")).encode()
            if paged
            else data
        )
        if len(raw) > 262144 or len({x["item_id"] for x in b["items"]}) != len(
            b["items"]
        ):
            raise ValueError("invalid_input")


if __name__ == "__main__":
    from jsonschema import ValidationError

    seen = 0
    for p in Path("fixtures/observations").glob("*.json"):
        if p.stem == "legacy":
            continue
        try:
            validate(p.read_bytes())
            valid = True
        except (ValidationError, ValueError):
            valid = False
        assert valid == (
            p.stem
            in {
                "sample-a",
                "duplicate",
                "conflict",
                "free",
                "page-1",
                "page-2",
                "empty",
            }
        ), p
        seen += 1
    print("Observation v1 fixtures:", seen)
