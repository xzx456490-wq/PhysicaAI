"""Two independent app launches + local HTTP tool dialogue. No remote AI."""
from __future__ import annotations
import argparse
import json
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

POSITION_MOVE = "把太阳移到验收黑洞沿 X 轴正方向 0.012 AU 的位置，保持暂停。"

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
                assert "get_scene_state" in defs
                live = not args.baseline
                if live:
                    assert {"spawn_object", "apply_scene_edits"} <= defs
                    assert not defs.intersection({"propose_placement", "propose_sandbox_edit", "preview_orbits"})
                def call(tool, arguments):
                    return {"role":"assistant", "content":None, "tool_calls":[{
                        "id":f"release-{len(tools)}", "type":"function",
                        "function":{"name":tool,"arguments":json.dumps(arguments,ensure_ascii=False)}}]}
                move = any(m["role"] == "user" and m["content"] == POSITION_MOVE for m in msgs)
                if not tools:
                    answer = call("get_scene_state", {})
                elif live and len(tools)==1:
                    assert tools[0]["ok"]
                    earth = next(b for b in tools[0]["state"]["bodies"] if b["name"]=="地球")
                    assert len(earth["p"]) == len(earth["v"]) == 3
                    if move:
                        hole = next(b for b in tools[0]["state"]["bodies"] if b["name"] == "验收黑洞")
                        p = list(hole["p"])
                        p[0] += 0.012
                        answer = call("apply_scene_edits", {"edits":[{
                            "tool":"modify_property","arguments":{"name":"太阳","property":"position","value":p}}]})
                    else:
                        answer = call("spawn_object", {"kind":"black_hole","name":"验收黑洞",
                                      "mass":10,"relative_to":"地球","position":[0.03,0,0],"velocity":[0,0,0]})
                else:
                    assert len(tools) == (2 if live else 1) and all(t["ok"] for t in tools)
                    if live:
                        if move:
                            receipt = tools[-1]
                            assert receipt["changed"] and receipt["edits_count"]==1
                            operation = receipt["operations"][0]
                            assert operation["name"]=="太阳" and operation["property"]=="position"
                            assert operation["before"]["mass_solar"] == operation["after"]["mass_solar"]
                            assert operation["before"]["physical_radius_au"] == operation["after"]["physical_radius_au"]
                        else:
                            assert tools[-1]["object"]["name"]=="验收黑洞"
                    answer = {"role":"assistant","content":"本地夹具：已收到现场工具结果。"}
                names = {c["id"]:c["function"]["name"] for m in msgs if m["role"]=="assistant" for c in m.get("tool_calls",[])}
                requests.append([names[m["tool_call_id"]] for m in msgs if m["role"]=="tool"])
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
    rounds = [[],["get_scene_state"]]
    if not args.baseline:
        rounds.extend([["get_scene_state","spawn_object"], [], ["get_scene_state"], ["get_scene_state","apply_scene_edits"]])
    if errors or requests != rounds:
        raise RuntimeError(f"unexpected localhost flow {requests} / {errors}")
    (out/"http.json").write_text(json.dumps({"loopback_only":True,"rounds":requests,"no_authorization":True},indent=2),encoding="utf-8")
    print("PASS two clean processes, local HTTP tool output roundtrip verified; no hosted model called.")

if __name__ == "__main__": main()
