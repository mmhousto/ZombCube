--!strict
-- Cases: a random blaster colour or skin. Robux cases are Roblox "paid random items": their odds
-- are shown before purchase (the shop's Odds view, built from Odds below) and players whose
-- PolicyService says ArePaidRandomItemsRestricted can't buy them (CrateService). Points cases
-- aren't paid random items (points are only earned), so everyone can open those.
--
-- Every cosmetic except Default is in the points cases, as a blaster in Blaster cases and as a skin
-- in Skin cases. Robux cases hold only coin items (Rare, Epic, Legendary): the Common and
-- Uncommon colours can be bought with points earned by playing, so they aren't sold for Robux.
-- Points cases have Legendary too, more rarely than Robux cases. Mythic items
-- (Cosmetics CaseOnly) can't be bought at all: they only drop from cases, 0.5% in Robux cases and
-- a very rare 0.01% in points cases.
-- An item's tier comes from its shop price (TierOf), so new cosmetics join a tier on their own;
-- price them inside a tier's band so the cases' value doesn't drift (tools/case_report.py).
--
-- How a case rolls (the same code gives the shop's Odds view, so what's shown is what's rolled):
--   1. A tier, by the case's fixed tier weights (TierWeight[crate.Weights or crate.Currency]).
--   2. Bad-luck protection, Robux cases only (Pity): if the last 9 opens of that case had no Epic
--      or better, the 10th rolls only Epic, Legendary or Mythic (in their usual proportions); if
--      the last 39 had no Legendary or better, the 40th rolls only Legendary or Mythic. The counts
--      are saved per case in the profile.
--   3. An item in that tier the player doesn't own yet, each equally likely. Only once they own
--      the whole tier can they get a duplicate, which is converted: into coins for a Robux case
--      (the item's coin price, at most the case's MaxRefundCoins, so a full collection doesn't get
--      coins cheaper than the coin packs), into points for a points case (the item's points
--      price, or its coin price at 10,000 points per coin, at most a quarter of the case's price,
--      so opening never earns more points than it costs).
--
-- Pricing (tools/case_report.py prints these): Robux cases are priced to be affordable, so a case
-- is worth a little more than its price even at the best coin pack rate (100 coins for 500 R$),
-- counting bad-luck protection (about 115%); a points case about its price at the Convert rate.
--
-- Bundles: each Robux case also sells as 10 cases for the price of 9 (its Bundle product), opened
-- together. Bad-luck protection makes every 10 opens hold an Epic or better, so a bundle always does.
--
-- Daily free case: once a day (UTC) a player can open DailyFree for nothing (CrateService).
--
-- SETUP: create a Developer Product per Robux case (Blaster Case 50 Robux, Skin Case 250 Robux)
-- and per bundle (450 and 2,250 Robux), and put their ids below. Products left at 0 are hidden
-- and refused.

local Cosmetics = require(script.Parent.Cosmetics)

export type Tier = "Common" | "Uncommon" | "Rare" | "Epic" | "Legendary" | "Mythic"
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
	Weights: string?, -- its odds in TierWeight, if not its currency's
	Bundle: Bundle?, -- Robux cases: several opened at once, sold as their own product
}
export type Bundle = {
	ProductId: number,
	Count: number, -- cases opened
	PaysFor: number, -- priced as this many cases (FallbackCoins too)
	SuggestedRobux: number,
}
-- Opens of one case since its last Epic-or-better and since its last Legendary.
export type Pity = { SinceEpic: number, SinceLegendary: number }
-- Chance: 0..1. Owned: the player has it and its tier isn't complete, so it can't drop (Chance 0).
export type Drop = { Item: Cosmetics.Cosmetic, Tier: Tier, Chance: number, Owned: boolean }
export type Result = { Crate: string, Slot: string, Id: string, Tier: Tier, Duplicate: boolean, Refund: number, RefundCurrency: string }

local M = {}

M.PointsPerCoin = 10000 -- InventoryManager.ConvertCoin

M.List = {
	{ Id = "BlasterCase", Name = "Blaster Case", Slot = "Blaster", Currency = "Robux", ProductId = 3743718620, Price = 0, SuggestedRobux = 50, FallbackCoins = 5, MaxRefundCoins = 3, Bundle = { ProductId = 3746131407, Count = 10, PaysFor = 9, SuggestedRobux = 450 } },
	{ Id = "SkinCase", Name = "Skin Case", Slot = "Skin", Currency = "Robux", ProductId = 3743719368, Price = 0, SuggestedRobux = 250, FallbackCoins = 25, MaxRefundCoins = 12, Bundle = { ProductId = 3746131287, Count = 10, PaysFor = 9, SuggestedRobux = 2250 } },
	{ Id = "BlasterPointCase", Name = "Blaster Points Case", Slot = "Blaster", Currency = "Points", ProductId = 0, Price = 30000 },
	{ Id = "SkinPointCase", Name = "Skin Points Case", Slot = "Skin", Currency = "Points", ProductId = 0, Price = 150000 },
} :: { Crate }

-- Tier chances by the case's currency, in hundred-thousandths so the roll is exact (each adds up
-- to WeightTotal). A tier at 0 isn't in that case at all.
M.Tiers = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" } :: { Tier }
M.TierWeight = {
	Robux = { Common = 0, Uncommon = 0, Rare = 78500, Epic = 18000, Legendary = 3000, Mythic = 500 },
	Points = { Common = 39990, Uncommon = 30000, Rare = 24000, Epic = 5000, Legendary = 1000, Mythic = 10 }, -- Mythic 0.01%: 1 in 10,000 opens
} :: { [string]: { [Tier]: number } }

