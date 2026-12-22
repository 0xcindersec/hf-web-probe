#!/bin/bash
set -u
OUT=/tmp/out; rm -rf "$OUT"; mkdir -p "$OUT/subs" "$OUT/dns" "$OUT/api" "$OUT/npm" "$OUT/web"
echo "### START $(date -u +%FT%TZ)"
curl -sS -m 90 -A 'Mozilla/5.0' "https://crt.sh/?q=%25.hashflow.com&output=json" -o "$OUT/crt.json" 2>"$OUT/crt.err" || true
python3 - <<'PY'
import json,subprocess,concurrent.futures,re,os,shutil
OUT='/tmp/out'
names=set(['hashflow.com','www.hashflow.com','app.hashflow.com','api.hashflow.com','docs.hashflow.com','blog.hashflow.com','trade.hashflow.com','staging.hashflow.com','beta.hashflow.com'])
try:
    d=json.load(open('/tmp/out/crt.json'))
    for row in d:
        for n in row.get('name_value','').split('\n'):
            n=n.strip().lower().lstrip('*.')
            if n.endswith('.hashflow.com') or n=='hashflow.com': names.add(n)
except Exception as e:
    open('/tmp/out/crt.err','a').write('\n'+str(e))
names=sorted(names)
open('/tmp/out/subnames.txt','w').write('\n'.join(names)+'\n')
print('names',len(names))
def doh(name):
    res={}
    for t in ('A','CNAME'):
        try:
            r=subprocess.run(['curl','-sS','-m','12','-H','accept: application/dns-json',f'https://cloudflare-dns.com/dns-query?name={name}&type={t}'],capture_output=True,text=True)
            res[t]=json.loads(r.stdout)
        except Exception as e:
            res[t]={'err':str(e)}
    return name,res
with concurrent.futures.ThreadPoolExecutor(max_workers=10) as ex:
    for name,res in ex.map(doh,names):
        json.dump(res,open(f'{OUT}/dns/{name}.json','w'))
def http(name):
    try:
        r=subprocess.run(['curl','-sS','-m','15','-L','--compressed','-A','Mozilla/5.0','-D',f'{OUT}/subs/{name}.hdr','-o',f'{OUT}/subs/{name}.body','-w','%{http_code} %{url_effective} %{content_type} %{size_download}',f'https://{name}/'],capture_output=True,text=True)
        return name,r.stdout.strip(),r.stderr.strip()[:120]
    except Exception as e:
        return name,'ERR',str(e)[:120]
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
    for name,out,err in ex.map(http,names):
        open(f'{OUT}/subs/{name}.status','w').write(out+' | '+err+'\n')
# print concise summary to stdout too
for n in names:
    try:
        print('SUB',n,'|',open(f'{OUT}/subs/{n}.status').read().strip())
    except Exception: pass
PY
echo "### app/web page fetch"
for u in https://hashflow.com/ https://app.hashflow.com/ https://docs.hashflow.com/ https://api.hashflow.com/; do
  f=$(echo "$u" | sed 's#https\?://##; s#[/.:]#_#g')
  curl -sS -m 25 -L --compressed -A 'Mozilla/5.0' -D "$OUT/web/$f.hdr" -o /tmp/body.$$ -w "$u CODE=%{http_code} URL=%{url_effective} TYPE=%{content_type} SIZE=%{size_download}\n" "$u"
  head -c 250000 /tmp/body.$$ > "$OUT/web/$f.body"
  cp "$OUT/web/$f.hdr" "$OUT/web/$f.headers" 2>/dev/null || true
  rm -f /tmp/body.$$
done
python3 - <<'PY'
import re,glob,json,os
OUT='/tmp/out'
# extract script/link urls from main pages
urls=set()
for f in glob.glob(OUT+'/web/*.body')+glob.glob(OUT+'/subs/*.body'):
    try: t=open(f,'r',errors='replace').read(300000)
    except Exception: continue
    for m in re.findall(r'(?:src|href)=["\']([^"\']+)["\']', t):
        if m.endswith('.js') or m.endswith('.mjs') or '/assets/' in m: urls.add((f.split('/')[-1].split('.body')[0], m[:300]))
open(OUT+'/web/refs.json','w').write(json.dumps(sorted(urls), indent=0)[:500000])
print('refs',len(urls))
PY
echo "### npm"
for pkg in "@hashflow%2Fsdk" "@hashflow%2Fhashflow-js" "hashflow-js" "@hashflow%2Frouter-sdk" "@hashflow%2Fcontracts"; do
  f=$(echo "$pkg" | tr '%/' '__')
  curl -sS -m 20 "https://registry.npmjs.org/$pkg" -o "$OUT/npm/$f.json" -w "npm $pkg code=%{http_code} size=%{size_download}\n" || true
done
curl -sS -m 20 "https://registry.npmjs.org/-/v1/search?text=hashflow&size=25" -o "$OUT/npm/search.json" -w "npm search code=%{http_code}\n" || true
echo "### api probes"
for path in "" "health" "v1" "v1/health" "api" "api/v1" "swagger" "swagger.json" "openapi.json" "rfq" "v1/rfq" "quote" "v1/quote" "status" "ping" "version" "api/health" "api/status" "docs" "graphql"; do
  f=$(echo "$path" | tr '/' '_'); [ -z "$f" ] && f=root
  curl -sS -m 15 -L -A 'Mozilla/5.0' -D "$OUT/api/$f.hdr" -o "$OUT/api/$f.body" -w "api/$path CODE=%{http_code} TYPE=%{content_type} SIZE=%{size_download} FINAL=%{url_effective}\n" "https://api.hashflow.com/$path" || true
done
echo "### DONE $(date -u +%FT%TZ)"
