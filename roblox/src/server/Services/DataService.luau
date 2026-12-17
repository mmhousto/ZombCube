--!strict
-- Player profiles in a DataStore (the Roblox version of SaveData / CloudSave).
-- One profile per player, session-locked so two servers can't both write it (which would let
-- coins be duplicated or lost). Saves on leave, every few minutes, and on shutdown.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Cosmetics = require(game:GetService("ReplicatedStorage").Shared.Cosmetics)
local Remotes = require(game:GetService("ReplicatedStorage").Shared.Remotes)

local STORE_NAME = "ZombCubeProfiles_v1"
local AUTOSAVE_SECONDS = 180
local LOCK_EXPIRY_SECONDS = 30 * 60 -- a lock older than this is from a crashed server
local MAX_RECEIPTS = 100

export type Profile = {
	Version: number,
	Coins: number,
	Points: number, -- banked points (PlayerManager.UpdateTotalPoints)
	OwnedBlasters: { [string]: boolean },
	OwnedSkins: { [string]: boolean },
	Blaster: string,
	Skin: string,
	Stats: { CubesEliminated: number, TotalPointsEarned: number, ProjectilesFired: number },
	BestWaves: { [string]: number }, -- "levelId/mode" -> wave
	Achievements: { [string]: boolean }, -- unlocked achievement ids (Shared/Achievements)
	Receipts: { string }, -- recent Developer Product purchase ids, oldest first
	CratePity: { [string]: { SinceEpic: number, SinceLegendary: number } }, -- case id -> bad-luck counts (Shared/Crates)
	LastFreeCase: number, -- the UTC day (Crates.Day) the free daily case was last opened
	Settings: { Music: number, Effects: number }, -- volumes, 0-1 (Unity PreferencesManager)
	SessionLock: { JobId: string, Time: number }?,
}

local function newProfile(): Profile
	return {
		Version = 1,
		Coins = 0,
		Points = 0,
		OwnedBlasters = { [Cosmetics.Default] = true },
		OwnedSkins = { [Cosmetics.Default] = true },
		Blaster = Cosmetics.Default,
		Skin = Cosmetics.Default,
		Stats = { CubesEliminated = 0, TotalPointsEarned = 0, ProjectilesFired = 0 },
		BestWaves = {},
		Achievements = {},
		Receipts = {},
		CratePity = {},
		LastFreeCase = -1,
		Settings = { Music = 0.5, Effects = 1 },
	}
end

-- Fills fields missing from older saves.
local function reconcile(data: any): Profile
	local fresh = newProfile() :: any
	if type(data) ~= "table" then
		return fresh
	end
	for k, v in fresh do
		if data[k] == nil then
			data[k] = v
		elseif type(v) == "table" and type(data[k]) == "table" and (k == "Stats" or k == "Settings") then
			for sk, sv in v do
				if data[k][sk] == nil then
					data[k][sk] = sv
				end
			end
		end
	end
	data.OwnedBlasters[Cosmetics.Default] = true
	data.OwnedSkins[Cosmetics.Default] = true
	return data
end

local store: DataStore? = nil
local storeOk = pcall(function()
	store = DataStoreService:GetDataStore(STORE_NAME)
end)

local DataService = {}

-- devOwned: cosmetics the Studio dev panel unlocked this session ("Blaster:id", "Skin:id"); they're
-- usable now but left out of every save, so testing never changes a real profile.
type Entry = { profile: Profile, persistent: boolean, saving: boolean, released: boolean, devOwned: { [string]: boolean } }
local entries: { [Player]: Entry } = {}
local loaded = Instance.new("BindableEvent")

local function key(player: Player): string
	return "player_" .. player.UserId
end

local function retry<T>(attempts: number, fn: () -> T): (boolean, T | string)
	local lastErr: any
	for i = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		task.wait(math.min(2 ^ i, 10))
	end
	return false, tostring(lastErr)
end

