local gb=require("nupp.core.guestbuild"); gb.packageLibraries(); gb.singleProgram()
local root=os.getenv("NUPP_COMPILER_ROOT"); local p=gb.checkedProject(root)
local parser=require("nupp.compiler.syntax.parser"); local header=require("nupp.compiler.project.header"); local env=require("nupp.compiler.project.env")
local fp=require("nupp.compiler.project.fingerprint"); local dg=fp.contentDigest(true)
local n,bad,hit=0,0,0; local a=os.monotonic()
for _,path in ipairs(p.projectFiles()) do local text=p.fileText(path)
  if p.cachedHeader and p.cachedHeader(path) then hit=hit+1 else
  local ok,h=pcall(function() local t=parser.parse(text,path); return header.of(path,env.moduleNameForPath(p.env,path),t) end)
  if ok and p.rememberHeader(h,dg(text)) then n=n+1 else bad=bad+1; if bad<4 then io.stderr:write(path," ",tostring(h),"\n") end end end
  if n%200==199 then collectgarbage("collect") end end
io.stderr:write("filled ",n," hit ",hit," refused ",bad," in ",math.floor(os.monotonic()-a)," ms, MB ",math.floor(collectgarbage("count")/1024),"\n")
collectgarbage("collect"); p.headerStore.save(); io.stderr:write("saved\n")
