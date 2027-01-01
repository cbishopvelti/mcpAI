-- Notices that a team's metal stays unspent, long before the storage is full and metal is lost.

local GAME_SPEED = Game.gameSpeed
local QUIET_FRAMES = 120 * GAME_SPEED -- of the match, which begins with a pile
local WINDOW_FRAMES = 20 * GAME_SPEED -- for which the pile has to last, so that a short wait is no news
local REMIND_FRAMES = 120 * GAME_SPEED
local LEAST = 500 -- metal
local INCOME_SECONDS = 30 -- of income that make a pile
local MOST = 0.7 -- of storage, for a team whose storage holds no more than that
local OVER = 0.7 -- of a pile, below which it is spent
local FALLING = 0.98 -- of the pile at the start of the window: less means that it is being spent
local SMOOTHING = 0.1 -- of the income each second, because reclaimed wrecks come in bursts
local ENERGY_SHORT = 0.1 -- of storage

---@class McpMetalPile
---@field private income number? smoothed
---@field private sinceFrame integer? when the pile was first seen, or last fell
---@field private sinceMetal number
---@field private toldFrame integer? nil once the pile is spent
local MetalPile = {}
MetalPile.__index = MetalPile

---@return McpMetalPile
function MetalPile.new()
	return setmetatable({ sinceMetal = 0 }, MetalPile)
end

---To be called once a second.
---@param metal number
---@param storage number
---@param income number per second
---@param frame integer
---@return boolean isNews
function MetalPile:check(metal, storage, income, frame)
	self.income = self.income and self.income + (income - self.income) * SMOOTHING or income
	local least = math.min(math.max(LEAST, self.income * INCOME_SECONDS), storage * MOST)
	if metal < least * OVER then
		self.toldFrame = nil
	end
	if frame < QUIET_FRAMES or metal < least then
		self.sinceFrame = nil
		return false
	end
	if not self.sinceFrame or metal < self.sinceMetal * FALLING then
		self.sinceFrame, self.sinceMetal = frame, metal
	end
	local isKnown = self.toldFrame and frame - self.toldFrame < REMIND_FRAMES
	if isKnown or frame - self.sinceFrame < WINDOW_FRAMES then
		return false
	end
	self.toldFrame = frame
	return true
end

---What keeps the team from spending it.
---@param energy number
---@param energyStorage number
---@param idleFactories UnitID[]
---@return "energy"|"factory_orders"|"build_power"
function MetalPile.GetLack(energy, energyStorage, idleFactories)
	if energy < energyStorage * ENERGY_SHORT then
		return "energy"
	end
	return idleFactories[1] and "factory_orders" or "build_power"
end

return MetalPile
