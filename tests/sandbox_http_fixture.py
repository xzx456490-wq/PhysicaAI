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
requests = {}
errors = []


def call(i, name, args):
    return {"id": str(i), "type": "function", "function": {"name": name, "arguments": json.dumps(args, ensure_ascii=False)}}


def preview_reply(path, results, messages):
    assert messages[0]["role"] == "system"
    assert "场景t的单位是年" in messages[0]["content"]
    assert "未经同意选取更短时长" in messages[0]["content"]
    args = {"name": "地球", "reference_name": "太阳"}
    answer = {"role": "assistant", "content": None}
    if not results:
        answer["tool_calls"] = [call(10, "get_experiment_data", {})]
    elif len(results) == 1:
        data = results[0]["data"]
        assert results[0]["ok"] and data["time_unit"] == "year"
        assert math.isclose(data["time"], 90.15) and data["retained_samples"] == 2
        answer["tool_calls"] = [call(11, "preview_orbits", {**args, "duration_days": 3652.5})]
        if path == "/retry-mixed":
            answer["tool_calls"].append(call(21, "preview_orbits", {**args, "duration_days": 1}))
    elif len(results) == (3 if path == "/retry-mixed" else 2):
        rejected = results[1]
        assert not rejected["ok"] and rejected["code"] == "preview_duration_out_of_range"
        assert rejected["minimum_days"] == .001 and rejected["maximum_days"] == 365.25
        assert "不会自动缩短" in rejected["error"]
        answer["tool_calls"] = [call(12, "preview_orbits", {**args, "duration_days": 30 if path == "/retry-corrected" else 3652.5})]
        if path == "/retry-mixed":
            assert results[2]["ok"] and math.isclose(results[2]["calculated_days"], 1)
            answer["tool_calls"].insert(0, call(22, "preview_orbits", {**args, "duration_days": 2}))
    else:
        # The repeated-invalid case must never make this fourth HTTP request.
        assert path == "/retry-corrected" and len(results) == 3
        preview = results[-1]
        assert preview["ok"] and preview["complete"] and preview["time_unit"] == "day"
        assert math.isclose(preview["scene_start_year"], 90.15)
        assert math.isclose(preview["requested_days"], 30.) and math.isclose(preview["calculated_days"], 30.)
        assert preview["target_survives"] and preview["final_distance_au"] > 0
        answer["content"] = "本机夹具已核对实际预演 30 天，没有推进现场时间。"
    return answer


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        try:
            assert self.path in ("/fixture", "/retry-loop", "/retry-corrected", "/retry-mixed")
            assert "Authorization" not in self.headers
            requests[self.path] = requests.get(self.path, 0) + 1
            p = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert p["model"] == "local-solar-fixture"
            tools = {t["function"]["name"]: t["function"]["parameters"] for t in p["tools"]}
            assert {"list_objects", "spawn_object", "modify_property", "preview_orbits"} <= tools.keys()
            schema = tools["preview_orbits"]["properties"]["duration_days"]
            assert schema["minimum"] == .001 and schema["maximum"] == 365.25
            outcomes = [json.loads(m["content"]) for m in p["messages"] if m["role"] == "tool"]
            ans = self.sandbox_reply(outcomes) if self.path == "/fixture" else preview_reply(self.path, outcomes, p["messages"])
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

    @staticmethod
    def sandbox_reply(outcomes):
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
        return ans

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
    if errors or len(received) != 1 or requests != {"/fixture": 4, "/retry-loop": 3, "/retry-corrected": 4, "/retry-mixed": 3}:
        raise RuntimeError(f"local fixture did not validate all round trips: {requests} / {errors}")
    print("PASS localhost: verified normal physics tools, bounded invalid retries, and valid correction; no auth header")


if __name__ == "__main__":
    main()
