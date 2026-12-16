--!strict
-- State of the current game on this server, shared by the other services.
-- HUD values are mirrored to attributes: game-wide ones on ReplicatedStorage, per-player ones on
-- the Player. Clients only read them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Config = require(ReplicatedStorage.Shared.Config)
local DataService = require(script.Parent.DataService)
local StatsService = require(script.Parent.StatsService)

export type WeaponState = { Owned: boolean, Clip: number, Reserve: number, ReloadUntil: number? }

export type Run = {
	Points: number, -- this game's score; spent on health packs and weapons
	Banked: number, -- how much of Points is already in the profile (banked at each wave's end)
	BankedShots: number, -- likewise ShotsFired
	Down: boolean,
	Weapons: { [string]: WeaponState },
	Slots: { string }, -- bought weapons, in slot order (Config.WeaponSlots at most; the Pistol is not one)
	Current: string,
	Grenades: number,
	NextFire: number,
	NextGrenade: number,
	NextSwap: number, -- os.clock(): swaps faster than this are ignored (each one replicates attributes)
	Reloading: boolean,
	FireRateDivisor: number, -- FullyAuto power-up halves fire time per pickup
	FullAutoEnds: { number },
	SpeedEnds: { number },
	TripleShotUntil: number,
	ShotsFired: number,
	CubesEliminated: number,
	Alone: boolean, -- no one else has been in this game: it counts as Solo
}

local GameState = {
	Phase = "Waiting", -- Waiting | Countdown | Playing | GameOver
	Wave = 1,
	PointsPerHit = Config.Powerups.BasePoints, -- Projectile.pointsToAdd (shared by the team)
	LevelId = "arena",
	Chill = Config.Coop.Chill, -- this game's mode: Chill, or Hard (voted for at game over)
	Runs = {} :: { [Player]: Run },
	MapRoot = nil :: Model?,
	-- Studio dev tools (DevService) were used in this game: nothing from it is saved to profiles.
	DevGame = false,
	God = {} :: { [Player]: boolean }, -- Studio dev tools: players who take no damage
}

local waveStarted = Instance.new("BindableEvent")
GameState.WaveStarted = waveStarted.Event
function GameState.FireWaveStarted()
	waveStarted:Fire()
end

function GameState.SetGlobal(name: string, value: any)
	ReplicatedStorage:SetAttribute(name, value)
end

local function syncWeapons(player: Player, run: Run)
	local w = run.Weapons[run.Current]
	player:SetAttribute("Weapon", run.Current)
	player:SetAttribute("Clip", if w and w.Clip >= 0 then w.Clip else -1)
	player:SetAttribute("Reserve", if w then w.Reserve else 0)
	-- In slot order: the Pistol, then the bought weapons (swapping cycles through them in this order).
	local owned = { "Pistol" }
	for _, id in run.Slots do
		table.insert(owned, id)
	end
	player:SetAttribute("OwnedWeapons", table.concat(owned, ","))
	player:SetAttribute("Grenades", run.Grenades)
	player:SetAttribute("Reloading", run.Reloading)
	player:SetAttribute("FireRateDivisor", run.FireRateDivisor)
end

function GameState.Sync(player: Player)
	local run = GameState.Runs[player]
	if not run then
		return
	end
	player:SetAttribute("Score", run.Points)
	player:SetAttribute("Down", run.Down)
	syncWeapons(player, run)
	local now = workspace:GetServerTimeNow()
	local function latest(list: { number }): number
		local last = 0
		for _, t in list do
			last = math.max(last, t)
		end
		return if last > os.clock() then now + (last - os.clock()) else 0
	end
	player:SetAttribute("FullAutoUntil", latest(run.FullAutoEnds))
	player:SetAttribute("SpeedUntil", latest(run.SpeedEnds))
	player:SetAttribute("TripleShotUntil", if run.TripleShotUntil > os.clock() then now + (run.TripleShotUntil - os.clock()) else 0)
end

-- The starting loadout: only the Pistol owned, every weapon's ammo as new.
local function startingWeapons(): { [string]: WeaponState }
	local weapons: { [string]: WeaponState } = {}
	for _, id in Config.WeaponOrder do
		local def = Config.Weapons[id]
		weapons[id] = {
			Owned = id == "Pistol",
			Clip = def.ClipSize or -1, -- -1: infinite (pistol)
			Reserve = def.StartReserve or 0,
		}
	end
	return weapons
end

-- Going down costs the loadout: bought weapons, grenades and running power-ups are lost, and the
-- player comes back with the starting Pistol. The score (points) is kept, to buy weapons again.
function GameState.ResetLoadout(player: Player)
	local run = GameState.Runs[player]
	if not run then
		return
	end
	run.Weapons = startingWeapons()
	run.Slots = {}
	run.Current = "Pistol"
	run.Grenades = Config.Grenade.StartCount
	run.Reloading = false
	run.FireRateDivisor = 1
	run.FullAutoEnds = {}
	run.SpeedEnds = {}
	run.TripleShotUntil = 0
	GameState.Sync(player)
end

function GameState.NewRun(player: Player): Run
	local weapons = startingWeapons()
	local run: Run = {
		Points = 0,
		Banked = 0,
		BankedShots = 0,
		Down = false,
		Weapons = weapons,
		Slots = {},
		Current = "Pistol",
		Grenades = Config.Grenade.StartCount,
		NextFire = 0,
		NextGrenade = 0,
		NextSwap = 0,
		Reloading = false,
		FireRateDivisor = 1,
		FullAutoEnds = {},
		SpeedEnds = {},
		TripleShotUntil = 0,
		ShotsFired = 0,
		CubesEliminated = 0,
		Alone = #Players:GetPlayers() <= 1,
	}
	GameState.Runs[player] = run
	GameState.Sync(player)
	player:SetAttribute("RunCubes", 0)
	return run
end

function GameState.AddPoints(player: Player?, amount: number)
	if not player then
		return
	end
	local run = GameState.Runs[player]
	if not run then
		return
	end
	run.Points += amount
	local profile = DataService.Get(player)
	if profile and not GameState.DevGame then
		profile.Stats.TotalPointsEarned += amount
	end
	player:SetAttribute("Score", run.Points)
end

function GameState.CubeEliminated(player: Player?)
	if not player then
		return
	end
	local run = GameState.Runs[player]
	if run then
		run.CubesEliminated += 1
		player:SetAttribute("RunCubes", run.CubesEliminated)
	end
	local profile = DataService.Get(player)
	if profile and not GameState.DevGame then
		profile.Stats.CubesEliminated += 1
		StatsService.Check(player)
	end
end

function GameState.SpendPoints(player: Player, amount: number): boolean
	local run = GameState.Runs[player]
	if not run or run.Points < amount then
		return false
	end
	-- Points already banked (BankWave) come back out of the profile, so they can't be spent twice:
	-- here and in the store. If the store has had them, the purchase is refused.
	local unbanked = run.Points - run.Banked
	if amount > unbanked then
		local fromBank = amount - unbanked
		local profile = DataService.Get(player)
		if not profile or profile.Points < fromBank then
			return false
		end
		profile.Points -= fromBank
		run.Banked -= fromBank
		DataService.Replicate(player)
	end
	run.Points -= amount
	player:SetAttribute("Score", run.Points)
	return true
end

function GameState.Humanoid(player: Player): Humanoid?
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		return hum
	end
	return nil
end

function GameState.RootPart(player: Player): BasePart?
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Living, non-downed players with a character in the world.
function GameState.ActivePlayers(): { Player }
	local list = {}
	for _, p in Players:GetPlayers() do
		local run = GameState.Runs[p]
		if run and not run.Down and GameState.Humanoid(p) and GameState.RootPart(p) then
			table.insert(list, p)
		end
	end
	return list
end

function GameState.DamagePlayer(player: Player, amount: number)
	if GameState.Phase ~= "Playing" and GameState.Phase ~= "Countdown" or GameState.God[player] then
		return
	end
	local hum = GameState.Humanoid(player)
	if hum then
		hum.Health = math.max(0, hum.Health - amount)
	end
end

-- Moves the score earned since the last bank into the profile (the store's points) and saves:
-- at the end of each wave, so a crash or a lost connection loses at most one wave's points.
-- The score shown in the game doesn't change.
function GameState.BankWave(player: Player)
	local run = GameState.Runs[player]
	local profile = DataService.Get(player)
	if not run or not profile or GameState.DevGame then
		return
	end
	local points = run.Points - run.Banked
	local shots = run.ShotsFired - run.BankedShots
	if points <= 0 and shots <= 0 then
		return
	end
	profile.Points += math.max(0, points)
	profile.Stats.ProjectilesFired += math.max(0, shots)
	run.Banked = run.Points
	run.BankedShots = run.ShotsFired
	DataService.Replicate(player)
	task.spawn(DataService.Save, player)
end

-- Banks this game's score and records the wave (PlayerManager.SaveDataEndGame).
function GameState.BankRun(player: Player, skipSave: boolean?)
	local run = GameState.Runs[player]
	local profile = DataService.Get(player)
	if not run or not profile then
		return
	end
	if GameState.DevGame then
		-- A Studio test game (waves skipped, god mode, ...): keep it out of the saved profile.
		run.Points = 0
		run.ShotsFired = 0
		run.Banked = 0
		run.BankedShots = 0
		return
	end
	-- What the waves haven't banked yet (BankWave).
	profile.Points += math.max(0, run.Points - run.Banked)
	profile.Stats.ProjectilesFired += math.max(0, run.ShotsFired - run.BankedShots)
	-- Solo only if they were alone for the whole game; otherwise this game's co-op mode.
	local solo = run.Alone and #Players:GetPlayers() <= 1
	local mode = if solo then "Solo" elseif GameState.Chill then "CoopChill" else "Coop"
	local key = GameState.LevelId .. "/" .. mode
	local improved = GameState.Wave > (profile.BestWaves[key] or 0)
	profile.BestWaves[key] = math.max(profile.BestWaves[key] or 0, GameState.Wave)
	StatsService.GameEnded(player, key, improved, solo)
	run.Points = 0
	run.ShotsFired = 0
	run.Banked = 0
	run.BankedShots = 0
	DataService.Replicate(player)
	if not skipSave then
		task.spawn(DataService.Save, player)
	end
end

return GameState
