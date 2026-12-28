# edit.sh body|resolve|layout : makes one edit, then times the rebuild
W=/Volumes/bigbertha/nupp-wt; cd $W/fast-rebuild || exit 1
python3 - "$1" <<'P' || exit 1
import sys; sys.path.insert(0,'bench/compiler-reuse'); sys.dont_write_bytecode=True
import edits
k=sys.argv[1]
p=edits.TARGET if k!='resolve' else 'src/nupp/compiler/check/resolve.nupp'
s=open(p).read()
if k=='resolve':
    a=open('/Volumes/bigbertha/nupp-wt/tmp/fast/resolve.old').read().rstrip('\n'); b=open('/Volumes/bigbertha/nupp-wt/tmp/fast/resolve.new').read().rstrip('\n')
    assert s.count(a)==1; s=s.replace(a,b)
else: s=getattr(edits,k)(s)
open(p,'w').write(s)
P
git diff --stat 2>/dev/null
bash $W/tmp/fast/build.sh
