"""Solar sandbox: real HTTP/tool round trips, no external service or credentials."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
received = []
errors = []


def call(i, name, args):
    return {"id": str(i), "type": "function", "function": {"name": name, "arguments": json.dumps(args, ensure_ascii=False)}}


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        try:
            assert self.path == "/fixture" and "Authorization" not in self.headers
            p = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert p["model"] == "local-solar-fixture"
            tools = {t["function"]["name"] for t in p["tools"]}
            assert {"list_objects", "spawn_object", "modify_property", "preview_orbits"} <= tools
            outcomes = [json.loads(m["content"]) for m in p["messages"] if m["role"] == "tool"]
            assert all(t["ok"] for t in outcomes)
            ans = {"role": "assistant", "content": None}
            if not outcomes:
                ans["tool_calls"] = [call(1, "list_objects", {})]
            elif len(outcomes) == 1:
                assert {"月球", "太阳", "海王星"} <= {b["name"] for b in outcomes[0]["objects"]}
                ans["tool_calls"] = [
                    call(2, "spawn_object", {"name": "HTTP恒星", "kind": "star", "position": [19, 2, -18], "velocity": [0, 0.2, 0]}),
                    call(3, "spawn_object", {"name": "HTTP黑洞", "kind": "black_hole", "mass": 7, "position": [-15, -2, 19], "velocity": [0, -0.2, 0]}),
                    call(4, "modify_property", {"name": "太阳", "property": "volume_factor", "value": 0.1}),
                ]
            elif len(outcomes) == 4:
                star, bh, edit = outcomes[1:]
                assert star["object"]["kind"] == "star" and bh["object"]["kind"] == "black_hole"
                assert 20 < bh["object"]["radius_km"] < 21 and star["uid"] != bh["uid"]
                assert math.isclose(edit["after"]["mass_solar"]/edit["before"]["mass_solar"], .1)
                assert math.isclose(edit["after"]["volume_km3"]/edit["before"]["volume_km3"], .1)
                ans["tool_calls"] = [call(5, "preview_orbits", {"name": "地球", "reference_name": "太阳", "duration_days": 1})]
            else:
                assert len(outcomes) == 5
                preview = outcomes[-1]
                assert preview["complete"] and math.isclose(preview["calculated_days"], 1)
                assert preview["target_survives"] and preview["final_distance_au"] > 0
                received.append((outcomes[1]["object"]["mass_solar"], outcomes[2]["object"]["radius_km"], preview["calculated_days"]))
                ans["content"] = "本机夹具已核对太阳体积、质量和预演实际天数。"
            body = json.dumps({"choices": [{"message": ans}]}, ensure_ascii=False).encode()
            code = 200
        except (AssertionError, KeyError, TypeError, ValueError) as err:
            errors.append(type(err).__name__)
            body = b"fixture assertion failed"
            code = 422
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
            port = server.server_address[1]
            subprocess.run([engine, "--headless", "--path", str(ROOT), "--script",
                            "res://tests/sandbox_router_test.gd", "--", "--data-dir=" + folder,
                            "--sandbox-http-port=" + str(port)], check=True, timeout=30)
        finally:
            server.shutdown()
    if errors or len(received) != 1:
        raise RuntimeError("local fixture did not validate the 4 HTTP rounds")
    print("PASS localhost: fixture verified 4 HTTP rounds / 5 real solar tool calls, no auth header")


if __name__ == "__main__":
    main()
