#!/usr/bin/env python3
"""Replay the December audit's CLI observations without modifying a source file."""

import argparse
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

# Stable input names allow comparisons of two binaries. These are observations,
# not golden outputs. A fix should deliberately change the affected records.
CASES = {
    "B01": "> first paragraph\n>\n> [!NOTE] header\n> second",
    "B01-marker": "> first paragraph\n>\n> **MDVU-CALLOUT-TIP** hand-written\n>\n> end",
    "B02": "[TOC]\n# Next\n**bold**",
    "B02-math": "$$x^2$$\n# Next\n**bold**",
    "B03": "[text][ref]\n\n[ref]: https://example.org/~me~/index",
    "B03-auto": "https://example.com/~alice~/index.html",
    "B04": "<pre>\n!!! note\n    keep\n</pre>\n",
    "B05": "[[Other#My Header]] and [[#My Header]]\n\n# My Header",
    "B06": "> [!NOTE] Use `abc` here\n> body",
    "B07": "> [!NOTE] First\n> one\n>\n> [!TIP] Second\n> two",
    "B08": "Inline $a<b>c$ text and $x^{2}$",
    "B09": '[[Other.markdown]] and [[Other.mdown]]',
    "B10": "![[image.png|200]] ![[file.pdf#page=2]] ![[audio.mp3|audio]]",
    "B11": r"\[[Page]] \{++literal++} \^keep^ \~keep~",
    "B12": "---\n# help\ndialect: obsidian\n---\n\n[[Page]]",
    "B13": "# İSTANBUL\n\n# ΟΣ\n\n# A[^n]\n\n[^n]: hello",
    "B14": "<h1>HTML &amp; text</h1>\n\n# HTML & text",
    "B15": "# Literal {#percent%20id}\n\n[go](#percent%2520id)",
    "B16": "[[100%20Done]] and [[Why?]]",
    "B17": "<span>before</span>[TOC]<span>after</span>",
    "B18": '<a href="link">example@example.com</a > email@example.com',
    "B28": "The price rose from $5 to $10. The separate value is $x=2$.",
    "U01": "---\ndialect: obsidian\ntags:\n  - dev\n---\n[[Page]]",
    "U02": "{++see [link](https://example.com)++}",
}


def capture(binary, directory, source, args):
    result = subprocess.run(
        [binary, *args], cwd=directory, input=source, capture_output=True, timeout=30
    )
    if result.returncode:
        return {"exit": result.returncode, "error": result.stderr.decode(errors="replace")[:200]}
    output = result.stdout.decode("utf-8")
    if "--stdout" in args:
        article = re.search(r"<article>(.*?)</article>", output, re.DOTALL)
        if not article:
            raise ValueError(f"No article in HTML for {args}")
        return article[1].strip()
    if output.startswith("["):
        return json.loads(output)
    return output.strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    binary = parser.parse_args().binary.resolve(strict=True)
    records = {}
    with TemporaryDirectory(prefix="mdvu-audit-") as directory:
        for case, source in CASES.items():
            options = [] if case in {"B12", "U01"} else ["--dialect", "obsidian"]
            records[case] = {
                "source": source,
                "article": capture(binary, directory, source.encode(), ["-", "--stdout", *options]),
            }
            if case in {"B02", "B02-math", "B13", "B14"}:
                records[case]["toc"] = capture(binary, directory, source.encode(), ["-", "--toc", *options])
        for name in ("first", "second"):
            (Path(directory) / f"{name}.md").write_text(f"# {name}\n", encoding="utf-8")
        records["B19"] = capture(binary, directory, b"", ["--toc", "first.md", "second.md"])
        records["B19-modes"] = capture(binary, directory, b"", ["--benchmark", "--toc", "first.md"])
        records["B20"] = capture(binary, directory, b"Bad\xffUTF", ["-", "--stdout"])
    print(json.dumps(records, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
