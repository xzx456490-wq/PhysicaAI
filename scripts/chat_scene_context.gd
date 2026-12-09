extends RefCounted
## Session-only discourse slots, not an archive. Never retain raw prompts, model prose,
## keys, coordinates, or transcript text. A UID must still exist in this very scene.
const AI = preload("res://scripts/ai_client.gd")
var topic:Dictionary = {}
var last_edit:Dictionary = {}
var pending:Dictionary = {}
var turns:=0
var au:=RegEx.new()
var bare_au:=RegEx.new()
var quantities:=RegEx.new()
var action:=RegEx.new()
var compound_props:Array=[]
var compound_targets:Array=[]
const LABELS:={"position":"轨道距离","physical_radius":"自身半径","mass":"质量","velocity":"速度","volume_factor":"体积","semimajor":"半长轴","diameter":"直径","period":"周期","eccentricity":"偏心率","inclination":"倾角","density":"密度","temperature":"温度"}

func _init():
	bare_au.compile("(?i)^[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:e[+-]?[0-9]+)?\\s*(?:au|天文单位)[。！!？?]?$")
	quantities.compile("[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
	action.compile("修改|改变|改成|改为|改到|改至|设置|设为|设成|调整|调为|调到|移到|挪到|放到|变成|变为")
	au.compile("^(.*?)(?:改成|改为|改到|改至|设置成|设置为|设为|设成|调整到|调整为|调为|调到|移到|挪到|放到|变成|变为)\\s*([+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?)\\s*(?:[aA][uU]|天文单位)(?:吧|就好|就行)?[。！! ]*$")
func clear():
	topic={};last_edit={};pending={};compound_props=[];compound_targets=[];turns=0

func tick():
	compound_props=[];compound_targets=[]
	turns+=1
	if turns-int(topic.get("turn",turns))>3: topic={}
	if turns-int(last_edit.get("turn",turns))>4: last_edit={}
	if turns-int(pending.get("turn",turns))>1: pending={}

func uid_body(app,uid:int)->Dictionary:
	for b in app.sim.bodies:
		if int(b.get("uid",-1))==uid: return b
	return {}

func catalog(app)->Array:
	var rows:Array=app.sim.bodies.duplicate()
	rows.sort_custom(func(a,b): return str(a.name).length()>str(b.name).length())
	return rows

func exact_body(app,label:String)->Dictionary:
	var match_body:Dictionary={}
	for b in app.sim.bodies:
		if str(b.name)==label:
			if not match_body.is_empty(): return {}
			match_body=b
	return match_body

func view_ids(app)->Array:
	var ids:Array=[]
	for slot in [app.lab.selected_id,app.lab.focus_id]:
		if slot>=0 and slot<app.sim.bodies.size():
			var uid:int=app.sim.bodies[slot].uid
			if uid not in ids: ids.append(uid)
	return ids

func changed_view(uid:int):
	if uid<0:return
	if topic.get("ids",[])==[uid]:topic.turn=turns
	else:topic={"ids":[uid],"prop":"","turn":turns}
	pending={}

func successful(app,tool:String,r:Dictionary):
	if not r.get("ok",false): return
	if tool=="apply_scene_edits":
		if not r.get("changed",false): return
		var ids:Array=[]
		var prop: String=""
		for op in r.get("operations",[]):
			if op.has("property") and op.get("before",{})==op.get("after",{}): continue
			var id_:int=op.get("uid",-1)
			if id_>=0 and id_ not in ids: ids.append(id_)
			var p:String=op.get("property","")
			prop=p if prop.is_empty() or prop==p else "mixed"
		if not ids.is_empty(): last_edit={"ids":ids,"prop":prop,"turn":turns};topic=last_edit.duplicate(true)
	elif tool in ["modify_property","spawn_object","remove_object"] and r.has("uid"):
		if tool=="modify_property" and r.get("before",{})==r.get("after",{}): return
		var ref:int=topic.get("ref",-1) if topic.get("ids",[])==[r.uid] and r.get("property","")=="position" else -1
		last_edit={"ids":[int(r.uid)],"prop":r.get("property",""),"turn":turns,"ref":ref};topic=last_edit.duplicate(true)
	elif tool=="focus_object" and r.has("uid"): changed_view(int(r.uid))
	elif tool=="focus_pair":
		var pair:Vector2i=app.lab.pair_uids
		topic={"ids":[pair.x,pair.y],"prop":"","turn":turns};pending={}

# Collect all properties, never use keyword priority as evidence of intent.
# Strip composite terms before considering a bare 半径/轨道 so 轨道半径 means
# center distance, whereas “自身半径和轨道半径” remains two separate properties.
static func properties(marked:String)->Array:
	var rest:=marked
	var found:Array=[]
	for row in [
		["period",["轨道的周期","轨道周期","公转周期","自转周期","周期"]],
		["eccentricity",["轨道的偏心率","轨道偏心率","偏心率","离心率"]],
		["inclination",["轨道的倾角","轨道倾角","倾角","倾斜角"]],
		["density",["密度"]],["temperature",["温度"]],
		["semimajor",["轨道的半长轴","轨道半长轴","半长轴"]],
		["position",["轨道的半径","轨道半径","公转半径","日心距离","日心距","中心距","轨道距离","轨道","距离","位置","间距","相距"]],
		["physical_radius",["自身的半径","自身半径","物理半径","天体半径","半径","大小"]],
		["diameter",["直径"]],["velocity",["速度"]],["volume_factor",["体积"]],["mass",["质量"]]]:
		for token in row[1]:
			if token in rest:
				if row[0] not in found:found.append(row[0])
				rest=rest.replace(token,"")
	return found

# Bodies were already replaced with opaque tokens; do not count digits in their UID.
static func collective(t:String)->bool:
	for token in ["这两颗","这两个","这几颗","上述两","这两者","两颗行星","这两颗星","两者","二者","它们","他们","她们","所有天体","所有行星","所有星","每颗","各颗","各自","分别","共同","这几个","这些行星","这些星","上述天体"]:
		if token in t:return true
	return false

func block_group(app,ids:Array):
	# This is not a pending single-target edit: naming just ONE member later
	# must not apply one part of a rejected shared command.
	pending={};topic={"ids":ids.duplicate(),"blocked_group":true,"turn":turns};last_edit={}
	app.log_message("Physica","现场未改。能按每颗天体分写一条完整的“名称、属性、数值和单位”吗？也可用 /批量修改 一起执行。")

func complete_clauses(app,info:Dictionary,explicit_owners:=false)->bool:
	var props:Array=info.props
	var names:=RegEx.new();names.compile("@([0-9]+);")
	var refs:=RegEx.new();refs.compile("@([0-9]+)~")
	var clauses:=names.sub(info.marked,"@$1~",true)
	for sep in ["，",",","；",";","然后","同时","并且","再把","并把","并将"]:
		clauses=clauses.replace(sep,"|")
	var assigned:Array=[]
	var bindings:Array=[]
	var last_uid: int=-1
	for part in clauses.split("|",false):
		var tags:=properties(part)
		if tags.size()!=1 or action.search_all(part).size()!=1:return false
		var cleaned:=part
		var verb:=action.search(cleaned)
		if verb==null:return false
		var value:=cleaned.substr(verb.get_end())
		if quantities.search_all(value).size()!=1:return false
		# Only unambiguously dimensioned clauses are delegated as an atomic group.
		var ok:=false
		match tags[0]:
			"mass":ok="M☉" in value or "M⊕" in value or "太阳质量" in value or "地球质量" in value or "千克" in value or "kg" in value.to_lower()
			"position","physical_radius","diameter","semimajor":ok=("au" in value.to_lower() or "天文单位" in value or "公里" in value or "千米" in value or "km" in value.to_lower()) and not ("/" in value)
			"velocity":ok="每秒" in value or "/秒" in value or "/s" in value or "AU/年" in value
			"volume_factor":ok="倍" in value or "立方" in value
		if not ok:return false
		var owners:Array=[]
		for hit in refs.search_all(cleaned.left(verb.get_start())):
			var uid:=int(hit.get_string(1))
			if not explicit_owners and uid==int(info.ref):continue
			if uid not in owners:owners.append(uid)
		if explicit_owners and owners.size()!=1:return false
		if owners.is_empty() and last_uid>=0:owners=[last_uid]
		if owners.is_empty():owners=info.ids if not info.ids.is_empty() else topic.get("ids",last_edit.get("ids",view_ids(app)))
		# A compound edit may never be transport-validated against an arbitrary body.
		if owners.size()!=1 or uid_body(app,int(owners[0])).is_empty():return false
		last_uid=int(owners[0])
		bindings.append({"uid":last_uid,"prop":tags[0]})
		if tags[0] not in assigned:assigned.append(tags[0])
	var named:Array=[]
	for binding in bindings:
		if binding.uid not in named:named.append(binding.uid)
	if explicit_owners:
		for uid in info.ids:
			if uid not in named:return false
	var ok:bool=bindings.size()>=2 and assigned.size()==props.size()
	if ok:compound_targets=bindings
	return ok

func syntax(app,text:String)->Dictionary:
	# Mark complete scene names longest first; never embed them as regexp syntax.
	# A reference is recognized by grammar, never just by the order of two names.
	var source:=text.replace(" ","").strip_edges()
	var marked:=""
	var ids:Array=[]
	var names:=catalog(app)
	var offset:=0
	while offset<source.length():
		# Units such as 0.0003太阳质量 refer to a mass, not another scene object.
		if offset>0 and source[offset-1] in "0123456789.":
			if source.substr(offset,4) in ["太阳质量","地球质量"]:
				marked+="M☉" if source.substr(offset,2)=="太阳" else "M⊕"
				offset+=4; continue
		var found:=false
		for b in names:
			var name_:String=b.name
			if name_.is_empty() or source.substr(offset,name_.length())!=name_:continue
			marked+="@%d;"%int(b.uid)
			if b.uid not in ids:ids.append(int(b.uid))
			offset+=name_.length();found=true;break
		if not found:
			var c:=source[offset]
			marked+="？" if c=="@" else c
			offset+=1
	var ref_uid: int=-1
	for uid in ids:
		var t:="@%d;"%uid
		for prefix in ["相对于","相对","以","到","距","距离","离","绕","围绕","靠近","接近","距离参考体","参考体是"]:
			if marked.contains(prefix+t):ref_uid=uid
		# “地球离月球…” vs “离地球的月球…” distinguished by explicit marker.
	var targets:Array=ids.duplicate()
	if ref_uid>=0 and marked.count("@%d;"%ref_uid)==1: targets.erase(ref_uid)
	var between:bool=ref_uid<0 and targets.size()==2 and ("之间" in marked or "间距" in marked or "相距" in marked or ("的距离" in marked and ("和" in marked or "与" in marked)))
	var props:=properties(marked)
	if (between or ref_uid>=0) and props.is_empty():props.append("position")
	var p:String="mixed" if props.size()>1 else (str(props[0]) if props.size()==1 else "")
	return {"ids":targets,"ref":ref_uid,"prop":p,"props":props,"between":targets.duplicate() if between else [],"marked":marked}

func observe(app,text:String):
	if text.begins_with("/") or text.length()>220: return
	var info:=syntax(app,text)
	if not info.ids.is_empty() or int(info.ref)>=0 or not str(info.prop).is_empty():
		info.erase("marked");info.turn=turns
		if info.ids.is_empty() and not topic.is_empty(): info.ids=topic.get("ids",[]).duplicate()
		topic=info

func brief(app)->Dictionary:
	# Include only live structured facts, never copy account configuration, user prose,
	# model prose or coordinates from a previous turn.
	var result:Dictionary={}
	for k in ["topic","last_edit","view"]:
		var entry:Dictionary=topic if k=="topic" else (last_edit if k=="last_edit" else {"ids":view_ids(app)})
		var rows:Array=[]
		for id_ in entry.get("ids",[]):
			var b:=uid_body(app,id_)
			if not b.is_empty(): rows.append({"uid":b.uid,"name":b.name})
		if not rows.is_empty():
			result[k]={"objects":rows,"property":entry.get("prop","")}
			var ref:=uid_body(app,int(entry.get("ref",-1)))
			if not ref.is_empty():result[k]["reference"]={"uid":ref.uid,"name":ref.name}
	return result

func ask(app,slot:String,context:Dictionary,text:String):
	pending=context.duplicate(true)
	pending.merge({"slot":slot,"turn":turns},true)
	app.log_message("Physica",text)

func resolve(app,ed:Dictionary):
	var ids:Array=ed.ids
	var target:Dictionary=uid_body(app,int(ids[0])) if ids.size()==1 else {}
	if target.is_empty():
		var candidates:PackedStringArray=[]
		for id_ in ids:
			var b:=uid_body(app,id_)
			if not b.is_empty():candidates.append(str(b.name))
		var q:="要修改哪颗天体？"
		if candidates.size()>1:q="要修改哪颗天体："+ "、".join(candidates)+"？"
		elif ids.size()==1:q="原先的目标已不在现场。现在要修改哪颗天体？"
		ask(app,"target",ed,q);return
	var p:String=ed.get("prop","")
	if p=="":p="position"
	if p=="mixed":
		var labels:PackedStringArray=[]
		for prop in ed.get("props",[]):
			if LABELS.has(prop):labels.append(LABELS[prop])
		var which: String="、".join(labels) if not labels.is_empty() else "多个属性"
		ask(app,"property",ed,"提到了%s，但只有一个长度。这个 AU 数值要用在哪一项？如需同时改，请分别给数值和单位。"%which);return
	if p not in ["position","physical_radius","radius_km"]:
		var label:String=LABELS.get(p,p)
		if p=="diameter":
			var half:float=float(ed.value)*0.5
			ed.prop="physical_radius";ed.value=half
			ask(app,"diameter",ed,"这个直径等于 %s AU 的自身半径。要按直径修改%s吗？"%[String.num(half,12),target.name]);return
		ask(app,"property",ed,"现场未改：不能把一个 AU 长度直接当%s。若要改%s的长度，指轨道距离还是自身半径？"%[label,target.name]);return
	var val:float=ed.value
	if not is_finite(val) or val<=0.0:
		app.log_message("Physica","长度必须是正的有限数，现场未改变。");return
	var args={"uid":target.uid,"property":"physical_radius","value":val}
	var anchor:Dictionary={}
	if p=="position":
		var ref_id:int=ed.get("ref",-1)
		anchor=uid_body(app,ref_id) if ref_id>=0 else exact_body(app,"太阳")
		if anchor.is_empty() or int(anchor.uid)==int(target.uid):
			ask(app,"reference",ed,"以哪颗其他天体为距离参考？");return
		var delta:Array=[];var len2:=0.0
		for i in 3:
			var d:float=target.p[i]-anchor.p[i];delta.append(d);len2+=d*d
		if len2<=1e-24:
			app.log_message("Physica","两颗天体中心重合，没有可沿用的方向；现场未改变。");return
		var pos:Array=[]
		var dist:=sqrt(len2)
		for i in 3:pos.append(anchor.p[i]+val*float(delta[i])/dist)
		args={"uid":target.uid,"property":"position","value":pos}
	var result:Dictionary=app.run_tool("modify_property",args,false)
	pending={}
	if not result.get("ok",false):
		app.log_message("Physica","未修改："+str(result.get("error","参数无效")));return
	var actual:=uid_body(app,int(target.uid))
	if actual.is_empty(): return
	ed.prop=p;ed.ids=[target.uid];ed.turn=turns
	if not anchor.is_empty():ed.ref=anchor.uid
	topic=ed.duplicate(true)
	if result.before!=result.after:last_edit=topic.duplicate(true)
	var detail:String
	if p=="position":
		var measured:float=app.sim.distance64(actual.p,anchor.p)
		detail="%s距%s的当前中心距离为 %s AU，沿原方向，速度未改；这不是保证形成圆轨道。"%[actual.name,anchor.name,String.num(measured,9)]
	else:detail="%s的物理半径为 %s AU，质量按原密度联动。"%[actual.name,String.num(float(actual.physical_radius),9)]
	app.log_message("Physica",("已修改：" +detail+" 可用 /撤销。") if result.before!=result.after else ("已经是该值，未产生新修改："+detail))

func try_followup(app,text:String)->bool:
	# Existing local clarification slots ask for a target, a property, a reference
	# or explicit confirmation, never a number. A bare length is not a write.
	if bare_au.search(text.strip_edges())!=null:
		pending={}
		app.log_message("Physica","现场未改。你想用这个长度做什么？")
		return true
	if text.length()>220:
		pending={}
		if not AI.read_only_request(text) and ("au" in text.to_lower() or "天文单位" in text) and action.search(text)!=null:
			block_group(app,[]);return true
		return false
	if AI.read_only_request(text) or text.ends_with("?") or text.ends_with("？"):
		pending={};return false
	if not pending.is_empty():
		var ed:=pending.duplicate(true);pending={}
		var answer:=text.strip_edges().rstrip("。！! ")
		var body:=exact_body(app,answer)
		if ed.slot in ["target","reference"] and not body.is_empty():
			if ed.slot=="target":
				var pair:Array=ed.get("between",[])
				if pair.size()==2:
					if body.uid not in pair:
						ask(app,"target",ed,"你要移动原先两颗中的哪一颗？")
						return true
					ed.ref=pair[1] if body.uid==pair[0] else pair[0]
				ed.ids=[body.uid]
			else:ed.ref=body.uid
			resolve(app,ed);return true
		if ed.slot=="diameter" and answer in ["是","是的","对","对的","按直径","按直径改","按直径修改"]:
			resolve(app,ed);return true
		if ed.slot=="property" and answer in ["质量","速度","体积","周期","偏心率","倾角","密度","两项","两项都改","都改"]:
			app.log_message("Physica","现场未改。请给所选属性对应的数值和单位；AU 不能作为质量、速度或角度。")
			return true
		if ed.slot=="property" and answer in ["距离","轨道距离","物理半径","自身半径","半径"]:
			ed.prop="position" if "距离" in answer else "physical_radius"
			resolve(app,ed);return true
	var m:=au.search(text)
	var all:=syntax(app,text)
	var is_request:bool=action.search(text)!=null and ("au" in text.to_lower() or "天文单位" in text)
	var shared:bool=collective(all.marked)
	var several:bool=all.ids.size()>1
	if several or (all.ids.is_empty() and topic.get("ids",[]).size()>1):
		shared=shared or "都" in all.marked or "均" in all.marked or "各" in all.marked
	var pair_question:bool=not all.between.is_empty() and not shared and all.prop=="position" and action.search_all(text).size()==1
	# The only supported multi-owner grammar is complete, explicitly named
	# clauses. Conjunctions in the SUBJECT are never clause boundaries.
	if is_request and (shared or (several and not pair_question) or (topic.get("blocked_group",false) and all.ids.is_empty())):
		if not shared and several and not ("或" in all.marked or "要么" in all.marked) and complete_clauses(app,all,true):
			compound_props=all.props.duplicate()
			return false
		block_group(app,all.ids);return true
	var mixed:bool=all.prop=="mixed" and is_request
	if mixed and ("或" in all.marked or "要么" in all.marked) and quantities.search_all(text).size()>1:
		app.log_message("Physica","这些是备选修改，尚未执行。请指明要采用哪一项及其数值。");return true
	if mixed and complete_clauses(app,all):
		compound_props=all.props.duplicate()
		return false
	if mixed:
		# Intercept even when fillers (“一起/都/两个都”) or unrecognized grammar
		# would otherwise hand a partial edit to the model.
		var amount:=RegEx.new()
		amount.compile("(?i)([+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:e[+-]?[0-9]+)?)\\s*(?:au|天文单位)")
		var vals:=amount.search_all(text)
		var ids:Array=all.ids
		if ids.is_empty():ids=topic.get("ids",last_edit.get("ids",view_ids(app))).duplicate()
		if vals.size()!=1:
			app.log_message("Physica","现场未改。请分别给每个要改的属性及对应数值、单位。");return true
		resolve(app,{"value":float(vals[0].get_string(1)),"ids":ids,"prop":"mixed","props":all.props,"ref":all.ref,"between":all.between})
		return true
	if m==null:return false
	var info:=syntax(app,m.get_string(1))
	if info.prop in ["diameter","semimajor","period","eccentricity","inclination","density","temperature","mass","velocity","volume_factor"]:
		# Reject a sole unsupported term before permissive free-language fallback
		# as well; unsupported syntax must not give a configured model write access.
		var ids:Array=info.ids
		if ids.is_empty():ids=topic.get("ids",last_edit.get("ids",view_ids(app))).duplicate()
		resolve(app,{"value":float(m.get_string(2)),"ids":ids,"prop":info.prop,"ref":info.ref,"between":info.between})
		return true
	# Recognize a complete narrow instruction only. Never silently discard an
	# additional body, second edit, direction, axis, unit, or unsupported qualifier.
	var grammar:String=info.marked
	for id_ in info.ids:grammar=grammar.replace("@%d;"%id_,"")
	if info.ref>=0:grammar=grammar.replace("@%d;"%int(info.ref),"")
	for word in ["请你","你就","当前","实际","直接","帮我","请","你","就","再","把","将","它","这个","这颗","该天体","的","到","距离","相对于","相对","距","离","围绕","绕","轨道","位置","物理半径","自身半径","半长轴","半径","质量","速度","体积","和","与","或","、","之间","间距","相距"]:
		grammar=grammar.replace(word,"")
	if not grammar.is_empty():
		# An explicit name that is not in the live scene must never fall back
		# to an old focus or to a model guessing the nearest-sounding name.
		if (info.marked.begins_with("把") or info.marked.begins_with("将")) and not ("，" in grammar or "," in grammar or "；" in grammar or "并" in grammar or "同时" in grammar):
			if info.ids.is_empty():
				ask(app,"target",{"value":float(m.get_string(2)),"ids":[],"prop":info.prop,"ref":info.ref},"当前现场没有匹配到这个目标。要修改哪颗已有天体？")
				return true
			if info.ids.size()==1 and info.ref<0 and ("到" in info.marked or "离" in info.marked or "绕" in info.marked):
				ask(app,"reference",{"value":float(m.get_string(2)),"ids":info.ids,"prop":"position","ref":-1},"没有匹配到所指的参考体。要相对于哪颗已有天体？")
				return true
		return false
	var ed:Dictionary={"value":float(m.get_string(2)),"ids":info.ids,"prop":info.prop,"ref":info.ref}
	var ctx:Dictionary=topic if not topic.is_empty() else last_edit
	ed.between=info.between
	if ed.ids.is_empty():
		ed.ids=ctx.get("ids",[]).duplicate()
		ed.between=ctx.get("between",[]).duplicate()
	if ed.ids.is_empty():ed.ids=view_ids(app)
	if str(ed.prop).is_empty() and (info.ids.is_empty() or ed.ids==ctx.get("ids",[])):
		ed.prop=ctx.get("prop","")
		ed.props=ctx.get("props",[]).duplicate()
	if int(ed.ref)<0 and (info.ids.is_empty() or ed.ids==ctx.get("ids",[])):ed.ref=ctx.get("ref",-1)
	resolve(app,ed)
	return true
