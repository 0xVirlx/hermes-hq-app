#!/usr/bin/env python3
"""Writes WatchComplication/Assets.xcassets: every icon of AppIconChoice.all (and the app's own) shrunk to 120 px
from the same PNGs the iPhone's icon sets hold (App/Resources/Assets.xcassets/<id>.appiconset), in three looks:
`wc-<id>-light`, `wc-<id>-dark`, `wc-<id>-tint` (the tinted Home Screen icon: greyscale, for accented faces).
Nothing is drawn here; the pictures are only scaled (sips). Re-run after an icon is added to AppIconChoice.all,
then `xcodegen generate -q`. Usage: scripts/make-watch-complication-icons.py"""
import json, re, shutil, subprocess, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
src = root / "App/Resources/Assets.xcassets"
out = root / "WatchComplication/Assets.xcassets"
SIDE = 120

ids = ["AppIcon"] + re.findall(r'AppIconChoice\(id: "(AppIcon-[A-Za-z]+)"', (root / "App/Settings/AppIcon/AppIconChoice.swift").read_text())
if len(ids) < 14:
    sys.exit(f"expected 14 icons, found {len(ids)}")

def files(icon):
    d = src / f"{icon}.appiconset"
    if icon == "AppIcon":
        return {"light": d / "AppIcon-512@2x.png", "dark": d / "AppIcon-Dark-512@2x.png", "tint": d / "AppIcon-Tinted-512@2x.png"}
    return {"light": d / f"{icon}.png", "dark": d / f"{icon}-Dark.png", "tint": d / f"{icon}-Tinted.png"}

if out.exists():
    shutil.rmtree(out)
out.mkdir(parents=True)
(out / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
for icon in ids:
    for look, path in files(icon).items():
        if not path.exists():
            sys.exit(f"missing {path}")
        name = f"wc-{icon}-{look}"
        d = out / f"{name}.imageset"
        d.mkdir()
        subprocess.run(["sips", "-z", str(SIDE), str(SIDE), str(path), "--out", str(d / f"{name}.png")], check=True, capture_output=True)
        (d / "Contents.json").write_text(json.dumps({"images": [{"filename": f"{name}.png", "idiom": "universal"}],
                                                      "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
print(f"{len(ids)} icons x 3 looks at {SIDE}px -> {out}")
