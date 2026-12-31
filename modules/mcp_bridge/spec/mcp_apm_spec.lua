local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local RED, BLUE = 1, 2

describe("MCP APM", function()
	local frame ---@type integer
	local mayPlay ---@type table<integer, boolean>
	local isDead ---@type table<integer, boolean>
	local teamAPM ---@type table<integer, integer>?
	local shown ---@type table<integer, integer>
	local synced, unsynced ---@type table<string, any>, table<string, any>
	local syncAction ---@type function
	local sent ---@type string[]

	local function load(isSynced)
		local gadget = {}
		local env = SpecEnv.new({
			gadget = gadget,
			GG = { teamAPM = teamAPM },
			Game = { gameSpeed = 30 },
			gadgetHandler = {
				IsSyncedCode = function()
					return isSynced
				end,
				AddSyncAction = function(_, _, action)
					syncAction = action
				end,
			},
			SendToUnsynced = function(...)
				syncAction(...)
			end,
			Script = {
				LuaUI = setmetatable({
					ApmEvent = function(teamID, apm)
						shown[teamID] = apm
					end,
				}, {
					__call = function()
						return true
					end,
				}),
			},
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, isDead[teamID] or false
				end,
				SendLuaRulesMsg = function(message)
					sent[#sent + 1] = message
				end,
			},
			includes = {
				["modules/mcp_bridge/teams.lua"] = {
					MayPlay = function(_, teamID)
						return mayPlay[teamID] == true
					end,
				},
			},
		})
		SpecEnv.include(env, "modules/mcp_bridge/gadgets/mcp_apm.lua")
		return gadget, env
	end

	local function start()
		local env
		synced, env = load(true)
		unsynced = load(false)
		unsynced:Initialize()
		return SpecEnv.include(env, "modules/mcp_bridge/action_count.lua")
	end

	-- what "APM Broadcast" of the game does just before
	local function broadcast(atFrame, gameAPM)
		frame = atFrame
		for teamID, apm in pairs(gameAPM) do
			teamAPM[teamID], shown[teamID] = apm, apm
		end
		synced:GameFramePost(atFrame)
	end

	local ActionCount

	before_each(function()
		frame, mayPlay, isDead, teamAPM, shown, sent = 0, { [RED] = true }, {}, {}, {}, {}
		ActionCount = start()
	end)

	local function count(teamID, number)
		ActionCount.Send(teamID, number)
		return synced:RecvLuaMsg(sent[#sent], 0)
	end

	it("adds the orders of a client to the figure of the game, over the whole match", function()
		assert.is_true(count(RED, 7))
		assert.is_true(count(RED, 13))
		broadcast(1801, { [RED] = 0, [BLUE] = 40 })
		assert.are.same({ [RED] = 20, [BLUE] = 40 }, teamAPM)
		assert.are.same(teamAPM, shown)
		broadcast(3601, { [RED] = 5, [BLUE] = 40 })
		assert.are.same({ [RED] = 15, [BLUE] = 40 }, teamAPM)
	end)

	it("speaks up only when the game does", function()
		count(RED, 20)
		broadcast(1800, {})
		assert.are.same({}, shown)
	end)

	it("takes no count for a team that the player may not play, nor a malformed one", function()
		assert.is_true(count(BLUE, 20))
		assert.is_false(synced:RecvLuaMsg("mcp_actions|1|-5", 0))
		assert.is_false(synced:RecvLuaMsg("mcp_order|1|5", 0))
		broadcast(1801, { [RED] = 0, [BLUE] = 40 })
		assert.are.same({ [RED] = 0, [BLUE] = 40 }, teamAPM)
	end)

	it("leaves the last figure of a dead team alone", function()
		count(RED, 20)
		broadcast(1801, { [RED] = 0 })
		synced:TeamDied(RED)
		isDead[RED] = true
		count(RED, 5)
		broadcast(2101, {})
		assert.are.equal(20, teamAPM[RED])
	end)

	it("starts over in a loaded game, as the game does", function()
		frame = 9000
		ActionCount = start()
		count(RED, 20)
		broadcast(9001 + 1800, { [RED] = 0 })
		assert.are.equal(20, teamAPM[RED])
	end)

	it("does nothing where the game keeps no such figure", function()
		teamAPM = nil
		ActionCount = start()
		count(RED, 20)
		synced:GameFramePost(1801)
		assert.are.same({}, shown)
	end)
end)
