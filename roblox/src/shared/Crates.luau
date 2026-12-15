--!strict
-- Cases: a random blaster colour or skin. Robux cases are Roblox "paid random items": their odds
-- are shown before purchase (the shop's Odds view, built from Odds below) and players whose
-- PolicyService says ArePaidRandomItemsRestricted can't buy them (CrateService). Points cases
-- aren't paid random items (points are only earned), so everyone can open those.
--
-- Every cosmetic except Default is in the points cases, as a blaster in Blaster cases and as a skin
-- in Skin cases. Robux cases hold only coin items (Rare, Epic, Legendary): the Common and
-- Uncommon colours can be bought with points earned by playing, so they aren't sold for Robux.
-- An item's tier comes from its shop price, so new cosmetics join a tier on their own. The odds
-- are fixed per currency (TierWeight): a tier's chance is split evenly between its items.
--
-- A duplicate is converted: into coins for a Robux case (the item's coin price, or its points
-- price at 10,000 points per coin, at least 1, at most the case's MaxRefundCoins, so opening
-- cases with a full collection doesn't get coins cheaper than the coin packs), into points for a points case (the item's points
-- price, or its coin price at 10,000 points per coin, but never more than half the case's price:
-- otherwise a full collection would open cases for more points than they cost, forever).
--
-- SETUP: create a Developer Product per Robux case (Blaster Case 25 Robux, Skin Case 125 Robux)
-- and put its id below. Robux cases left at 0 are hidden and refused.

local Cosmetics = require(script.Parent.Cosmetics)

export type Tier = "Common" | "Uncommon" | "Rare" | "Epic" | "Legendary"
export type Crate = {
	Id: string,
	Name: string,
	Slot: "Blaster" | "Skin",
	Currency: "Robux" | "Points",
	ProductId: number, -- Robux cases
	Price: number, -- Points cases (points); for Robux cases the price set in the dashboard
	SuggestedRobux: number?,
	FallbackCoins: number?, -- Robux cases: coins granted instead if a restricted player's purchase gets through
	MaxRefundCoins: number?, -- Robux cases: the most a duplicate gives back
}
export type Drop = { Item: Cosmetics.Cosmetic, Tier: Tier, Chance: number } -- Chance: 0..1
export type Result = { Crate: string, Slot: string, Id: string, Tier: Tier, Duplicate: boolean, Refund: number, RefundCurrency: string }

local M = {}

M.PointsPerCoin = 10000 -- InventoryManager.ConvertCoin

M.List = {
	{ Id = "BlasterCase", Name = "Blaster Case", Slot = "Blaster", Currency = "Robux", ProductId = 3743718620, Price = 0, SuggestedRobux = 25, FallbackCoins = 2, MaxRefundCoins = 3 },
	{ Id = "SkinCase", Name = "Skin Case", Slot = "Skin", Currency = "Robux", ProductId = 3743719368, Price = 0, SuggestedRobux = 125, FallbackCoins = 10, MaxRefundCoins = 12 },
	{ Id = "BlasterPointCase", Name = "Blaster Points Case", Slot = "Blaster", Currency = "Points", ProductId = 0, Price = 25000 },
	{ Id = "SkinPointCase", Name = "Skin Points Case", Slot = "Skin", Currency = "Points", ProductId = 0, Price = 125000 },
} :: { Crate }

-- Tier chances by the case's currency, in hundred-thousandths so the roll is exact (each adds up
-- to WeightTotal). A tier at 0 isn't in that case at all.
M.Tiers = { "Common", "Uncommon", "Rare", "Epic", "Legendary" } :: { Tier }
M.TierWeight = {
	Robux = { Common = 0, Uncommon = 0, Rare = 77000, Epic = 20000, Legendary = 3000 },
	Points = { Common = 30000, Uncommon = 20000, Rare = 38000, Epic = 10000, Legendary = 2000 },
} :: { [string]: { [Tier]: number } }
M.WeightTotal = 100000

