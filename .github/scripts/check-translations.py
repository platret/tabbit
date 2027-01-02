#!/usr/bin/env python3
"""Checks Tabbit/Resources/Languages/*.json against the texts in the code: every tr("…") needs a translation in every
language with the same number of values, and a text that is gone from the code must go from the tables too.

Run it from anywhere: .github/scripts/check-translations.py"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "Tabbit"
# Counted things: StatsFormat.count and TimeSavedFormat.unit look up "1 word" and "%@ words".
NOUNS = ["word", "suggestion", "keystroke", "day", "phrase", "hour", "minute"]


def literal(source, start):
    """Reads the string literal that opens at `start`. Returns its key ("%@" for every value) and where it ends."""
    key, i = "", start + 1
    while source[i] != '"':
        if source[i] != "\\":
            key += source[i]
            i += 1
        elif source[i + 1] == "(":
            depth, j = 1, i + 2
            while depth:
                if source[j] == '"':
                    j = literal(source, j)[1]
                    continue
                depth += {"(": 1, ")": -1}.get(source[j], 0)
                j += 1
            key += "Tabbit" if source[i + 2:j - 1] == "Brand.name" else "%@"
            i = j
        elif source[i + 1] == "u":
            end = source.index("}", i)
            key += chr(int(source[i + 3:end], 16))
            i = end + 1
        else:
            key += {"n": "\n", "t": "\t"}.get(source[i + 1], source[i + 1])
            i += 2
    return key, i + 1


def keys_in(source):
    """The texts of every tr(…) call and every window title."""
    for call in re.finditer(r"(?<![\w.])tr\((?!AppText\()|HostedWindow\.make\(\s*title: (?=\")", source):
        if not call.group().startswith("tr("):
            yield literal(source, call.end())[0]
            continue
        i, depth = call.end(), 1
        while depth:
            if source[i] == '"':
                key, i = literal(source, i)
                yield key
                continue
            depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(source[i], 0)
            i += 1


def app_keys():
    keys = {}
    for path in sorted(APP.rglob("*.swift")):
        if path.name == "AppTexts.swift":
            continue
        source = "\n".join("" if line.lstrip().startswith("//") else line for line in path.read_text().split("\n"))
        for key in keys_in(source):
            keys.setdefault(key, path.name)
    for noun in NOUNS:
        keys.setdefault(f"1 {noun}", "StatsFormat.swift")
        keys.setdefault(f"%@ {noun}s", "StatsFormat.swift")
    languages = (APP / "Engine/WritingLanguage.swift").read_text()
    for name in re.findall(r'return "(\w+)"', languages[languages.index("var name: String"):languages.index("var nativeName")]):
        keys.setdefault(name, "WritingLanguage.swift")
    index = (APP / "UI/Settings/SettingsSearchIndex.swift").read_text()
    for entry in re.finditer(r"\.init\(title: (?=\")", index):
        keys.setdefault(literal(index, entry.end())[0], "SettingsSearchIndex.swift")
    return keys


def main():
    keys, problems = app_keys(), []
    for path in sorted((APP / "Resources/Languages").glob("*.json")):
        table = json.loads(path.read_text())
        for key, source in keys.items():
            if key not in table:
                problems.append(f"{path.name}: no translation for {key!r} ({source})")
            elif len(re.findall(r"%(?:\d\$)?@", table[key])) != key.count("%@"):
                problems.append(f"{path.name}: other values than in {key!r}")
        problems += [f"{path.name}: not used any more: {key!r}" for key in table if key not in keys]
    print("\n".join(problems) or f"All {len(keys)} texts are translated.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
