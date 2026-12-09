extends RefCounted
## First contact of opaque, on-screen discs. Coordinates/radii are in the SAME
## viewport pixels. No AU, depth, distance band, camera mode or focus selection.
## Include every living UID on every call, even if visible=false. Bodies not in
## the supplied array have been removed. Black holes use independent 3-D rules.
var _last_live:Dictionary={}
var _ready_state:=false
var _overlap:Dictionary={}
var _satellites:Dictionary={}
var _edited:Dictionary={}

# Call only for unresolved *still-live* simultaneous pairs. Their preceding
# geometry is stale after a remnant changed radius and barycentre.
func rearm_pair(a:int,b:int)->void:
	_overlap["%d:%d"%[mini(a,b),maxi(a,b)]]=false

func reset() -> void:
	_last_live.clear()
	_ready_state=false
	_overlap.clear()
	_satellites.clear()
	_edited.clear()

# Private in-memory undo/replay checkpoint; a plain save starts with a freshly
# observed, disarmed baseline rather than persisting viewport-dependent pixels.
func snapshot()->Dictionary:
	return {"ready":_ready_state,"pairs":_overlap.duplicate(),"rest":_satellites.duplicate(),"edited":_edited.duplicate()}

func restore(state:Dictionary)->void:
	reset()
	if not state.get("pairs") is Dictionary or not state.get("rest") is Dictionary or not state.get("edited") is Dictionary:return
	_ready_state=state.get("ready",false)==true
	_overlap=state.pairs.duplicate()
	_satellites=state.rest.duplicate()
	_edited=state.edited.duplicate()

static func _valid(d:Dictionary,awake_satellite:bool)->bool:
	var p=d.get("center")
	var r=d.get("radius")
	return (d.get("visible",true)==true or (awake_satellite and d.get("satellite_visible",false)==true)) and p is Vector2 and p.is_finite() and (r is int or r is float) and is_finite(float(r)) and r>0.

# Contact is visible only if BOTH discs contain a common point in the
# viewport. Two independently visible slivers can have their entire lens offscreen.
static func _lens_in_rect(c:Vector2,r:float,d:Vector2,s:float,rect:Rect2)->bool:
	if rect.size.x<=0. or rect.size.y<=0.:return false
	var left:=float(rect.position.x);var top:=float(rect.position.y)
	var right:=float(rect.end.x);var bottom:=float(rect.end.y)
	var x:=float(c.x);var y:=float(c.y);var u:=float(d.x);var v:=float(d.y)
	var ax:=u-x;var ay:=v-y;var ds:=ax*ax+ay*ay
	# Witnesses for contained discs, a lens entirely inside the window, and
	# a viewport wholly contained in the lens.
	for xx in [left,right]:
		for yy in [top,bottom]:
			if (xx-x)*(xx-x)+(yy-y)*(yy-y)<=r*r and (xx-u)*(xx-u)+(yy-v)*(yy-v)<=s*s:return true
	var dist:=sqrt(ds)
	var t:=clampf((dist-s)/maxf(dist,1e-300),0.,1.)
	var px:=x+t*ax;var py:=y+t*ay
	if px>=left and px<=right and py>=top and py<=bottom:return true
	# If the common convex lens intersects but is not wholly contained in the
	# window, one edge of the rectangle intersects the interior of both discs.
	for xx in [left,right]:
		var h1:float=r*r-(xx-x)*(xx-x)
		var h2:float=s*s-(xx-u)*(xx-u)
		if h1>=0. and h2>=0.:
			var e1:=sqrt(h1);var e2:=sqrt(h2)
			if maxf(top,maxf(y-e1,v-e2))<=minf(bottom,minf(y+e1,v+e2)):return true
	for yy in [top,bottom]:
		var w1:float=r*r-(yy-y)*(yy-y)
		var w2:float=s*s-(yy-v)*(yy-v)
		if w1>=0. and w2>=0.:
			var e1:=sqrt(w1);var e2:=sqrt(w2)
			if maxf(left,maxf(x-e1,u-e2))<=minf(right,minf(x+e1,u+e2)):return true
	return false

