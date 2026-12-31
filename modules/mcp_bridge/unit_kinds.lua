local gameFacts = require("modules/mcp_bridge/game_facts")
local weaponInfo = require("common/weapons")

---@alias MCPUnitKind "builder"|"factory"|"combat"|"building"|"economy"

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
	elseif not isMobile and gameFacts.IsEconomy(unitDef) then
		return "economy"
	elseif
		unitDef.buildSpeed > 0
		and (unitDef.buildOptions[1] or unitDef.canAssist or unitDef.canResurrect)
		and not gameFacts.IsAirPad(unitDef)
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

---Like getDamagePerSecond, but apart for what each gun can hit.
---@param unitDef UnitDef
---@return number surface
---@return number air
local function getDamageByTarget(unitDef)
	local armorDefault, armorVtol = Game.armorTypes.default, Game.armorTypes.vtol
	local surface, air = 0.0, 0.0
	for _, weapon in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		if isGun(weaponDef) and not weaponDef.paralyzer and not weaponDef.manualFire and not weaponDef.stockpile then
			if not gameFacts.HitsOnlyAircraft(weapon.onlyTargets) then
				local _, perSecond = weaponInfo.GetDamagePerSecond(weaponDef, weaponDef.damages[armorDefault] or 0)
				surface = surface + perSecond
			end
			if gameFacts.HitsAircraft(weapon.onlyTargets) then
				local _, perSecond = weaponInfo.GetDamagePerSecond(weaponDef, weaponDef.damages[armorVtol] or 0)
				air = air + perSecond
			end
		end
	end
	return surface, air
end

---@param unitDef UnitDef
---@return number range at which it hits anything but aircraft, 0 when it cannot; without weapons that must be stocked
local function getSurfaceRange(unitDef)
	local range = 0
	for _, weapon in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		local isAntiAir = gameFacts.HitsOnlyAircraft(weapon.onlyTargets)
		if isGun(weaponDef) and not isAntiAir and not weaponDef.stockpile then
			range = math.max(range, weaponDef.range)
		end
	end
	return range
end

return {
	GetKind = getKind,
	NeedsOrders = needsOrders,
	GetDamagePerSecond = getDamagePerSecond,
	GetDamageByTarget = getDamageByTarget,
	IsGun = isGun,
	GetSurfaceRange = getSurfaceRange,
}
