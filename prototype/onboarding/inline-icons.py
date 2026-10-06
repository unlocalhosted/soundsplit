#!/usr/bin/env python3
"""Inline icons/*.svg into index.html as <template id="svg-NAME"> blocks.

Keeps index.html self-contained so it opens by double-click (file:// cannot fetch).
Source SVGs: the frosted-glass icon direction (docs/icons/directions/glass-frost/).
"""
import pathlib, re

here = pathlib.Path(__file__).parent
page = here / "index.html"
blocks = []
for svg in sorted((here / "icons").glob("*.svg")):
    blocks.append(f'<template id="svg-{svg.stem}">{svg.read_text().strip()}</template>')
html = page.read_text()
html = re.sub(r"<!--ICONS:BEGIN-->.*?<!--ICONS:END-->",
              "<!--ICONS:BEGIN-->\n" + "\n".join(blocks) + "\n<!--ICONS:END-->",
              html, flags=re.S)
page.write_text(html)
print(f"inlined {len(blocks)} icons")