# A perspective camera sees a sphere as a circular cone of RAYS, not as
# a pixel circle (its off-axis outline is generally an ellipse).
static func _cone(d:Dictionary)->Dictionary:
	var pos=d.get("camera_space")
	var radius=d.get("world_radius")
	var focal=d.get("focal_px")
	var pp=d.get("principal_px")
	if not pos is Vector3 or not pos.is_finite() or not (radius is int or radius is float) or not is_finite(float(radius)) or radius<=0.:return {}
	if not focal is Vector2 or not pp is Vector2 or not focal.is_finite() or not pp.is_finite() or focal.x<=0. or focal.y<=0.:return {}
	if d.get("projection",0)==Camera3D.PROJECTION_ORTHOGONAL:return {}
	var dist:float=sqrt(float(pos.x)*pos.x+float(pos.y)*pos.y+float(pos.z)*pos.z)
	var axis:=Vector3(pos.x,pos.y,-pos.z).normalized()
	var alpha:=PI if dist<=float(radius) else asin(float(radius)/dist)
	return {"u":axis,"alpha":alpha,"s":sin(alpha),"c":cos(alpha),"f":focal,"p":pp}

static func _dot(a:Vector3,b:Vector3)->float:return float(a.x)*b.x+float(a.y)*b.y+float(a.z)*b.z
static func _theta(a:Vector3,b:Vector3)->float:return atan2(a.cross(b).length(),_dot(a,b))
static func _pixel(c:Dictionary,q:Vector3)->Vector2:
	return c.p+Vector2(q.x*c.f.x,-q.y*c.f.y)/q.z
static func _ray(c:Dictionary,p:Vector2)->Vector3:
	return Vector3((p.x-c.p.x)/c.f.x,(c.p.y-p.y)/c.f.y,1.).normalized()
static func _inside(p:Vector2,r:Rect2)->bool:
	return p.x>=r.position.x and p.y>=r.position.y and p.x<=r.end.x and p.y<=r.end.y
# Intersect the positive viewport edge's short great-circle arc with one cone.
# The half angle in its edge plane uses the perpendicular component of the
# sphere direction. No inflated edge pixels or screen-space radius fudge.
static func _span(c:Dictionary,v:Vector3,t:Vector3,n:Vector3,limit:float)->Vector2:
	if c.alpha==PI:return Vector2(0.,limit)
	var h:=_dot(c.u,n)
	var h2:float=float(c.s)*c.s-h*h
	if h2<0.:return Vector2(1.,-1.)
	var half:=atan2(sqrt(h2),c.c)
	var phase:=atan2(_dot(c.u,t),_dot(c.u,v))
	for k in [-1,0,1]:
		var center:float=phase+k*TAU
		var lo:=maxf(0.,center-half);var hi:=minf(limit,center+half)
		if lo<=hi:return Vector2(lo,hi)
	return Vector2(1.,-1.)
# For convex caps, either their center-line lens witness is in the viewport,
# or their common lens crosses one of its four edges (includes containment).
static func _cone_pin(a:Dictionary,b:Dictionary,rect:Rect2)->Variant:
	if rect.size.x<=0 or rect.size.y<=0:return null
	var sep:=_theta(a.u,b.u)
	if sep>float(a.alpha)+float(b.alpha):return null
	var q:Vector3
	if float(a.alpha)>=PI:q=b.u
	elif float(b.alpha)>=PI:q=a.u
	else:
		var frac:=clampf((maxf(0.,sep-b.alpha)+minf(sep,a.alpha))*.5,0.,sep)
		if sep<=1e-10:q=a.u
		else:
			var t:Vector3=a.u.cross(b.u).normalized().cross(a.u)
			q=a.u*cos(frac)+t*sin(frac)
	if q.z>0.:
		var px:=_pixel(a,q)
		if _inside(px,rect):return px
	var corners:=[rect.position,Vector2(rect.end.x,rect.position.y),rect.end,Vector2(rect.position.x,rect.end.y)]
	for k in 4:
		var v:=_ray(a,corners[k]);var w:=_ray(a,corners[(k+1)%4])
		var n:=v.cross(w).normalized();var t:=n.cross(v);var limit:=_theta(v,w)
		var sa:=_span(a,v,t,n,limit)
		if sa.x>sa.y:continue
		var sb:=_span(b,v,t,n,limit)
		var lo:=maxf(sa.x,sb.x);var hi:=minf(sa.y,sb.y)
		if lo<=hi:
			var kappa:=(lo+hi)*.5
			return _pixel(a,v*cos(kappa)+t*sin(kappa)).clamp(rect.position,rect.end)
	return null