-- A case's own tier weights.
function M.BaseWeights(crate: Crate): { [Tier]: number }
	return M.TierWeight[crate.Weights or crate.Currency]
end
M.WeightTotal = 100000

-- Bad-luck protection for Robux cases: the EpicAt-th open without an Epic or better is one, and
-- the LegendaryAt-th open without a Legendary or better is one.
M.Pity = { EpicAt = 10, LegendaryAt = 40 }

M.TierColor = {
	Common = Color3.fromRGB(180, 180, 180),
	Uncommon = Color3.fromRGB(110, 220, 90),
	Rare = Color3.fromRGB(70, 150, 255),
	Epic = Color3.fromRGB(180, 90, 255),
	Legendary = Color3.fromRGB(255, 200, 50),
	Mythic = Color3.fromRGB(255, 60, 90),
} :: { [Tier]: Color3 }

function M.TierOf(item: Cosmetics.Cosmetic): Tier
	if item.CaseOnly then
		return "Mythic"
	end
	if item.Currency == "Points" then
		return if item.BlasterPrice <= 500 then "Common" else "Uncommon"
	end
	if item.BlasterPrice <= 7 then
		return "Rare" -- Silver, stripes, camo, ...
	elseif item.BlasterPrice <= 40 then
		return "Epic" -- Legend, OSU, OU, Gold up to Frost, Diamond
	end
	return "Legendary" -- Sakura, Abyss, Voltage, Phantom, Inferno, Magma, Plasma, Toxic, Galaxy
end

local byId: { [string]: Crate } = {}
local byProduct: { [number]: { Crate: Crate, Count: number } } = {}
for _, c in M.List do
	byId[c.Id] = c
	if c.Currency == "Robux" and c.ProductId ~= 0 then
		byProduct[c.ProductId] = { Crate = c, Count = 1 }
	end
	local b = c.Bundle
	if c.Currency == "Robux" and b and b.ProductId ~= 0 then
		byProduct[b.ProductId] = { Crate = c, Count = b.Count }
	end
end

function M.Get(id: string): Crate?
	return byId[id]
end

-- The case a Developer Product sells and how many of it (a bundle), or nil.
function M.ForProduct(productId: number): (Crate?, number)
	local p = byProduct[productId]
	if not p then
		return nil, 0
	end
	return p.Crate, p.Count
end

-- The case opened free once a day, and the day number (UTC) a time falls on.
M.DailyFree = "BlasterPointCase"
function M.Day(unixTime: number): number
	return unixTime // 86400
end

-- The items in each tier (the same for both slots), in shop order.
local tierItems: { [Tier]: { Cosmetics.Cosmetic } } = {}
for _, t in M.Tiers do
	tierItems[t] = {}
end
for _, item in Cosmetics.List do
	if item.Id ~= Cosmetics.Default and item.Currency ~= "Robux" then -- Robux items: never in cases
		table.insert(tierItems[M.TierOf(item)], item)
	end
end
M.TierItems = tierItems

