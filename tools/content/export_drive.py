"""Export EnglishLex v1 course ZIP packs into clean per-lesson Markdown for Google Drive / Gemini Live."""
from __future__ import annotations

import argparse
import json
import re
import zipfile
from collections import defaultdict
from pathlib import Path


def safe_name(text: str) -> str:
    cleaned = re.sub(r'[\\/:*?"<>|]+', " ", text)
    cleaned = re.sub(r"\s+", " ", cleaned).strip(" .")
    return cleaned[:80] or "Untitled"


def lesson_tag(book: int, nums: list[int]) -> str:
    if len(nums) == 1:
        return f"NCE{book}-L{nums[0]:03d}"
    return f"NCE{book}-L{nums[0]:03d}-{nums[-1]:03d}"


def load_zip_lessons(path: Path) -> list[dict]:
    with zipfile.ZipFile(path) as z:
        entries = [e for e in z.infolist() if re.fullmatch(r"lessons/[\w.-]+\.json", e.filename)]
        return [json.loads(z.read(e)) for e in entries]


def render_lesson(row: dict) -> str:
    book = int(row["book"])
    nums = [int(n) for n in row["lessonNumbers"]]
    num_label = str(nums[0]) if len(nums) == 1 else f"{nums[0]}-{nums[-1]}"
    lines = [
        f"# NCE{book} Lesson {num_label}: {row['title']}",
        "",
        f"- lessonId: `{row['lessonId']}`",
        f"- book: {book}",
        f"- lessonNumbers: {nums}",
        "",
        "## Sentences",
        "",
    ]
    for s in row["sentences"]:
        lines.append(f"- **{s['id']}**: {s['text']}")
        if s.get("zh"):
            lines.append(f"  中文：{s['zh']}")
    lines.append("")
    return "\n".join(lines)


def export_courses(sources: list[Path], out_dir: Path) -> dict[int, int]:
    by_book: dict[int, list[dict]] = defaultdict(list)
    for src in sources:
        for row in load_zip_lessons(src):
            by_book[int(row["book"])].append(row)

    out_dir.mkdir(parents=True, exist_ok=True)
    counts: dict[int, int] = {}
    root_lines = [
        "# EnglishLex · New Concept English (Books 1–4)",
        "",
        "供 Google Drive / Gemini Live 语音陪练阅读的分课文本（不含音频，仅原文、句子编号与译文）。",
        "",
    ]
    for book in sorted(by_book):
        rows = sorted(by_book[book], key=lambda r: (min(r["lessonNumbers"]), r["lessonId"]))
        book_dir = out_dir / f"NCE{book}"
        book_dir.mkdir(parents=True, exist_ok=True)
        index_lines = [f"# NCE Book {book} Index ({len(rows)} units)", ""]
        for row in rows:
            nums = [int(n) for n in row["lessonNumbers"]]
            tag = lesson_tag(book, nums)
            fname = f"{tag} {safe_name(row['title'])}.md"
            (book_dir / fname).write_text(render_lesson(row), encoding="utf-8")
            index_lines.append(f"- `{tag}` · {row['title']} (`{row['lessonId']}`)")
        index_lines.append("")
        (book_dir / "INDEX.md").write_text("\n".join(index_lines), encoding="utf-8")
        counts[book] = len(rows)
        all_nums = sum(len(r["lessonNumbers"]) for r in rows)
        root_lines.append(f"- **NCE{book}**: {len(rows)} files ({all_nums} lesson numbers) → `NCE{book}/INDEX.md`")

    root_lines.append("")
    (out_dir / "README.md").write_text("\n".join(root_lines), encoding="utf-8")
    return counts


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Export course ZIP packs to Google Drive friendly Markdown.")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("courses", nargs="+", type=Path)
    args = parser.parse_args()
    counts = export_courses(args.courses, args.out)
    total = sum(counts.values())
    print(f"Exported {total} lessons across {len(counts)} books to {args.out}: {counts}")
