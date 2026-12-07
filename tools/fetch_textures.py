#!/usr/bin/env python3
"""Download CC BY 4.0 Solar System Scope assets. No credentials or paid resources."""
import concurrent.futures, hashlib, json, os, pathlib, subprocess
ROOT = pathlib.Path(__file__).resolve().parents[1]
ASSETS = {
 'earth_day.jpg': '8k_earth_daymap.jpg',
 'earth_night.jpg': '8k_earth_nightmap.jpg',
 'earth_clouds.jpg': '8k_earth_clouds.jpg',
 'earth_normal.png': '8k_earth_normal_map.tif',
 'earth_specular.png': '8k_earth_specular_map.tif',
 'mars.jpg': '8k_mars.jpg',
 'jupiter.jpg': '8k_jupiter.jpg',
 'saturn.jpg': '8k_saturn.jpg',
 'saturn_ring.png': '8k_saturn_ring_alpha.png',
 'sun.jpg': '8k_sun.jpg',
 'milky_way.jpg': '8k_stars_milky_way.jpg',
}
env = {k: v for k,v in os.environ.items() if k.lower() not in {'http_proxy','https_proxy','all_proxy'}}
def fetch(item):
 name, remote = item
 path = ROOT/'assets'/'textures'/name
 url = 'https://www.solarsystemscope.com/textures/download/' + remote
 if not path.exists() or path.stat().st_size < 1000:
  subprocess.run(['curl','-fsSL','--retry','2','--connect-timeout','20','--max-time','240','-o',str(path),url],env=env,check=True)
 if remote.endswith('.tif'):
  from PIL import Image
  im=Image.open(path); im.save(path, format='PNG')
 print(name, path.stat().st_size, flush=True)
 return {'file':name,'source':url,'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'bytes':path.stat().st_size}
with concurrent.futures.ThreadPoolExecutor(max_workers=5) as executor:
 records=list(executor.map(fetch,ASSETS.items()))
(ROOT/'docs'/'texture-manifest.json').write_text(json.dumps({'creator':'Solar System Scope / INOVE','license':'CC BY 4.0','license_url':'https://creativecommons.org/licenses/by/4.0/','source_page':'https://www.solarsystemscope.com/textures/','assets':records},indent=2),encoding='utf-8')
