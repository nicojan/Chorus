#!/usr/bin/env python3
"""Keeps the translations complete.

The compiler writes a .stringsdata file beside each object file, listing every
string the source can show. This script reads them, so run it after a build:

  xcodebuild build -project Chorus.xcodeproj -scheme Chorus \\
      -destination 'platform=macOS' -derivedDataPath build/l10n
  scripts/localization.py sync  build/l10n   # add new strings, drop dead ones
  scripts/localization.py check build/l10n   # exit 1 if anything is missing

`sync` leaves new strings untranslated; fill them in with Xcode or by hand.
"""
import glob
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Chorus/Resources/Localizable.xcstrings"
CATALOG = ROOT / "Chorus/Resources/ServiceCatalog.xcstrings"
SERVICES = ROOT / "Chorus/Resources/ServiceCatalog.json"
EXTENSION_CATALOG = ROOT / "Chorus/Resources/ExtensionCatalog.xcstrings"
EXTENSIONS = ROOT / "Chorus/Resources/ExtensionCatalog.json"
ENGINE = ROOT / "ChorusEngine/Sources/ChorusEngine/Resources"
LANGUAGE = "zh-Hant"
SPECIFIER = re.compile(r"%(?:(\d+)\$)?(lld|ld|lf|@|d)")


def extracted(derived_data, module):
    """Every key the compiler found in a module: {key: (default value, comment)}."""
    found = {}
    files = glob.glob(f"{derived_data}/**/{module}.build/**/*.stringsdata", recursive=True)
    if not files:
        sys.exit(f"No .stringsdata for {module} under {derived_data}. Build first.")
    for path in files:
        data = json.loads(Path(path).read_text())
        if not Path(data.get("source", "")).exists():
            continue  # left over from a source file that is gone
        for entry in data.get("tables", {}).get("Localizable", []):
            found[entry["key"]] = (entry.get("value"), entry.get("comment") or None)
    return {key: value for key, value in found.items() if key.strip()}


def catalog_texts(path, fields):
    """The text a bundled JSON catalog shows, which the compiler never sees."""
    data = json.loads(path.read_text())
    entries = data if isinstance(data, list) else next(v for v in data.values() if isinstance(v, list))
    return {e[field]: (None, None) for e in entries for field in fields if e.get(field)}


def read_strings(path):
    """A .strings file as written by this repo: one "key" = "value"; per line."""
    pairs = re.findall(r'^("(?:\\.|[^"\\])*") = ("(?:\\.|[^"\\])*");$', path.read_text(), re.M) if path.exists() else []
    return {json.loads(k): json.loads(v) for k, v in pairs}


def write_strings(path, pairs, note):
    path.parent.mkdir(parents=True, exist_ok=True)
    quote = lambda text: json.dumps(text, ensure_ascii=False)
    path.write_text(f"/* {note} */\n" + "".join(f"{quote(k)} = {quote(v)};\n" for k, v in sorted(pairs.items())))


def write_catalog(path, data):
    data = {"sourceLanguage": "en", "strings": dict(sorted(data["strings"].items())), "version": "1.0"}
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n")


def sync_catalog(path, wanted, manual):
    data = json.loads(path.read_text())
    strings = {}
    for key, (default, comment) in wanted.items():
        entry = dict(data["strings"].get(key, {}))
        if comment:
            entry["comment"] = comment
        if manual:
            entry["extractionState"] = "manual"
        if default is not None:
            entry["extractionState"] = "extracted_with_value"
            english = {"stringUnit": {"state": "new", "value": default}}
            entry["localizations"] = {**entry.get("localizations", {}), "en": english}
        strings[key] = entry
    write_catalog(path, {"strings": strings})


def arguments(text):
    """The format arguments a string takes, by position: {1: '@', 2: 'lld'}."""
    result, following = {}, 1
    for position, kind in SPECIFIER.findall(text.replace("%%", "")):
        index = int(position) if position else following
        following += 0 if position else 1
        result[index] = kind
    return result


def compare(name, wanted, translations, skipped=()):
    """Prints what is wrong with one table and returns how many problems it has."""
    problems = []
    for key, (default, _) in wanted.items():
        if key in skipped:
            continue
        translated = translations.get(key)
        if not translated:
            problems.append(f"not translated: {key!r}")
        elif arguments(translated) != arguments(default or key):
            problems.append(f"different arguments: {key!r} -> {translated!r}")
    problems += [f"no longer used: {key!r}" for key in translations if key not in wanted]
    for problem in problems:
        print(f"::error::{name}: {problem}")
    return len(problems)


def translated(path):
    strings = json.loads(path.read_text())["strings"]
    values = {
        key: entry["localizations"][LANGUAGE]["stringUnit"]["value"]
        for key, entry in strings.items()
        if LANGUAGE in entry.get("localizations", {})
    }
    return values, {key for key, entry in strings.items() if entry.get("shouldTranslate") is False}


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("sync", "check"):
        sys.exit(__doc__)
    command, derived_data = sys.argv[1:]
    app, engine, services = extracted(derived_data, "Chorus"), extracted(derived_data, "ChorusEngine"), catalog_texts(SERVICES, ("category", "description"))
    extensions = catalog_texts(EXTENSIONS, ("summary", "knownGaps"))
    english, chinese = (ENGINE / f"{lang}.lproj/Localizable.strings" for lang in ("en", LANGUAGE))
    if command == "sync":
        sync_catalog(APP, app, manual=False)
        sync_catalog(CATALOG, services, manual=True)
        sync_catalog(EXTENSION_CATALOG, extensions, manual=True)
        write_strings(english, {key: default or key for key, (default, _) in engine.items()}, "Written by scripts/localization.py sync.")
        kept = {key: value for key, value in read_strings(chinese).items() if key in engine}
        write_strings(chinese, kept, "Traditional Chinese for the engine's own text.")
        return
    problems = compare("Localizable", app, *translated(APP))
    problems += compare("ServiceCatalog", services, *translated(CATALOG))
    problems += compare("ExtensionCatalog", extensions, *translated(EXTENSION_CATALOG))
    problems += compare("Engine (zh-Hant)", engine, read_strings(chinese))
    problems += compare("Engine (en)", engine, read_strings(english))
    if problems:
        sys.exit(f"{problems} problems. Run scripts/localization.py sync, then translate.")
    print(f"All {len(app) + len(services) + len(extensions) + len(engine)} strings are translated.")


main()
