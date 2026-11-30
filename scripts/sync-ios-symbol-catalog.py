#!/usr/bin/env python3
"""Export Android SymbolData.kt into the iOS keyboard's shared symbol catalog."""

from __future__ import annotations

import json
import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "app/src/main/java/com/cayboard/data/SymbolData.kt"
DESTINATION = ROOT / "ios/CayboardInputCore/Sources/CayboardKeyboardExtension/Resources/symbol_catalog.tsv"

CATEGORY = re.compile(
    r'SymbolCategory\(\s*name\s*=\s*"((?:\\.|[^"\\])*)"\s*,\s*'
    r'id\s*=\s*"((?:\\.|[^"\\])*)"\s*,\s*symbols\s*=\s*listOf\((.*?)\)\s*\)',
    re.DOTALL,
)
STRING = re.compile(r'"((?:\\.|[^"\\])*)"')


def decode_kotlin_string(value: str) -> str:
    return json.loads('"' + value.replace("$", "\\u0024") + '"')


def main() -> None:
    source = SOURCE.read_text(encoding="utf-8")
    rows: list[str] = []
    for match in CATEGORY.finditer(source):
        raw_name, raw_id, body = match.groups()
        name, category_id = decode_kotlin_string(raw_name), decode_kotlin_string(raw_id)
        for literal in STRING.findall(body):
            symbol = decode_kotlin_string(literal)
            if "\t" in symbol or "\n" in symbol or "\r" in symbol:
                raise ValueError(f"unsupported control character in symbol: {symbol!r}")
            rows.append("\t".join((category_id, name, symbol)))
    if not rows:
        raise RuntimeError(f"No symbols found in {SOURCE}")
    DESTINATION.write_text("\n".join(rows) + "\n", encoding="utf-8")
    print(f"Wrote {len(rows)} symbols in {len({line.split(chr(9), 1)[0] for line in rows})} categories")


if __name__ == "__main__":
    main()
