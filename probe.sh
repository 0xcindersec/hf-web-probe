#!/bin/bash
set -u
OUT=/tmp/out; rm -rf "$OUT"; mkdir -p "$OUT/docs" "$OUT/wb" "$OUT/proxy" "$OUT/api" "$OUT/app"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
echo "### START $(date -u +%FT%TZ)"
echo "### docs llms"
for u in "https://docs.hashflow.com/hashflow/llms.txt" "https://docs.hashflow.com/hashflow/market-making/getting-started-api-v3.md" "https://docs.hashflow.com/hashflow/taker/getting-started-api-v3.md" "https://docs.hashflow.com/hashflow/market-making/how-to-guides.md" "https://docs.hashflow.com/hashflow/hashflow/introduction.md"; do
  f=$(echo "$u" | sed 's#https://docs.hashflow.com/hashflow/##; s#[/.]#_#g')
  curl -sS -m 30 -L -A "$UA" -o "$OUT/docs/$f" -w "docs $f CODE=%{http_code} SIZE=%{size_download}\n" "$u" || true
done
ls -la "$OUT/docs"
head -c 3000 "$OUT/docs/llms_txt" 2>/dev/null; echo
echo "### wayback cdx app.hashflow.com"
curl -sS -m 90 "https://web.archive.org/cdx/search/cdx?url=app.hashflow.com&matchType=domain&output=json&limit=4000&collapse=urlkey&fl=timestamp,original,statuscode,mimetype,length" -o "$OUT/wb/cdx_app.json" -w "cdx app CODE=%{http_code} SIZE=%{size_download}\n" || true
curl -sS -m 90 "https://web.archive.org/cdx/search/cdx?url=api.hashflow.com&matchType=domain&output=json&limit=1000&collapse=urlkey&fl=timestamp,original,statuscode,mimetype,length" -o "$OUT/wb/cdx_api.json" -w "cdx api CODE=%{http_code} SIZE=%{size_download}\n" || true
python3 - <<'PY'
import json
for f in ('cdx_app.json','cdx_api.json'):
    try:
        d=json.load(open('/tmp/out/wb/'+f))
    except Exception as e:
        print(f,'ERR',e, open('/tmp/out/wb/'+f).read()[:200]); continue
    rows=d[1:] if d and isinstance(d[0],list) else d
    print('==',f,len(rows))
    js=[r for r in rows if r[1].endswith('.js') or '.js?' in r[1] or 'static/js' in r[1]]
    html=[r for r in rows if r[4]=='text/html']
    print(' js',len(js),'html',len(html))
    for r in js[:40]: print('  JS',r)
    for r in html[:25]: print('  HTML',r)
    apis=[r for r in rows if '/static/js' not in r[1] and not r[1].endswith(('.png','.svg','.woff2','.css','.ico','.jpg','.jpeg','.webp'))]
    for r in apis[:60]: print('  O',r)
PY
echo "### wayback fetch app html/js candidates"
python3 - <<'PY'
import json,subprocess,os
try:
    rows=json.load(open('/tmp/out/wb/cdx_app.json'))[1:]
except Exception as e:
    print('no cdx', e); rows=[]
sel=[]
for r in rows:
    ts,url,sc,mt,ln=r[0],r[1],r[2],r[3],r[4]
    if sc!='200': continue
    if url.rstrip('/')=='https://app.hashflow.com' or url.endswith('.js') or url.endswith('.js?') or 'static/js' in url:
        sel.append((ts,url,mt,ln))
seen=set(); out=[]
for ts,url,mt,ln in sorted(sel, key=lambda x:-int(x[3] or 0)):
    key=url.split('?')[0]
    if key in seen: continue
    seen.add(key); out.append((ts,url,mt,ln))
print('selected',len(out))
for i,(ts,url,mt,ln) in enumerate(out[:25]):
    fn=f'/tmp/out/app/wb_{i}.body'
    p=subprocess.run(['curl','-sS','-m','60','-L','--compressed','-A','Mozilla/5.0','-o',fn,'-w','%{http_code} %{size_download}',f'https://web.archive.org/web/{ts}id_/{url}'],capture_output=True,text=True)
    open(f'/tmp/out/app/wb_{i}.meta','w').write(f'{ts} {url} {mt} {p.stdout} {p.stderr[:80]}')
    print(i,ts,url[:120],p.stdout)
PY
python3 - <<'PY'
import re,glob,json,os
urls={}
for f in glob.glob('/tmp/out/app/wb_*.body'):
    try: t=open(f,'r',errors='replace').read()
    except: continue
    for u in re.findall(r'https?://[A-Za-z0-9._~:/?#\[\]@!$&\'()*+,;=%-]{6,140}', t):
        urls[u]=urls.get(u,0)+1
top=sorted(urls.items(), key=lambda x:-x[1])[:250]
open('/tmp/out/app/urls.txt','w').write('\n'.join(f'{c} {u}' for u,c in top))
for c,u in top[:120]: print(c,u)
PY
echo "### proxy fetch"
enc=$(python3 -c "import urllib.parse;print(urllib.parse.quote('https://app.hashflow.com/',safe=''))")
curl -sS -m 40 -L -A "$UA" -o "$OUT/proxy/jina_app.txt" -w "jina app CODE=%{http_code} SIZE=%{size_download}\n" "https://r.jina.ai/https://app.hashflow.com/" || true
curl -sS -m 40 -L -A "$UA" -o "$OUT/proxy/jina_api.txt" -w "jina api CODE=%{http_code} SIZE=%{size_download}\n" "https://r.jina.ai/https://api.hashflow.com/taker/v3/trading-pairs?baseChainType=evm&baseChainId=1&source=api" || true
curl -sS -m 40 -L -A "$UA" -o "$OUT/proxy/allorigins_app.txt" -w "allorigins app CODE=%{http_code} SIZE=%{size_download}\n" "https://api.allorigins.win/raw?url=$enc" || true
curl -sS -m 40 -L -A "$UA" -o "$OUT/proxy/corsproxy_app.txt" -w "corsproxy app CODE=%{http_code} SIZE=%{size_download}\n" "https://corsproxy.io/?url=$enc" || true
head -c 500 "$OUT/proxy/jina_app.txt" 2>/dev/null; echo; head -c 500 "$OUT/proxy/jina_api.txt" 2>/dev/null; echo
echo "### api-staging + direct api"
for base in "https://api-staging.hashflow.com" "https://api.hashflow.com"; do
  for path in "taker/v3/trading-pairs?baseChainType=evm&baseChainId=1&source=api" "taker/v3/market-makers?baseChainType=evm&baseChainId=1&source=api" "taker/v3/price-levels?baseChainType=evm&baseChainId=1&quoteChainType=evm&quoteChainId=1&marketMakers=0x0000000000000000000000000000000000000000&source=api" "health" "v3/health"; do
    f=$(echo "$base$path" | md5sum | cut -c1-8)
    curl -sS -m 20 -L -A "$UA" -H "Origin: https://app.hashflow.com" -H "Referer: https://app.hashflow.com/" -H "Accept: application/json, text/plain, */*" -D "$OUT/api/$f.hdr" -o "$OUT/api/$f.body" -w "$base/$path CODE=%{http_code} SIZE=%{size_download} TYPE=%{content_type}\n" "$base/$path" || true
    echo "$base/$path" > "$OUT/api/$f.url"
    head -c 250 "$OUT/api/$f.body"; echo
  done
done
echo "### DONE $(date -u +%FT%TZ)"
