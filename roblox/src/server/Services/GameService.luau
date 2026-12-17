--!strict
-- The game loop: GameManager.cs + Spawner.cs, for everyone on this server playing together
-- (like Party mode). Wave rules, counts, armor chances and boss waves are the Unity ones.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local Config = require(ReplicatedStorage.Shared.Config)
local Assets = require(ReplicatedStorage.Shared.Assets)
local AvatarSkin = require(ReplicatedStorage.Shared.AvatarSkin)
local Bean = require(ReplicatedStorage.Shared.Bean)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Levels = require(ReplicatedStorage.Shared.Levels)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local AvatarSkinService = require(script.Parent.AvatarSkinService)
local BeanCharacter = require(script.Parent.BeanCharacter)
local DataService = require(script.Parent.DataService)
local GameState = require(script.Parent.GameState)
local EnemyService = require(script.Parent.EnemyService)
local MapService = require(script.Parent.MapService)
local PickupService = require(script.Parent.PickupService)
local StoreService = require(script.Parent.StoreService)

local U = Config.U
local W = Config.Waves

local GameService = {}

local cubesToSpawn = W.StartCubesPerPlayer
local armorChance = W.ArmorChanceStart
local countingDown = false
local spawning = false
local gameToken = 0 -- bumps on every new game so old loops stop
local slots: { [Player]: number } = {}
local levelVotes: { [Player]: string } = {}
local modeVotes: { [Player]: boolean } = {} -- true: Chill, false: Hard

local function setPhase(phase: string)
	GameState.Phase = phase
	GameState.SetGlobal("Phase", phase)
end

local function slotFor(player: Player): number
	if slots[player] then
		return slots[player]
	end
	local used = {}
	for _, s in slots do
		used[s] = true
	end
	local s = 1
	while used[s] do
		s += 1
	end
	slots[player] = s
	return s
end

-- SpawnSelection.Choose: a random spawn point at least SafeDistance from every player,
-- otherwise the farthest one.
local function pickSpawn(points: { Vector3 }): Vector3
	local players = GameState.ActivePlayers()
	local safe = {}
	local farthest, farthestDist = points[1], -1
	for _, p in points do
		local nearest = math.huge
		for _, plr in players do
			local r = GameState.RootPart(plr)
			if r then
				nearest = math.min(nearest, (r.Position - p).Magnitude)
			end
		end
		if nearest >= U(W.SafeSpawnDistance) then
			table.insert(safe, p)
		end
		if nearest > farthestDist then
			farthest, farthestDist = p, nearest
		end
	end
	if #safe > 0 then
		return safe[math.random(1, #safe)]
	end
	return farthest
end

-- Characters ---------------------------------------------------------------------------

-- The current weapon's blaster floating in front of the bean, as in Unity, so other players see it (the first-person one
-- is client-side). The imported model if there is one (Shared/Assets), else a block.
local function holdBlaster(player: Player, char: Model)
	local profile = DataService.Get(player)
	local blaster = Cosmetics.Get(profile and profile.Blaster or Cosmetics.Default)
	local tint = if blaster then blaster.Color else Color3.new(1, 1, 1)
	local pattern = blaster and blaster.Texture
	local hand = char:FindFirstChild("HumanoidRootPart")
	local old = char:FindFirstChild("Blaster")
	if old then
		old:Destroy()
	end
	if not hand or not hand:IsA("BasePart") then
		return
	end
	local grip = hand.CFrame * Bean.Grip
	-- My Avatar: in the avatar's right hand, moving with it (others' clients hold the arm out and
	-- tilt it to where the player looks).
	local avatarHand = AvatarSkin.RightHand(char)
	if avatarHand then
		grip = AvatarSkin.Grip(avatarHand)
		hand = avatarHand
	end
	local model = Assets.Blaster(player:GetAttribute("Weapon") or "Pistol", tint, pattern, blaster)
	if model then
		model.Name = "Blaster"
		model:PivotTo(grip)
		if avatarHand then
			-- Beside the hand, on its outer side, not through it.
			model:PivotTo(grip * CFrame.new(AvatarSkin.BesideHand(avatarHand, grip, model), 0, 0))
		end
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = false
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = hand
				weld.Part1 = d
				weld.Parent = d
			end
		end
		model.Parent = char
		return
	end
	local gun = Instance.new("Part")
	gun.Name = "Blaster"
	gun.Size = Vector3.new(0.4, 0.6, 1.6)
	gun.Color = tint
	gun.Material = Enum.Material.SmoothPlastic
	gun.CanCollide = false
	gun.CanQuery = false
	gun.Massless = true
	gun.CFrame = grip * CFrame.new(0, 0, -0.6)
	if avatarHand then
		gun.CFrame = grip * CFrame.new(avatarHand.Size.X / 2 + gun.Size.X / 2 + 0.05, 0, -0.6)
	end
	Assets.Pattern(gun, pattern, 0.8)
	Assets.Finish(gun, blaster)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = hand
	weld.Part1 = gun
	weld.Parent = gun
	gun.Parent = char
