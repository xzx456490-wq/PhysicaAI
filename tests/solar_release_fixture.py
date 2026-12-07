"""Two independent app launches + local HTTP tool dialogue. No remote AI."""
from __future__ import annotations
import argparse
import json
import math
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from dev import find_godot

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native", action="store_true", help="real desktop display; fail on wrong renderer")
    p.add_argument("--baseline", action="store_true", help="PR #9 pre-feature baseline; skips the new workbench")
    p.add_argument("--out", type=Path, help="parent directory for a fresh isolated test run")
    args = p.parse_args()
    if args.out:
        args.out.mkdir(exist_ok=True, parents=True)
    out = Path(tempfile.mkdtemp(prefix="physica-smoke-", dir=args.out)).resolve()
    print("Artifacts:", out, flush=True)
    engine = find_godot()
    requests, errors = [], []

    class Http(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass
        def do_POST(self):
            try:
                assert self.path == "/v1/chat/completions"
                assert self.headers.get("Authorization") is None
                size = int(self.headers["Content-Length"])
                assert 0 < size < 1024 * 1024
                payload = json.loads(self.rfile.read(size))
                assert payload["model"] == "offline-contract" and not payload["stream"]
                defs = {t["function"]["name"] for t in payload["tools"]}
                msgs = payload["messages"]
                tools = [json.loads(m["content"]) for m in msgs if m["role"] == "tool"]
                proposal = not args.baseline
                assert "get_scene_state" in defs
                if proposal:
                    assert "propose_sandbox_edit" in defs and not any(k.startswith("confirm_") for k in defs)
                function = "propose_sandbox_edit" if proposal else "get_scene_state"
                if not tools:
                    a = {"edits": [{"tool": "modify_property","arguments": {"name":"太阳","property":"volume_factor","value":0.1}}], "target_name":"地球","reference_name":"太阳","duration_days":365.25} if proposal else {}
                    answer = {"role":"assistant","content":None,"tool_calls":[{"id":"release-1","type":"function","function":{"name":function,"arguments":json.dumps(a,ensure_ascii=False)}}]}
                    if proposal:
                        # Adversarial bad plan: try to change the real Sun before proposing.
                        # Both calls are in ONE assistant batch; no prior draft can guard the first.
                        answer["tool_calls"].insert(0, {"id":"forbidden-first","type":"function","function":{"name":"modify_property","arguments":json.dumps(a["edits"][0]["arguments"],ensure_ascii=False)}})
                else:
                    assert tools[-1]["ok"], "tool did not return a successful outcome"
                    assert len(tools) == (2 if proposal else 1)
                    if proposal:
                        assert not tools[0]["ok"], "preview-only intent allowed an immediate mutation"
                    if proposal:
                        r = tools[-1]
                        assert r["complete"] and r["before"]["sample_count"] > 4 and r["after"]["sample_count"] > 4
                        assert all(math.isclose(r[k]["elapsed_days"],365.25,rel_tol=1e-6) for k in ["before","after"])
                        assert r["after"]["end_distance_au"] > r["before"]["end_distance_au"] and r["end_divergence_au"] > 0.01
                    answer = {"role":"assistant","content":"本机验收夹具：已读取工具结果。"}
                requests.append((function,len(tools)))
                body = json.dumps({"choices":[{"message":answer}]},ensure_ascii=False).encode()
                code=200
            except Exception as exc:
                errors.append(f"{type(exc).__name__}: {exc}")
                body=b"local contract failed"
                code=422
            self.send_response(code); self.send_header("Content-Type","application/json"); self.send_header("Content-Length",str(len(body))); self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1",0),Http) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            for phase in ["first","restart"]:
                cmd=[engine,"--path",str(ROOT),"--resolution","1280x800","--audio-driver","Dummy"]
                if not args.native:
                    cmd.append("--headless")
                cmd += ["--script","res://tests/solar_release_acceptance.gd","--","--data-dir="+str(out),"--qa-phase="+phase,"--qa-port="+str(server.server_port)]
                if args.baseline: cmd.append("--qa-baseline")
                res=subprocess.run(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
                log=res.stdout.decode("utf-8",errors="replace")
                (out/(phase+".log")).write_text(log,encoding="utf-8")
                print(log,flush=True)
                if res.returncode != 0 or "SCRIPT ERROR" in log or "FAIL " in log or ("DONE "+phase) not in log:
                    raise RuntimeError(f"{phase} failed: rc={res.returncode}; fixture errors={errors}")
        finally:
            server.shutdown()
    fn="get_scene_state" if args.baseline else "propose_sandbox_edit"
    if errors or requests != [(fn,0),(fn,1 if args.baseline else 2)]:
        raise RuntimeError(f"unexpected localhost flow {requests} / {errors}")
    (out/"http.json").write_text(json.dumps({"loopback_only":True,"rounds":requests,"no_authorization":True},indent=2),encoding="utf-8")
    print("PASS two clean processes, local HTTP tool output roundtrip verified; no hosted model called.")

if __name__ == "__main__": main()
