# tprog.py [-w]: test programs written as string literals in tests and bench.
# A top-level load of a program becomes an import, keeping every line where it was:
#   local A = require("m.leaf")        -> import m.leaf            (A == leaf)
#   local A = require("m.leaf")        -> import m.leaf local A = leaf
#   local {type T, type U} = require("m")  -> import m.{T, U}
#   local {f, g} = require("m.leaf")   -> import m.leaf local f = leaf.f local g = leaf.g
# Imports must precede every other statement, so the `local A = leaf` parts of a run of loads at the head
# go on the line of the last one, and a load further down leaves `local A = leaf` in place and puts its
# import on the line of the last head import (or in front of the first statement).
# Left alone: loads inside functions, computed names, `require("m").member`, modules with no source.
import re,subprocess,sys
write='-w' in sys.argv
files=subprocess.run(['git','ls-files','tests/*.nupp','bench/*.nupp'],capture_output=True,text=True).stdout.split()
NOSRC={'coroutine','ffi','jit','bit','utf8','string.buffer','table.new','table.clear','jit.util','jit.opt'}
st={'loads':0,'aliased':0,'types':0,'values':0,'late':0,'files':0,'skipped':0}
def spans(t):
    i=0;n=len(t);s=0;out=[]
    while i<n:
        if t.startswith('--',i):
            m=re.match(r'--\[(=*)\[',t[i:i+12])
            if m:
                e=t.find(']'+m.group(1)+']',i); e=n if e<0 else e+len(m.group(1))+2
            else:
                e=t.find('\n',i); e=n if e<0 else e
            out.append(('code',s,i)); out.append(('com',i,e)); i=s=e; continue
        c=t[i]
        m=re.match(r'\[(=*)\[',t[i:i+12]) if c=='[' else None
        if m:
            e=t.find(']'+m.group(1)+']',i); e=n if e<0 else e+len(m.group(1))+2
            out.append(('code',s,i)); out.append(('long',i,e)); i=s=e; continue
        if c in '"\'':
            j=i+1
            while j<n and t[j]!=c and t[j]!='\n':
                j+=2 if t[j]=='\\' else 1
            j=min(j+1,n); out.append(('code',s,i)); out.append(('str',i,j)); i=s=j; continue
        i+=1
    out.append(('code',s,n)); return out
def convert(text,q,nl):
    Q=re.escape(q)
    lines=text.split(nl)
    LOAD=re.compile(r'^(\s*)(local|const) (\w+)(?:: any)? = require\(%s([\w.]+)%s\)(?: as any)?\s*$'%(Q,Q))
    DEST=re.compile(r'^(\s*)(local|const) \{([^}]*)\} = require\(%s([\w.]+)%s\)\s*$'%(Q,Q))
    nonblank=[l for l in lines if l.strip()]
    if not nonblank: return text
    base=min(len(l)-len(l.lstrip()) for l in nonblank)
    head=True; lastimp=None; firststmt=None; pend=[]; did=False
    def flush():
        nonlocal pend
        if pend and lastimp is not None:
            lines[lastimp]=lines[lastimp].rstrip()+' '+' '.join(pend); pend=[]
    for i,s in enumerate(lines):
        b=s.strip()
        if b=='' or b.startswith('--') or b.startswith('@!'): continue
        ind=len(s)-len(s.lstrip())
        if b.startswith('import ') and ind==base and head:
            lastimp=i; continue
        m=LOAD.match(s); d=DEST.match(s)
        if (m or d) and ind==base:
            pad=(m or d).group(1); kw=(m or d).group(2); mod=(m or d).group(4); leaf=mod.split('.')[-1]
            if mod in NOSRC or '%' in mod:
                st['skipped']+=1
                if head: head=False; firststmt=i if firststmt is None else firststmt; flush()
                continue
            imp='import '+mod; after=[]
            if m:
                a=m.group(3)
                if a!=leaf: after.append('%s %s = %s'%(kw,a,leaf)); st['aliased']+=1
            else:
                parts=[p.strip() for p in d.group(3).split(',') if p.strip()]
                if any(' as ' in p or '=' in p or ':' in p for p in parts): 
                    st['skipped']+=1
                    if head: head=False; firststmt=i if firststmt is None else firststmt; flush()
                    continue
                ts=[p[5:].strip() for p in parts if p.startswith('type ')]; vs=[p for p in parts if not p.startswith('type ')]
                if ts and not vs: imp='import %s.{%s}'%(mod,', '.join(ts)); st['types']+=1
                elif vs and not ts:
                    after+=['%s %s = %s.%s'%(kw,v,leaf,v) for v in vs]; st['values']+=1
                else:
                    st['skipped']+=1
                    if head: head=False; firststmt=i if firststmt is None else firststmt; flush()
                    continue
            did=True; st['loads']+=1
            if head:
                lines[i]=pad+imp; lastimp=i; pend+=after
            else:
                st['late']+=1
                if not after:
                    after=['']  # the line keeps its place, empty
                lines[i]=pad+' '.join(x for x in after if x)
                if lastimp is not None: lines[lastimp]=lines[lastimp].rstrip()+' '+imp if False else lines[lastimp]
                # an import cannot follow a statement on its line, so it goes in front of the first statement
                tgt=firststmt
                k=lines[tgt]; kp=k[:len(k)-len(k.lstrip())]
                lines[tgt]=kp+imp+' '+k.lstrip()
            continue
        if head:
            head=False; firststmt=i; flush()
    flush()
    if pend:  # the program was only loads
        lines[lastimp]=lines[lastimp].rstrip()+' '+' '.join(pend)
    return nl.join(lines) if did else text
for f in files:
    t=open(f).read(); out=[]; changed=False
    for k,a,b in spans(t):
        seg=t[a:b]
        if k=='long' and 'require(' in seg:
            m=re.match(r'\[(=*)\[',seg); o=len(m.group(0)); c=len(m.group(1))+2
            new=convert(seg[o:-c],'"','\n')
            if new!=seg[o:-c]: changed=True; seg=seg[:o]+new+seg[-c:]
        elif k=='str' and seg.startswith('"') and 'require(' in seg and seg.endswith('"'):
            new=convert(seg[1:-1],'\\"','\\n')
            if new!=seg[1:-1]: changed=True; seg='"'+new+'"'
        out.append(seg)
    if changed:
        st['files']+=1
        if write: open(f,'w').write(''.join(out))
print(st)
