# Lists the imports in src that create or grow an import cycle between two commits, and every module that imports itself in the newer one.
# Run from the root of a checkout, with any two commits or trees:  python3 -I newedges.py OLD NEW
# It reads the text of the files, so it needs no build. It sees imports and requires bound at the top level, not late requires.
import re,subprocess,sys
sys.setrecursionlimit(100000)
def graph(r):
    fs=[f for f in subprocess.run(['git','ls-tree','-r','--name-only',r,'src'],capture_output=True,text=True).stdout.split('\n') if f.endswith('.nupp')]
    mod={}
    for f in fs:
        m=f[4:-5].replace('/','.'); mod[m[:-5] if m.endswith('.init') else m]=f
    p=subprocess.run(['git','cat-file','--batch'],input='\n'.join(f'{r}:{f}' for f in mod.values()),capture_output=True,text=True,encoding='latin1').stdout
    D={};own=[];i=0
    for m in mod:
        h=p[i:p.index('\n',i)]; n=int(h.split()[2]); i+=len(h)+1; t=p[i:i+n]; i+=n+1
        t=re.sub(r'--\[(=*)\[.*?\]\1\]','',t,flags=re.S)
        names=set(re.findall(r'(?m)^import ([\w.]+?)(?:\.\{.*)?[ \t]*$',t)+re.findall(r'(?m)^(?:local|const)\s[^\n]*require\("([\w.]+)"\)',t))
        if m in names: own.append(mod[m])
        D[m]={x for x in names if x in mod and x!=m}
    return D,own
def scc(D):
    idx={};low={};st=[];on=set();out={};k=[0]
    def go(v):
        idx[v]=low[v]=k[0];k[0]+=1;st.append(v);on.add(v)
        for w in D[v]:
            if w not in idx: go(w);low[v]=min(low[v],low[w])
            elif w in on: low[v]=min(low[v],idx[w])
        if low[v]==idx[v]:
            c=set()
            while True:
                w=st.pop();on.discard(w);c.add(w)
                if w==v: break
            for w in c: out[w]=frozenset(c)
    for v in D:
        if v not in idx: go(v)
    return out
(a,_),(b,own)=map(graph,sys.argv[1:3]); A,B=scc(a),scc(b)
print('modules that import themselves:',*(own or ['none']),sep='\n   ')
for c in sorted({c for c in B.values() if len(c)>1},key=len):
    was=max((len(A.get(x,())) for x in c),default=0)
    new=[(x,y) for x in sorted(c) for y in sorted(b[x]&c) if y not in a.get(x,())]
    if new: print(f'\ncycle of {len(c)} (was {was}); new top-level imports inside it:'); [print('  ',x,'->',y) for x,y in new]