func _pair(a:int,b:int,da:Dictionary,db:Dictionary,cones:Dictionary,edited_uids:Array,seeding:bool,hits:Array)->void:
	if da.get("kind","")=="black_hole" or db.get("kind","")=="black_hole":return
	var k:="%d:%d"%[a,b]
	var lunar_uid:=-1
	if da.get("kind")=="moon" and da.get("parent_uid",-1)==b:lunar_uid=a
	elif db.get("kind")=="moon" and db.get("parent_uid",-1)==a:lunar_uid=b
	var edited_now:=lunar_uid>=0 and (a in edited_uids or b in edited_uids)
	var resting:bool=_satellites.get(k,false)
	# An edit to an already-overlapping resting pair is a real new
	# armed edge; remember it even if first seen offscreen.
	if resting and edited_now:
		resting=false
		_satellites.erase(k)
		_overlap.erase(k)
	if resting:_satellites[k]=true
	var awake:bool=lunar_uid>=0 and (_edited.has(a) or _edited.has(b))
	var satellite_seed:=lunar_uid>=0 and not _overlap.has(k) and not edited_now
	if not _valid(da,awake or satellite_seed) or not _valid(db,awake or satellite_seed):
		# A hidden mesh is not itself a separation (LOD/opacity can blink).
		# However, a previous contact must rearm if the two *known* solid
		# silhouettes no longer intersect, e.g. a real edit carried one
		# offscreen. No hidden sample can create an event.
		if _overlap.get(k,false) and _proven_separate(da,db,cones.get(a,{}),cones.get(b,{})):_overlap[k]=false
		return
	var shape:=_contact_witness(da,db,cones.get(a,{}),cones.get(b,{}))
	var touch:bool=not shape.is_empty()
	if satellite_seed and touch:
		resting=true
		_satellites[k]=true
	var prior:bool=_overlap.get(k,false)
	if not seeding and not resting and touch and not prior:
		var hit:={"a":a,"b":b}
		if shape.has("pin"):hit.pin=shape.pin
		hits.append(hit)
	_overlap[k]=touch

func observe(discs:Array,edited_uids:Array=[],seed_only:bool=false,moved_uids:Variant=null)->Array:
	var live:Dictionary={};var cones:Dictionary={}
	for entry in discs:
		if not entry is Dictionary:continue
		var uid=entry.get("uid")
		if not uid is int or uid<0 or uid>9007199254740991:continue
		live[uid]=entry
		if entry.has("camera_space"):
			var cone:=_cone(entry)
			if not cone.is_empty():cones[uid]=cone
	for uid in _edited.keys():
		if not live.has(uid):_edited.erase(uid)
	for uid in edited_uids:
		if live.has(uid):_edited[uid]=true
	var keys:=live.keys();keys.sort()
	var topology_changed:=live.size()!=_last_live.size() or not _last_live.has_all(keys)
	if topology_changed:
		# Only purge removed pairs on topology changes; the common single-edit
		# path visits N-1 pairs and leaves all unrelated pair state untouched.
		for pairs in [_overlap,_satellites]:
			for name_ in pairs.keys():
				var parts:String=str(name_);var sep:=parts.find(":")
				if not live.has(int(parts.left(sep))) or not live.has(int(parts.substr(sep+1))):pairs.erase(name_)
	var hits:Array=[];var seeding:=not _ready_state or seed_only
	if moved_uids!=null and not topology_changed and not seeding:
		var active:Dictionary={}
		for uid in moved_uids:
			if live.has(uid):active[uid]=true
		for uid in edited_uids:
			if live.has(uid):active[uid]=true
		for a in active:
			for b in keys:
				if a==b or (b<a and active.has(b)):continue
				var x:=mini(a,b);var y:=maxi(a,b)
				_pair(x,y,live[x],live[y],cones,edited_uids,false,hits)
		hits.sort_custom(func(l,r):return l.a<r.a or (l.a==r.a and l.b<r.b))
	else:
		for i in keys.size():
			var a:int=keys[i]
			for j in range(i+1,keys.size()):
				var b:int=keys[j]
				_pair(a,b,live[a],live[b],cones,edited_uids,seeding,hits)
	_ready_state=true
	_last_live=live
	return hits

