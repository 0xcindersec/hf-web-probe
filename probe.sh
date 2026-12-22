#!/bin/bash
set -u
OUT=/tmp/out; rm -rf "$OUT"; mkdir -p "$OUT/web" "$OUT/npm" "$OUT/api" "$OUT/docs"
echo "### START $(date -u +%FT%TZ)"
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
B=https://hashflow.com
for p in manifest.json asset-manifest.json robots.txt sitemap.xml .well-known/security.txt version.json env.js config.json static/js/main.81e4b79c.js static/css/main.9e9358ab.css; do
  f=$(echo "$p" | tr '/.' '__')
  curl -sS -m 40 -L --compressed -A "$UA" -D "$OUT/web/$f.hdr" -o "/tmp/b.$$" -w "$p CODE=%{http_code} SIZE=%{size_download} TYPE=%{content_type}\n" "$B/$p" || true
  head -c 2600000 "/tmp/b.$$" > "$OUT/web/$f.body"; rm -f "/tmp/b.$$"
done
python3 - <<'PY'
import re,json,glob,os
OUT='/tmp/out'
# analyze fetched js/html for endpoints & strings
srcs={}
for f in glob.glob(OUT+'/web/*.body'):
    try: srcs[os.path.basename(f)]=open(f,'r',errors='replace').read()
    except: pass
alltxt='\n'.join(srcs.values())
pats={
 'urls': r'https?://[A-Za-z0-9._~:/?#\[\]@!$&\'()*+,;=%-]{4,140}',
 'api_paths': r'["\'`](/?(?:api|v1|v2|rfq|quote|oauth|auth|users?|portfolio|tokens?|chains?|prices?|gas|nonce|tx|transaction|history|ws|socket|sse|graphql)[A-Za-z0-9_/\-{}.:]{1,80})["\'`]',
 'env_names': r'\b(?:REACT_APP|VITE|NEXT_PUBLIC)_[A-Z0-9_]{3,50}\b',
 'ws': r'wss?://[A-Za-z0-9._~:/?#\[\]@!$&\'()*+,;=%-]{4,140}',
}
res={}
for k,p in pats.items():
    vals=sorted(set(re.findall(p, alltxt)))
    res[k]=vals[:400]
    print('###',k,len(vals))
    for v in vals[:120]: print(' ',v)
json.dump(res, open(OUT+'/web/analysis.json','w'), indent=1)
# chunk refs from js
chunks=sorted(set(re.findall(r'static/js/[A-Za-z0-9_.~-]+\.chunk\.js', alltxt)) | set(re.findall(r'"(?:static/js/)?(\d+\.[a-f0-9]+\.chunk\.js)"', alltxt)))
open(OUT+'/web/chunks.txt','w').write('\n'.join(chunks))
print('chunks', len(chunks))
PY
echo "### fetch chunks"
i=0
if [ -f /tmp/out/web/chunks.txt ]; then
while read -r c; do
  [ -z "$c" ] && continue
  i=$((i+1)); [ $i -gt 40 ] && break
  f=$(echo "$c" | tr '/.' '__')
  curl -sS -m 30 -L --compressed -A "$UA" -o "/tmp/c.$$" -w "chunk $c CODE=%{http_code} SIZE=%{size_download}\n" "$B/static/js/$c" || true
  head -c 1500000 "/tmp/c.$$" > "$OUT/web/chunk_$f.body"; rm -f "/tmp/c.$$"
done < /tmp/out/web/chunks.txt
fi
python3 - <<'PY'
import re,glob,os,json
OUT='/tmp/out'
res={}
for f in glob.glob(OUT+'/web/chunk_*.body'):
    try: t=open(f,'r',errors='replace').read()
    except: continue
    for u in re.findall(r'https?://[A-Za-z0-9._~:/?#\[\]@!$&\'()*+,;=%-]{6,140}', t):
        res.setdefault(u,0); res[u]+=1
