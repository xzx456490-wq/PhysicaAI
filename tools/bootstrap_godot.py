#!/usr/bin/env python3
"""Install pinned, checksum-verified official Godot into ignored .tools/ only."""
import argparse,hashlib,json,os,pathlib,platform,shutil,subprocess,sys,urllib.request,zipfile
ROOT=pathlib.Path(__file__).resolve().parents[1]
MANIFEST=json.loads((ROOT/'tools/godot-downloads.json').read_text())
TOOLS=ROOT/'.tools'
def install(templates=False,direct=False):
 TOOLS.mkdir(exist_ok=True)
 system=platform.system()
 if system=='Darwin':
  filename='Godot_v4.5.2-stable_macos.universal.zip';binary=TOOLS/'Godot.app/Contents/MacOS/Godot'
 elif system=='Linux':
  arch={'x86_64':'x86_64','amd64':'x86_64','aarch64':'arm64','arm64':'arm64'}.get(platform.machine().lower())
  if not arch:raise SystemExit('Unsupported architecture; install official Godot 4.5.2 and set GODOT_BIN.')
  filename=f'Godot_v4.5.2-stable_linux.{arch}.zip';binary=TOOLS/filename[:-4]
 else:raise SystemExit('Install official Godot 4.5.2 on Windows and set GODOT_BIN to its executable.')
 opener=urllib.request.build_opener(urllib.request.ProxyHandler({})) if direct else urllib.request.build_opener()
 def asset(name):
  item=next(a for a in MANIFEST['assets'] if a['name']==name)
  target=TOOLS/name
  def digest(path):
   h=hashlib.sha256()
   with path.open('rb') as stream:
    for chunk in iter(lambda:stream.read(1024*1024),b''):h.update(chunk)
   return h.hexdigest()
  alias=TOOLS/({'Godot_v4.5.2-stable_macos.universal.zip':'Godot_macos.zip','Godot_v4.5.2-stable_export_templates.tpz':'templates.tpz'}.get(name,name))
  if not target.exists() and alias.exists() and digest(alias)==item['sha256']:return alias
  if not target.exists() or digest(target)!=item['sha256']:
   temp=target.with_suffix(target.suffix+'.download')
   print('Downloading official '+name,flush=True)
   with opener.open(item['url'],timeout=60) as src,temp.open('wb') as dst:shutil.copyfileobj(src,dst)
   if digest(temp)!=item['sha256']:
    temp.unlink();raise SystemExit('Checksum mismatch; refusing to extract.')
   temp.replace(target)
  return target
 def safe_extract(archive,destination,members=None):
  with zipfile.ZipFile(archive) as z:
   selected=z.infolist() if members is None else [i for i in z.infolist() if i.filename in members]
   for info in selected:
    if not (destination/info.filename).resolve().is_relative_to(destination.resolve()):raise SystemExit('Unsafe archive path')
   z.extractall(destination,members=[i.filename for i in selected])
 if not binary.exists():
  archive=asset(filename)
  if system=='Darwin':subprocess.run(['ditto','-xk',str(archive),str(TOOLS)],check=True)
  else:safe_extract(archive,TOOLS);binary.chmod(binary.stat().st_mode|0o111)
 version=subprocess.check_output([str(binary),'--version'],text=True).strip()
 if not version.startswith('4.5.2.'):raise SystemExit('Godot version mismatch: '+version)
 print('Godot ready:',binary)
 if templates:
  archive=asset('Godot_v4.5.2-stable_export_templates.tpz')
  unpack=TOOLS/'template-unpack';unpack.mkdir(exist_ok=True)
  names={'templates/macos.zip','templates/windows_debug_x86_64.exe','templates/windows_release_x86_64.exe','templates/version.txt'}
  safe_extract(archive,unpack,names)
  destination=TOOLS/'templates';destination.mkdir(exist_ok=True)
  for source in (unpack/'templates').iterdir():shutil.copy2(source,destination/source.name)
  standard=(pathlib.Path.home()/'Library/Application Support/Godot/export_templates/4.5.2.stable') if system=='Darwin' else (pathlib.Path(os.environ.get('XDG_DATA_HOME',str(pathlib.Path.home()/'.local/share')))/'godot/export_templates/4.5.2.stable')
  standard.mkdir(parents=True,exist_ok=True)
  for source in destination.iterdir():
   target=standard/source.name
   if target.is_symlink():raise SystemExit('Refusing to replace template symlink: '+str(target))
   if target.exists():
    if hashlib.sha256(target.read_bytes()).digest()!=hashlib.sha256(source.read_bytes()).digest():raise SystemExit('Existing template differs; preserved: '+str(target))
   else:shutil.copy2(source,target)
  print('Custom and standard macOS/Windows templates ready:',standard)
 return binary
if __name__=='__main__':
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--templates',action='store_true',help='Also download the large official export-template archive')
 parser.add_argument('--direct',action='store_true',help='Ignore an unavailable user-configured proxy')
 args=parser.parse_args();install(args.templates,args.direct)
