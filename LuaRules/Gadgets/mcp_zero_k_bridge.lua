-- For Zero-K, which looks for its gadgets only here. Beyond All Reason finds the same file by itself, as part of a module.
if VFS.FileExists("modules/module_handler.lua") then
	return false
end

VFS.Include("modules/mcp_bridge/zero_k/env.lua")(gadget)
return VFS.Include("modules/mcp_bridge/gadgets/api_mcp_bridge.lua", gadget, VFS.ZIP)
