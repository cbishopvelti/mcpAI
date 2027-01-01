-- When a team last saw each part of the map, to tell how much it can know of the enemies at a place.

local CELL = 400 -- elmos
local TURNS = 5 -- in which the whole map is looked at, one a second
local FRESH_FRAMES = 20 * Game.gameSpeed -- in which hardly anything can have come
local STALE_FRAMES = 120 * Game.gameSpeed -- from when it says nothing any more of who is there

---@class McpSightCell
---@field x number
---@field z number
---@field seenFrame number

---@class McpSightMap
---@field private cells McpSightCell[]
---@field private turn integer
local SightMap = {}
SightMap.__index = SightMap

---@return McpSightMap
function SightMap.new()
	local cells = {}
	for x = CELL / 2, Game.mapSizeX, CELL do
		for z = CELL / 2, Game.mapSizeZ, CELL do
			cells[#cells + 1] = { x = x, z = z, seenFrame = -math.huge }
		end
	end
	return setmetatable({ cells = cells, turn = 0 }, SightMap)
end

---A place on radar counts as seen, because an army there would show as dots.
---@param x number
---@param z number
---@return boolean
local function isWatched(x, z)
	local y = Spring.GetGroundHeight(x, z)
	return Spring.IsPosInLos(x, y, z) or Spring.IsPosInRadar(x, y, z)
end

---To be called once a second, as the team.
---@param frame integer
function SightMap:look(frame)
	self.turn = self.turn % TURNS + 1
	for i = self.turn, #self.cells, TURNS do
		local cell = self.cells[i]
		if isWatched(cell.x, cell.z) then
			cell.seenFrame = frame
		end
	end
end

---How much of the area the team has seen lately. To be called as the team.
---@param x number
---@param z number
---@param radius number
---@param frame integer
---@return number share 0 to 1; a part seen longer ago counts less
function SightMap:getShare(x, z, radius, frame)
	local sum, count = isWatched(x, z) and 1 or 0, 1
	for _, cell in ipairs(self.cells) do
		if math.distance2dSquared(cell.x, cell.z, x, z) <= radius * radius then
			local age = frame - cell.seenFrame
			sum = sum + math.max(0, math.min((STALE_FRAMES - age) / (STALE_FRAMES - FRESH_FRAMES), 1))
			count = count + 1
		end
	end
	return sum / count
end

return SightMap