top=sorted(res.items(), key=lambda x:-x[1])
open(OUT+'/web/chunk_urls.txt','w').write('\n'.join(f'{c} {u}' for u,c in top[:600]))
print('chunk urls',len(top))
for c,u in top[:120]: print(c,u)
# api-ish strings in chunks
api=set()
for f in glob.glob(OUT+'/web/chunk_*.body'):
    t=open(f,'r',errors='replace').read()
    api |= set(re.findall(r'["\'`](/(?:api|v1|v2|rfq|quote|oauth|auth|user|portfolio|token|chain|price|gas|nonce|tx|history|ws|graphql)[A-Za-z0-9_/\-{}.:]{1,80})["\'`]', t))
open(OUT+'/web/api_paths.txt','w').write('\n'.join(sorted(api)[:400]))
print('api paths',len(api)); 
for x in sorted(api)[:100]: print(' ',x)
PY
echo "### npm tarballs"
cd /tmp/out/npm
for pkg in "@hashflow/hashflow" "@hashflow/taker-js" "@hashflow/protocol" "@hashflow/market-maker" "@hashflow/contracts-evm" "@hashflow/governance"; do
  url=$(curl -sS -m 20 "https://registry.npmjs.org/$(echo $pkg | sed 's#/#%2F#')" | python3 -c "import sys,json;d=json.load(sys.stdin);print(d['versions'][d['dist-tags']['latest']]['dist']['tarball'])" 2>/dev/null)
  [ -z "$url" ] && continue
  nm=$(echo "$pkg" | tr '/@' '__'); mkdir -p "x_$nm"
  curl -sS -m 60 -L "$url" -o "x_$nm.tgz" -w "tgz $pkg CODE=%{http_code} SIZE=%{size_download}\n" || true
  tar -xzf "x_$nm.tgz" -C "x_$nm" 2>/dev/null || true
  rm -f "x_$nm.tgz"
done
grep -rEho 'https?://[A-Za-z0-9._~:/?#@!$&()*+,;=%-]{6,140}' /tmp/out/npm/x_* 2>/dev/null | sort | uniq -c | sort -rn | head -150 > /tmp/out/npm/urls.txt || true
cat /tmp/out/npm/urls.txt
echo "### npm api paths"
grep -rEho '["'"'"'`]/(v1|v2|api|rfq|quote|oauth|auth)[A-Za-z0-9_/-]{0,80}["'"'"'`]' /tmp/out/npm/x_* 2>/dev/null | sort | uniq -c | sort -rn | head -120 > /tmp/out/npm/api_paths.txt || true
cat /tmp/out/npm/api_paths.txt
echo "### docs"
curl -sS -m 30 -L -A "$UA" -D /tmp/out/docs/root.hdr -o /tmp/out/docs/root.html -w "docs CODE=%{http_code} SIZE=%{size_download}\n" https://docs.hashflow.com/hashflow || true
grep -oE 'href="[^"]+"' /tmp/out/docs/root.html | sort -u | head -80 > /tmp/out/docs/links.txt
cat /tmp/out/docs/links.txt
curl -sS -m 30 -L -A "$UA" -o /tmp/out/docs/sitemap.xml -w "docs sitemap CODE=%{http_code} SIZE=%{size_download}\n" https://docs.hashflow.com/sitemap.xml || true
curl -sS -m 30 -L -A "$UA" -o /tmp/out/docs/robots.txt -w "docs robots CODE=%{http_code} SIZE=%{size_download}\n" https://docs.hashflow.com/robots.txt || true
echo "### api with browser headers"
for path in "" "rfq" "v1/rfq" "quote" "v1/quote" "v1/chains" "chains" "v1/tokens" "tokens" "health" "v1/prices" "prices"; do
  f=$(echo "$path" | tr '/' '_'); [ -z "$f" ] && f=root
  curl -sS -m 20 -A "$UA" -H "Origin: https://hashflow.com" -H "Referer: https://hashflow.com/" -H "Accept: application/json, text/plain, */*" -D "/tmp/out/api/$f.hdr" -o "/tmp/out/api/$f.body" -w "api/$path CODE=%{http_code} SIZE=%{size_download} TYPE=%{content_type}\n" "https://api.hashflow.com/$path" || true
done
head -c 600 /tmp/out/api/rfq.body 2>/dev/null; echo
echo "### DONE $(date -u +%FT%TZ)"
