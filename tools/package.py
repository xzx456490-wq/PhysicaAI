#!/usr/bin/env python3
"""Package existing native builds and the reviewable source. Does not fetch or publish."""
import hashlib,json,pathlib,zipfile,shutil,subprocess
root=pathlib.Path(__file__).resolve().parents[1]
build=root/'builds'
shutil.copy2(root/'assets/CREDITS.txt',build/'Windows/CREDITS.txt')
(build/'Windows/README.txt').write_text('Physica AI 0.1.0\n\nKeep PhysicaAI.exe and PhysicaAI.pck together. Run the exe.\nNative Godot 4 Forward+ / Vulkan. Not a browser wrapper.\nType /帮助 in the only bottom chat box.\nWindows was exported on macOS but was not run on Windows.\nAsset attribution: CREDITS.txt.\n',encoding='utf-8')
with zipfile.ZipFile(build/'PhysicaAI-Windows.zip','w',zipfile.ZIP_DEFLATED,compresslevel=6) as archive:
 for path in sorted((build/'Windows').iterdir()):
  if path.is_file(): archive.write(path,'PhysicaAI-Windows/'+path.name)
with zipfile.ZipFile(build/'PhysicaAI-Source.zip','w',zipfile.ZIP_DEFLATED,compresslevel=6) as archive:
 paths=[root/p for p in subprocess.check_output(['git','ls-files','-z'],cwd=root).decode().split('\0') if p] if (root/'.git').exists() else sorted(root.rglob('*'))
 for path in paths:
  relative=path.relative_to(root)
  if any(part in {'.git','.tools','.godot','builds','__pycache__'} for part in relative.parts):continue
  if not path.is_file():continue
  if path.name.startswith('.env') or path.suffix=='.key' or path.name=='settings.cfg':continue
  if relative.parts[0]=='records' and len(relative.parts)>2 and not (relative.parts[1]=='export-user' and path.name in {'export-smoke-results.json','exported-app.png'}):continue
  if relative.parts[0]=='records' and path.suffix not in {'.json','.png','.log'}:continue
  archive.write(path,'PhysicaAI/'+str(relative))
files=[build/'Windows/PhysicaAI.exe',build/'Windows/PhysicaAI.pck',build/'Physica AI.app/Contents/MacOS/Physica AI',build/'Physica AI.app/Contents/Resources/Physica AI.pck',build/'PhysicaAI-Windows.zip',build/'PhysicaAI-Source.zip']
manifest={str(p.relative_to(build)):{'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in files}
(build/'SHA256.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
print('Windows/source archives and SHA256.json are ready.')