static func _proven_separate(a:Dictionary,b:Dictionary,ca:Dictionary,cb:Dictionary)->bool:
	if a.get("bounds") is Rect2 and b.get("bounds") is Rect2 and not a.bounds.intersects(b.bounds,true):return true
	if not ca.is_empty() and not cb.is_empty():return _theta(ca.u,cb.u)>float(ca.alpha)+float(cb.alpha)
	if a.has("camera_space") or b.has("camera_space"):return false
	var x=a.get("center");var y=b.get("center");var r=a.get("radius");var s=b.get("radius")
	if not x is Vector2 or not y is Vector2 or not x.is_finite() or not y.is_finite():return false
	if not (r is int or r is float) or not (s is int or s is float) or not is_finite(float(r)) or not is_finite(float(s)) or r<=0. or s<=0.:return false
	return x.distance_to(y)>float(r)+float(s)

static func _contact_witness(da:Dictionary,db:Dictionary,ca:Dictionary,cb:Dictionary)->Dictionary:
	if da.get("bounds") is Rect2 and db.get("bounds") is Rect2 and not da.bounds.intersects(db.bounds,true):return {}
	var pa:Vector2=da.center
	var pb:Vector2=db.center
	var dx:=float(pa.x)-float(pb.x)
	var dy:=float(pa.y)-float(pb.y)
	var rr:=float(da.radius)+float(db.radius)
	var touch:=dx*dx+dy*dy<=rr*rr
	var vp=da.get("viewport_rect",db.get("viewport_rect"))
	var pin:Variant=null
	if vp is Rect2 and not ca.is_empty() and not cb.is_empty():
		pin=_cone_pin(ca,cb,vp)
		touch=pin is Vector2
	elif touch and vp is Rect2:touch=_lens_in_rect(pa,da.radius,pb,db.radius,vp)
	if not touch:return {}
	return {"pin":pin} if pin is Vector2 else {"contact":true}

# A same-update pending pair may map a swallowed UID to the new remnant.
# Never enable a previously dormant relationship. No mutation/implicit sweep.
func probe_pending(d1:Dictionary,d2:Dictionary)->Dictionary:
	var a:int=d1.get("uid",-1);var b:int=d2.get("uid",-1)
	if a<0 or b<0 or a==b or d1.get("kind")=="black_hole" or d2.get("kind")=="black_hole":return {}
	var k:="%d:%d"%[mini(a,b),maxi(a,b)]
	if _satellites.get(k,false):return {}
	var fam:bool=(d1.get("kind")=="moon" and d1.get("parent_uid",-1)==b) or (d2.get("kind")=="moon" and d2.get("parent_uid",-1)==a)
	var awake:bool=fam and (_edited.has(a) or _edited.has(b))
	if (fam and not awake and not _overlap.has(k)) or not _valid(d1,awake) or not _valid(d2,awake):return {}
	var shape:=_contact_witness(d1,d2,_cone(d1),_cone(d2))
	if shape.is_empty():return {}
	var hit:={"a":mini(a,b),"b":maxi(a,b)}
	if shape.has("pin"):hit.pin=shape.pin
	return hit
