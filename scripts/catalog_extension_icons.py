#!/usr/bin/env python3
"""Write each catalog extension's icon into the asset catalog.

Downloads every entry's `testedVersion` the way catalog_extension_names.py
does (same source pins, same sha256 check), takes the PNG its manifest names,
or its SVG when it has no PNG, and writes it, a PNG scaled to at most 96
pixels, as
Assets.xcassets/extension-<id>.imageset.

Run (the -I flag is required):

    python3 -I scripts/catalog_extension_icons.py [--only ID ...]

Rerun it when a publisher changes its icon, and for each new entry. Needs
macOS for `sips`.
"""
import argparse
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

if not sys.flags.isolated:
    sys.exit("run with python3 -I")

HERE = os.path.dirname(os.path.realpath(__file__))
spec = importlib.util.spec_from_file_location("names", os.path.join(HERE, "catalog_extension_names.py"))
names = importlib.util.module_from_spec(spec)
spec.loader.exec_module(names)
ASSETS = os.path.join(names.REPO_ROOT, "Chorus", "Resources", "Assets.xcassets")
SIZE = 96  # 24 points at 2x, with room to spare


def icon_path(manifest):
    """The smallest PNG of at least SIZE pixels, else the largest, else an SVG."""
    action = manifest.get("action") or manifest.get("browser_action") or {}
    for icons in (manifest.get("icons"), action.get("default_icon")):
        if isinstance(icons, dict):
            pngs = sorted((int(k), v) for k, v in icons.items() if v.lower().endswith(".png"))
            if pngs:
                return next((v for k, v in pngs if k >= SIZE), pngs[-1][1])
    for icons in (manifest.get("icons"), action.get("default_icon")):
        for icon in (icons.values() if isinstance(icons, dict) else [icons]):
            if isinstance(icon, str) and icon.lower().endswith(".svg"):
                return icon
    raise names.Failure("no PNG or SVG icon in the manifest")


def write(entry, workdir):
    tested, source = entry["testedVersion"], entry["source"]
    names.check_names(entry["id"], tested, source)
    release = (names.find_github(source["github"], tested) if "github" in source
               else names.find_amo(source["amo"], tested))
    path = os.path.join(workdir, "%s.%s" % (entry["id"], release["ext"]))
    names.download(release["url"], release["size"], release["sha256"], path)
    archive = names.Archive(path)
    relative = icon_path(names.load_manifest(archive, tested))
    data = archive.read(relative.removeprefix("./").lstrip("/"))
    is_svg = relative.lower().endswith(".svg")
    if data is None or not (b"<svg" in data if is_svg else data.startswith(b"\x89PNG")):
        raise names.Failure("%s is not an image in the package" % relative)
    folder = os.path.join(ASSETS, "extension-%s.imageset" % entry["id"])
    os.makedirs(folder, exist_ok=True)
    filename = "icon.svg" if is_svg else "icon.png"
    image = os.path.join(folder, filename)
    with open(image, "wb") as handle:
        handle.write(data)
    if not is_svg and int.from_bytes(data[16:20], "big") > SIZE:
        subprocess.run(["/usr/bin/sips", "-Z", str(SIZE), image], check=True, stdout=subprocess.DEVNULL)
    contents = {"images": [{"filename": filename, "idiom": "universal"}], "info": {"author": "xcode", "version": 1}}
    if is_svg:
        contents["properties"] = {"preserves-vector-representation": True}
        # A one-color mark: tinted, so a near-black one shows in dark mode.
        if len(set(re.findall(rb'fill="(#[0-9A-Fa-f]+)"', data))) == 1:
            contents["properties"]["template-rendering-intent"] = "template"
    with open(os.path.join(folder, "Contents.json"), "w", encoding="utf-8") as handle:
        json.dump(contents, handle, indent=2)
        handle.write("\n")
    print("%s: %s" % (entry["id"], relative))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", nargs="*")
    parser.add_argument("--catalog", default=names.DEFAULT_CATALOG)
    args = parser.parse_args()
    failed = False
    workdir = tempfile.mkdtemp(prefix="chorus-catalog-icons-")
    try:
        for entry in names.load_entries(args):
            try:
                write(entry, workdir)
            except (names.Failure, names.RateLimited) as err:
                failed = True
                print("%s: FAILED: %s" % (entry["id"], err), file=sys.stderr)
    finally:
        shutil.rmtree(workdir)
    sys.exit(2 if failed else 0)


if __name__ == "__main__":
    main()
