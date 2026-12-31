-- Damage per second in Zero-K, as its unit guide counts it. Many weapons do their damage in Lua code, so the numbers are
-- in customParams.
local Weapons = {}

---@param weaponDef WeaponDef
---@param damage number of one projectile, for a weapon without numbers of its own
---@return number least
---@return number most the same, because no weapon is rated by distance
function Weapons.GetDamagePerSecond(weaponDef, damage)
	local params = weaponDef.customParams
	local perSecond = tonumber(params.stats_damage_per_second)
	if not perSecond then
		local shot = tonumber(params.stats_typical_damage) or tonumber(params.stats_damage) or damage
		local shots = tonumber(params.statsprojectiles)
			or (tonumber(params.script_burst) or weaponDef.salvoSize) * weaponDef.projectiles
		perSecond = shot * shots / math.max(tonumber(params.script_reload) or weaponDef.reload, 1 / Game.gameSpeed)
	end
	return perSecond, perSecond
end

return Weapons
