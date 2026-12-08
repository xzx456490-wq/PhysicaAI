#!/usr/bin/env python3
"""Project a verified JPL response pack to one small, exportable Godot Resource.
No network, third-party Python modules, timestamps or live data. --check by default.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import tempfile

import horizons_j2000 as source

ROOT=Path(__file__).resolve().parents[1]
DEST=ROOT/"assets/ephemeris/j2000_ssb_seed.tres"
CODE=ROOT/"scripts/solar_catalog.gd"

def projection():
    original=source.verify(source.PACK)
    rows=[",".join([str(item["catalog_uid"]),str(item["target_id"])] +
                   [repr(n) for n in item["p_au"]+item["v_au_per_day"]]) for item in original["bodies"]]
    body="\n".join([original["scientific_sha256"]]+rows)
    sha=hashlib.sha256(body.encode("ascii")).hexdigest()
    return '[gd_resource type="Resource" format=3]\n\n[resource]\nmetadata/jpl_vectors = '+json.dumps(body)+'\n',sha

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--write",action="store_true",help="regenerate the packaged derivative only")
    ap.add_argument("--check",action="store_true",help="default read-only verification")
    args=ap.parse_args()
    text,sha=projection()
    m=re.search(r'^const SEED_SHA256 := "([a-f0-9]{64})"$',CODE.read_text(),re.M)
    if not m or m[1]!=sha: raise SystemExit("Review the changed source and expected checksum before publishing: "+sha)
    if args.write and not args.check:
        with tempfile.TemporaryDirectory(dir=DEST.parent) as scratch:
            staged=Path(scratch)/"asset.tres";staged.write_text(text,encoding="utf-8")
            staged.replace(DEST)
    if not DEST.exists() or DEST.read_bytes()!=text.encode("utf-8"):
        raise SystemExit("J2000 packaged derivative does not match the verified source pack.")
    print("OK: offline projection, 10 exact body centers; SHA256",sha)
if __name__=="__main__": main()
