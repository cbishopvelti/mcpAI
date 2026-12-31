-- For Zero-K, which looks for its widgets only here. Beyond All Reason finds the same file by itself, as part of a module.
if VFS.FileExists("modules/module_handler.lua") then
	return false
end

VFS.Include("modules/mcp_bridge/zero_k/env.lua")(widget)
return VFS.Include("modules/mcp_bridge/widgets/api_mcp_bridge.lua", widget, VFS.ZIP)
