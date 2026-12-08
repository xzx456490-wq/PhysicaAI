"""Sandbox live edits via real localhost tool round trips; no account or remote model."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
requests = {}
errors = []
OLD_TOOLS = {"propose_sandbox_edit", "propose_placement", "preview_orbits"}
STAR = {"tool": "spawn_object", "arguments": {"name": "HTTP恒星", "kind": "star",
        "position": [19, 2, -18], "velocity": [0, 0.2, 0]}}
BH = {"tool": "spawn_object", "arguments": {"name": "HTTP黑洞", "kind": "black_hole",
      "mass": 7, "relative_to": "地球", "position": [0, 0.02, 0], "velocity": [0, 0.1, 0]}}
SUN = {"tool": "modify_property", "arguments": {"name": "太阳", "property": "volume_factor", "value": 0.1}}


def call(i, name, args):
    return {"id": str(i), "type": "function",
            "function": {"name": name, "arguments": json.dumps(args, ensure_ascii=False)}}


def reply(path, outcomes):
    ans = {"role": "assistant", "content": None}
    if path == "/direct":
        if not outcomes:
            ans["tool_calls"] = [call(0, "compare_experiments", {"duration": 0.01, "perturbation": 0.001}), call(1, "list_objects", {})]
        elif len(outcomes) == 2:
            # Even a model inventing a preliminary comparison must not start a forecast.
            assert not outcomes[0]["ok"] and outcomes[1]["ok"]
            assert {"太阳", "地球", "月球"} <= {b["name"] for b in outcomes[1]["objects"]}
            ans["tool_calls"] = [call(2, "apply_scene_edits", {"edits": [STAR, BH, SUN]}), call(3, "list_objects", {})]
        else:
            assert len(outcomes) == 4 and outcomes[2]["ok"] and outcomes[2]["edits_count"] == 3
            objects = {b["name"]: b for b in outcomes[3]["objects"]}
            assert len(objects) == 12 and objects["HTTP恒星"]["kind"] == "star"
            assert objects["HTTP黑洞"]["kind"] == "black_hole" and 20 < objects["HTTP黑洞"]["radius_km"] < 21
            earth, bh = objects["地球"], objects["HTTP黑洞"]
            for field, offset in (("position_au", [0, .02, 0]), ("velocity_au_yr", [0, .1, 0])):
                assert all(math.isclose(b, e + d, abs_tol=1e-9) for b,e,d in zip(bh[field], earth[field], offset))
            assert math.isclose(objects["太阳"]["mass_solar"], 0.1)
            ans["content"] = "已核对实际现场。"
    elif path in ("/invalid", "/hypothesis"):
        attempted = [STAR, {"tool": "modify_property", "arguments": {"name":"HTTP恒星", "property":"mass","value":-3}}] if path == "/invalid" else [STAR]
        if not outcomes:
            ans["tool_calls"] = [call(1, "apply_scene_edits", {"edits": attempted})]
        else:
            assert len(outcomes) == 1 and not outcomes[0]["ok"]
            ans["content"] = "已拒绝整组。" if path == "/invalid" else "只读通过。"
    elif path == "/duplicate":
        assert not outcomes
        ans["tool_calls"] = [call("same", "spawn_object", q["arguments"]) for q in [STAR, BH]]
    else:
        raise AssertionError("unknown route")
    return ans


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        try:
            assert "Authorization" not in self.headers
            requests[self.path] = requests.get(self.path, 0) + 1
            size = int(self.headers["Content-Length"])
            assert 0 < size <= 1048576
            p = json.loads(self.rfile.read(size))
            assert p["model"] == "local-solar-fixture"
            defs = {tool["function"]["name"] for tool in p["tools"]}
            assert defs.isdisjoint(OLD_TOOLS)
            if self.path == "/direct":
                assert "compare_experiments" not in defs
            if self.path != "/hypothesis":
                assert {"list_objects", "apply_scene_edits", "spawn_object", "modify_property"} <= defs
            outcomes = [json.loads(m["content"]) for m in p["messages"] if m["role"] == "tool"]
            ans = reply(self.path, outcomes)
            body, code = json.dumps({"choices": [{"message": ans}]}, ensure_ascii=False).encode(), 200
        except (AssertionError, KeyError, TypeError, ValueError) as err:
            errors.append((self.path, type(err).__name__, str(err)))
            body, code = b"fixture assertion failed", 422
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main():
    engine = os.environ.get("GODOT_BIN", "godot")
    with tempfile.TemporaryDirectory() as folder, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            proc = subprocess.run([engine, "--headless", "--path", str(ROOT), "--script",
                                   "res://tests/sandbox_router_test.gd", "--", "--data-dir=" + folder,
                                   "--sandbox-http-port=" + str(server.server_address[1])],
                                  capture_output=True, text=True, timeout=60)
        finally:
            server.shutdown()
    print(proc.stdout, proc.stderr, sep="")
    if proc.returncode or "SCRIPT ERROR" in proc.stderr or errors or requests != {"/direct":3, "/invalid":2, "/duplicate":1, "/hypothesis":2}:
        raise RuntimeError(f"localhost flow {requests}, protocol errors={errors}, engine={proc.returncode}")
    print("PASS localhost: direct live results, atomic rollback, duplicate IDs and hypothetical mutation rejection; no Authorization.")


if __name__ == "__main__":
    main()
