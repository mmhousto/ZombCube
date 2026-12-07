--!strict
-- Coin packs, sold for Robux as Developer Products (consumable, can be bought again).
-- Coin amounts match the mobile/Steam packs (CloudCode/SteamInitPurchase.js).
--
-- SETUP: create one Developer Product per pack in the Creator Dashboard
-- (your experience > Monetization > Developer Products) and paste each product's id
-- below. Packs left at 0 are hidden from the shop and refused by the server.
-- Robux prices are set in the dashboard, not here; the suggested prices roughly follow
-- the USD prices ($0.99 / $2.99 / $4.99 / $9.99 / $19.99).

export type CoinPack = {
	ProductId: number,
	Coins: number,
	Name: string,
	SuggestedRobux: number,
}

local Packs: { CoinPack } = {
	{ ProductId = 3741120604, Coins = 1, Name = "1 Coin", SuggestedRobux = 25 },
	{ ProductId = 3741120740, Coins = 5, Name = "5 Coins", SuggestedRobux = 75 },
	{ ProductId = 3741120962, Coins = 10, Name = "10 Coins", SuggestedRobux = 125 },
	{ ProductId = 3741121307, Coins = 25, Name = "25 Coins", SuggestedRobux = 250 },
	{ ProductId = 3741121426, Coins = 100, Name = "100 Coins", SuggestedRobux = 500 },
}

local byProduct: { [number]: CoinPack } = {}
for _, pack in Packs do
	if pack.ProductId ~= 0 then
		byProduct[pack.ProductId] = pack
	end
end

local M = {}
M.Packs = Packs

-- The pack for a Developer Product id, or nil if it isn't a configured coin pack.
function M.ForProduct(productId: number): CoinPack?
	return byProduct[productId]
end

return M
