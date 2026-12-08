#!/usr/bin/env python3
"""Portable Godot development commands for local machines and Dot cloud work."""
import os,pathlib,shutil,subprocess,sys
ROOT=pathlib.Path(__file__).resolve().parents[1]
def find_godot():
 override=os.environ.get('GODOT_BIN')
 candidates=[pathlib.Path(override)] if override else []
 for name in ['godot4','godot','Godot']:
  located=shutil.which(name)
  if located:candidates.append(pathlib.Path(located))
 candidates += [ROOT/'.tools/Godot.app/Contents/MacOS/Godot',ROOT/'.tools/Godot_v4.5.2-stable_linux.x86_64',ROOT/'.tools/Godot_v4.5.2-stable_linux.arm64']
 for path in candidates:
  if not path.is_file():continue
  version=subprocess.check_output([str(path),'--version'],text=True).strip()
  if version.startswith('4.5.2.'):return str(path)
  if override:raise SystemExit('GODOT_BIN must point to Godot 4.5.2, found: '+version)
 raise SystemExit('Godot 4.5.2 not found. Run python3 tools/bootstrap_godot.py, or set GODOT_BIN.')
def main():
 action=sys.argv[1] if len(sys.argv)>1 else 'run'
 engine=find_godot()
 if action=='api-test':
  subprocess.run([sys.executable,str(ROOT/'tools/run_api_tests.py')],check=True,cwd=ROOT,env={**os.environ,'GODOT_BIN':engine});return
 commands={
  'import':['--headless','--editor','--import'],
  'test':['--headless','--script','tests/core_tests.gd','--','--data-dir=res://records/test-user'],
  'chart-test':['--headless','--script','tests/chart_axis_test.gd'],
  'run':[],
  'desktop-test':['--','--desktop-smoke','--data-dir=res://records/desktop-user'],
  'visual-test':['--','--visual-test','--data-dir=res://records/visual-user'],
 }
 if action not in commands:raise SystemExit('Use import, test, chart-test, api-test, run, desktop-test or visual-test.')
 subprocess.run([engine,'--path',str(ROOT),*commands[action],*sys.argv[2:]],check=True,cwd=ROOT)
if __name__=='__main__':main()
