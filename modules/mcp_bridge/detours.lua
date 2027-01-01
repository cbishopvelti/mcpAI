-- Finds ways around known enemies. The engine's path finder knows nothing of danger, so this looks for a way over a coarse
-- grid first, and then has the engine find the path between a few places on it.

local CELL = 192 -- elmos
local DANGER_COST = 6 -- times the length of a step that an enemy reaches, for each of them
local MAX_DANGER = 4 -- enemies, from where more make no difference
local STEP = CELL / 2 -- elmos between two looks at how dangerous a line is
local MAX_LENGTH_FACTOR, MAX_EXTRA_LENGTH = 2.5, 1500 -- a detour is at most this many times the shortest way, plus so many elmos
local WORTH_IT = 0.5 -- share of the danger that may be left
local MAX_LEGS = 10
local DIAGONAL = math.sqrt(2)

local NEIGHBOURS = {
	{ 1, 0, 1 },
	{ -1, 0, 1 },
	{ 0, 1, 1 },
	{ 0, -1, 1 },
	{ 1, 1, DIAGONAL },
	{ 1, -1, DIAGONAL },
	{ -1, 1, DIAGONAL },
	{ -1, -1, DIAGONAL },
}

---@class McpDangerZone
---@field x number
---@field z number
---@field reach number elmos

local columns, rows = math.ceil(Game.mapSizeX / CELL), math.ceil(Game.mapSizeZ / CELL)

-- Kept for the match, because terrain changes little, and the engine has the last word on each leg.
local passableByKind = {} ---@type table<string, table<integer, boolean>>

local Detours = {}

---@param x number
---@param z number
---@return integer
local function toCell(x, z)
	local column = math.max(0, math.min(math.floor(x / CELL), columns - 1))
	local row = math.max(0, math.min(math.floor(z / CELL), rows - 1))
	return row * columns + column
end

---@param cell integer
---@return number x
---@return number z
local function getCentre(cell)
	return math.min((cell % columns + 0.5) * CELL, Game.mapSizeX - 1),
		math.min((math.floor(cell / columns) + 0.5) * CELL, Game.mapSizeZ - 1)
end

---@param unitDef UnitDef
---@return fun(cell: integer): boolean
local function getTerrainTest(unitDef)
	if unitDef.canFly then
		return function()
			return true
		end
	end
	-- The engine tests only terrain in sight, though the whole map is known. No object is tested, so this tells no secrets.
	local access = { read = Script.ALL_ACCESS_TEAM or -2 }
	local passable = table.ensureTable(passableByKind, unitDef.moveDef.name)
	return function(cell)
		if passable[cell] == nil then
			local x, z = getCentre(cell)
			local y = Spring.GetGroundHeight(x, z)
			passable[cell] = CallAsTeam(access, Spring.TestMoveOrder, unitDef.id, x, y, z, 0, 0, 0, true, false)
		end
		return passable[cell]
	end
end

---@param zones McpDangerZone[]
---@return table<integer, integer> danger how many enemies reach each cell, without those that none reaches
local function drawDanger(zones)
	local danger = {}
	for _, zone in ipairs(zones) do
		local reach = zone.reach + CELL / 2
		for row = math.max(0, math.floor((zone.z - reach) / CELL)), math.min(rows - 1, math.floor((zone.z + reach) / CELL)) do
			for column = math.max(0, math.floor((zone.x - reach) / CELL)), math.min(columns - 1, math.floor((zone.x + reach) / CELL)) do
				local offsetX, offsetZ = (column + 0.5) * CELL - zone.x, (row + 0.5) * CELL - zone.z
				if offsetX * offsetX + offsetZ * offsetZ <= reach * reach then
					local cell = row * columns + column
					danger[cell] = math.min((danger[cell] or 0) + 1, MAX_DANGER)
				end
			end
		end
	end
	return danger
end

---@param points number[][]
---@param danger table<integer, integer>
---@return number exposure elmos within reach of enemies, times how many
local function getExposure(points, danger)
	local exposure = 0.0
	for i = 2, #points do
		local from, to = points[i - 1], points[i]
		local offsetX, offsetZ = to[1] - from[1], to[3] - from[3]
		local length = math.sqrt(offsetX * offsetX + offsetZ * offsetZ)
		local count = math.max(1, math.ceil(length / STEP))
		for j = 1, count do
			local share = (j - 0.5) / count
			local cell = toCell(from[1] + offsetX * share, from[3] + offsetZ * share)
			exposure = exposure + (danger[cell] or 0) * length / count
		end
	end
	return exposure
end

---@param heap { cost: number, cell: integer }[]
---@param entry { cost: number, cell: integer }
local function push(heap, entry)
	local i = #heap + 1
	while i > 1 do
		local parent = math.floor(i / 2)
		if heap[parent].cost <= entry.cost then
			break
		end
		heap[i], i = heap[parent], parent
	end
	heap[i] = entry
end

