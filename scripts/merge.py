import json,re
live=json.load(open('channels.json'))
YT={'Al Arabiya':'UCahpxixMCwoANAftn6IxkTg','Sky News Arabia':'UCIJXOvggjKtCagMfxvcCzAA','Al Hadath':'UCrj5BGAhtWxDfqbza9T9hqA','France 24 Arabic':'UCdTyuXgmJkG_O8_75eqej-w','DW Arabic':'UC30ditU5JI16o5NbFsHde_Q','Al Ghad':'UCH4UNKBHSNwstan99YDoCVg'}
def norm(n):
    n=re.sub(r'\(.*?\)|\[.*?\]','',n).lower()
    n=re.sub(r'\b(hd|sd|tv|channel|عربية)\b','',n)
    return re.sub(r'[^a-z0-9\u0600-\u06ff]','',n)
def q(n):
    m=re.search(r'(\d{3,4})p',n);return int(m.group(1)) if m else 0
by={}
for c in live:
    k=norm(c['name']);e=by.setdefault(k,{'name':re.sub(r'\s*\(.*?\)|\s*\[.*?\]','',c['name']).strip(),'logo':c['logo'],'group':c['group'] or 'General','sources':[]})
    e['sources'].append({'type':'hls','url':c['url'],'ref':c['referrer'],'q':q(c['name'])})
    if not e['logo']:e['logo']=c['logo']
yk={norm(n):(n,i) for n,i in YT.items()}
for k,(n,i) in yk.items():
    e=by.get(k) or by.setdefault(k,{'name':n,'logo':'','group':'News','sources':[]})
    e['sources'].append({'type':'yt','id':i})
out=[]
for e in by.values():
    e['sources'].sort(key=lambda s:(s['type']=='yt',-s.get('q',0)))
    out.append(e)
out.sort(key=lambda e:(e['group'],e['name'].lower()))
json.dump(out,open('public/channels.json','w'),ensure_ascii=False)
print(len(out),'channels;',sum(1 for e in out if len({s['type'] for s in e['sources']})>1),'with both sources;',sum(1 for e in out if len(e['sources'])>1),'with fallback')
