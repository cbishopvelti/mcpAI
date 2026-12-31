local SpecEnv = require("spec/support/spec_env")

local MY_TEAM, ALLY_TEAM, ENEMY_TEAM, GAIA_TEAM = 0, 1, 2, 3
local MAX_LENGTH = 3600 -- the README promises this to whoever pays for the context

describe("MCP guide", function()
	local factions ---@type table<integer, string>
	local modOptions ---@type table
	local env ---@type table
	local isRaptors ---@type boolean

	local function get()
		return SpecEnv.include(env, "modules/mcp_bridge/guide.lua").Get(MY_TEAM)
	end

	before_each(function()
		factions = {
			[MY_TEAM] = "Armada",
			[ALLY_TEAM] = "Legion",
			[ENEMY_TEAM] = "Cortex",
			[GAIA_TEAM] = "",
		}
		modOptions = { deathmode = "com" }
		isRaptors = false
		env = SpecEnv.new({
			BAR = {
				Utilities = {
					Gametype = {
						IsRaptors = function()
							return isRaptors
						end,
						IsScavengers = function()
							return false
						end,
					},
				},
			},
			Game = { windMin = 0, windMax = 20 },
			-- Every unit exists, with the same range.
			UnitDefNames = setmetatable({}, {
				__index = function(_, name)
					return name ~= "armvang" and { name = name, maxWeaponRange = 1380.4 } or nil
				end,
			}),
			Spring = {
				GetTeamList = function()
					return { MY_TEAM, ALLY_TEAM, ENEMY_TEAM, GAIA_TEAM }
				end,
				AreTeamsAllied = function(a, b)
					return (a <= ALLY_TEAM) == (b <= ALLY_TEAM)
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, false, factions[teamID]
				end,
				GetTeamRulesParam = function() end,
				GetModOptions = function()
					return modOptions
				end,
			},
		})
	end)

	it("names the units of the team's own faction, and leaves no placeholder", function()
		for faction, extractor in pairs({ Armada = "armmoho", Cortex = "cormoho", Legion = "legmoho" }) do
			factions[MY_TEAM] = faction
			local guide = get().guide

			assert.is_truthy(guide:find("(" .. extractor .. ")", 1, true))
			assert.is_nil(guide:find("[{}]"))
		end
	end)

	it("names no units while the faction is unknown", function()
		factions[MY_TEAM], factions[ENEMY_TEAM] = "Random", "Random"
		local result = get()

		assert.is_nil(result.guide:find("[{}]"))
		assert.is_nil(result.guide:find("(arm", 1, true))
		assert.is_nil(result.siege_ranges)
		assert.is_nil(result.enemy_defence_ranges)
	end)

	it("gives ranges of the enemies' defences and the team's own siege weapons, as this game has them", function()
		local result = get()

		assert.are.equal(1380, result.enemy_defence_ranges.cortoast)
		assert.is_nil(result.enemy_defence_ranges.armamb)
		assert.is_nil(result.enemy_defence_ranges.legacluster)
		assert.are.equal(1380, result.siege_ranges.armmerl)
		assert.is_nil(result.siege_ranges.armvang)
	end)

	it("tells how this match is won", function()
		assert.is_truthy(get().win_condition:find("all of its commanders", 1, true))
		modOptions.deathmode = "killall"
		assert.is_truthy(get().win_condition:find("not enough", 1, true))
		isRaptors = true
		assert.is_truthy(get().win_condition:find("queen", 1, true))
	end)

	it("advises wind or solar by the map", function()
		assert.is_truthy(get().guide:find("(armwin)", 1, true))
		env.Game.windMax = 5
		assert.is_truthy(get().guide:find("(armsolar)", 1, true))
	end)

	it("stays short", function()
		for _, faction in ipairs({ "Armada", "Cortex", "Legion" }) do
			factions[MY_TEAM] = faction
			local result = get()
			local length = #result.guide + #result.win_condition
			for _, ranges in ipairs({ result.siege_ranges, result.enemy_defence_ranges }) do
				for name in pairs(ranges) do
					length = length + #name + 8 -- quotes, colon, comma and the range
				end
			end
			assert.is_true(length + 90 <= MAX_LENGTH, faction .. ": " .. length)
		end
	end)
end)
