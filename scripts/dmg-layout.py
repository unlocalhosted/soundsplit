#!/usr/bin/env python3
"""Writes the Finder layout (.DS_Store) for a mounted, writable SoundSplit DMG. Stdlib only.

    python3 scripts/dmg-layout.py <mount point> <volume name>

Finder reads three things from the volume root's .DS_Store:
  '.'  bwsp  window: bounds, no toolbar / sidebar / status bar
  '.'  icvp  icon view: 128 pt icons, no grid snapping, background picture (an Alias record)
  name Iloc  each item's icon centre
The file is a "Bud1" buddy-allocated B-tree; with a handful of records it is one leaf node.
Geometry matches scripts/gen-dmg-background.swift.
"""
import os
import plistlib
import struct
import sys

WINDOW = (200, 120, 640, 420)  # x, y, width, height (window frame, points)
ICONS = {"SoundSplit.app": (160, 180), "Applications": (480, 180)}
BACKGROUND = ".background/background.tiff"
HFS_EPOCH_OFFSET = 2082844800  # seconds from 1904-01-01 to 1970-01-01


# MARK: Alias record (version 2) pointing at the background picture

def alias_v2(mount, volname, relpath):
    """Classic Alias Manager record, as Finder stores backgroundImageAlias."""
    target = os.path.join(mount, relpath)
    parent = os.path.dirname(target)
    filename = os.path.basename(target)
    vol_date = int(os.stat(mount).st_birthtime) + HFS_EPOCH_OFFSET
    file_date = int(os.stat(target).st_birthtime) + HFS_EPOCH_OFFSET
    carbon_vol = volname.replace(":", "/").encode("utf-8")[:27]
    carbon_name = filename.replace(":", "/").encode("utf-8")[:63]
    body = struct.pack(
        ">h28pI2shI64pII4s4shhI2s10s",
        0,                              # kind: file
        carbon_vol, vol_date,
        b"H+", 5,                       # HFS+, ejectable disk
        os.stat(parent).st_ino,         # parent folder CNID
        carbon_name,
        os.stat(target).st_ino,         # file CNID
        file_date,
        b"\0\0\0\0", b"\0\0\0\0",       # creator, type
        -1, -1,                         # levels from / to
        0, b"\0\0", b"\0" * 10,
    )

    def tag(number, data):
        out = struct.pack(">hh", number, len(data)) + data
        return out + (b"\0" if len(data) % 2 else b"")

    def utf16(text):
        return struct.pack(">h", len(text)) + text.encode("utf-16-be")

    folders = relpath.split("/")[:-1]
    cnids = []
    path = mount
    for folder in folders:
        path = os.path.join(path, folder)
        cnids.append(os.stat(path).st_ino)
    extras = b"".join([
        tag(0, os.path.basename(parent).encode("utf-8")),                       # parent folder name
        tag(1, b"".join(struct.pack(">I", c) for c in reversed(cnids))),        # CNID path
        tag(2, ":".join([volname] + relpath.split("/")).encode("utf-8")),      # Carbon path
        tag(14, utf16(filename)),
        tag(15, utf16(volname)),
        tag(18, ("/" + relpath).encode("utf-8")),                              # POSIX path on the volume
        tag(19, ("/Volumes/" + volname).encode("utf-8")),                      # volume mount point
        struct.pack(">hh", -1, 0),
    ])
    length = 8 + len(body) + len(extras)
    return struct.pack(">4shh", b"\0\0\0\0", length, 2) + body + extras


# MARK: .DS_Store records and buddy allocator

def record(name, code, kind, value):
    head = struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + kind
    if kind == b"blob":
        return head + struct.pack(">I", len(value)) + value
    if kind == b"long":
        return head + struct.pack(">I", value)
    if kind == b"type":
        return head + value
    raise ValueError(kind)


def records(mount, volname):
    x, y, w, h = WINDOW
    bwsp = plistlib.dumps({
        "WindowBounds": "{{%d, %d}, {%d, %d}}" % (x, y, w, h),
        "ShowToolbar": False, "ShowSidebar": False, "ContainerShowSidebar": False,
        "ShowStatusBar": False, "ShowPathbar": False, "ShowTabView": False,
        "PreviewPaneVisibility": False, "SidebarWidth": 0,
    }, fmt=plistlib.FMT_BINARY)
    icvp = plistlib.dumps({
        "viewOptionsVersion": 1,
        "arrangeBy": "none",
        "iconSize": 128.0, "textSize": 13.0, "labelOnBottom": True,
        "showIconPreview": True, "showItemInfo": False,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "backgroundType": 2,
        "backgroundColorRed": 0.0, "backgroundColorGreen": 0.0, "backgroundColorBlue": 0.0,
        "backgroundImageAlias": alias_v2(mount, volname, BACKGROUND),
    }, fmt=plistlib.FMT_BINARY)
    entries = [
        (".", b"bwsp", b"blob", bwsp),
        (".", b"icvp", b"blob", icvp),
        (".", b"vSrn", b"long", 1),
        (".", b"vstl", b"type", b"icnv"),
    ]
    for name, (ix, iy) in ICONS.items():
        entries.append((name, b"Iloc", b"blob", struct.pack(">IIII", ix, iy, 0xFFFFFFFF, 0xFFFF0000)))
    entries.sort(key=lambda e: (e[0].lower(), e[1]))
    return [record(*e) for e in entries]


def free_lists(allocated, total_log2=31):
    """Buddy free lists for everything not covered by `allocated` [(offset, log2 size)]."""
    lists = [[] for _ in range(32)]

    def walk(offset, log2):
        size = 1 << log2
        if (offset, log2) in allocated:
            return
        if not any(offset <= o < offset + size for o, _ in allocated):
            lists[log2].append(offset)
            return
        walk(offset, log2 - 1)
        walk(offset + size // 2, log2 - 1)

    walk(0, total_log2)
    return lists


def ds_store(recs):
    # Block placement (offsets relative to byte 4): header 0/32, DSDB 32/32, info 4096/2048, leaf 8192/4096.
    leaf = struct.pack(">II", 0, len(recs)) + b"".join(recs)
    assert len(leaf) <= 4096, "records no longer fit one leaf"
    dsdb = struct.pack(">IIIII", 2, 0, len(recs), 1, 0x1000)
    blocks = [(4096, 11), (32, 5), (8192, 12)]   # block 0 = allocator info, 1 = DSDB, 2 = leaf
    info = struct.pack(">II", len(blocks), 0)
    addresses = [offset | log2 for offset, log2 in blocks]
    info += b"".join(struct.pack(">I", a) for a in addresses + [0] * (256 - len(addresses)))
    info += struct.pack(">I", 1) + struct.pack(">B", 4) + b"DSDB" + struct.pack(">I", 1)
    for offsets in free_lists(set(blocks) | {(0, 5)}):
        info += struct.pack(">I", len(offsets)) + b"".join(struct.pack(">I", o) for o in offsets)
    assert len(info) <= 2048
    data = bytearray(8192 + 4096)
    header = b"Bud1" + struct.pack(">III", 4096, 2048, 4096) + bytes.fromhex("0000100c000000870000200b00000000")
    data[0:32] = header
    data[32:32 + len(dsdb)] = dsdb
    data[4096:4096 + len(info)] = info
    data[8192:8192 + len(leaf)] = leaf
    return struct.pack(">I", 1) + bytes(data)


def main():
    mount, volname = sys.argv[1], sys.argv[2]
    with open(os.path.join(mount, ".DS_Store"), "wb") as f:
        f.write(ds_store(records(mount, volname)))


if __name__ == "__main__":
    main()
