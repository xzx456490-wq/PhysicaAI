#!/usr/bin/env python3
"""Refresh or verify the licensed desktop texture set. Requires Pillow."""
import argparse
import hashlib
import json
import pathlib
import shutil
import tempfile
import urllib.request

from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "docs" / "texture-manifest.json"
TEXTURES = ROOT / "assets" / "textures"
MAX_EDGE = 4096
SOURCE_HOST = "https://www.solarsystemscope.com/textures/download/"


def checksum(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def dimensions(path):
    with Image.open(path) as image:
        return list(image.size)


def normalize(source, dest, output_name):
    with Image.open(source) as image:
        limit = max(image.size)
        wanted = tuple(max(1, round(size * MAX_EDGE / limit)) for size in image.size)
        is_jpeg = output_name.endswith(".jpg")
        if limit <= MAX_EDGE and image.format == ("JPEG" if is_jpeg else "PNG"):
            shutil.copyfile(source, dest)
            return
        if limit > MAX_EDGE:
            image = image.resize(wanted, Image.Resampling.LANCZOS)
        if is_jpeg:
            profile = image.info.get("icc_profile")
            image.convert("RGB").save(dest, "JPEG", quality=94, subsampling=0, optimize=True, **({"icc_profile": profile} if profile else {}))
        else:
            # Preserve image channels and ring alpha; BPTC/ASTC and mipmaps
            # remain the Godot importer's responsibility.
            image.save(dest, "PNG", optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true", help="Only use textures already on disk.")
    parser.add_argument("--check", action="store_true", help="Verify dimensions and hashes without writes or downloads.")
    args = parser.parse_args()
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    if args.check:
        listed = set()
        for item in manifest["assets"] + manifest.get("bundled_lunar_derivatives", []):
            name = item["file"]
            file = TEXTURES / name
            listed.add(name)
            size = dimensions(file)
            if max(size) > MAX_EDGE or size != item["dimensions"] or checksum(file) != item["sha256"] or file.stat().st_size != item["bytes"]:
                raise SystemExit("Texture does not match the 4K manifest: " + name)
        present = {p.name for p in TEXTURES.iterdir() if p.suffix.lower() in (".jpg", ".jpeg", ".png", ".webp", ".tif", ".tiff")}
        if present != listed:
            raise SystemExit("Unexpected or missing texture: " + repr(sorted(present ^ listed)))
        print(f"Verified {len(listed)} texture files; longest side <= {MAX_EDGE} px.")
        return
    with tempfile.TemporaryDirectory(prefix="textures-", dir=TEXTURES.parent) as work:
        stage = pathlib.Path(work)
        changed = []
        for item in manifest["assets"]:
            name = item["file"]
            file = TEXTURES / name
            input_file = file
            if not file.is_file():
                if args.offline:
                    raise SystemExit("Missing texture: " + name)
                if not item["source"].startswith(SOURCE_HOST):
                    raise SystemExit("Unexpected texture source: " + name)
                input_file = stage / (name + ".source")
                with urllib.request.urlopen(item["source"], timeout=45) as src, input_file.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
            before = dimensions(input_file)
            if input_file != file or max(before) > MAX_EDGE:
                normalized = stage / name
                normalize(input_file, normalized, name)
                item["source_dimensions"] = item.get("source_dimensions", before)
                changed.append((normalized, file))
                input_file = normalized
            item["dimensions"] = dimensions(input_file)
            item["sha256"] = checksum(input_file)
            item["bytes"] = input_file.stat().st_size
            if max(item["dimensions"]) > MAX_EDGE:
                raise SystemExit("Texture too large: " + name)
            print(name, *item["dimensions"], item["bytes"], flush=True)
        manifest["max_texture_dimension"] = MAX_EDGE
        for normalized, original in changed:
            normalized.replace(original)
        manifest_tmp = MANIFEST.with_name(MANIFEST.name + ".tmp")
        manifest_tmp.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        manifest_tmp.replace(MANIFEST)


if __name__ == "__main__":
    main()