---@param heap { cost: number, cell: integer }[]
---@return { cost: number, cell: integer }
local function pop(heap)
	local top, last = heap[1], heap[#heap]
	heap[#heap] = nil
	local count, i = #heap, 1
	while count > 0 do
		local child = i * 2
		if child < count and heap[child + 1].cost < heap[child].cost then
			child = child + 1
		end
		if child > count or heap[child].cost >= last.cost then
			heap[i] = last
			break
		end
		heap[i], i = heap[child], child
	end
	return top
end

---The way over the grid with the best mix of short and safe (A*).
---@param start integer
---@param goal integer
---@param danger table<integer, integer>
---@param isPassable fun(cell: integer): boolean
---@return integer[]? cells
local function findCells(start, goal, danger, isPassable)
	local goalColumn, goalRow = goal % columns, math.floor(goal / columns)
	local function estimate(column, row)
		local across, down = math.abs(column - goalColumn), math.abs(row - goalRow)
		return math.max(across, down) + (DIAGONAL - 1) * math.min(across, down)
	end
	local costs, previous, isDone = { [start] = 0 }, {}, {} ---@type table<integer, number>, table<integer, integer>, table<integer, boolean>
	local heap = { { cost = 0, cell = start } }
	while heap[1] do
		local cell = pop(heap).cell
		if cell == goal then
			local cells = {}
			while cell do
				table.insert(cells, 1, cell)
				cell = previous[cell]
			end
			return cells
		end
		if not isDone[cell] then
			isDone[cell] = true
			local column, row, cost = cell % columns, math.floor(cell / columns), costs[cell]
			for _, neighbour in ipairs(NEIGHBOURS) do
				local nextColumn, nextRow = column + neighbour[1], row + neighbour[2]
				local isOnMap = nextColumn >= 0 and nextRow >= 0 and nextColumn < columns and nextRow < rows
				local nextCell = nextRow * columns + nextColumn
				if isOnMap and not isDone[nextCell] and (nextCell == goal or isPassable(nextCell)) then
					local nextCost = cost + neighbour[3] * (1 + DANGER_COST * (danger[nextCell] or 0))
					if not costs[nextCell] or nextCost < costs[nextCell] then
						costs[nextCell], previous[nextCell] = nextCost, cell
						push(heap, { cost = nextCost + estimate(nextColumn, nextRow), cell = nextCell })
					end
				end
			end
		end
	end
end

---@param cells integer[]
---@param from number[]
---@param to number[]
---@return number[][] points one for each cell, the ends where they really are
local function toPoints(cells, from, to)
	local points = {}
	for i, cell in ipairs(cells) do
		local x, z = getCentre(cell)
		points[i] = { x, Spring.GetGroundHeight(x, z), z }
	end
	points[1] = from
	points[math.max(#cells, 2)] = to
	return points
end

---@param unitDef UnitDef
---@param from number[]
---@param to number[]
---@param base number[][] the shortest way
---@param zones McpDangerZone[] enemies to stay away from
---@param findPath fun(from: number[], to: number[]): number[][]? the engine's way
---@param getLength fun(points: number[][]): number
---@return number[][]? waypoints where to send the unit before it goes to its goal; nil when no way is much safer
---@return number[][]? points the whole way
function Detours.Find(unitDef, from, to, base, zones, findPath, getLength)
	local danger = drawDanger(zones)
	local worst = getExposure(base, danger)
	if worst <= 0 then
		return nil
	end
	local isPassable = getTerrainTest(unitDef)
	local last = base[#base] -- where it can get to, which may be short of the goal
	local cells = findCells(toCell(from[1], from[3]), toCell(last[1], last[3]), danger, isPassable)
	if not cells then
		return nil
	end
	local line = toPoints(cells, from, to)

	---@param first integer
	---@param final integer
	---@return boolean
	local function isStraightFine(first, final)
		local straight, along = { line[first], line[final] }, {}
		for i = first, final do
			along[#along + 1] = line[i]
		end
		if getExposure(straight, danger) > getExposure(along, danger) + 1 then
			return false
		end
		local count = math.ceil(getLength(straight) / STEP)
		for i = 1, count - 1 do
			local share = i / count
			local x = straight[1][1] + (straight[2][1] - straight[1][1]) * share
			local z = straight[1][3] + (straight[2][3] - straight[1][3]) * share
			if not isPassable(toCell(x, z)) then
				return false
			end
		end
		return true
	end

	local waypoints, points = {}, { from }
	local i, legs = 1, 0
	while i < #line do
		local next = i + 1
		while next < #line and isStraightFine(i, next + 1) do
			next = next + 1
		end
		legs = legs + 1
		local leg = legs <= MAX_LEGS and findPath(points[#points], line[next])
		if not leg then
			return nil
		end
		for j = 2, #leg do
			points[#points + 1] = leg[j]
		end
		if next < #line then
			waypoints[#waypoints + 1] = line[next]
		end
		i = next
	end
	if
		not waypoints[1]
		or getLength(points) > getLength(base) * MAX_LENGTH_FACTOR + MAX_EXTRA_LENGTH
		or getExposure(points, danger) > worst * WORTH_IT
	then
		return nil
	end
	return waypoints, points
end

return Detours
