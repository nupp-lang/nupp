local SKIP={moduleCallGuarantees=true,moduleCallGuarantee=true,moduleCallableFact=true}
local t0=os.monotonic(); local function lap(n) local t=os.monotonic(); io.stderr:write(("%8.0f ms  %s\n"):format(t-t0,n)); t0=os.monotonic() end
local gb=require("nupp.core.guestbuild"); local ps=require("nupp.core.piecestore"); local kc=require("nupp.core.keptcatalog"); local cp=require("nupp.compiler.vm.corepiece"); local ct=require("nupp.compiler.vm.coretarget")
lap("load modules")
local root=os.getenv("NUPP_COMPILER_ROOT")
gb.packageLibraries(); gb.singleProgram(); lap("package libraries")
local project=gb.checkedProject(root); lap("open project")
local target=ct.capture(); lap("target")
local f=io.open(arg[1],"rb"); local s=f:read("*a"); f:close(); local len=tonumber(s:match("^(%d+)\n")); local rec=ps.decodePiece(s:sub(#tostring(len)+2+len)); lap("decode the record by hand")
ps.remember(root,table.concat({rec.format,"corecompiler",tostring(cp.VERSION),ps.librariesOf(project)},"\0"),rec,target); lap("save the record for this compiler (not in a build)")

local kept=kc.plan(root,"corecompiler",cp.VERSION,project,rec.names,target); lap("plan")
if not kept then io.stderr:write("plan refused\n"); os.exit(0) end
local nd,no=0,0; for k in pairs(kept.dirty) do nd=nd+1 end; for k in pairs(kept.outsideDirty) do no=no+1 end; io.stderr:write("dirty ",nd," outside ",no," modules ",#kept.record.modules,"\n")
local cyc={}; for _,n in ipairs(kept.record.cyclic) do cyc[n]=true end
local mods={}; for i,e in ipairs(kept.record.modules) do mods[i]={name=e.name,path=e.path,source=e.source,loads=e.loads,exported=e.exported,dynamicRequires=e.dynamicRequires,witnesses=e.witnesses} end
local store=ps.open(root,{modules=mods,entry=#mods-1,cyclic=cyc,checkedProject=project,runtimeTarget=target},nil); lap("open store")
local n=0; for _,e in ipairs(kept.record.modules) do if store.present(e.key) then n=n+1 end end lap("present x"..n)
kc.initializerResults(kept); lap("initializer results")
local pieces,total={},0; for i,e in ipairs(kept.record.modules) do local p=store.lookup(e.key); if p then pieces[i]=p; total=total+1 end end lap("look up pieces x"..total)
local prev={["nupp.cli.internal.terminal"]=true}; kc.interfaceReader(kept,{["nupp.cli.internal.terminal"]=kept.byName["nupp.cli.internal.terminal"]}); lap("interface reader")
kc.readersOf(kept,prev); lap("readers")
io.stderr:write("heap MB ",math.floor(collectgarbage("count")/1024),"\n")
if total==#mods then local link=require("nupp.compiler.vm.corelink"); local ok,x=pcall(link.link,pieces,mods[#mods].name,nil,nil); lap("link "..tostring(ok)..(ok and "" or tostring(x))) else io.stderr:write("no link: ",total," of ",#mods,"\n") end
