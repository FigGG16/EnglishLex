import json
import tempfile
import unittest
import zipfile
from pathlib import Path

from content import digest, pack
from parse import parse, split
from quality import validate


class Content(unittest.TestCase):
    def test_caption_formats(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "timing.lrc"
            path.write_text(
                "[039.77]A note on the desk: | 桌上的纸条\n[00:42.00]Left/right? | 左还是右？"
            )
            rows, _ = parse(path, 2, 1, "test")
            a, b = rows[0]["sentences"]
            self.assertEqual(
                (a["startMs"], a["text"], b["text"]),
                (39770, "A note on the desk:", "Left/right?"),
            )

    def test_split(self):
        self.assertEqual(
            split("Dr. Lee said “Wait.” It costs 3.14 dollars. A well-\nknown cat."),
            ["Dr. Lee said “Wait.”", "It costs 3.14 dollars.", "A wellknown cat."],
        )

    def test_lrc(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "a.lrc"
            path.write_text(
                "[00:01.50]A: Go now.\n[00:01.50]现在走。\n[00:03.00]Hello | 你好"
            )
            rows, _ = parse(path, 2, 1, "test")
            a, b = rows[0]["sentences"]
            self.assertEqual(
                (a["startMs"], a["zh"], a["speaker"], b["zh"]),
                (1500, "现在走。", "A", "你好"),
            )

    def test_bulk(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            rows = [
                dict(
                    book=b,
                    lessonNumbers=[n],
                    lessonId=f"mock.{b}.{n}",
                    title="Synthetic",
                    sentences=[dict(id="s", text="🚊 I was ready.")],
                    points=[],
                )
                for b, total in enumerate([144, 96, 60, 48], 1)
                for n in range(1, total + 1)
            ]
            pack(rows, folder, folder / "mock.zip", "mock", 1)
            report = json.loads((folder / "mock.report.json").read_bytes())
            self.assertEqual(sum(b["readable"] for b in report["books"].values()), 348)
            self.assertEqual(rows[0]["occurrences"][0]["start"], 3)
            self.assertEqual(rows[0]["occurrences"][1]["total"], 348)
            with self.assertRaises(ValueError):
                pack(rows[:1] * 2, folder, folder / "dup.zip", "dup", 1)

    def test_demo(self):
        with zipfile.ZipFile("fixtures/demo.zip") as z:
            for name, h in json.loads(z.read("checksums.json")).items():
                self.assertEqual(digest(z.read(name)), h)
            lessons = [
                json.loads(z.read(n)) for n in z.namelist() if n.startswith("lessons/")
            ]
            self.assertEqual(len(lessons), 3)
            l = lessons[0]
            validate(l, 60000)
            l["sentences"][1]["startMs"] = 0
            with self.assertRaises(ValueError):
                validate(l, 60000)

    def test_ai(self):
        from coach import merge, run, validate

        l = dict(lessonId="a", sentences=[dict(id="s", text="Hello.")], points=[])
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            key = next(iter(run([l], folder)))
            file = folder / (key + ".reply.json")
            file.write_text("{}")
            self.assertTrue(run([l], folder)[key].startswith("retry"))
            reply = dict(
                points=[
                    dict(
                        id="p",
                        type="word",
                        value="hello",
                        meaningZh="你好",
                        evidence=["s"],
                    )
                ],
                exercises=[
                    dict(
                        question="Which?",
                        choices=["a", "b"],
                        answer="a",
                        evidence=["s"],
                        mistake="x",
                        retell="y",
                        transfer="z",
                    )
                ],
            )
            file.write_text(json.dumps(reply))
            self.assertEqual(run([l], folder)[key], "draft")
            self.assertEqual(run([l], folder)[key], "hit:draft")
            self.assertEqual(merge([l], folder, "file"), [l])
            reply["points"][0]["evidence"] = ["no"]
            with self.assertRaises(ValueError):
                validate(reply, l)

    def test_inventory_resume(self):
        from acquire import acquire

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "original.txt"
            src.write_text("Hello.")
            dest = root / "course"
            dest.mkdir()
            (dest / "_partial_x.txt").write_text("He")
            items = [
                dict(
                    name="x.txt",
                    source=str(src),
                    bytes=6,
                    sha256=digest(src.read_bytes()),
                )
            ]
            acquire(items, dest, True)
            acquire(items, dest, True)
            self.assertEqual((dest / "x.txt").read_text(), "Hello.")

    def test_multi(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "lessons.txt"
            path.write_text(
                "Book 2\nLesson 1 First\nA: Welcome.\nLesson 2 Second\nB: Thank you."
            )
            rows, missing = parse(path, 1, 1, "pack")
            self.assertFalse(missing)
            self.assertEqual([l["book"] for l in rows], [2, 2])
            self.assertEqual(rows[1]["sentences"][0]["speaker"], "B")

    def test_nce_local(self):
        from nce import inventory, build

        with (
            tempfile.TemporaryDirectory() as temp,
            zipfile.ZipFile("fixtures/demo.zip") as source,
        ):
            root = Path(temp)
            for b, names in [
                (1, ["001&002.Test"]),
                (2, ["01.First", "02.Second", "03.Third"]),
            ]:
                folder = root / f"NCE{b}"
                folder.mkdir()
                (folder / "book.json").write_text(
                    json.dumps({"units": [{"filename": name} for name in names]})
                )
                self.assertEqual(inventory(root, b)["paired"], 0)
                with self.assertRaises(ValueError):
                    build(root, b, inventory(root, b)["records"], 1, b == 2)
                for i, name in enumerate(names, 1):
                    demo = json.loads(source.read(f"lessons/demo.b02.l00{i}.json"))
                    (folder / (name + ".m4a")).write_bytes(source.read(demo["audio"]))
                    (folder / (name + ".lrc")).write_text(
                        "".join(
                            f"[00:{s['startMs'] / 1000:.3f}]{s['text']} | {s['zh']}\n"
                            for s in demo["sentences"]
                        )
                    )
                info = inventory(root, b)
                self.assertEqual(info["paired"], len(names))
                with zipfile.ZipFile(build(root, b, info["records"], 1, b == 2)) as z:
                    m = json.loads(z.read("manifest.json"))
                    self.assertEqual(
                        m["mapping"][f"nce.b{b:02}.l001"], [1, 2] if b == 1 else [1]
                    )
                    self.assertEqual(len(m["mapping"]), len(names))


if __name__ == "__main__":
    unittest.main()
