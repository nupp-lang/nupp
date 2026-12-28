cd /Volumes/bigbertha/nupp-wt/fast-rebuild || exit 1
export NUPP_CORE_BUILD_JOBS=7 NUPP_NATIVE_JOBS=7 NUPP_CACHE_HOME=/Volumes/bigbertha/caches/nupp TMPDIR=/Volumes/bigbertha/nupp-wt/tmp NUPP_COMPILE_CACHE_TRACE=1
perl -MPOSIX -MTime::HiRes=time -e '$|=1; my $s=time; open(P,"-|","sh","-c","$ARGV[0] 2>&1") or die; while(<P>){printf "%7.1f %s",time-$s,$_} close P; printf "%7.1f done, exit %d\n",time-$s,$?>>8' "${1:-./bin/nupp --version}"
