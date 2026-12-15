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

-- One open, as Crates describes it: a tier by the case's weights with bad-luck protection,
-- then an item of that tier the player doesn't own yet (any of them once they own it all).
local function roll(crate: Crates.Crate, owned: { [string]: boolean }, pity: Crates.Pity?): (Crates.Tier, Cosmetics.Cosmetic, boolean)
	local weights, total = Crates.TierWeights(crate, pity)
	local n = rng:NextInteger(1, total)
	local tier: Crates.Tier = Crates.Tiers[#Crates.Tiers]
	for _, t in Crates.Tiers do
		n -= weights[t]
		if weights[t] > 0 and n <= 0 then
			tier = t
			break
		end
	end
	local candidates, duplicate = Crates.Candidates(tier, owned)
	return tier, candidates[rng:NextInteger(1, #candidates)], duplicate
end

-- Rolls and applies one case to the profile (unsaved). Returns the result and a function that
-- undoes it, for a save that fails.
function CrateService.Apply(profile: DataService.Profile, crate: Crates.Crate): (Crates.Result, () -> ())
	local owned = if crate.Slot == "Blaster" then profile.OwnedBlasters else profile.OwnedSkins
	local oldPity = profile.CratePity[crate.Id]
	local pity = if Crates.HasPity(crate) then oldPity or Crates.NewPity() else nil
	local tier, item, duplicate = roll(crate, owned, pity)
	if pity then
		profile.CratePity[crate.Id] = Crates.NextPity(pity, tier)
	end
	local function undoPity()
		profile.CratePity[crate.Id] = oldPity
	end

	local result: Crates.Result = { Crate = crate.Id, Slot = crate.Slot, Id = item.Id, Tier = tier, Duplicate = false, Refund = 0, RefundCurrency = "" }
	if duplicate then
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
			undoPity()
			if currency == "Coins" then
				profile.Coins -= amount
			else
				profile.Points -= amount
			end
		end
	end
	owned[item.Id] = true
	return result, function()
		undoPity()
		owned[item.Id] = nil
	end
end

-- Tells the client what one open (or a bundle's opens) gave, for the reveal.
function CrateService.Announce(player: Player, results: { Crates.Result })
	DataService.Replicate(player)
	Remotes.Event("CrateOpened"):FireClient(player, results)
end

-- Whether the player's free daily case is ready (one a day, by the server's UTC date).
function CrateService.FreeReady(profile: DataService.Profile): boolean
	return profile.LastFreeCase < Crates.Day(os.time())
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
		CrateService.Announce(player, { result })
		task.spawn(DataService.Save, player)
		return true, ""
	elseif action == "Free" and crate.Id == Crates.DailyFree then
		if not CrateService.FreeReady(profile) then
			return false, "Today's free case is already opened. Come back tomorrow!"
		end
		profile.LastFreeCase = Crates.Day(os.time())
		local result = CrateService.Apply(profile, crate)
		CrateService.Announce(player, { result })
		task.spawn(DataService.Save, player)
		return true, ""
	elseif (action == "Buy" or action == "BuyBundle") and crate.Currency == "Robux" then
		local productId = if action == "Buy" then crate.ProductId elseif crate.Bundle then crate.Bundle.ProductId else 0
		if productId == 0 then
			return false, "This case isn't set up yet."
		end
		if not CrateService.MayBuyPaid(player) then
			return false, "Robux cases aren't available for your account. Try a Points case!"
		end
		MarketplaceService:PromptProductPurchase(player, productId)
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
	-- Point out a waiting free case when they join.
	DataService.Loaded:Connect(function(player: Player)
		local profile = DataService.Get(player)
		if profile and CrateService.FreeReady(profile) then
			local crate = Crates.Get(Crates.DailyFree)
			task.delay(6, function()
				if player.Parent and crate then
					Remotes.Event("Notify"):FireClient(player, `Your free daily {crate.Name} is ready! Shop (B) > Cases`)
				end
			end)
		end
	end)
end

return CrateService
