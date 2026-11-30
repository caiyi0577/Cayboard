#!/usr/bin/env python3
"""Render the iOS app icon from Android's current adaptive launcher icon."""

from __future__ import annotations

import json
import math
import pathlib
import re
import xml.etree.ElementTree as ET

from PIL import Image, ImageDraw


ROOT = pathlib.Path(__file__).resolve().parents[1]
ANDROID_VECTOR = ROOT / "app/src/main/res/drawable/cayboard_icon_keycaps.xml"
ANDROID_COLORS = ROOT / "app/src/main/res/values/cayboard_icon_colors.xml"
ICON_SIZE = 1024
RENDER_SCALE = 2
FOREGROUND_INNER_SCALE = 0.92
ANDROID_NS = "{http://schemas.android.com/apk/res/android}"
HOST_ASSETS = ROOT / "ios/CayboardHost/Assets.xcassets"
KEYBOARD_ASSETS = ROOT / "ios/CayboardInputCore/Sources/CayboardKeyboardExtension/Resources/CayboardKeyboardAssets.xcassets"
HOST_ICON_RESOURCE = ROOT / "ios/CayboardHost/CayboardAppIcon.png"


def android_attr(node: ET.Element, name: str, default: str | None = None) -> str | None:
    return node.attrib.get(ANDROID_NS + name, default)


def arc_points(start: tuple[float, float], values: list[float]) -> list[tuple[float, float]]:
    rx, ry, rotation, large_arc, sweep, x2, y2 = values
    x1, y1 = start
    if rx == 0 or ry == 0 or (x1 == x2 and y1 == y2):
        return [(x2, y2)]

    phi = math.radians(rotation % 360)
    cos_phi, sin_phi = math.cos(phi), math.sin(phi)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p = cos_phi * dx + sin_phi * dy
    y1p = -sin_phi * dx + cos_phi * dy
    radii_scale = x1p * x1p / (rx * rx) + y1p * y1p / (ry * ry)
    if radii_scale > 1:
        scale = math.sqrt(radii_scale)
        rx *= scale
        ry *= scale

    numerator = max(0.0, rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p)
    denominator = rx * rx * y1p * y1p + ry * ry * x1p * x1p
    coefficient = 0.0 if denominator == 0 else math.sqrt(numerator / denominator)
    if bool(large_arc) == bool(sweep):
        coefficient = -coefficient
    cxp = coefficient * rx * y1p / ry
    cyp = coefficient * -ry * x1p / rx
    cx = cos_phi * cxp - sin_phi * cyp + (x1 + x2) / 2
    cy = sin_phi * cxp + cos_phi * cyp + (y1 + y2) / 2

    ux, uy = (x1p - cxp) / rx, (y1p - cyp) / ry
    vx, vy = (-x1p - cxp) / rx, (-y1p - cyp) / ry
    theta = math.atan2(uy, ux)
    delta = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
    if not sweep and delta > 0:
        delta -= math.tau
    elif sweep and delta < 0:
        delta += math.tau

    steps = max(4, math.ceil(abs(delta) * 24 / math.pi))
    result = []
    for step in range(1, steps + 1):
        angle = theta + delta * step / steps
        px = rx * math.cos(angle)
        py = ry * math.sin(angle)
        result.append((cos_phi * px - sin_phi * py + cx, sin_phi * px + cos_phi * py + cy))
    result[-1] = (x2, y2)
    return result


def vector_contours(path_data: str) -> list[list[tuple[float, float]]]:
    tokens = re.findall(r"[A-Za-z]|[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?", path_data)
    contours: list[list[tuple[float, float]]] = []
    contour: list[tuple[float, float]] = []
    x = y = 0.0
    command = ""
    i = 0

    def is_command(token: str) -> bool:
        return token.isalpha()

    while i < len(tokens):
        if is_command(tokens[i]):
            command = tokens[i]
            i += 1
            if command in "Zz":
                if contour:
                    contours.append(contour)
                    contour = []
                command = ""
                continue

        if not command:
            continue
        relative = command.islower()
        kind = command.upper()
        if kind == "M":
            nx, ny = float(tokens[i]), float(tokens[i + 1])
            i += 2
            if relative:
                nx, ny = x + nx, y + ny
            if contour:
                contours.append(contour)
            x, y = nx, ny
            contour = [(x, y)]
            command = "l" if relative else "L"
        elif kind == "H":
            nx = float(tokens[i]); i += 1
            x = x + nx if relative else nx
            contour.append((x, y))
        elif kind == "V":
            ny = float(tokens[i]); i += 1
            y = y + ny if relative else ny
            contour.append((x, y))
        elif kind == "L":
            nx, ny = float(tokens[i]), float(tokens[i + 1])
            i += 2
            if relative:
                nx, ny = x + nx, y + ny
            x, y = nx, ny
            contour.append((x, y))
        elif kind == "A":
            values = [float(value) for value in tokens[i:i + 7]]
            i += 7
            if relative:
                values[5] += x
                values[6] += y
            contour.extend(arc_points((x, y), values))
            x, y = values[5], values[6]
        else:
            raise ValueError(f"Unsupported Android vector path command: {command}")

    if contour:
        contours.append(contour)
    return contours