-- Mirrors the parts of the profile the UI needs onto player attributes (read-only for clients).
function DataService.Replicate(player: Player)
	local entry = entries[player]
	if not entry then
		return
	end
	local p = entry.profile
	player:SetAttribute("Coins", p.Coins)
	player:SetAttribute("BankPoints", p.Points)
	player:SetAttribute("Blaster", p.Blaster)
	player:SetAttribute("Skin", p.Skin)
	player:SetAttribute("OwnedBlasters", HttpService:JSONEncode(p.OwnedBlasters))
	player:SetAttribute("OwnedSkins", HttpService:JSONEncode(p.OwnedSkins))
	player:SetAttribute("CratePity", HttpService:JSONEncode(p.CratePity))
	player:SetAttribute("LastFreeCase", p.LastFreeCase)
	player:SetAttribute("MusicVolume", p.Settings.Music)
	player:SetAttribute("EffectsVolume", p.Settings.Effects)
	player:SetAttribute("ProfileLoaded", true)
end

local function load(player: Player)
	local profile: Profile
	local persistent = false

	if storeOk and store then
		local s = store :: DataStore
		local now = os.time()
		local ok, result = retry(5, function()
			local locked = false
			local data = s:UpdateAsync(key(player), function(old)
				local p = reconcile(old)
				local lock = p.SessionLock
				if lock and lock.JobId ~= game.JobId and now - lock.Time < LOCK_EXPIRY_SECONDS then
					locked = true
					return nil -- leave it untouched
				end
				p.SessionLock = { JobId = game.JobId, Time = now }
				return p
			end)
			if locked then
				error("profile is locked by another server")
			end
			return data
		end)
		if ok then
			profile = reconcile(result)
			persistent = true
		else
			warn(`[DataService] Could not load {player.Name}'s profile: {result}`)
			if not RunService:IsStudio() then
				player:Kick("Your ZombCube save couldn't be loaded. Please rejoin in a minute.")
				return
			end
			profile = newProfile()
		end
	else
		warn("[DataService] DataStores unavailable (enable Studio API access to test saving); using a temporary profile.")
		profile = newProfile()
	end

	if not player:IsDescendantOf(Players) then
		-- Left while loading: give the lock back.
		if persistent and store then
			pcall(function()
				(store :: DataStore):UpdateAsync(key(player), function(old)
					if old and old.SessionLock and old.SessionLock.JobId == game.JobId then
						old.SessionLock = nil
					end
					return old
				end)
			end)
		end
		return
	end

	entries[player] = { profile = profile, persistent = persistent, saving = false, released = false, devOwned = {} }
	DataService.Replicate(player)
	loaded:Fire(player)
end

