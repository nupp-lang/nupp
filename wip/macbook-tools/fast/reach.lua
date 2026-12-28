local f=assert(io.open(arg[1],"rb")); local t=f:read("*a"); f:close()
local len=tonumber(t:match("^(%d+)\n")); local at=#tostring(len)+2
local load_=(require("nupp.core.piecestore")).decodePiece
local r=load_(t:sub(at+len))
local n=0; local reads={}
for _,e in ipairs(r.modules) do reads[e.name]=e; n=n+1 end
local o=0; for k,e in pairs(r.outside) do reads[k]=e; o=o+1 end
print("modules",n,"outside",o)
for k,v in pairs(r.modules[1]) do print("field",k,type(v)) end
local rev={}
for name,e in pairs(reads) do for _,x in ipairs(e.reads or {}) do rev[x]=rev[x] or {}; rev[x][#rev[x]+1]=name end end
local src={}
local function text(e) if not e.path then return "" end local h=io.open(e.path,"rb") if not h then return "" end local s=h:read("*a") h:close() return s end
local function walk(start,skip)
  local seen={[start]=true}; local q={start}; local i=1; local via={}
  while q[i] do for _,m in ipairs(rev[q[i]] or {}) do if not seen[m] and not (skip and skip(m,q[i])) then seen[m]=true; via[m]=q[i]; q[#q+1]=m end end i=i+1 end
  return q,via,seen
end
local q,via,seen=walk("nupp.cli.internal.terminal"); print("reach now",#q,"has check",seen["nupp.compiler.check"],"corecallvalues",seen["nupp.runtime.corecallvalues"])
local function chain(via,m) local c=m; while via[m] do m=via[m]; c=c.." <- "..m end return c end
if seen["nupp.compiler.check"] then print(chain(via,"nupp.compiler.check")) end
print("readers of debug.bench:"); for _,m in ipairs(rev["debug.bench"] or {}) do print("  ",m) end
for _,x in ipairs{"nupp.cli.internal.terminal","nupp.cli.internal.application","nupp.cli.internal.tablebuilder","io.cli"} do local l=rev[x] or {}; table.sort(l); print("readers of "..x,#l,table.concat(l," ")) end
local function falsebench(m,d) return d=="debug.bench" and not text(reads[m]):find('"debug.bench"',1,true) end
q,via,seen=walk("nupp.cli.internal.terminal",falsebench); print("reach after fix",#q,"has check",seen["nupp.compiler.check"]); if seen["nupp.compiler.check"] then print(chain(via,"nupp.compiler.check")) end
table.sort(q); print(table.concat(q," "))
