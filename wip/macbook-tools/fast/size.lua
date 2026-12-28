local gb=require("nupp.core.guestbuild"); local ps=require("nupp.core.piecestore")
local f=io.open(arg[1],"rb"); local s=f:read("*a"); f:close(); local len=tonumber(s:match("^(%d+)\n")); local rec=ps.decodePiece(s:sub(#tostring(len)+2+len))
local dir=os.getenv("NUPP_CACHE_HOME").."/pieces/"; local S,C={},{}; local function add(k,v) S[k]=(S[k] or 0)+v; C[k]=(C[k] or 0)+1 end
local function enc(v) local ok,b=pcall(ps.encodePiece,v); return ok and #b or 0 end
local T={}
for i=1,#rec.modules,8 do local e=rec.modules[i]
 local h=io.open(dir..e.key,"rb"); local x=h:read("*a"); h:close(); local l=tonumber(x:match("^(%d+)\n")); local b=x:sub(#tostring(l)+2+l); add("WHOLE",#b)
 local p=ps.decodePiece(b)
 for k,v in pairs(p) do local z=enc({v}); add("piece."..tostring(k),z); local a=os.monotonic(); local eb=select(2,pcall(ps.encodePiece,{v})); if type(eb)=="string" then a=os.monotonic(); ps.decodePiece(eb); T["piece."..tostring(k)]=(T["piece."..tostring(k)] or 0)+os.monotonic()-a end
  if (k=="functions" or k=="semantic" or k=="graphs" or k=="versions") and type(v)=="table" then for _,fn in pairs(v) do if type(fn)=="table" then for fk,fv in pairs(fn) do add(k..".*."..tostring(type(fk)=="number" and "#" or fk),enc({fv})) end end end end end end
local L={}; for k,v in pairs(S) do L[#L+1]={v,k} end table.sort(L,function(a,b) return a[1]>b[1] end)
for i=1,math.min(34,#L) do io.stderr:write(("%10d %6d %6s %s\n"):format(L[i][1],C[L[i][2]],T[L[i][2]] and ("%.0f"):format(T[L[i][2]]) or "",L[i][2])) end
