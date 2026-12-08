#!/usr/bin/env python3
"""Build/check an offline initial-state reference, never an application startup service.
Stdlib only. No command rewrites the checked-in source pack. Live queries are sequential.
"""
import argparse
import csv
import datetime as dt
import hashlib
import json
import math
from pathlib import Path
import re
import sys
import tempfile
import time
import urllib.parse
import urllib.request

BASE = "https://ssd.jpl.nasa.gov/api/horizons.api"
USER_AGENT = "PhysicaAI-HorizonsReference/1.0 (+https://github.com/xzx456490-wq/PhysicaAI/issues)"
PACK = Path(__file__).resolve().parents[1] / "docs/reference/horizons_j2000"
# Stable UID, Horizons ID (body center, NOT planetary system barycenter), name.
CATALOG = ((0,10,"Sun"), (1,399,"Earth"), (2,499,"Mars"), (3,599,"Jupiter"),
           (4,699,"Saturn"), (5,199,"Mercury"), (6,299,"Venus"), (7,799,"Uranus"),
           (8,899,"Neptune"), (9,301,"Moon"))
NAMES = {t:n for _, t, n in CATALOG} | {0:"Solar System Barycenter"}
PAIRS = [(t,0) for _,t,_ in CATALOG] + [(301,399)]
EPOCH = "A.D. 2000-Jan-01 12:00:00.0000"
CONVENTION = {"epoch_jd_tdb":2451545.0, "time_scale":"TDB", "center_naif_id":0,
              "reference_system":"ICRF", "axes":"Ecliptic of J2000.0",
              "frame_obliquity_arcsec":84381.448, "components":["X","Y","Z","VX","VY","VZ"],
              "position_unit":"au", "velocity_unit":"au/day", "correction":"NONE",
              "calendar":"Mixed Julian/Gregorian", "scope":"single-epoch geometric body-center states"}
SOURCE = {"service":"NASA/JPL Horizons API","endpoint":BASE,
          "documentation":"https://ssd-api.jpl.nasa.gov/doc/horizons.html",
          "manual":"https://ssd.jpl.nasa.gov/horizons/manual.html"}

def require(test,msg):
    if not test: raise ValueError(msg)

def request_url(t,c):
    params = {"format":"json","COMMAND":f"'{t}'","OBJ_DATA":"NO","MAKE_EPHEM":"YES",
              "EPHEM_TYPE":"VECTORS","CENTER":f"'500@{c}'","TLIST":"'2451545.0'",
              "TIME_TYPE":"TDB","VEC_TABLE":"2","REF_SYSTEM":"ICRF","REF_PLANE":"ECLIPTIC",
              "OUT_UNITS":"AU-D","VEC_CORR":"NONE","CSV_FORMAT":"YES"}
    return BASE+"?"+urllib.parse.urlencode(params)

def digest(obj):
    return hashlib.sha256(json.dumps(obj,sort_keys=True,ensure_ascii=True,separators=(",",":"),allow_nan=False).encode()).hexdigest()

def header(h,key):
    values=re.findall(r"^"+re.escape(key)+r"\s*:\s*(.*?)\s*$",h,re.M)
    require(len(values)==1,"missing or duplicate header: "+key)
    return values[0]

def parse_response(a,t,c):
    require(isinstance(a,dict) and not a.get("error") and
            a.get("signature")=={"source":SOURCE["service"],"version":"1.2"},"unexpected Horizons signature/version or API error")
    text=a.get("result")
    require(isinstance(text,str) and text.count("$$SOE")==text.count("$$EOE")==1,"missing/duplicate results block")
    h,payload=text.split("$$SOE")
    row,foot=payload.split("$$EOE")
    for key,value in {"Center-site name":"BODY CENTER", "Start time":EPOCH+" TDB", "Stop  time":EPOCH+" TDB",
                       "Step-size":"DISCRETE TIME-LIST","Calendar mode":"Mixed Julian/Gregorian","Output units":"AU-D",
                       "Output type":"GEOMETRIC cartesian states","Output format":"2 (position and velocity)",
                       "Reference frame":"Ecliptic of J2000.0"}.items():
        require(header(h,key)==value,"unexpected "+key)
    require("IAU76 obliquity of 84381.448 arcseconds wrt ICRF X-Y plane" in foot
            and re.search(r"X-axis\s*:\s*ICRF",foot),"unverified ecliptic orientation")
    is_csv_header=[r.strip() for r in h.splitlines() if r.lstrip().startswith("JDTDB,")]
    require(len(is_csv_header)==1 and [v.strip() for v in next(csv.reader(is_csv_header))]==
            ["JDTDB","Calendar Date (TDB)","X","Y","Z","VX","VY","VZ",""],"unexpected vector columns")
    solutions=[]
    for key,expect in (("Target body name",t),("Center body name",c)):
        match=re.fullmatch(r"(.+?)\s+\((-?\d+)\)\s+\{source:\s*([\w+.-]+)\}",header(h,key))
        require(match and int(match[2])==expect and match[1].strip()==NAMES[expect],key+" target/origin mismatch")
        solutions.append(match[3])
    lines=list(csv.reader(row.strip().splitlines()))
    require(len(lines)==1 and len(lines[0])==9 and not lines[0][-1].strip(),"expected exactly one complete vector")
    fields=[s.strip() for s in lines[0]]
    require(float(fields[0])==2451545.0 and fields[1]==EPOCH,"vector epoch/calendar mismatch")
    nums=[float(x) for x in fields[2:8]]
    require(all(math.isfinite(n) for n in nums),"non-finite state")
    return {"target_id":t,"target_name":NAMES[t],"center_id":c,"target_solution":solutions[0],
            "center_solution":solutions[1],"p_au":nums[:3],"v_au_per_day":nums[3:],
            "source_url":request_url(t,c)}

