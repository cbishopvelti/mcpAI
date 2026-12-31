local weaponInfo = require("common/weapons")

---@alias MCPUnitKind "builder"|"factory"|"combat"|"building"|"economy"

local ECONOMY_GROUPS = { energy = true, metal = true }

local kinds = {} ---@type table<UnitDefID, MCPUnitKind>

---Whether the weapon fires at units: shields, interceptors and dummy weapons do not.
---@param weaponDef WeaponDef?
---@return boolean
local function isGun(weaponDef)
	return weaponDef ~= nil
		and weaponDef.type ~= "Shield"
		and (tonumber(weaponDef.interceptor) or 0) == 0
		and weaponDef.customParams.bogus ~= "1"
end

---@param unitDef UnitDef
---@return MCPUnitKind
local function classify(unitDef)
	local isMobile = (unitDef.speed or 0) > 0
	if unitDef.isFactory then
		return "factory"
	elseif not isMobile and ECONOMY_GROUPS[unitDef.customParams.unitgroup] then
		return "economy"
	elseif
		unitDef.buildSpeed > 0
		and (unitDef.buildOptions[1] or unitDef.canAssist or unitDef.canResurrect)
		and not unitDef.customParams.isairbase
	then
		return "builder"
	elseif isMobile then
		return "combat"
	end
	for _, weapon in ipairs(unitDef.weapons) do
		if isGun(WeaponDefs[weapon.weaponDef]) then
			return "combat"
		end
	end
	return "building"
end

---@param unitDefID UnitDefID
---@return MCPUnitKind
local function getKind(unitDefID)
	local kind = kinds[unitDefID]
	if not kind then
		kind = classify(UnitDefs[unitDefID])
		kinds[unitDefID] = kind
	end
	return kind
end

---Whether an idle unit waits for the player. unit_immobile_builder.lua keeps construction turrets working.
---@param unitDefID UnitDefID
---@return boolean
local function needsOrders(unitDefID)
	local kind = getKind(unitDefID)
	return kind == "factory" or (kind == "builder" and UnitDefs[unitDefID].speed > 0)
end

---Summed over the unit's guns, at point blank, without paralyzers and D-guns.
---@param unitDef UnitDef
---@return number
local function getDamagePerSecond(unitDef)
	local armorDefault, armorVtol = Game.armorTypes.default, Game.armorTypes.vtol
	local total = 0.0
	for _, weapon in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		if isGun(weaponDef) and not weaponDef.paralyzer and not weaponDef.manualFire then
			local damage = math.max(weaponDef.damages[armorDefault] or 0, weaponDef.damages[armorVtol] or 0)
			local _, damagePerSecond = weaponInfo.GetDamagePerSecond(weaponDef, damage)
			total = total + damagePerSecond
		end
	end
	return total
end

---@param unitDef UnitDef
---@return integer
local function getTechLevel(unitDef)
	return tonumber(unitDef.customParams.techlevel) or 1
end

---@param unitDef UnitDef
---@return number range at which it hits anything but aircraft, 0 when it cannot; without weapons that must be stocked
local function getSurfaceRange(unitDef)
	local range = 0
	for _, weapon in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		local targets = weapon.onlyTargets
		local isAntiAir = next(targets) == "vtol" and next(targets, "vtol") == nil
		if isGun(weaponDef) and not isAntiAir and not weaponDef.stockpile then
			range = math.max(range, weaponDef.range)
		end
	end
	return range
end

return {
	GetKind = getKind,
	GetTechLevel = getTechLevel,
	NeedsOrders = needsOrders,
	GetDamagePerSecond = getDamagePerSecond,
	IsGun = isGun,
	GetSurfaceRange = getSurfaceRange,
}
