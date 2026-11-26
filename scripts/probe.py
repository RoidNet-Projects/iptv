import re,json,sys,urllib.request,concurrent.futures as cf
txt=open(sys.argv[1],encoding='utf-8').read().splitlines()
ch=[];cur=None
for l in txt:
    if l.startswith('#EXTINF'):
        n=l.rsplit(',',1)[-1].strip()
        g=re.search(r'group-title="([^"]*)"',l);lg=re.search(r'tvg-logo="([^"]*)"',l)
        ref=re.search(r'http-referrer="([^"]*)"',l)
        cur={'name':n,'group':g.group(1) if g else '','logo':lg.group(1) if lg else '','referrer':ref.group(1) if ref else ''}
    elif l.startswith('http') and cur:
        cur['url']=l.strip();ch.append(cur);cur=None
def ok(c):
    try:
        h={'User-Agent':'Mozilla/5.0'}
        if c['referrer']:h['Referer']=c['referrer']
        r=urllib.request.urlopen(urllib.request.Request(c['url'],headers=h),timeout=7)
        d=r.read(2000)
        return r.status==200 and (b'#EXTM3U' in d or b'EXT-X' in d)
    except Exception: return False
with cf.ThreadPoolExecutor(40) as ex: res=list(ex.map(ok,ch))
live=[c for c,r in zip(ch,res) if r]
json.dump(live,open('channels.json','w'),ensure_ascii=False,indent=1)
print(len(ch),'total',len(live),'live')
