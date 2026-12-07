#!/usr/bin/env python3
"""A real localhost HTTP protocol fixture, not an LLM and never a paid request."""
import http.server,json,pathlib,subprocess,threading,time,sys
ROOT=pathlib.Path(__file__).resolve().parents[1]
observations=[]
def call(i,name,args):
 return {'id':str(i),'type':'function','function':{'name':name,'arguments':json.dumps(args)}}
class Fixture(http.server.BaseHTTPRequestHandler):
 def log_message(self,*args): pass
 def do_POST(self):
  payload=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
  messages=payload.get('messages',[])
  tool_results=[json.loads(m['content']) for m in messages if m['role']=='tool']
  observations.append({'case':self.path,'roles':[m['role'] for m in messages],'tool_count':len(tool_results),'declared_tools':len(payload.get('tools',[])),'all_tool_results_ok':all(r.get('ok') for r in tool_results)})
  answer={'role':'assistant','content':None}
  code=200
  if self.path=='/success':
   if not tool_results:
    answer['tool_calls']=[call(1,'create_experiment',{'mode':'rigid'}),call(2,'set_gravity',{'value':1.62}),call(3,'spawn_object',{'position':[0,6,0],'velocity':[1,0,0],'mass':2,'radius':0.35})]
   elif len(tool_results)==3:
    answer['tool_calls']=[call(4,'get_experiment_data',{})]
   else:
    data=tool_results[-1]['data']; answer['content']=f'本地协议测试完成：实测重力实验为{data["mode"]}，保留样本{data["retained_samples"]}。'
  elif self.path=='/comparison':
   if not tool_results:
    answer['tool_calls']=[call(1,'create_experiment',{'mode':'lorenz'}),call(2,'set_paused',{'paused':True}),call(3,'compare_experiments',{'duration':0.08,'perturbation':0.001})]
   else:
    comp=tool_results[-1]
    timeline=comp.get('timeline',[])
    valid=(len(tool_results)==3 and all(r.get('ok') for r in tool_results)
           and len(timeline)==11 and timeline[0].get('elapsed')==0
           and abs(timeline[-1].get('elapsed',0)-0.08)<1e-10
           and timeline[-1].get('distance')==comp.get('final_position_difference')
           and comp.get('peak_position_difference',-1)>=comp.get('final_position_difference',0)
           and comp.get('distance_unit')=='无量纲')
    answer['content']='本地夹具确认收到真实对照时间序列。' if valid else '本地夹具未收到完整对照时间序列。'
  elif self.path=='/reasoning':
   previous=[m.get('reasoning_content') for m in messages if m.get('role')=='assistant']
   tokens=['fixture-private-continuation-A｜校验\n下一行','fixture-private-continuation-B \n🧪']
   count=len(tool_results)
   if count>2 or previous!=tokens[:count] or not all(r.get('ok') for r in tool_results):
    code=422
   elif count<2:
    answer['reasoning_content']=tokens[count]
    answer['tool_calls']=[call(count+1,('get_scene_state','get_experiment_data')[count],{})]
   else:
    answer['tool_calls']=None
    answer['content']='本地协议夹具确认两轮续传及真实工具结果。'
  elif self.path=='/undo-tool-change':
   if not tool_results: answer['tool_calls']=[call(1,'set_gravity',{'value':2.34})]
   elif len(tool_results)==1 and tool_results[0].get('ok') and abs(tool_results[0].get('gravity',0)-2.34)<1e-9:
    answer['content']='本地夹具确认重力改动已执行。'
   else: code=422
  elif self.path=='/invalid_arguments':
   if not tool_results: answer['tool_calls']=[call(1,'set_gravity',{'value':'NaN'})]
   else: answer['content']='参数被实际校验拒绝：'+str(tool_results[-1].get('error'))
  elif self.path=='/malformed': answer['tool_calls']=[{'id':'x','function':{'name':42,'arguments':'{}'}}]
  elif self.path=='/duplicate': answer['tool_calls']=[call('same','set_paused',{'paused':True}),call('same','set_paused',{'paused':False})]
  elif self.path=='/too_many': answer['tool_calls']=[call(i,'get_scene_state',{}) for i in range(13)]
  elif self.path=='/loop': answer['tool_calls']=[call(len(tool_results),'get_experiment_data',{})]
  elif self.path=='/http_error': code=401
  elif self.path=='/slow':
   time.sleep(0.8); answer['content']='delayed'
  else: answer['content']='fixture'
  body=b'{broken' if self.path=='/bad_json' else json.dumps({'choices':[{'message':answer}]}).encode()
  self.send_response(code);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(body)));self.end_headers()
  try:self.wfile.write(body)
  except (BrokenPipeError,ConnectionResetError):pass
server=http.server.ThreadingHTTPServer(('127.0.0.1',18765),Fixture)
threading.Thread(target=server.serve_forever,daemon=True).start()
from dev import find_godot
engine=find_godot()
command=[str(engine),'--headless','--path',str(ROOT),'--script','tests/api_tests.gd','--','--data-dir=res://records/api-user']
run=subprocess.run(command,capture_output=True,text=True,timeout=60)
server.shutdown()
(ROOT/'records/api-protocol-observations.json').write_text(json.dumps(observations,ensure_ascii=False,indent=2))
(ROOT/'records/api-tests.log').write_text(run.stdout+run.stderr)
print(run.stdout,run.stderr,sep='')
sys.exit(run.returncode)