function M.HasPity(crate: Crate): boolean
	return crate.Currency == "Robux"
end

function M.NewPity(): Pity
	return { SinceEpic = 0, SinceLegendary = 0 }
end

local function epicOrBetter(tier: Tier): boolean
	return tier == "Epic" or tier == "Legendary" or tier == "Mythic"
end

local function legendaryOrBetter(tier: Tier): boolean
	return tier == "Legendary" or tier == "Mythic"
end

-- The tier weights of the next open, with bad-luck protection applied, and their total.
function M.TierWeights(crate: Crate, pity: Pity?): ({ [Tier]: number }, number)
	local weights = table.clone(M.BaseWeights(crate))
	if pity and M.HasPity(crate) then
		if pity.SinceLegendary >= M.Pity.LegendaryAt - 1 then
			for _, t in M.Tiers do
				if not legendaryOrBetter(t) then
					weights[t] = 0
				end
			end
		elseif pity.SinceEpic >= M.Pity.EpicAt - 1 then
			for _, t in M.Tiers do
				if not epicOrBetter(t) then
					weights[t] = 0
				end
			end
		end
	end
	local total = 0
	for _, t in M.Tiers do
		total += weights[t]
	end
	return weights, total
end

-- The pity counts after an open that gave `tier`.
function M.NextPity(pity: Pity, tier: Tier): Pity
	return {
		SinceEpic = if epicOrBetter(tier) then 0 else pity.SinceEpic + 1,
		SinceLegendary = if legendaryOrBetter(tier) then 0 else pity.SinceLegendary + 1,
	}
end

-- The items of `tier` the next open can give: the ones not owned, or all of them (duplicates)
-- once the whole tier is owned.
function M.Candidates(tier: Tier, owned: { [string]: boolean }?): ({ Cosmetics.Cosmetic }, boolean)
	local items = tierItems[tier]
	if not owned then
		return items, false
	end
	local new = {}
	for _, item in items do
		if not owned[item.Id] then
			table.insert(new, item)
		end
	end
	if #new == 0 then
		return items, true
	end
	return new, false
end

-- Every possible drop of the next open with its exact chance, rarest tier last, for a player who
-- owns `owned` (that case's slot) with these pity counts. Without them: a new player's odds.
function M.Odds(crate: Crate, owned: { [string]: boolean }?, pity: Pity?): { Drop }
	local weights, total = M.TierWeights(crate, pity)
	local out = {}
	for _, t in M.Tiers do
		if M.BaseWeights(crate)[t] > 0 then
			local candidates = M.Candidates(t, owned)
			local each = weights[t] / total / #candidates
			for _, item in tierItems[t] do
				local can = table.find(candidates, item) ~= nil
				table.insert(out, { Item = item, Tier = t, Chance = if can then each else 0, Owned = not can })
			end
		end
	end
	return out
end

-- Each currency's weights add up to WeightTotal, and every tier with a chance has items, so
-- the odds shown are the odds rolled.
for _, c in M.List do
	assert(M.TierWeight[c.Weights or c.Currency], `Crates: {c.Id} has no tier weights`)
end
for _, c in M.List do
	-- "a bundle always holds an Epic or better" (the shop says so) relies on bad-luck protection.
	assert(not c.Bundle or (M.HasPity(c) and c.Bundle.Count >= M.Pity.EpicAt), `Crates: {c.Id}'s bundle is shorter than the Epic guarantee`)
end
assert(byId[M.DailyFree] and byId[M.DailyFree].Currency == "Points", "Crates: DailyFree must be a points case")
for currency, weights in M.TierWeight do
	local sum = 0
	for _, t in M.Tiers do
		sum += weights[t]
		assert(weights[t] == 0 or #tierItems[t] > 0, `Crates: {currency} {t} has a chance but no items`)
	end
	assert(sum == M.WeightTotal, `Crates: {currency} weights add up to {sum}, not {M.WeightTotal}`)
end
assert(M.TierWeight.Robux.Epic + M.TierWeight.Robux.Legendary > 0 and M.TierWeight.Robux.Legendary > 0, "Crates: bad-luck protection needs Epic and Legendary in Robux cases")

-- The most a duplicate from a points case gives back: a quarter of the case's price.
function M.MaxPointsRefund(crate: Crate): number
	return crate.Price // 4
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
