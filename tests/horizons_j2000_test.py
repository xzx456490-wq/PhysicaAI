"""Offline only: python3 tests/horizons_j2000_test.py. Mutate isolated copies."""
import io
from pathlib import Path
import json
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools"))
import horizons_j2000 as h

class HorizonsReference(unittest.TestCase):
    def setUp(self):
        self.raw=h.read(h.PACK/"responses.json")

    def replace(self,old,new,record="399@0"):
        s=self.raw["responses"][record]["result"]
        self.assertIn(old,s)
        self.raw["responses"][record]["result"]=s.replace(old,new,1)
        with self.assertRaises(ValueError): h.build(self.raw)

    def test_frozen_source_and_data(self):
        s=h.verify(h.PACK)
        self.assertEqual(len(s["bodies"]),10)
        self.assertEqual(s["scientific_sha256"],"37522d927126964b7f3eb34fc16874ecddca370dbdad2773b9cdb3889e2440cc")

    def test_barycenter_not_planet(self): self.replace("Earth (399)", "Earth-Moon Barycenter (3)")
    def test_live_request_replay_in_actual_serial_order(self):
        # Replay the exact archived JPL replies through the networking code without
        # making 11 duplicate internet requests. Assert the service-required
        # app version and public contact, without sending personal details.
        expected=[h.request_url(t,c) for t,c in h.PAIRS]
        urls=[]
        def replay(request,timeout):
            k=len(urls); self.assertEqual(request.full_url,expected[k]);urls.append(request.full_url)
            self.assertEqual(request.get_header("User-agent"), h.USER_AGENT)
            self.assertTrue(h.USER_AGENT.startswith("PhysicaAI-HorizonsReference/1.0 "))
            self.assertIn("https://github.com/xzx456490-wq/PhysicaAI/issues",h.USER_AGENT)
            self.assertEqual(timeout,45)
            t,c=h.PAIRS[k]
            return io.BytesIO(json.dumps(self.raw["responses"][f"{t}@{c}"]).encode())
        with mock.patch.object(h.urllib.request,"urlopen",side_effect=replay),mock.patch.object(h.time,"sleep") as wait:
            out=h.build(h.live())
        self.assertEqual(urls,expected);self.assertEqual(wait.call_count,10)
        self.assertEqual(out["scientific_sha256"],h.verify(h.PACK)["scientific_sha256"])

    def test_wrong_origin(self): self.replace("Solar System Barycenter (0)", "Sun (10)")
    def test_wrong_center_site(self): self.replace("BODY CENTER","world-coordinate site")
    def test_frame(self): self.replace("Ecliptic of J2000.0","ICRF")
    def test_axes(self): self.replace("X-axis   : ICRF","X-axis   : of date")
    def test_column_swap(self): self.replace("                    VX,                     VY,", "                    VY,                     VX,")
    def test_units(self): self.replace("AU-D","KM-S")
    def test_aberration(self): self.replace("GEOMETRIC cartesian states","APPARENT cartesian states")
    def test_timescale(self): self.replace("12:00:00.0000 TDB","12:00:00.0000 UTC")
    def test_header_calendar(self): self.replace("Mixed Julian/Gregorian","Gregorian-only")
    def test_epoch(self): self.replace("2451545.000000000,","2451545.500000000,")
    def test_row_calendar(self): self.replace("2451545.000000000, A.D. 2000-Jan-01","2451545.000000000, A.D. 2000-Jan-02")
    def test_incomplete(self):
        del self.raw["responses"]["899@0"]
        with self.assertRaises(ValueError): h.build(self.raw)
    def test_same_geometry_independent_of_retrieval_stamp(self):
        org=h.build(self.raw)
        self.raw["retrieved_utc_date"]="2027-01-01"
        t=self.raw["responses"]["899@0"]; t["result"]=t["result"].replace("Ephemeris / API_USER","Ephemeris / other timestamp")
        self.assertEqual(h.build(self.raw)["scientific_sha256"],org["scientific_sha256"])
    def test_source_change_detected(self):
        s=h.build(self.raw);r=self.raw["responses"]["599@0"];r["result"]=r["result"].replace("{source: jup365_merged}","{source: NEW_model}")
        self.assertNotEqual(h.build(self.raw)["scientific_sha256"],s["scientific_sha256"])
    def test_closure_and_atomic_failure(self):
        a=self.raw["responses"]["301@399"]; s=a["result"]
        header,tail=s.split("$$SOE"); row,foot=tail.split("$$EOE")
        cols=row.split(","); cols[2]=str(float(cols[2])+1.e-5)
        a["result"]=header+"$$SOE"+",".join(cols)+"$$EOE"+foot
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)/"failed"
            with self.assertRaisesRegex(ValueError,"closure"): h.write_new(self.raw,out)
            self.assertFalse(out.exists())
    def test_nonfinite(self):
        a=self.raw["responses"]["301@399"]; header,tail=a["result"].split("$$SOE"); row,foot=tail.split("$$EOE")
        cols=row.split(",");cols[3]="nan";a["result"]=header+"$$SOE"+",".join(cols)+"$$EOE"+foot
        with self.assertRaisesRegex(ValueError,"non-finite"): h.build(self.raw)
    def test_existing_directory_untouched(self):
        with tempfile.TemporaryDirectory() as d:
            dest=Path(d)/"old";dest.mkdir();f=dest/"sentinel";f.write_text("keep")
            with self.assertRaisesRegex(ValueError,"overwrite"): h.write_new(self.raw,dest)
            self.assertEqual(f.read_text(),"keep")
    def test_snapshot_tamper(self):
        with tempfile.TemporaryDirectory() as d:
            dest=Path(d)/"new"; h.write_new(self.raw,dest); v=dest/"vectors.json"
            m=h.read(v);m["bodies"][0]["p_au"][0]+=0.0001;v.write_text(json.dumps(m))
            with self.assertRaisesRegex(ValueError,"differs"): h.verify(dest)
    def test_duplicate_json_keys(self):
        with tempfile.TemporaryDirectory() as d:
            f=Path(d)/"d.json";f.write_text('{"a":1,"a":2}')
            with self.assertRaisesRegex(ValueError,"duplicate JSON key"): h.read(f)
if __name__=="__main__": unittest.main(verbosity=2)
