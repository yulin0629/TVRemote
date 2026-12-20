#!/usr/bin/env python3
"""Check native language lists, string IDs and format arguments without an SDK."""
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
APPLE = ROOT / "TVRemote/Brand"
ANDROID = ROOT / "Android/app/src/main/res"
QUALIFIERS = {
    "en": "", "id": "-in", "he": "-iw", "fil": "-b+fil",
    "pt-BR": "-pt", "pt-PT": "-pt-rPT", "zh-Hans": "-b+zh+Hans", "zh-Hant": "-b+zh+Hant",
}


def read(path):
    if path.suffix == ".xml":
        pairs = [(node.attrib["name"], node.text) for node in ET.parse(path).findall("string")]
    else:
        # Each .strings entry uses one line and JSON-compatible quoted strings.
        pairs = []
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.strip() and not line.lstrip().startswith("//"):
                if not line.strip().endswith(";"):
                    raise ValueError(f"{path}: missing semicolon")
                key, value = line.strip()[:-1].split(" = ", 1)
                pairs.append((json.loads(key), json.loads(value)))
    strings = dict(pairs)
    if not pairs or len(strings) != len(pairs):
        raise ValueError(f"{path}: empty file or duplicate keys")
    return strings


def formats(text):
    # Positional placeholders may move but must keep their types and argument indices.
    return sorted(re.findall(r"%[1-9]\d*\$[@s]|%", text))


def check(template, path, values):
    if template.keys() != values.keys():
        raise ValueError(f"{path}: differing keys {template.keys() ^ values.keys()}")
    for key, value in values.items():
        if not value or not value.strip():
            raise ValueError(f"{path}: missing {key}")
        if formats(value) != formats(template[key]) or "%" in formats(value):
            raise ValueError(f"{path}: format mismatch in {key}")


def main():
    languages = [node.attrib["{http://schemas.android.com/apk/res/android}name"]
                 for node in ET.parse(ANDROID / "xml/locales_config.xml").findall("locale")]
    apple = {p.stem for p in APPLE.glob("*.lproj")}
    if len(languages) != len(apple) or set(languages) != apple:
        raise ValueError(f"Different or duplicate locales: {apple ^ set(languages)}")
    paths = {
        "ui": lambda lang: APPLE / f"{lang}.lproj/Localizable.strings",
        "info": lambda lang: APPLE / f"{lang}.lproj/InfoPlist.strings",
        "android": lambda lang: ANDROID / ("values" + QUALIFIERS.get(lang, "-" + lang)) / "strings.xml",
    }
    expected = {name: read(path("en")) for name, path in paths.items()}
    for lang in languages:
        catalogs = {name: read(path(lang)) for name, path in paths.items()}
        for name, strings in catalogs.items():
            check(expected[name], paths[name](lang), strings)
        if catalogs["info"]["CFBundleDisplayName"] != catalogs["android"]["app_name"]:
            raise ValueError(f"{lang}: inconsistent app name")
    print(f"{len(languages)} locales, {len(expected['ui'])} Apple strings, "
          f"{len(expected['info'])} Info.plist entries, {len(expected['android'])} Android strings")


if __name__ == "__main__":
    main()