-- Writes the profile. Returns true when it is safely stored. Saves for one player never overlap.
function DataService.Save(player: Player, release: boolean?): boolean
	local entry = entries[player]
	if not entry or entry.released then
		return false
	end
	while entry.saving do
		task.wait()
	end
	if entry.released then
		return false
	end
	if not entry.persistent or not store then
		return RunService:IsStudio()
	end
	entry.saving = true
	local snapshot = table.clone(entry.profile)
	if next(entry.devOwned) then
		-- Leave out what the dev panel unlocked (and don't save it equipped).
		snapshot.OwnedBlasters = table.clone(snapshot.OwnedBlasters)
		snapshot.OwnedSkins = table.clone(snapshot.OwnedSkins)
		for tag in entry.devOwned do
			local slot, id = string.match(tag, "^(%a+):(.+)$")
			if slot == "Blaster" and id then
				snapshot.OwnedBlasters[id] = nil
				if snapshot.Blaster == id then
					snapshot.Blaster = Cosmetics.Default
				end
			elseif slot == "Skin" and id then
				snapshot.OwnedSkins[id] = nil
				if snapshot.Skin == id then
					snapshot.Skin = Cosmetics.Default
				end
			end
		end
	end
	snapshot.SessionLock = if release then nil else { JobId = game.JobId, Time = os.time() }
	local stolen = false
	local ok, err = retry(3, function()
		return (store :: DataStore):UpdateAsync(key(player), function(old)
			if old and old.SessionLock and old.SessionLock.JobId ~= game.JobId then
				stolen = true
				return nil
			end
			return snapshot
		end)
	end)
	entry.saving = false
	if stolen then
		warn(`[DataService] {player.Name}'s profile was taken over by another server; not saving.`)
		return false
	end
	if not ok then
		warn(`[DataService] Save failed for {player.Name}: {err}`)
	end
	return ok
end

function DataService.Get(player: Player): Profile?
	local entry = entries[player]
	return if entry and not entry.released then entry.profile else nil
end

function DataService.IsPersistent(player: Player): boolean
	local entry = entries[player]
	return entry ~= nil and entry.persistent
end

-- Waits until the player's profile is loaded (or they leave / time runs out).
function DataService.WaitFor(player: Player, timeout: number?): Profile?
	local deadline = os.clock() + (timeout or 30)
	while not entries[player] and player:IsDescendantOf(Players) and os.clock() < deadline do
		task.wait(0.1)
	end
	return DataService.Get(player)
end

DataService.Loaded = loaded.Event

-- Studio dev panel only: unlocks every cosmetic for this session without saving them (see devOwned).
-- Returns how many were unlocked.
function DataService.DevUnlockCosmetics(player: Player): number
	local entry = entries[player]
	if not RunService:IsStudio() or not entry then
		return 0
	end
	local n = 0
	for _, item in Cosmetics.List do
		for _, slot in if item.SkinOnly then { "Skin" } else { "Blaster", "Skin" } do
			local owned = if slot == "Blaster" then entry.profile.OwnedBlasters else entry.profile.OwnedSkins
			if not owned[item.Id] then
				owned[item.Id] = true
				entry.devOwned[`{slot}:{item.Id}`] = true
				n += 1
			end
		end
	end
	DataService.Replicate(player)
	return n
end

-- Developer Product receipts already granted (kept in the profile so grants are exactly-once).
function DataService.HasReceipt(profile: Profile, purchaseId: string): boolean
	return table.find(profile.Receipts, purchaseId) ~= nil
end

function DataService.AddReceipt(profile: Profile, purchaseId: string)
	table.insert(profile.Receipts, purchaseId)
	while #profile.Receipts > MAX_RECEIPTS do
		table.remove(profile.Receipts, 1)
	end
end

function DataService.RemoveReceipt(profile: Profile, purchaseId: string)
	local i = table.find(profile.Receipts, purchaseId)
	if i then
		table.remove(profile.Receipts, i)
	end
end

local beforeRelease: { (Player) -> () } = {}

-- Runs just before a leaving player's final save (also on server shutdown).
function DataService.BeforeRelease(fn: (Player) -> ())
	table.insert(beforeRelease, fn)
end

local function release(player: Player)
	local entry = entries[player]
	if not entry then
		return
	end
	for _, fn in beforeRelease do
		local ok, err = pcall(fn, player)
		if not ok then
			warn("[DataService] BeforeRelease failed: " .. tostring(err))
		end
	end
	DataService.Save(player, true)
	entry.released = true
	entries[player] = nil
end

function DataService.Start()
	Players.PlayerAdded:Connect(load)
	for _, p in Players:GetPlayers() do
		task.spawn(load, p)
	end
	Players.PlayerRemoving:Connect(release)

	-- Volume settings: two numbers, clamped to 0-1 in 5% steps. They're only saved with the rest of
	-- the profile (autosave, leaving), so sending them often costs nothing.
	Remotes.Event("Settings").OnServerEvent:Connect(function(player, music, effects)
		local entry = entries[player]
		if not entry or type(music) ~= "number" or type(effects) ~= "number" or music ~= music or effects ~= effects then
			return
		end
		local function step(v: number): number
			return math.round(math.clamp(v, 0, 1) * 20) / 20
		end
		entry.profile.Settings.Music = step(music)
		entry.profile.Settings.Effects = step(effects)
		player:SetAttribute("MusicVolume", entry.profile.Settings.Music)
		player:SetAttribute("EffectsVolume", entry.profile.Settings.Effects)
	end)

	task.spawn(function()
		while true do
			task.wait(AUTOSAVE_SECONDS)
			for player in entries do
				task.spawn(DataService.Save, player)
			end
		end
	end)

	game:BindToClose(function()
		local pending = 0
		for player in entries do
			pending += 1
			task.spawn(function()
				release(player)
				pending -= 1
			end)
		end
		local deadline = os.clock() + 25
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return DataService
