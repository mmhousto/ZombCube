--!strict
-- Cases (Shared/Crates): rolls on the server only, with fixed odds. Points cases are opened
-- straight from the "Crate" remote. Robux cases are prompted by the server, only for players
-- whose PolicyService allows paid random items, and granted in PurchaseService's ProcessReceipt.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Crates = require(ReplicatedStorage.Shared.Crates)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local DataService = require(script.Parent.DataService)

local CrateService = {}

local rng = Random.new()
local lastCall: { [Player]: number } = {}
local function checkPolicy(player: Player): boolean
	local ok, info = pcall(PolicyService.GetPolicyInfoForPlayerAsync, PolicyService, player)
	-- Unknown (the call failed) counts as restricted.
	local may = ok and type(info) == "table" and info.ArePaidRandomItemsRestricted == false
	if player.Parent then
		player:SetAttribute("PaidCratesAllowed", may) -- for the shop; the server decides on its own
	end
	return may
end

-- Rechecks on every Robux purchase too: a parent can change the setting while they play.
function CrateService.MayBuyPaid(player: Player): boolean
	return checkPolicy(player)
end

local function roll(crate: Crates.Crate): (Crates.Tier, Cosmetics.Cosmetic)
	local n = rng:NextInteger(1, Crates.WeightTotal)
	for _, tier in Crates.Tiers do
		local weight = Crates.Weight(crate, tier)
		n -= weight
		local items = Crates.TierItems[tier]
		if weight > 0 and n <= 0 and #items > 0 then
			return tier, items[rng:NextInteger(1, #items)]
		end
	end
	-- Not reached (Crates checks the weights and tiers at load): the commonest tier this case has.
	for _, tier in Crates.Tiers do
		local items = Crates.TierItems[tier]
		if Crates.Weight(crate, tier) > 0 and #items > 0 then
			return tier, items[rng:NextInteger(1, #items)]
		end
	end
	error("no cosmetics to roll")
end

-- Rolls and applies one case to the profile (unsaved). Returns the result and a function that
-- undoes it, for a save that fails.
function CrateService.Apply(profile: DataService.Profile, crate: Crates.Crate): (Crates.Result, () -> ())
	local tier, item = roll(crate)
	local owned = if crate.Slot == "Blaster" then profile.OwnedBlasters else profile.OwnedSkins
	local result: Crates.Result = { Crate = crate.Id, Slot = crate.Slot, Id = item.Id, Tier = tier, Duplicate = false, Refund = 0, RefundCurrency = "" }
	if owned[item.Id] then
		local amount, currency = Crates.DuplicateValue(crate, item)
		result.Duplicate = true
		result.Refund = amount
		result.RefundCurrency = currency
		if currency == "Coins" then
			profile.Coins += amount
		else
			profile.Points += amount
		end
		return result, function()
			if currency == "Coins" then
				profile.Coins -= amount
			else
				profile.Points -= amount
			end
		end
	end
	owned[item.Id] = true
	return result, function()
		owned[item.Id] = nil
	end
end

function CrateService.Announce(player: Player, result: Crates.Result)
	DataService.Replicate(player)
	Remotes.Event("CrateOpened"):FireClient(player, result)
end

local function handle(player: Player, action: any, crateId: any): (boolean, string)
	if type(action) ~= "string" or type(crateId) ~= "string" then
		return false, "Bad request."
	end
	local crate = Crates.Get(crateId)
	if not crate then
		return false, "Not available."
	end
	local now = os.clock()
	if lastCall[player] and now - lastCall[player] < 1 then
		return false, "Slow down."
	end
	lastCall[player] = now
	local profile = DataService.Get(player)
	if not profile then
		return false, "Your save is still loading."
	end

	if action == "Open" and crate.Currency == "Points" then
		if profile.Points < crate.Price then
			return false, "Not enough points."
		end
		profile.Points -= crate.Price
		local result = CrateService.Apply(profile, crate)
		CrateService.Announce(player, result)
		task.spawn(DataService.Save, player)
		return true, ""
	elseif action == "Buy" and crate.Currency == "Robux" then
		if crate.ProductId == 0 then
			return false, "This case isn't set up yet."
		end
		if not CrateService.MayBuyPaid(player) then
			return false, "Robux cases aren't available for your account. Try a Points case!"
		end
		MarketplaceService:PromptProductPurchase(player, crate.ProductId)
		return true, ""
	end
	return false, "Bad request."
end

function CrateService.Start()
	Remotes.Function("Crate").OnServerInvoke = handle
	Players.PlayerAdded:Connect(checkPolicy)
	for _, p in Players:GetPlayers() do
		task.spawn(checkPolicy, p)
	end
	Players.PlayerRemoving:Connect(function(p)
		lastCall[p] = nil
	end)
end

return CrateService
