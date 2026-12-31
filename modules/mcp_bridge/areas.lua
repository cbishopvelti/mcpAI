-- Gathers units or features into areas, because an LLM pays for every row it reads.

local unitKinds = require("modules/mcp_bridge/unit_kinds")

local UNIT_RADIUS = 1000 -- elmos
local FEATURE_RADIUS = 400
local UNKNOWN_UNIT = "unknown"
local NO_ORDER = "none"

---@class McpAreaOptions
---@field limit integer how many areas to give
---@field isNearestFirst boolean the rows are sorted, so keep their sequence; otherwise the largest area comes first

---@param rows table[] each with `x` and `z`
---@param radius number how far a row may be from the first one of its area
---@param options McpAreaOptions
---@return table[][] areas
---@return true? truncated
local function gather(rows, radius, options)
	local areas = {}
	for _, row in ipairs(rows) do
		local home
		for _, area in ipairs(areas) do
			if math.distance2dSquared(row.x, row.z, area[1].x, area[1].z) <= radius * radius then
				home = area
				break
			end
		end
		if home then
			home[#home + 1] = row
		else
			areas[#areas + 1] = { row }
		end
	end
	if not options.isNearestFirst then
		table.sort(areas, function(a, b)
			if #a ~= #b then
				return #a > #b
			end
			return a[1].x < b[1].x or (a[1].x == b[1].x and a[1].z < b[1].z)
		end)
	end
	local isTruncated = #areas > options.limit or nil
	for i = #areas, options.limit + 1, -1 do
		areas[i] = nil
	end
	return areas, isTruncated
end

---@param rows table[]
---@param key string
---@return number
local function sum(rows, key)
	local total = 0.0
	for _, row in ipairs(rows) do
		total = total + (row[key] or 0)
	end
	return total
end

---@param rows table[]
---@return { x: integer, z: integer }
local function getCentre(rows)
	return {
		x = math.floor(sum(rows, "x") / #rows + 0.5),
		z = math.floor(sum(rows, "z") / #rows + 0.5),
	}
end

---@param counts table<string, integer>?
---@param key string
---@return table<string, integer>
local function count(counts, key)
	counts = counts or {}
	counts[key] = (counts[key] or 0) + 1
	return counts
end

---Whether the unit can be sent somewhere or told to build.
---@param unitDefID UnitDefID
---@return boolean
local function takesOrders(unitDefID)
	return unitKinds.GetKind(unitDefID) == "factory" or UnitDefs[unitDefID].speed > 0
end

---@class McpUnitAreaOptions : McpAreaOptions
---@field isOwn boolean own units that take orders come with their IDs and orders
---@field withIDs boolean every unit comes with its ID

---@param rows table[] as list_units gives them
---@param options McpUnitAreaOptions
---@return table[]
---@return true? truncated
local function describeUnits(rows, options)
	local described = {}
	local areas, isTruncated = gather(rows, UNIT_RADIUS, options)
	for i, area in ipairs(areas) do
		local entry = getCentre(area) ---@type table<string, any>
		local health, healthRows = 0.0, 0
		for _, row in ipairs(area) do
			local name = row.name or UNKNOWN_UNIT
			local isOrdered = options.isOwn and takesOrders(UnitDefNames[name].id)
			local group = row.last_seen and "remembered" or "units"
			if options.withIDs or isOrdered then
				entry[group] = entry[group] or {}
				entry[group][name] = entry[group][name] or {}
				table.insert(entry[group][name], row.unit_id)
			else
				entry[group] = count(entry[group], name)
			end
			if row.build_progress then
				entry.unfinished = count(entry.unfinished, name)
			elseif row.name and not row.last_seen then
				health, healthRows = health + (row.health or 1), healthRows + 1
				if isOrdered then
					entry.orders = count(entry.orders, row.order or NO_ORDER)
				end
			end
		end
		if healthRows > 0 and health / healthRows < 0.995 then
			entry.health = math.floor(health / healthRows * 100 + 0.5) / 100
		end
		described[i] = entry
	end
	return described, isTruncated
end

---Where the armed buildings are that the team cannot see now, by type.
---@param rows table[] as list_units gives them
---@return table<string, { max_range: number, places: integer[][] }>? armed each place is x, z and last_seen
local function describeArmed(rows)
	local armed
	for _, row in ipairs(rows) do
		if row.last_seen and row.max_range then
			armed = armed or {}
			armed[row.name] = armed[row.name] or { max_range = row.max_range, places = {} }
			table.insert(armed[row.name].places, { row.x, row.z, row.last_seen })
		end
	end
	return armed
end

---@param rows table[] as list_features gives them
---@param options McpAreaOptions
---@return table[]
---@return true? truncated
local function describeFeatures(rows, options)
	local described = {}
	local areas, isTruncated = gather(rows, FEATURE_RADIUS, options)
	for i, area in ipairs(areas) do
		local entry = getCentre(area) ---@type table<string, any>
		entry.count = #area
		entry.metal = math.floor(sum(area, "metal") + 0.5)
		entry.energy = math.floor(sum(area, "energy") + 0.5)
		local reach = 0.0
		for _, row in ipairs(area) do
			reach = math.max(reach, math.distance2dSquared(row.x, row.z, entry.x, entry.z))
			if row.resurrectable then
				entry.wrecks = count(entry.wrecks, row.resurrectable)
			end
		end
		entry.radius = math.ceil(math.sqrt(reach)) + 1 -- an order for this circle takes in every feature
		described[i] = entry
	end
	return described, isTruncated
end

---@param rows table[] each with `x` and `z`
---@return table[][] areas of the size that list_units uses
local function gatherUnits(rows)
	return (gather(rows, UNIT_RADIUS, { limit = math.huge, isNearestFirst = false }))
end

return {
	Gather = gatherUnits,
	DescribeArmed = describeArmed,
	DescribeUnits = describeUnits,
	DescribeFeatures = describeFeatures,
}