def build(raw):
    require(type(raw) is dict and set(raw)=={"retrieved_utc_date","responses"},"bad raw envelope")
    date=raw["retrieved_utc_date"]; require(dt.date.fromisoformat(date).isoformat()==date,"invalid retrieval date")
    rs=raw["responses"]
    require(isinstance(rs,dict) and set(rs)=={f"{t}@{c}" for t,c in PAIRS},"missing/extra body or relative crosscheck")
    rows=[dict(catalog_uid=uid, **parse_response(rs[f"{t}@0"],t,0)) for uid,t,_ in CATALOG]
    rel=parse_response(rs["301@399"],301,399)
    moon,earth=rows[9],rows[1]
    for field,tol in (("p_au",1e-13),("v_au_per_day",1e-15)):
        residual=max(abs(m-e-r) for m,e,r in zip(moon[field],earth[field],rel[field]))
        require(residual<tol,"Earth–Moon closure failed: "+field)
    require(0.0022<math.hypot(*rel["p_au"])<0.0028,"lunar distance implausible")
    require(0.00048<math.hypot(*rel["v_au_per_day"])<0.00067,"lunar speed implausible")
    scientific_payload={"convention":CONVENTION,"bodies":rows,"moon_from_earth":rel}
    return {"schema":1, "retrieved_utc_date":date,"origin":SOURCE,"api_version":"1.2",
            "scientific_sha256":digest(scientific_payload), **scientific_payload}

def read(path):
    def unique(pairs):
        d={}
        for key,value in pairs:
            require(key not in d,"duplicate JSON key: "+key)
            d[key]=value
        return d
    return json.loads(Path(path).read_text(encoding="utf-8"),object_pairs_hook=unique)

def verify(path):
    expected=build(read(path/"responses.json"))
    # Typed JSON canonical comparison avoids bool == int and 1 == 1.0 surprises.
    require(digest(read(path/"vectors.json"))==digest(expected),"snapshot differs from verified inputs")
    return expected

def live():
    data={}
    for n,(t,c) in enumerate(PAIRS):
        if n: time.sleep(1)  # One in flight; no bulk parallel requests to SSD.
        request = urllib.request.Request(request_url(t,c), headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(request,timeout=45) as response:
            raw=response.read(300001)
        require(len(raw)<=300000,"oversized API response")
        a=json.loads(raw); parse_response(a,t,c)
        data[f"{t}@{c}"]=a
    return {"retrieved_utc_date":dt.datetime.now(dt.timezone.utc).date().isoformat(),"responses":data}

def write_new(raw,dest):
    require(not dest.exists(),"refusing to overwrite existing output")
    snapshot=build(raw)
    with tempfile.TemporaryDirectory(prefix="horizons-stage-",dir=dest.parent) as tmp:
        stage=Path(tmp)/"pack";stage.mkdir()
        for file,value in (("vectors.json",snapshot),("responses.json",raw)):
            (stage/file).write_text(json.dumps(value,indent=2,ensure_ascii=False,allow_nan=False)+"\n",encoding="utf-8")
        verify(stage)
        require(not dest.exists(),"output appeared during staging")
        stage.rename(dest)
    return snapshot

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pack",type=Path,default=PACK,help="existing offline pack")
    op=ap.add_mutually_exclusive_group()
    op.add_argument("--check",action="store_true",help="offline, default")
    op.add_argument("--compare-live",action="store_true",help="verify latest response semantics without writing")
    op.add_argument("--fetch-new",type=Path,metavar="NEW_DIRECTORY",help="fetch serially into nonexistent destination; never overwrite")
    args=ap.parse_args()
    if args.fetch_new:
        require(not args.fetch_new.exists(),"output already exists")
        result=write_new(live(),args.fetch_new)
    else:
        result=verify(args.pack)
        if args.compare_live:
            current=build(live());require(current["scientific_sha256"]==result["scientific_sha256"],"Horizons solution or displayed vectors changed; inspect separately")
    print(f"OK: 10 body centers + lunar closure; JD 2451545.0 TDB; {result['scientific_sha256']}")
if __name__=="__main__":
    try: main()
    except (ValueError,TypeError,KeyError,OSError) as exc:
        print("ERROR:",exc,file=sys.stderr);sys.exit(1)
