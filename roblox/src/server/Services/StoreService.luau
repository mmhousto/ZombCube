--!strict
-- Cosmetic store (InventoryManager.cs / CosmeticDatabase): buy and equip blaster colours and
-- skins with banked points or coins. Prices come from the server's copy of Cosmetics, never
-- from the client.

local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Crates = require(ReplicatedStorage.Shared.Crates)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local DataService = require(script.Parent.DataService)

local StoreService = {}

local lastCall: { [Player]: number } = {}
local equippedChanged = Instance.new("BindableEvent")
StoreService.EquippedChanged = equippedChanged.Event -- (player)

-- Tells the rest of the server the player's look changed (re-dress their character).
function StoreService.Changed(player: Player)
	equippedChanged:Fire(player)
end

-- InventoryManager.ConvertCoin: 10,000 banked points for 1 coin.
local function convert(player: Player): (boolean, string)
	local profile = DataService.Get(player)
	if not profile then
		return false, "Your save is still loading."
	end
	if profile.Points < Crates.PointsPerCoin then
		return false, "Not enough points."
	end
	profile.Points -= Crates.PointsPerCoin
	profile.Coins += 1
	DataService.Replicate(player)
	task.spawn(DataService.Save, player)
	return true, "Converted 10,000 Points into 1 Coin!"
end

local function handle(player: Player, action: any, slot: any, id: any): (boolean, string)
	if action == "Convert" then
		local now = os.clock()
		if lastCall[player] and now - lastCall[player] < 0.25 then
			return false, "Slow down."
		end
		lastCall[player] = now
		return convert(player)
	end
	if type(action) ~= "string" or type(slot) ~= "string" or type(id) ~= "string" then
		return false, "Bad request."
	end
	if slot ~= "Blaster" and slot ~= "Skin" then
		return false, "Bad request."
	end
	local now = os.clock()
	if lastCall[player] and now - lastCall[player] < 0.25 then
		return false, "Slow down."
	end
	lastCall[player] = now

	local profile = DataService.Get(player)
	local item = Cosmetics.Get(id)
	if not profile or not item then
		return false, "Not available."
	end
	local owned = if slot == "Blaster" then profile.OwnedBlasters else profile.OwnedSkins
	if slot == "Blaster" and item.SkinOnly then
		return false, "That's a skin only."
	end

	if action == "Buy" then
		if owned[id] then
			return false, "You already own this."
		end
		if item.CaseOnly then
			return false, "Mythic items only come from cases."
		end
		if item.Currency == "Robux" then
			-- A Developer Product: Roblox's prompt, then PurchaseService grants it.
			if not item.ProductId or item.ProductId == 0 then
				return false, "This isn't set up yet."
			end
			MarketplaceService:PromptProductPurchase(player, item.ProductId)
			return true, ""
		end
		local price = if slot == "Blaster" then item.BlasterPrice else item.SkinPrice
		if item.Currency == "Coins" then
			if profile.Coins < price then
				return false, "Not enough coins."
			end
			profile.Coins -= price
		else
			if profile.Points < price then
				return false, "Not enough points."
			end
			profile.Points -= price
		end
		owned[id] = true
		if slot == "Blaster" then
			profile.Blaster = id
		else
			profile.Skin = id
		end
		DataService.Replicate(player)
		equippedChanged:Fire(player)
		-- Spending coins is worth saving straight away.
		task.spawn(DataService.Save, player)
		return true, `Bought {item.Name}!`
	elseif action == "Equip" then
		if not owned[id] then
			return false, "You don't own this yet."
		end
		if slot == "Blaster" then
			profile.Blaster = id
		else
			profile.Skin = id
		end
		DataService.Replicate(player)
		equippedChanged:Fire(player)
		return true, `Equipped {item.Name}.`
	end
	return false, "Bad request."
end

function StoreService.Start()
	Remotes.Function("Store").OnServerInvoke = handle
	game:GetService("Players").PlayerRemoving:Connect(function(p)
		lastCall[p] = nil
	end)
end

return StoreService
