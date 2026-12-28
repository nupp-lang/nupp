local parser=require("nupp.compiler.syntax.parser"); local header=require("nupp.compiler.project.header")
local src="local store = {keep = function(value: integer): integer return value end}\nlocal kept = store.keep(1)\n"
local p=parser.parse(src,"keeper.nupp")
for _,n in ipairs{"nupp.tools.build.moduleobject","nupp.tools.build.moduleobjectnew"} do
 local e=require(n).emit("keeper.nupp",p,header.of("keeper.nupp","keeper",p),{}); print(n,"depends on: "..table.concat(e.dependencies,","))
end
