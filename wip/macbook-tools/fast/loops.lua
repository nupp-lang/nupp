local f=assert(io.open(arg[1],"rb")); local t=f:read("*a"); f:close()
local len=tonumber(t:match("^(%d+)\n")); local at=#tostring(len)+2
local r=(require("nupp.core.piecestore")).decodePiece(t:sub(at+len))
local F={moduleCallGuarantees=true,moduleCallGuarantee=true,moduleCallableFact=true}
local E={}
for _,e in ipairs(r.modules) do E[e.name]=e end
for k,e in pairs(r.outside) do E[k]=e end
local function comps(edges)
  local index,low,stack,on,n,out={}, {}, {}, {}, 0, {}
  local function go(v) n=n+1 index[v]=n low[v]=n stack[#stack+1]=v on[v]=true
    for w in pairs(edges[v] or {}) do if E[w] then if not index[w] then go(w) low[v]=math.min(low[v],low[w]) elseif on[w] then low[v]=math.min(low[v],index[w]) end end end
    if low[v]==index[v] then local c={} repeat local w=table.remove(stack) on[w]=nil c[#c+1]=w until w==v if #c>1 then out[#out+1]=c end end end
  local names={} for k in pairs(E) do names[#names+1]=k end table.sort(names)
  for _,k in ipairs(names) do if not index[k] then go(k) end end
  table.sort(out,function(a,b) return #a>#b end) return out end
local reads,facts,kinds={}, {}, {}
for k,e in pairs(E) do reads[k]={} facts[k]={}
  for _,x in ipairs(e.reads or {}) do reads[k][x]=true end
  for _,d in ipairs(e.deps or {}) do if F[d.name] and type(d.key)=="string" then local m=d.key:match("^([^%z]+)") facts[k][m]=true kinds[d.name]=(kinds[d.name] or 0)+1 end end end
for k,v in pairs(kinds) do print(k,v) end
for name,g in pairs{reads=reads,facts=facts} do local c=comps(g) print(name,"loops",#c) for i,x in ipairs(c) do table.sort(x) print(#x,table.concat(x," "):sub(1,1800)) end end
local shown=0
for _,d in ipairs(E["nupp.compiler.check.resolve"].deps) do if F[d.name] and shown<12 then shown=shown+1 print(d.name,(tostring(d.key):gsub("%z","|")),tostring(d.fingerprint):sub(1,80)) end end
