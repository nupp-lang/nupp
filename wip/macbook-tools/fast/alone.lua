local f=assert(io.open(arg[1],"rb")); local t=f:read("*a"); f:close()
local len=tonumber(t:match("^(%d+)\n")); local at=#tostring(len)+2
local r=(require("nupp.core.piecestore")).decodePiece(t:sub(at+len))
local k=require("nupp.core.keptcatalognew")
local by={} for _,e in ipairs(r.modules) do by[e.name]=e end
local kept={record=r,byName=by}
for _,n in ipairs{"nupp.compiler.check.resolve","nupp.compiler.check","nupp.compiler.vm.graph","nupp.compiler.vm.nativeunit","nupp.compiler.vm.nativephysical","nupp.cli.internal.terminal","nupp.compiler.types.narrowing"} do
  local s=os.clock() local a=k.checksAlone(kept,{[n]=by[n]}) local c=os.clock()
  local i=k.interfacesAround(kept,{[n]=by[n]}) local offered,missing,declares=0,0,0
  for m in pairs(by) do local x=i(m,{}) if x then offered=offered+1 if x.declares then declares=declares+1 end else missing=missing+1 end end
  print(n,"alone",a,"offered",offered,"missing",missing,"declares",declares,("%.2fs %.2fs"):format(c-s,os.clock()-c)) end
local re={} for a,b in pairs(by["nupp.compiler.check.resolve"]) do re[a]=b end
re.deps={{name="moduleCallableFact",key="nupp.compiler.check\0x\0callableEffects"}}
print("resolve reading a fact of check",k.checksAlone(kept,{["nupp.compiler.check.resolve"]=re},{["nupp.compiler.check.resolve"]=re}))
