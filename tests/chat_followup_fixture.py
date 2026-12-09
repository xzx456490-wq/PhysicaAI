"""Runs the actual native Godot chat against a loopback, credential-free model fixture."""
import sys, json, os, tempfile, subprocess, threading, math
from pathlib import Path
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
root=Path(__file__).resolve().parents[1]
counts={}; problems=[]
class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):pass
    def do_POST(self):
        try:
            assert not self.headers.get("Authorization")
            q=json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert q["model"]=="loopback-only" and q["stream"] is False
            counts[self.path]=counts.get(self.path,0)+1
            results=[json.loads(m["content"]) for m in q["messages"] if m["role"]=="tool"]
            if self.path=="/context":
                instruction=q["messages"][0]["content"]
                hints=json.loads(instruction.split("个缺项：",1)[1])
                assert hints["view"]["objects"][0]["name"]=="木星" and hints["topic"]["objects"][0]["name"]=="木星"
                assert "/聚焦" not in json.dumps(hints,ensure_ascii=False)
                reply={"content":"CTX_OK"}
            elif self.path in ["/complete","/partial","/wrong-body","/two-explicit","/two-same","/two-half"]:
                if results:
                    assert len(results)==1 and bool(results[0]["ok"])==(self.path in ["/complete","/two-explicit","/two-same"]), results
                    reply={"content":"检测完成"}
                else:
                    edits=[{"tool":"modify_property","arguments":{"name":"火星","property":"mass","value":0.000003}}]
                    if self.path!="/partial":
                        scene=json.loads(q["messages"][0]["content"].split("当前现场：",1)[1].split("\n",1)[0])
                        bodies={b["name"]: b["position_au"] for b in scene["objects"]}
                        v=[a-b for a,b in zip(bodies["火星"],bodies["太阳"])]
                        dest=[a+1.7*x/math.hypot(*v) for a,x in zip(bodies["太阳"],v)]
                        edits.append({"tool":"modify_property","arguments":{"name":"地球" if self.path=="/wrong-body" else "火星","property":"position","value":dest}})
                    if self.path in ["/two-explicit","/two-half"]:edits[0]["arguments"]["name"]="地球"
                    if self.path=="/two-half":edits=edits[1:]
                    if self.path=="/two-same":
                        v=[a-b for a,b in zip(bodies["地球"],bodies["太阳"])]
                        dest=[a+1.4*x/math.hypot(*v) for a,x in zip(bodies["太阳"],v)]
                        edits[0]={"tool":"modify_property","arguments":{"name":"地球","property":"position","value":dest}}
                    reply={"content":None,"tool_calls":[{"id":"group","type":"function","function":{"name":"apply_scene_edits","arguments":json.dumps({"edits":edits},ensure_ascii=False)}}]}
            elif self.path=="/hyp-lie":reply={"content":"我已经把虚构小天体移动到了那里。"}
            elif self.path=="/lie":reply={"content":"已经修改，虚构数值12745 AU。"}
            elif self.path in ("/edit","/hyp") and not results:
                reply={"content":None,"tool_calls":[{"id":"one","type":"function","function":{"name":"modify_property","arguments":json.dumps({"name":"火星","property":"position","value":[2.,0.,0.]},ensure_ascii=False)}}]}
            else:
                assert (results[0]["ok"] is True) == (self.path=="/edit")
                reply={"content":"READ_ONLY_OK" if self.path=="/hyp" else "已修改。"}
            data=json.dumps({"choices":[{"message":reply}]}).encode()
            self.send_response(200);self.send_header("Content-Type","application/json"); self.send_header("Content-Length",str(len(data)));self.end_headers();self.wfile.write(data)
        except Exception as exc:
            problems.append(repr(exc));self.send_error(400)
with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server,tempfile.TemporaryDirectory() as tmp:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    native="--native" in sys.argv
    opts=["--audio-driver","Dummy","--resolution","960x600"] if native else ["--headless"]
    args=[os.environ.get("GODOT_BIN","godot"),"--path",str(root),*opts,"--script","res://tests/solar_chat_followup_test.gd","--","--data-dir="+tmp,f"--chat-fixture=http://127.0.0.1:{server.server_port}"]
    p=subprocess.run(args,timeout=110,capture_output=True,text=True)
    print(p.stdout,p.stderr,sep="");print("loopback counts:",counts,"errors:",problems)
    sys.exit(1 if p.returncode or problems or "SCRIPT ERROR" in p.stderr or counts!={"/context":1,"/edit":2,"/lie":1,"/hyp":2,"/hyp-lie":1,"/complete":2,"/partial":2,"/wrong-body":2,"/two-explicit":2,"/two-same":2,"/two-half":2} else 0)
