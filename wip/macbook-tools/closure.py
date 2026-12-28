import os,re,sys
files={}
for d,_,fs in os.walk('src'):
    for f in fs:
        if f.endswith('.nupp') and not f.endswith('.d.nupp'):
            p=os.path.join(d,f); m=p[4:-5].replace('/','.'); m=m[:-5] if m.endswith('.init') else m; files[m]=p
text={m:open(p,errors='replace').read() for m,p in files.items()}
size={m:t.count('\n') for m,t in text.items()}
dep={m:{x for x in re.findall(r'require\(\s*"([\w.]+)"',t)+re.findall(r'^\s*import ([\w.]+)',t,re.M) if x in files and x!=m} for m,t in text.items()}
def clo(m):
    s={m}; q=[m]
    while q:
        for x in dep[q.pop()]:
            if x not in s: s.add(x); q.append(x)
    return s
c={m:clo(m) for m in files}
L={m:sum(size[x] for x in c[m]) for m in files}
tot=sum(size.values()); v=sorted(L.values()); print(len(files),'modules',tot,'lines; median closure',v[len(v)//2],'lines; modules', sorted(len(x) for x in c.values())[len(c)//2])
# the check's own seeded order
paths=sorted(files[m] for m in files); by={files[m]:m for m in files}
st=20261226%2147483647+1
def roll(b):
    global st; st=st*16807%2147483647; return st%b+1
for at in range(len(paths),1,-1):
    o=roll(at); paths[at-1],paths[o-1]=paths[o-1],paths[at-1]
seen=set(); 
for p in paths[:6]:
    m=by[p]; new=c[m]-seen; seen|=c[m]; print(p,'closure',len(c[m]),'modules',L[m],'lines; new',sum(size[x] for x in new))
small=[m for m in files if L[m]<1500]; print('modules with a closure under 1500 lines:',len(small))
for cap in (3000,6000,12000):
    seen=set();n=0;t=0
    for p in paths:
        m=by[p]; new=c[m]-seen; k=sum(size[x] for x in new)
        if k<=600 and t+k<=cap: seen|=c[m]; t+=k; n+=1
    print('cap',cap,'lines: first pass gives',n,'cases')
