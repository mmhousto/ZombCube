--!strict
-- Robux -> coins (replaces Unity IAP, the Steam coin store and its Cloud Code scripts).
-- Roblox calls ProcessReceipt for every Developer Product purchase, retrying until it returns
-- PurchaseGranted. Coins are granted exactly once per purchase id: the id is stored in the
-- profile in the same save as the coins, and PurchaseGranted is only returned after that save.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoinProducts = require(ReplicatedStorage.Shared.CoinProducts)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local DataService = require(script.Parent.DataService)

local PurchaseService = {}

local inFlight: { [string]: boolean } = {}

local function processReceipt(receipt): Enum.ProductPurchaseDecision
	local purchaseId = tostring(receipt.PurchaseId)
	local pack = CoinProducts.ForProduct(receipt.ProductId)
	if not pack then
		warn(`[PurchaseService] Unknown product {receipt.ProductId}; add it to CoinProducts.`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if not player then
		-- They left; Roblox retries the next time they join a server.
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local profile = DataService.WaitFor(player, 30)
	if not profile then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	if DataService.HasReceipt(profile, purchaseId) then
		return Enum.ProductPurchaseDecision.PurchaseGranted -- already granted earlier
	end
	if inFlight[purchaseId] then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	inFlight[purchaseId] = true

	profile.Coins += pack.Coins
	DataService.AddReceipt(profile, purchaseId)
	local saved = DataService.Save(player)
	inFlight[purchaseId] = nil

	if not saved then
		-- Undo: Roblox will call again and we try once more.
		profile.Coins -= pack.Coins
		DataService.RemoveReceipt(profile, purchaseId)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	DataService.Replicate(player)
	Remotes.Event("Notify"):FireClient(player, `Thanks! +{pack.Coins} {if pack.Coins == 1 then "Coin" else "Coins"}`)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function PurchaseService.Start()
	MarketplaceService.ProcessReceipt = processReceipt
end

return PurchaseService
