# tconv.py [-w] [--report]: tests and bench, code outside string literals.
#  1. `local NAME: T = require` (the alias tests call modules through) becomes
#     `local NAME: T = loading.image`, with `import nupp.internal.loading` added after the last import.
#  2. Reports every other `require` left outside strings and comments.
import re,subprocess,sys
write='-w' in sys.argv
files=subprocess.run(['git','ls-files','tests/*.nupp','bench/*.nupp'],capture_output=True,text=True).stdout.split()
def spans(t):
    # yields (kind, start, end): kind in code, str, com
    i=0;n=len(t);s=0;out=[]
    while i<n:
        if t.startswith('--',i):
            m=re.match(r'--\[(=*)\[',t[i:])
            if m:
                e=t.find(']'+m.group(1)+']',i); e=n if e<0 else e+len(m.group(1))+2
            else:
                e=t.find('\n',i); e=n if e<0 else e
            out.append(('code',s,i)); out.append(('com',i,e)); i=s=e; continue
        c=t[i]
        m=re.match(r'\[(=*)\[',t[i:]) if c=='[' else None
        if m:
            e=t.find(']'+m.group(1)+']',i); e=n if e<0 else e+len(m.group(1))+2
            out.append(('code',s,i)); out.append(('str',i,e)); i=s=e; continue
        if c in '"\'':
            j=i+1
            while j<n and t[j]!=c and t[j]!='\n':
                j+=2 if t[j]=='\\' else 1
            j=min(j+1,n); out.append(('code',s,i)); out.append(('str',i,j)); i=s=j; continue
        i+=1
    out.append(('code',s,n)); return out
ALIAS=re.compile(r'^([ \t]*(?:local|const) \w+: [^=\n]+ = )require[ \t]*$',re.M)
st={'alias':0,'files':0,'clash':[],'left':0}; left=[]
for f in files:
    t=open(f).read(); sp=spans(t); code=''.join(t[a:b] if k=='code' else ' '*(b-a) if '\n' not in t[a:b] else re.sub(r'[^\n]',' ',t[a:b]) for k,a,b in sp)
    ms=list(ALIAS.finditer(code)); new=t
    if ms:
        if re.search(r'(?<![.\w])loading\b',code) and not re.search(r'^import nupp\.internal\.loading$',code,re.M):
            st['clash'].append(f)
        else:
            for m in reversed(ms):
                new=new[:m.start()]+m.group(1)+'loading.image'+new[m.end():]
            if not re.search(r'^import nupp\.internal\.loading$',code,re.M):
                L=new.split('\n'); CL=code.split('\n')
                imps=[i for i,l in enumerate(CL) if l.startswith('import ')]
                first=ms[0].start(); fl=code.count('\n',0,first)
                imps=[i for i in imps if i<fl]
                if imps: at=imps[-1]+1
                else:
                    at=0
                    while at<fl and (CL[at].strip()=='' and L[at].strip()!=''): at+=1
                L.insert(at,'import nupp.internal.loading'); new='\n'.join(L)
            st['alias']+=len(ms); st['files']+=1
    if f in st['clash']: continue
    # 2. every other `require` in code: a types-only destructure becomes a braces import,
    #    anything else calls the loader (`require = ...` as a table key stays).
    t1=new; sp=spans(t1); code=''.join(t1[x:y] if k=='code' else re.sub(r'[^\n]',' ',t1[x:y]) for k,x,y in sp)
    edits=[]; addimps=[]
    for m in re.finditer(r'^[ \t]*(?:local|const) \{((?:\s*type \w+,?)+)\s*\} = require\(\s*\)[ \t]*$',code,re.M):
        pass
    for m in re.finditer(r'(?<![.\w])require\b(?!\s*=[^=])',code):
        ls=code.rfind('\n',0,m.start())+1; le=code.find('\n',m.start()); le=len(code) if le<0 else le
        line=t1[ls:le]
        d=re.match(r'^([ \t]*)(?:local|const) \{((?:\s*type \w+\s*,?)+)\} = require\("([\w.]+)"\)[ \t]*$',line)
        if d and d.group(1)=='':
            names=re.findall(r'type (\w+)',d.group(2)); edits.append((ls,le,'')); addimps.append('import %s.{%s}'%(d.group(3),', '.join(names))); continue
        edits.append((m.start(),m.end(),'loading.image')); st['left']+=1
    if edits:
        for x,y,r in sorted(edits,reverse=True): t1=t1[:x]+r+t1[y:]
        L=t1.split('\n'); CL=[l for l in L]
        need=[] if any(l=='import nupp.internal.loading' for l in L) or not any(r=='loading.image' for _,_,r in edits) else ['import nupp.internal.loading']
        if re.search(r'(?<![.\w])loading\b',code) and need: st['clash'].append(f); continue
        need+=addimps
        if need:
            imps=[i for i,l in enumerate(L) if l.startswith('import ')]
            if imps: at=imps[-1]+1
            else:
                at=0
                while at<len(L) and (L[at].startswith('@!') or L[at].startswith('--') or (L[at].strip()=='' and at+1<len(L) and (L[at+1].startswith('--') or L[at+1].startswith('@!')))): at+=1
            for k,l in enumerate(need): L.insert(at+k,l)
        new='\n'.join(L); st['files2']=st.get('files2',0)+1
    if write and new!=t: open(f,'w').write(new)
print({k:(v if k!='clash' else len(v)) for k,v in st.items()}); print('clash:',st['clash'][:10])
open('tleft.txt','w').write('\n'.join(left)+'\n')
