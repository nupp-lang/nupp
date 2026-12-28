local gb=require("nupp.core.guestbuild"); gb.packageLibraries(); gb.singleProgram()
local root=os.getenv("NUPP_COMPILER_ROOT"); local p=gb.checkedProject(root); local c={}; local n=0
for _,f in ipairs(p.projectFiles()) do local r=f:sub(1,#root)==root and f:sub(#root+2) or f; local top=r:match("^([^/]+)") ; if top=="build" or top=="src" then top=r:match("^([^/]+/[^/]+)") end c[top]=(c[top] or 0)+1; n=n+1 end
local k={}; for t,v in pairs(c) do k[#k+1]=("%5d %s"):format(v,t) end table.sort(k); io.stderr:write(n,"\n",table.concat(k,"\n"),"\n")