end

local function dressCharacter(player: Player, char: Model)
	local profile = DataService.Get(player)
	local skin = Cosmetics.Get(profile and profile.Skin or Cosmetics.Default)

	-- Like Unity's capsule in the skin material; My Avatar: the player's own avatar over it.
	Bean.Dress(char, skin, AvatarSkin.Template(player.UserId))
	holdBlaster(player, char)
end

local function onDown(player: Player)
	local run = GameState.Runs[player]
	if not run or run.Down or GameState.Phase == "GameOver" then
		return
	end
	run.Down = true
	GameState.ResetLoadout(player) -- back with the Pistol; points are kept
	GameState.Sync(player)
	-- Hardcore co-op: anyone down ends the game. Chill: only when everyone is down.
	if not GameState.Chill or #GameState.ActivePlayers() == 0 then
		GameService.GameOver()
	end
end

local function spawnCharacter(player: Player)
	if not player:IsDescendantOf(Players) then
		return
	end
	player:LoadCharacter()
	local loaded = player.Character
	if not loaded then
		return
	end
	local char = BeanCharacter.Ensure(player, loaded)
	local spawns = MapService.PlayerSpawns()
	local slot = slotFor(player)
	local at = spawns[((slot - 1) % math.max(1, #spawns)) + 1] or Vector3.new(0, 10, 0)
	char:PivotTo(CFrame.new(at + Vector3.new(0, 4, 0)))

	for _, d in char:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = "Players"
		end
	end
	char.DescendantAdded:Connect(function(d)
		if d:IsA("BasePart") then
			d.CollisionGroup = "Players"
		end
	end)

	local hum = char:FindFirstChildOfClass("Humanoid") :: Humanoid
	hum.MaxHealth = Config.Player.MaxHealth
	hum.Health = Config.Player.MaxHealth
	hum.UseJumpPower = false
	hum.JumpHeight = Config.Player.JumpHeight
	local run = GameState.Runs[player]
	if run then
		PickupService.ApplySpeed(player, run)
	end
	hum.Died:Connect(function()
		onDown(player)
	end)
	dressCharacter(player, char)
end

-- Out of bounds ---------------------------------------------------------------------------
-- Falling out of the level puts a player down (like any death: Pistol only, back next wave).
-- On levels with OuterWallsOutOfBounds, standing on top of an outer wall for a moment sends the
-- player back to the nearest player spawn.

local WALL_GRACE = 1.5 -- seconds up on an outer wall before being sent back
local onWallSince: { [Player]: number } = {}

local function nearestSpawn(from: Vector3): Vector3?
	local best: Vector3? = nil
	for _, p in MapService.PlayerSpawns() do
		if not best or (p - from).Magnitude < (best - from).Magnitude then
			best = p
		end
	end
	return best
end

local function checkBounds()
	if GameState.Phase ~= "Playing" and GameState.Phase ~= "Countdown" then
		table.clear(onWallSince)
		return
	end
	local level = Levels.Get(GameState.LevelId)
	local map = GameState.MapRoot
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = if map then { map } else {}
	local now = os.clock()
	for player, run in GameState.Runs do
		local hum = GameState.Humanoid(player)
		local root = GameState.RootPart(player)
		if run.Down or not hum or not root then
			onWallSince[player] = nil
			continue
		end
		if root.Position.Y < EnemyService.FallHeight() then
			onWallSince[player] = nil
			if GameState.God[player] then
				local spawn = nearestSpawn(root.Position)
				if spawn then
					(player.Character :: Model):PivotTo(CFrame.new(spawn + Vector3.new(0, 4, 0)))
				end
			else
				hum.Health = 0 -- Died -> onDown
			end
			continue
		end
		local onWall = false
		if level and level.OuterWallsOutOfBounds and map then
			local down = workspace:Raycast(root.Position, Vector3.new(0, -(root.Size.Y / 2 + hum.HipHeight + 1.5), 0), params)
			onWall = down ~= nil and down.Normal.Y > 0.7 and down.Instance:GetAttribute("NoClimb") == true
			-- Up on top, well above the ground (a thick floor slab reaching the edge is NoClimb too).
			local spawn = if onWall then nearestSpawn(root.Position) else nil
			if down and spawn and down.Position.Y < spawn.Y + Config.U(5) then
				onWall = false
			end
		end
		if not onWall then
			onWallSince[player] = nil
		elseif not onWallSince[player] then
			onWallSince[player] = now
		elseif now - (onWallSince[player] :: number) >= WALL_GRACE then
			onWallSince[player] = nil
			local spawn = nearestSpawn(root.Position)
			if spawn then
				(player.Character :: Model):PivotTo(CFrame.new(spawn + Vector3.new(0, 4, 0)))
				root.AssemblyLinearVelocity = Vector3.zero
				Remotes.Event("Notify"):FireClient(player, "Out of bounds!")
			end
		end
	end
end

-- Waves (Spawner.cs) ---------------------------------------------------------------------

-- Cubes that fall out of the level come back like a new spawn.
EnemyService.SetRespawn(function(kind: string): Vector3
	return EnemyService.FreeSpot(pickSpawn(MapService.EnemySpawns()), kind)
end)

local function spawnOne(kind: string, armorFromWave: number?)
	while EnemyService.Count() >= W.MaxEnemies do
		task.wait(1)
	end
	local armored = armorFromWave ~= nil and GameState.Wave > armorFromWave and math.random() >= 1 - armorChance
	EnemyService.Spawn(kind, EnemyService.FreeSpot(pickSpawn(MapService.EnemySpawns()), kind), armored)
end

local function spawnWave(token: number)
	spawning = true
	local round = GameState.Wave
	local spawned = 0
	local function yieldSometimes()
		spawned += 1
		if spawned % 3 == 0 then
			task.wait(0.05) -- spread waves out a little, so cubes can move off the spawn points
		end
	end

	-- Every boss wave brings a boss, even with one still alive from an earlier boss wave.
	if Config.IsBossWave(round) then
		EnemyService.Spawn("BossCube", pickSpawn(MapService.BossSpawns()))
	end
	if round > 2 then
		for _ = 1, cubesToSpawn // 10 do
			if token ~= gameToken then return end
			spawnOne("FastCube", 7)
			yieldSometimes()
		end
	end
	if round > 4 then
		for _ = 1, cubesToSpawn // 20 do
			if token ~= gameToken then return end
			spawnOne("DupeCube", 9)
			yieldSometimes()
		end
	end
	if round > 6 then
		for _ = 1, cubesToSpawn // 30 do
			if token ~= gameToken then return end
			spawnOne("ShieldedCube", 11)
			yieldSometimes()
		end
	end
	for _ = 1, cubesToSpawn do
		if token ~= gameToken then return end
		spawnOne("ZombCube", 5)
		yieldSometimes()
	end
	spawning = false
end

local function countdownThenSpawn(token: number)
	countingDown = true
	setPhase("Countdown")
	for t = Config.Waves.CountdownSeconds, 1, -1 do
		GameState.SetGlobal("Countdown", t)
		task.wait(1)
		if token ~= gameToken then
			return
		end
	end
	GameState.SetGlobal("Countdown", 0)
	setPhase("Playing")
	countingDown = false
	spawnWave(token)
end

local function respawnDowned()
	-- GameManager.waveStarted -> PlayerManager.RespawnIfDown (Chill co-op).
	for player, run in GameState.Runs do
		if run.Down and player:IsDescendantOf(Players) then
			run.Down = false
			GameState.Sync(player)
			task.spawn(spawnCharacter, player)
		end
	end
end

local function nextWave(token: number)
	local round = GameState.Wave
	cubesToSpawn += cubesToSpawn // round
	GameState.Wave += 1
	GameState.SetGlobal("Wave", GameState.Wave)
	-- Each wave's points go into the bank (and are saved) as it ends.
	for player in GameState.Runs do
		GameState.BankWave(player)
	end
	if round > 5 then
		armorChance += W.ArmorChancePerWave
	end
	GameState.FireWaveStarted()
	respawnDowned()
	task.spawn(countdownThenSpawn, token)
end

-- Game lifecycle ---------------------------------------------------------------------------

-- Starts the next wave whenever this one's cubes are all gone (bosses don't hold it up).
local function watchWaves(token: number)
	while token == gameToken do
		task.wait(0.25)
		if GameState.Phase == "Playing" and not countingDown and not spawning and EnemyService.CountRegular() == 0 then
			nextWave(token)
		end
	end
end

function GameService.StartGame(levelId: string)
	gameToken += 1
	local token = gameToken
	countingDown, spawning = false, false
	EnemyService.SetFrozen(false)
	EnemyService.ClearAll()

	local level = MapService.Load(levelId)
	EnemyService.SetClimbWalls(level.ClimbWalls == true, level.ClimbOuterWalls == true)
	PickupService.Load(level)

	GameState.SetGlobal("Chill", GameState.Chill)
	for _, p in Players:GetPlayers() do
		p:SetAttribute("ModeVote", nil)
	end
	GameState.Wave = 1
	GameState.PointsPerHit = Config.Powerups.BasePoints
	GameState.SetGlobal("Wave", 1)
	GameState.SetGlobal("Multiplier", 1)
	GameState.SetGlobal("Bosses", "")
	cubesToSpawn = math.max(1, #Players:GetPlayers()) * W.StartCubesPerPlayer
	armorChance = W.ArmorChanceStart

	GameState.DevGame = false
	table.clear(GameState.God)
	for _, player in Players:GetPlayers() do
		GameState.NewRun(player)
		task.spawn(spawnCharacter, player)
	end

	task.spawn(countdownThenSpawn, token)
	task.spawn(watchWaves, token)
end

-- Studio dev tools (DevService) -------------------------------------------------------------

-- Ends this wave and starts `wave` after the usual countdown, with that wave's cube count and
-- armor chance (as if every wave before it had been played).
function GameService.DevJumpToWave(wave: number)
	if GameState.Phase ~= "Playing" and GameState.Phase ~= "Countdown" then
		return
	end
	gameToken += 1
	local token = gameToken
	countingDown, spawning = false, false
	EnemyService.ClearAll()
	cubesToSpawn = math.max(1, #Players:GetPlayers()) * W.StartCubesPerPlayer
	armorChance = W.ArmorChanceStart
	for round = 1, wave - 1 do
		cubesToSpawn += cubesToSpawn // round
		if round > 5 then
			armorChance += W.ArmorChancePerWave
		end
	end
	GameState.Wave = wave
	GameState.SetGlobal("Wave", wave)
	GameState.FireWaveStarted()
	respawnDowned()
	task.spawn(countdownThenSpawn, token)
	task.spawn(watchWaves, token)
end

-- Spawns a boss now, where boss waves spawn one.
function GameService.DevSpawnBoss(): boolean
	if GameState.Phase ~= "Playing" and GameState.Phase ~= "Countdown" then
		return false
	end
	return EnemyService.Spawn("BossCube", pickSpawn(MapService.BossSpawns())) ~= nil
end

function GameService.GameOver()
	if GameState.Phase == "GameOver" then
		return
	end
	gameToken += 1
	local token = gameToken
	setPhase("GameOver")
	EnemyService.SetFrozen(true)
	for player in GameState.Runs do
		if player:IsDescendantOf(Players) then
			GameState.BankRun(player)
		end
	end

	table.clear(levelVotes)
	table.clear(modeVotes)
	for t = Config.Coop.GameOverScreenSeconds, 1, -1 do
		GameState.SetGlobal("Countdown", t)
		task.wait(1)
		if token ~= gameToken then
			return
		end
	end

	-- Most-voted level, or the same level again (GameManager.Restart).
	local tally: { [string]: number } = {}
	local best, bestVotes = GameState.LevelId, 0
	for _, id in levelVotes do
		tally[id] = (tally[id] or 0) + 1
		if tally[id] > bestVotes then
			best, bestVotes = id, tally[id]
		end
	end
	-- Chill or Hard: the majority of votes; a tie (or no votes) keeps this game's mode.
	local chill, hard = 0, 0
	for _, v in modeVotes do
		if v then
			chill += 1
		else
			hard += 1
		end
	end
	if chill ~= hard then
		GameState.Chill = chill > hard
	end
	if #Players:GetPlayers() > 0 then
		GameService.StartGame(best)
	else
		setPhase("Waiting")
	end
end

-- A boss died: the game carries on (no "Continue?" vote); everyone is told.
local function onBossDied()
	if GameState.Phase == "Playing" or GameState.Phase == "Countdown" then
		Remotes.Event("Notify"):FireAllClients("BOSS DEFEATED!")
	end
end

local function onPlayerAdded(player: Player)
	player.CameraMode = Enum.CameraMode.LockFirstPerson
	-- Someone joined: nobody already playing this game is playing it alone any more.
	for other, run in GameState.Runs do
		if other ~= player then
			run.Alone = false
		end
	end
	DataService.WaitFor(player, 30)
	if not player:IsDescendantOf(Players) then
		return
	end
	if GameState.Runs[player] then
		return -- already in (a game started while their profile loaded)
	elseif GameState.Phase == "Waiting" then
		GameService.StartGame(GameState.LevelId)
	else
		-- Joining a game in progress: a fresh run, straight in.
		GameState.NewRun(player)
		if GameState.Phase ~= "GameOver" then
			spawnCharacter(player)
		end
	end
end

local function onPlayerRemoving(player: Player)
	-- Points earned so far were banked by DataService.BeforeRelease (see GameService.Start).
	GameState.Runs[player] = nil
	slots[player] = nil
	onWallSince[player] = nil
	levelVotes[player] = nil
	modeVotes[player] = nil
	task.defer(function()
		if #Players:GetPlayers() == 0 then
			gameToken += 1
			EnemyService.ClearAll()
			setPhase("Waiting")
		elseif GameState.Phase == "Playing" or GameState.Phase == "Countdown" then
			if #GameState.ActivePlayers() == 0 then
				GameService.GameOver()
			end
		end
	end)
end

function GameService.Start()
	-- Leaving (or the server shutting down) banks the points earned so far: the Roblox stand-in
	-- for the game ending for that player.
	DataService.BeforeRelease(function(player)
		GameState.BankRun(player, true)
	end)

	workspace.Gravity = Config.Player.Gravity
	Players.CharacterAutoLoads = false
	MapService.CleanWorkspace() -- before anyone spawns: leftover imports in Workspace would fall
	StarterPlayer.CameraMode = Enum.CameraMode.LockFirstPerson
	BeanCharacter.Install() -- everyone plays as the Unity bean, not their avatar
	StarterPlayer.CharacterWalkSpeed = Config.Player.WalkSpeed
	StarterPlayer.CharacterUseJumpPower = false
	StarterPlayer.CharacterJumpHeight = Config.Player.JumpHeight
	setPhase("Waiting")
	GameState.SetGlobal("Wave", 1)

	EnemyService.BossDied:Connect(function()
		task.spawn(onBossDied)
	end)
	-- The roof lifts for the first boss and comes back once the last one is gone. Signals are
	-- deferred, so this reads the live count (two bosses spawned in one frame both see 2) and
	-- only moves the roof when that changes whether it should be up.
	local roofUp = false
	local function syncRoof()
		local want = EnemyService.BossCount() > 0
		if want ~= roofUp then
			roofUp = want
			MapService.LiftRoof(want)
		end
	end
	EnemyService.BossSpawned:Connect(syncRoof)
	EnemyService.BossGone:Connect(syncRoof)

	-- Swapping weapons swaps the blaster in the hand.
	local function watchWeapon(player: Player)
		player:GetAttributeChangedSignal("Weapon"):Connect(function()
			if player.Character then
				holdBlaster(player, player.Character)
			end
		end)
	end
	Players.PlayerAdded:Connect(watchWeapon)
	for _, player in Players:GetPlayers() do
		watchWeapon(player)
	end

	-- An avatar finished building after the character was dressed (My Avatar): put it on.
	AvatarSkinService.Built:Connect(function(player)
		local profile = DataService.Get(player)
		local skin = Cosmetics.Get(profile and profile.Skin or Cosmetics.Default)
		if skin and skin.Avatar and player.Character then
			dressCharacter(player, player.Character)
		end
	end)
	StoreService.EquippedChanged:Connect(function(player)
		if player.Character then
			dressCharacter(player, player.Character)
		end
	end)

	-- Roblox's Reset Character button (the client hands it to the server): the player goes down,
	-- as if killed. Only in play, only while up, at most once a second.
	local lastReset: { [Player]: number } = {}
	Players.PlayerRemoving:Connect(function(player)
		lastReset[player] = nil
	end)
	Remotes.Event("Reset").OnServerEvent:Connect(function(player)
		local now = os.clock()
		if now - (lastReset[player] or -math.huge) < 1 then
			return
		end
		lastReset[player] = now
		local run = GameState.Runs[player]
		local hum = GameState.Humanoid(player)
		if (GameState.Phase == "Playing" or GameState.Phase == "Countdown") and run and not run.Down and hum and hum.Health > 0 then
			hum.Health = 0 -- Died -> onDown
		end
	end)

	Remotes.Event("VoteLevel").OnServerEvent:Connect(function(player, id)
		if GameState.Phase == "GameOver" and type(id) == "string" and Levels.Get(id) then
			levelVotes[player] = id
		end
	end)
	Remotes.Event("VoteMode").OnServerEvent:Connect(function(player, chill)
		if GameState.Phase == "GameOver" and type(chill) == "boolean" then
			modeVotes[player] = chill
			player:SetAttribute("ModeVote", if chill then "Chill" else "Hard")
		end
	end)

	task.spawn(function()
		while true do
			task.wait(0.2)
			checkBounds()
		end
	end)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end

	-- The server size is a place setting; flag one that doesn't match the game's.
	if Players.MaxPlayers ~= Config.MaxPlayers then
		warn(`[GameService] This place allows {Players.MaxPlayers} players per server; ZombCube is made for {Config.MaxPlayers}. Set Max Players to {Config.MaxPlayers} in Game Settings > Places (or the Creator Dashboard).`)
	end
end

return GameService
