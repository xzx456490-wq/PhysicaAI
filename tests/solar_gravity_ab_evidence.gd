extends SceneTree
## Optional native evidence run. Create a writable absolute EVIDENCE_DIR first.
## Real trial, not an engine feature or canned animation. Each trace comes
## from 720 identical ten-minute integration steps, sampled once per hour.
const S=preload("res://scripts/simulation.gd")
var app
var lab
var failed:=false
func _initialize():go.call_deferred()
func body(n:String,k:String,m:float,r:float,draw:float,p:Array,v:Array,u:int)->Dictionary:
 var b:=S.body(n,m,p,v,draw);b.merge({"uid":u,"kind":k,"physical_radius":r},true);return b
func go():
 if DisplayServer.get_name()=="headless" or RenderingServer.get_current_rendering_method()!="forward_plus":quit(2);return
 var out:=OS.get_environment("EVIDENCE_DIR")
 if not out.is_absolute_path() or DirAccess.make_dir_recursive_absolute(out)!=OK:push_error("Set EVIDENCE_DIR to a writable absolute directory");quit(2);return
 root.size=Vector2i(1440,900);app=load("res://main.tscn").instantiate();root.add_child(app);app.set_physics_process(false);await process_frame;lab=app.lab
 var rows: Array=[]
 for bh in [false,true]:
  app.sim.reset("orbit"); app.sim.time=0.;app.sim.paused=true;app.sim.softening=1e-9
  app.sim.bodies=[body("太阳","star",1.,695700./149597870.7,.24,[0.,0.,0.],[0.,0.,0.],0),body("地球","planet",3.003489e-6,6371.0084/149597870.7,.06,[1.,0.,0.],[0.,0.,TAU],3)]
  if bh:app.sim.bodies.append(body("对照黑洞","black_hole",.5,S.schwarzschild_radius_au(.5),.14,[1.18,0.,0.],[0.,0.,TAU],10))
  app.sim.rebaseline();lab.setup();lab.update_visuals();lab.skip_flight();lab.azimuth=0.;lab.elevation=1.47;lab.target=lab.orbit_world([1.02,0.,.043]);lab.distance=1.65;lab.focus_id=-1;lab.flight_start_us=-1;lab.update_camera();lab.record_trails()
  for i in 720:
   app.sim.step(1./(365.25*144.))
   if i%6==5:lab.update_visuals();lab.record_trails()
  lab.update_visuals();lab._refresh_trail_mesh();lab.update_camera()
  var begin:=Engine.get_frames_drawn()
  for i in 4:await RenderingServer.frame_post_draw
  var earth:Dictionary=app.sim.bodies[1]
  var im:Image=app.viewport3d.get_texture().get_image()
  var path:=out.path_join("earth-"+("with-hole" if bh else "no-hole")+".png")
  if im.is_empty() or im.save_png(path)!=OK or Engine.get_frames_drawn()-begin<3 or absf(app.sim.time-5./365.25)>1e-10 or not app.sim.events.is_empty():failed=true
  rows.append({"hole":bh,"epoch_days":app.sim.time*365.25,"earth_p_au":earth.p.duplicate(),"earth_v_au_yr":earth.v.duplicate(),"sun_p_au":app.sim.bodies[0].p.duplicate(),"events":app.sim.events.size(),"draws":Engine.get_frames_drawn()-begin,"px":str(lab.camera.unproject_position(lab.bodies_visual[1].global_position))})
 if S.distance64(rows[0].earth_p_au,rows[1].earth_p_au)<.04 or S.distance64(rows[0].earth_v_au_yr,rows[1].earth_v_au_yr)<5.:failed=true
 print("GRAVITY_PAIR ",JSON.stringify(rows));print("GRAVITY_DELTA_KM ",S.distance64(rows[0].earth_p_au,rows[1].earth_p_au)*149597870.7," DELTA_KM_S ",S.distance64(rows[0].earth_v_au_yr,rows[1].earth_v_au_yr)*149597870.7/(365.25*86400.));quit(int(failed))
