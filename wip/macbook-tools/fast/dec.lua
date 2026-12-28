local old=require("nupp.compiler.project.plaincodec"); local new=require("nupp.compiler.project.plaincodecnew")
local f=io.open(arg[1],"rb"); local s=f:read("*a"); f:close(); local len=tonumber(s:match("^(%d+)\n")); local rb=s:sub(#tostring(len)+2+len)
local cs={strict=false,checksum=function(b) return nil end}
local np=require("nupp.compiler.project.nativeplaincodec"); local rec=np.decode(rb)
local function eq(a,b,seen) if a==b then return true end if type(a)~="table" or type(b)~="table" then return a~=a and b~=b end if seen[a] then return seen[a]==b end seen[a]=b
 local ka,va=next(a); local kb,vb=next(b); while ka~=nil do if type(ka)~="table" and ka~=kb then return false end if type(ka)=="table" and not eq(ka,kb,seen) then return false end if math.type(va)~=math.type(vb) or not eq(va,vb,seen) then return false end ka,va=next(a,ka); kb,vb=next(b,kb) end return kb==nil end
local dir=os.getenv("NUPP_CACHE_HOME").."/pieces/"; local To,Tn,n,bad=0,0,0,0
local function word(x) local a,b,c,d=x:byte(18,21); return a+b*256+c*65536+d*16777216 end
for i=1,#rec.modules,4 do local e=rec.modules[i]; local h=io.open(dir..e.key,"rb"); local x=h:read("*a"); h:close(); local l=tonumber(x:match("^(%d+)\n")); local b=x:sub(#tostring(l)+2+l)
 local w=word(b); local o={strict=false,checksum=function() return w end}
 local a=os.monotonic(); local p=old.decode(b,o); local m=os.monotonic(); local q=new.decode(b,o); local z=os.monotonic(); To=To+m-a; Tn=Tn+z-m; n=n+1; if not eq(p,q,{}) then bad=bad+1 end end
io.stderr:write(("pieces %d different %d old %.0f ms new %.0f ms\n"):format(n,bad,To,Tn))
