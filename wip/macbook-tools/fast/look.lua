local gb=require("nupp.core.guestbuild"); local ps=require("nupp.core.piecestore"); local pc=require("nupp.compiler.vm.piececontracts"); local fp=require("nupp.compiler.project.fingerprint"); local dg=fp.contentDigest(true)
local f=io.open(arg[1],"rb"); local s=f:read("*a"); f:close(); local len=tonumber(s:match("^(%d+)\n")); local rec=ps.decodePiece(s:sub(#tostring(len)+2+len))
local dir=os.getenv("NUPP_CACHE_HOME").."/pieces/"; local T={read=0,digest=0,decode=0,contracts=0}; local bytes=0; local keep={}; local big={}
local function t(n,g) local a=os.monotonic(); local r=g(); local d=os.monotonic()-a; T[n]=T[n]+d; return r,d end
for i,e in ipairs(rec.modules) do
 local x=t("read",function() local h=io.open(dir..e.key,"rb"); local y=h:read("*a"); h:close(); return y end); bytes=bytes+#x
 local l=tonumber(x:match("^(%d+)\n")); local b=x:sub(#tostring(l)+2+l)
 t("digest",function() return dg(b) end)
 local p=t("decode",function() return ps.decodePiece(b) end)
 local _,d=t("contracts",function() return pc.check(p) end); big[#big+1]={d,e.name}; keep[i]=p end
for k,v in pairs(T) do io.stderr:write(("%8.0f ms %s\n"):format(v,k)) end io.stderr:write("bytes ",bytes,"\n"); table.sort(big,function(a,b) return a[1]>b[1] end); for i=1,6 do io.stderr:write(("%6.0f %s\n"):format(big[i][1],big[i][2])) end
