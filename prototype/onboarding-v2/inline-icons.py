#!/usr/bin/env python3
"""Inline icons/*.svg into index.html as <template id="svg-NAME"> blocks.

Keeps index.html self-contained. Sources: the layered Glass icon set the app ships
(Resources/Icons/Glass/*.svg, styled at runtime from the GlassMaterial tokens) and the
menu-bar template icons (Resources/Icons/menubar-*.svg). Run after changing any SVG.
"""
import pathlib, re

here = pathlib.Path(__file__).parent
page = here / "index.html"
blocks = []
for svg in sorted((here / "icons").glob("*.svg")):
    body = re.sub(r"\s*\n\s*", "", svg.read_text().strip())
    blocks.append(f'<template id="svg-{svg.stem}">{body}</template>')
html = page.read_text()
html = re.sub(r"<!--ICONS:BEGIN-->.*?<!--ICONS:END-->",
              "<!--ICONS:BEGIN-->\n" + "\n".join(blocks) + "\n<!--ICONS:END-->",
              html, flags=re.S)
page.write_text(html)
print(f"inlined {len(blocks)} icons")