def parse_color(value: str) -> tuple[int, int, int, int]:
    value = value.strip()
    if len(value) == 7:
        return tuple(int(value[index:index + 2], 16) for index in (1, 3, 5)) + (255,)
    if len(value) == 9:
        return tuple(int(value[index:index + 2], 16) for index in (3, 5, 7)) + (int(value[1:3], 16),)
    raise ValueError(f"Unsupported Android vector color: {value}")


def render_foreground() -> Image.Image:
    vector = ET.parse(ANDROID_VECTOR).getroot()
    width = int(android_attr(vector, "viewportWidth", "108"))
    height = int(android_attr(vector, "viewportHeight", "108"))
    scale = ICON_SIZE * RENDER_SCALE / width
    image = Image.new("RGBA", (ICON_SIZE * RENDER_SCALE, ICON_SIZE * RENDER_SCALE), (0, 0, 0, 0))

    for group in vector:
        if not group.tag.endswith("group"):
            continue
        sx = float(android_attr(group, "scaleX", "1"))
        sy = float(android_attr(group, "scaleY", "1"))
        tx = float(android_attr(group, "translateX", "0"))
        ty = float(android_attr(group, "translateY", "0"))
        for path in group:
            contours = vector_contours(android_attr(path, "pathData", "") or "")
            color = parse_color(android_attr(path, "fillColor", "#000000") or "#000000")
            alpha = int(color[3] * float(android_attr(path, "fillAlpha", "1") or "1"))
            layer = Image.new("RGBA", image.size, (0, 0, 0, 0))
            draw = ImageDraw.Draw(layer)
            for points in contours:
                transformed = [((tx + px * sx) * scale, (ty + py * sy) * scale) for px, py in points]
                if len(transformed) >= 3:
                    draw.polygon(transformed, fill=color[:3] + (alpha,))
            image.alpha_composite(layer)

    return image.resize((ICON_SIZE, ICON_SIZE), Image.Resampling.LANCZOS)


def launcher_background() -> tuple[int, int, int, int]:
    root = ET.parse(ANDROID_COLORS).getroot()
    for color in root:
        if color.attrib.get("name") == "cayboard_icon_background":
            value = (color.text or "#1E1E1E").strip()
            if len(value) == 7:
                return tuple(int(value[index:index + 2], 16) for index in (1, 3, 5)) + (255,)
            if len(value) == 9:
                return tuple(int(value[index:index + 2], 16) for index in (3, 5, 7)) + (int(value[1:3], 16),)
    raise ValueError("cayboard_icon_background color is missing")


def build_icon() -> Image.Image:
    foreground = render_foreground()
    unit = ICON_SIZE / 108
    crop = tuple(round(value * unit) for value in (20, 20, 88, 88))
    foreground = foreground.crop(crop).resize((ICON_SIZE, ICON_SIZE), Image.Resampling.LANCZOS)
    inner_size = round(ICON_SIZE * FOREGROUND_INNER_SCALE)
    foreground = foreground.resize((inner_size, inner_size), Image.Resampling.LANCZOS)
    inner_inset = (ICON_SIZE - inner_size) // 2
    centered = Image.new("RGBA", (ICON_SIZE, ICON_SIZE), (0, 0, 0, 0))
    centered.alpha_composite(foreground, (inner_inset, inner_inset))
    canvas = Image.new("RGBA", (ICON_SIZE, ICON_SIZE), launcher_background())
    base_size = round(ICON_SIZE * 0.88)
    base_inset = (ICON_SIZE - base_size) // 2
    base = Image.new("RGBA", (base_size, base_size), launcher_background())
    mask = Image.new("L", (base_size, base_size), 0)
    from PIL import ImageDraw
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, base_size - 1, base_size - 1), radius=round(base_size * 0.23), fill=255
    )
    base.putalpha(mask)
    canvas.alpha_composite(base, (base_inset, base_inset))
    canvas.alpha_composite(centered)
    return canvas


def write_asset(folder: pathlib.Path, filename: str, image: Image.Image, *, app_icon: bool = False) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    image.save(folder / filename, format="PNG", optimize=True)
    entry = {"filename": filename, "idiom": "universal", "scale": "1x"}
    if app_icon:
        entry.update({"platform": "ios", "size": "1024x1024"})
    (folder / "Contents.json").write_text(json.dumps({
        "images": [entry],
        "info": {"author": "xcode", "version": 1},
    }, indent=2) + "\n", encoding="utf-8")


def main() -> None:
    icon = build_icon()
    write_asset(HOST_ASSETS / "AppIcon.appiconset", "CayboardAppIcon.png", icon.convert("RGB"), app_icon=True)
    write_asset(HOST_ASSETS / "cayboard_desktop_icon.imageset", "cayboard_desktop_icon.png", icon)
    write_asset(KEYBOARD_ASSETS / "cayboard_desktop_icon.imageset", "cayboard_desktop_icon.png", icon)
    icon.save(HOST_ICON_RESOURCE, format="PNG", optimize=True)


if __name__ == "__main__":
    main()
