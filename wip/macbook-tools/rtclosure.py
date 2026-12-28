import re,os,sys,collections
root='.'
src=open('src/nupp/core/guestbuild.nupp').read()
m=re.search(r'const RUNTIME[^{]*\{(.*?)\n\}',src,re.S)
names=re.findall(r'"([\w.]+)"',m.group(1)); print(len(names),'RUNTIME')
sv=open('src/nupp/compiler/vm/nativeservice.nupp').read()
proved=re.findall(r'\{\s*"(nupp\.[\w.]+)"\s*,\s*"(src/[^"]+)"\s*\}',sv)
start=['nupp.runtime.core.'+n for n in names]+[p[0] for p in proved]
def find(n):
    b='src/'+n.replace('.','/')
    for s in ('.nupp','/init.nupp','.lua'):
        if os.path.exists(b+s): return b+s
seen={};q=[(n,None) for n in start]
while q:
    n,by=q.pop()
    if n in seen: continue
    p=find(n); seen[n]=(p,by)
    if p:
        t=open(p).read()
        for r in re.findall(r'''require\s*\(?\s*["']([\w.]+)["']''',t): q.append((r,n))
d=collections.Counter(os.path.dirname(p) if p else 'none' for p,_ in seen.values())
for k,v in sorted(d.items()): print(v,k)
for n,(p,by) in sorted(seen.items()):
    if not p or not p.startswith('src/nupp/runtime/'): print(n,p,'<-',by)