-- A tier's weight in a case.
function M.Weight(crate: Crate, tier: Tier): number
	return M.TierWeight[crate.Currency][tier]
end
M.TierColor = {
	Common = Color3.fromRGB(180, 180, 180),
	Uncommon = Color3.fromRGB(110, 220, 90),
	Rare = Color3.fromRGB(70, 150, 255),
	Epic = Color3.fromRGB(180, 90, 255),
	Legendary = Color3.fromRGB(255, 200, 50),
} :: { [Tier]: Color3 }

function M.TierOf(item: Cosmetics.Cosmetic): Tier
	if item.Currency == "Points" then
		return if item.BlasterPrice <= 500 then "Common" else "Uncommon"
	end
	if item.BlasterPrice <= 7 then
		return "Rare" -- Silver, stripes, camo, ...
	elseif item.BlasterPrice <= 40 then
		return "Epic" -- Legend, OSU, OU, Gold up to Toxic
	end
	return "Legendary" -- Galaxy, Diamond, Prismatic, Nebula
end

local byId: { [string]: Crate } = {}
local byProduct: { [number]: Crate } = {}
for _, c in M.List do
	byId[c.Id] = c
	if c.Currency == "Robux" and c.ProductId ~= 0 then
		byProduct[c.ProductId] = c
	end
end

function M.Get(id: string): Crate?
	return byId[id]
end

function M.ForProduct(productId: number): Crate?
	return byProduct[productId]
end

-- The items in each tier (the same for both slots), in shop order.
local tierItems: { [Tier]: { Cosmetics.Cosmetic } } = {}
for _, t in M.Tiers do
	tierItems[t] = {}
end
for _, item in Cosmetics.List do
	if item.Id ~= Cosmetics.Default then
		table.insert(tierItems[M.TierOf(item)], item)
	end
end
M.TierItems = tierItems

-- Every possible drop of a case with its exact chance, rarest tier last.
function M.Odds(crate: Crate): { Drop }
	local out = {}
	for _, t in M.Tiers do
		local items = tierItems[t]
		local weight = M.Weight(crate, t)
		if weight > 0 then
			for _, item in items do
				table.insert(out, { Item = item, Tier = t, Chance = weight / M.WeightTotal / #items })
			end
		end
	end
	return out
end

-- Each currency's weights add up to WeightTotal, and every tier with a chance has items, so
-- the odds shown are the odds rolled.
for currency, weights in M.TierWeight do
	local sum = 0
	for _, t in M.Tiers do
		sum += weights[t]
		assert(weights[t] == 0 or #tierItems[t] > 0, `Crates: {currency} {t} has a chance but no items`)
	end
	assert(sum == M.WeightTotal, `Crates: {currency} weights add up to {sum}, not {M.WeightTotal}`)
end

-- The most a duplicate from a points case gives back: half the case's price.
function M.MaxPointsRefund(crate: Crate): number
	return crate.Price // 2
end

-- What a duplicate converts into: (amount, "Coins" | "Points").
function M.DuplicateValue(crate: Crate, item: Cosmetics.Cosmetic): (number, string)
	local price = if crate.Slot == "Blaster" then item.BlasterPrice else item.SkinPrice
	if crate.Currency == "Robux" then
		local coins = if item.Currency == "Coins" then price else math.ceil(price / M.PointsPerCoin)
		return math.clamp(coins, 1, math.max(1, crate.MaxRefundCoins or coins)), "Coins"
	end
	local points = if item.Currency == "Points" then price else price * M.PointsPerCoin
	return math.min(points, M.MaxPointsRefund(crate)), "Points"
end

-- "11.67%", "0.025%": enough digits to be exact for these odds.
function M.FormatChance(chance: number): string
	local pct = chance * 100
	local s = if pct >= 1 then string.format("%.2f", pct) else string.format("%.4f", pct)
	s = string.gsub(s, "0+$", "")
	s = string.gsub(s, "%.$", "")
	return s .. "%"
end

return M
