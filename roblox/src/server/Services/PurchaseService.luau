--!strict
-- Robux purchases: coin packs (replaces Unity IAP, the Steam coin store and its Cloud Code
-- scripts), Robux cases (CrateService) and Robux cosmetics bought as a Developer Product before
-- they became Game Passes (Cosmetics ProductId: My Avatar), which are kept for good. Game Passes
-- themselves are granted by StoreService.
-- Roblox calls ProcessReceipt for every Developer Product purchase, retrying until it returns
-- PurchaseGranted. Each is granted exactly once per purchase id: the id is stored in the profile
-- in the same save as what it bought, and PurchaseGranted is only returned after that save. A
-- case is rolled only then, so a failed save just rolls again on the retry: nobody saw it.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoinProducts = require(ReplicatedStorage.Shared.CoinProducts)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Crates = require(ReplicatedStorage.Shared.Crates)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local CrateService = require(script.Parent.CrateService)
local DataService = require(script.Parent.DataService)
local StoreService = require(script.Parent.StoreService)

local PurchaseService = {}

local inFlight: { [string]: boolean } = {}

local function processReceipt(receipt): Enum.ProductPurchaseDecision
	local purchaseId = tostring(receipt.PurchaseId)
	local pack = CoinProducts.ForProduct(receipt.ProductId)
	local crate, count = Crates.ForProduct(receipt.ProductId)
	local cosmetic = Cosmetics.ForProduct(receipt.ProductId)
	if not pack and not crate and not cosmetic then
		warn(`[PurchaseService] Unknown product {receipt.ProductId}; add it to CoinProducts, Crates or Cosmetics.`)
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

	-- What this purchase grants, how to take it back if the save fails, and what to tell them.
	local undo: () -> ()
	local after: () -> ()
	if cosmetic then
		local item = cosmetic
		if profile.OwnedSkins[item.Id] then
			-- Already theirs (the shop never offers it then: two prompts at once). Their Robux
			-- back as coins, at the coin packs' best rate (5 R$ a coin).
			local coins = math.max(1, (tonumber(receipt.CurrencySpent) or 0) // 5)
			profile.Coins += coins
			undo = function()
				profile.Coins -= coins
			end
			after = function()
				DataService.Replicate(player)
				Remotes.Event("Notify"):FireClient(player, `You already own {item.Name}: +{coins} Coins instead.`)
			end
		else
			local oldSkin = profile.Skin
			profile.OwnedSkins[item.Id] = true
			profile.Skin = item.Id
			undo = function()
				profile.OwnedSkins[item.Id] = nil
				profile.Skin = oldSkin
			end
			after = function()
				DataService.Replicate(player)
				StoreService.Changed(player)
				Remotes.Event("Notify"):FireClient(player, `Thanks! {item.Name} unlocked and equipped.`)
			end
		end
	elseif pack then
		local coins = pack.Coins
		profile.Coins += coins
		undo = function()
			profile.Coins -= coins
		end
		after = function()
			DataService.Replicate(player)
			Remotes.Event("Notify"):FireClient(player, `Thanks! +{coins} {if coins == 1 then "Coin" else "Coins"}`)
		end
	else
		local c = crate :: Crates.Crate
		if CrateService.MayBuyPaid(player) then
			-- One case, or a bundle's: each rolled in turn (bad-luck counts carry from one to the
			-- next), undone in reverse if the save fails.
			local results: { Crates.Result } = {}
			local undos: { () -> () } = {}
			for _ = 1, count do
				local result, undoOne = CrateService.Apply(profile, c)
				table.insert(results, result)
				table.insert(undos, undoOne)
			end
			undo = function()
				for i = #undos, 1, -1 do
					undos[i]()
				end
			end
			after = function()
				CrateService.Announce(player, results)
			end
		else
			-- The server never prompts restricted players, so this is a purchase made some other
			-- way: no random item, the case's worth in coins instead.
			local paysFor = if count > 1 and c.Bundle then c.Bundle.PaysFor else 1
			local coins = (c.FallbackCoins or 1) * paysFor
			warn(`[PurchaseService] {player.Name} bought {c.Id} while paid random items are restricted; granting {coins} coins.`)
			profile.Coins += coins
			undo = function()
				profile.Coins -= coins
			end
			after = function()
				DataService.Replicate(player)
				Remotes.Event("Notify"):FireClient(player, `Cases aren't available for your account. +{coins} Coins instead.`)
			end
		end
	end
	DataService.AddReceipt(profile, purchaseId)
	local saved = DataService.Save(player)
	inFlight[purchaseId] = nil

	if not saved then
		-- Undo: Roblox will call again and we try once more.
		undo()
		DataService.RemoveReceipt(profile, purchaseId)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	after()
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function PurchaseService.Start()
	MarketplaceService.ProcessReceipt = processReceipt
end

return PurchaseService
