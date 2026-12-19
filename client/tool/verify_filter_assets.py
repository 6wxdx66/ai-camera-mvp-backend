from pathlib import Path
import hashlib,json,math,sys,zipfile
root=Path(__file__).resolve().parents[1]
catalog=json.loads((root/'assets/filters/filters.json').read_text(encoding='utf-8'))['filters']
result=[]
with zipfile.ZipFile(sys.argv[1]) if len(sys.argv)>1 else __import__('contextlib').nullcontext(None) as apk:
 for item in catalog:
  if item['id']=='original': continue
  if item['id'] not in ['film','ccd','instant']:continue
  path=root/item['lut']; raw=path.read_bytes(); lines=raw.decode('utf-8').splitlines()
  size=[int(s.split()[1]) for s in lines if s.startswith('LUT_3D_SIZE')]
  rows=[]
  for line in lines:
   parts=line.split()
   if not parts or parts[0].startswith('#') or parts[0] in ['TITLE','LUT_3D_SIZE','DOMAIN_MIN','DOMAIN_MAX']:continue
   values=[float(x) for x in parts]
   assert len(values)==3 and all(math.isfinite(x) for x in values)
   rows.append(values)
  digest=hashlib.sha256(raw).hexdigest()
  assert size==[17] and len(rows)==17**3
  assert digest==item['lutSha256']
  thumb=(root/item['thumbnail']).read_bytes();assert thumb.startswith(b'\x89PNG')
  if apk:
   assert apk.read('assets/flutter_assets/'+item['lut'])==raw
   assert apk.read('assets/flutter_assets/'+item['thumbnail'])==thumb
  result.append({'id':item['id'],'size':17,'triples':len(rows),'sha256':digest,'thumbnail':item['thumbnail'],'apkBytesMatch':apk is not None})
 print(json.dumps(result,indent=2))
