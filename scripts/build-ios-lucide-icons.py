#!/usr/bin/env python3
"""Rasterize the Android Lucide vectors as tinted iOS asset-catalog masks."""

from __future__ import annotations

import json
import pathlib
import xml.etree.ElementTree as ET


ROOT = pathlib.Path(__file__).resolve().parents[1]
DRAWABLES = ROOT / "app/src/main/res/drawable"
OUTPUTS = (
    ROOT / "ios/CayboardHost/Assets.xcassets",
    ROOT / "ios/CayboardInputCore/Sources/CayboardKeyboardExtension/Resources/CayboardKeyboardAssets.xcassets",
)
ANDROID = "{http://schemas.android.com/apk/res/android}"

ICONS = {
    "lucide_settings": "lucide_settings.xml",
    "lucide_check_circle": "lucide_check_circle.xml",
    "lucide_globe": "lucide_globe.xml",
    "lucide_keyboard": "lucide_keyboard.xml",
    "lucide_mouse": "lucide_mouse.xml",
    "lucide_smile": "lucide_smile.xml",
    "lucide_cpu": "lucide_cpu.xml",
    "lucide_sparkles": "lucide_sparkles.xml",
    "lucide_mic": "lucide_mic.xml",
    "lucide_text_pen": "lucide_text_pen.xml",
    "lucide_clipboard": "lucide_clipboard.xml",
    "lucide_cloud_upload": "lucide_cloud_upload.xml",
    "lucide_info": "lucide_info.xml",
}

EXTRA_SVGS = {
    "lucide_search": '''<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><circle cx="11" cy="11" r="8" fill="none" stroke="#000000" stroke-width="2"/><path d="m21 21-4.35-4.35" fill="none" stroke="#000000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>''',
    "lucide_emoji": '''<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10" fill="none" stroke="#000" stroke-width="2"/><path d="M8 14s1.5 2 4 2 4-2 4-2M9 9h.01M15 9h.01" fill="none" stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>''',
    "lucide_translate": '''<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="m5 8 6 6M4 14l6-6 2-3M2 5h12M7 2h1M22 22l-5-10-5 10M14 18h6" fill="none" stroke="#000" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>''',
}


def main() -> None:
    for output in OUTPUTS:
        output.mkdir(parents=True, exist_ok=True)
    for name, filename in ICONS.items():
        root = ET.parse(DRAWABLES / filename).getroot()
        width = root.attrib[f"{ANDROID}viewportWidth"]
        height = root.attrib[f"{ANDROID}viewportHeight"]
        pieces = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">']
        for element in root:
            if not element.tag.endswith("path"):
                continue
            data = element.attrib.get(f"{ANDROID}pathData")
            if not data:
                continue
            fill = element.attrib.get(f"{ANDROID}fillColor", "#000000")
            stroke = element.attrib.get(f"{ANDROID}strokeColor", "#000000")
            if fill == "@android:color/transparent":
                fill = "none"
            elif fill == "@android:color/black":
                fill = "#000000"
            if stroke == "@android:color/transparent":
                stroke = "none"
            elif stroke == "@android:color/black":
                stroke = "#000000"
            pieces.append(
                f'<path d="{data}" fill="{fill}" stroke="{stroke}" '
                f'stroke-width="{element.attrib.get(f"{ANDROID}strokeWidth", "0")}" '
                f'stroke-linecap="{element.attrib.get(f"{ANDROID}strokeLineCap", "round")}" '
                f'stroke-linejoin="{element.attrib.get(f"{ANDROID}strokeLineJoin", "round")}"/>'
            )
        pieces.append("</svg>")
        write_svg_asset(name, "".join(pieces))

    for name, svg in EXTRA_SVGS.items():
        write_svg_asset(name, svg)


def write_svg_asset(name: str, svg: str) -> None:
    for output in OUTPUTS:
        folder = output / f"{name}.imageset"
        folder.mkdir(parents=True, exist_ok=True)
        svg_name = f"{name}.svg"
        (folder / svg_name).write_text(svg + "\n", encoding="utf-8")
        (folder / "Contents.json").write_text(json.dumps({
            "images": [{"filename": svg_name, "idiom": "universal", "scale": "scalable"}],
            "properties": {"preserve-vector-representation": True, "template-rendering-intent": "template"},
            "info": {"author": "xcode", "version": 1},
        }, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
