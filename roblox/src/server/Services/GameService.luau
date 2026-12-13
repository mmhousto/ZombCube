--!strict
-- The game loop: GameManager.cs + Spawner.cs, for everyone on this server playing together
-- (like Party mode). Wave rules, counts, armor chances and boss waves are the Unity ones.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local Config = require(ReplicatedStorage.Shared.Config)
local Assets = require(ReplicatedStorage.Shared.Assets)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Levels = require(ReplicatedStorage.Shared.Levels)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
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
local bossVotes: { [Player]: boolean } = {}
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

-- The current weapon's blaster in the right hand, so other players see it (the first-person one
-- is client-side). The imported model if there is one (Shared/Assets), else a block.
local function holdBlaster(player: Player, char: Model)
	local profile = DataService.Get(player)
	local blaster = Cosmetics.Get(profile and profile.Blaster or Cosmetics.Default)
	local tint = if blaster then blaster.Color else Color3.new(1, 1, 1)
	local pattern = blaster and blaster.Texture
	local hand = char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm")
	local old = char:FindFirstChild("Blaster")
	if old then
		old:Destroy()
	end
	if not hand or not hand:IsA("BasePart") then
		return
	end
	local grip = hand.CFrame * CFrame.new(0, -hand.Size.Y / 2, 0)
	local model = Assets.Blaster(player:GetAttribute("Weapon") or "Pistol", tint, pattern, blaster)
	if model then
		model.Name = "Blaster"
		model:PivotTo(grip)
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

	-- The Unity player is a cube-headed capsule in the skin material; here the skin colours the body.
	-- The avatar's own colours are kept (as attributes) so the Default skin can put them back.
	local colors = char:FindFirstChildOfClass("BodyColors")
	local dressed = skin ~= nil and skin.Id ~= Cosmetics.Default
	if dressed and not colors then
		colors = Instance.new("BodyColors")
		colors.Parent = char
	end
	if colors then
		local c: any = colors
		for _, prop in { "HeadColor3", "TorsoColor3", "LeftArmColor3", "RightArmColor3", "LeftLegColor3", "RightLegColor3" } do
			if colors:GetAttribute(prop) == nil then
				colors:SetAttribute(prop, c[prop])
			end
			local own = colors:GetAttribute(prop)
			if dressed and skin then
				c[prop] = skin.Color
			elseif typeof(own) == "Color3" then
				c[prop] = own
			end
		end
	end
	-- Patterned skins (camo, stripes, ...) cover the body in the pattern.
	local skinPattern = skin and skin.Texture
	for _, part in char:GetChildren() do
		if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" and part.Name ~= "Blaster" then
			Assets.Pattern(part, skinPattern, 1)
			Assets.Finish(part, skin)
		end
	end
	local torso = char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso")
	if torso and torso:IsA("BasePart") then
		Assets.Sparkle(torso, skin ~= nil and skin.Sparkle == true, skin and skin.Color)
	end

	holdBlaster(player, char)
end

local function onDown(player: Player)
	local run = GameState.Runs[player]
	if not run or run.Down or GameState.Phase == "GameOver" then
		return
	end
	run.Down = true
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
	local char = player.Character
	if not char then
		return
	end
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

-- Waves (Spawner.cs) ---------------------------------------------------------------------

-- Cubes that fall out of the level come back like a new spawn.
EnemyService.SetRespawn(function(kind: string): Vector3
	return EnemyService.FreeSpot(pickSpawn(MapService.EnemySpawns()), kind)
end)

local function spawnOne(kind: string, armorFromWave: number?)
	while EnemyService.Count() >= W.MaxEnemies or GameState.Phase == "BossPause" do
		task.wait(if GameState.Phase == "BossPause" then 0.25 else 1)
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

	if W.BossWaves[round] then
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
		while GameState.Phase == "BossPause" and token == gameToken do
			task.wait(0.25) -- the game is paused on the boss "Continue?" screen
		end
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
	GameState.SetGlobal("BossHealth", 0)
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
	if GameState.Phase ~= "Playing" and GameState.Phase ~= "Countdown" or EnemyService.Boss() then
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

-- BossCube.bossDead -> GameManager.PauseForContinue: keep playing or end the game here.
local function onBossDied()
	if GameState.Phase ~= "Playing" and GameState.Phase ~= "Countdown" then
		return
	end
	setPhase("BossPause")
	EnemyService.SetFrozen(true)
	table.clear(bossVotes)
	local deadline = os.clock() + 15
	while os.clock() < deadline do
		local voted, keep = 0, 0
		for p, v in bossVotes do
			if p:IsDescendantOf(Players) then
				voted += 1
				if v then
					keep += 1
				end
			end
		end
		if voted >= #Players:GetPlayers() then
			break
		end
		task.wait(0.25)
	end
	local keep, stop = 0, 0
	for _, v in bossVotes do
		if v then
			keep += 1
		else
			stop += 1
		end
	end
	if stop > keep then
		GameService.GameOver()
	else
		setPhase(if countingDown then "Countdown" else "Playing")
		EnemyService.SetFrozen(false)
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
	levelVotes[player] = nil
	bossVotes[player] = nil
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
	StarterPlayer.CharacterWalkSpeed = Config.Player.WalkSpeed
	StarterPlayer.CharacterUseJumpPower = false
	StarterPlayer.CharacterJumpHeight = Config.Player.JumpHeight
	setPhase("Waiting")
	GameState.SetGlobal("Wave", 1)

	EnemyService.BossDied:Connect(function()
		task.spawn(onBossDied)
	end)
	EnemyService.BossSpawned:Connect(function()
		MapService.LiftRoof(true)
	end)
	EnemyService.BossGone:Connect(function()
		MapService.LiftRoof(false)
	end)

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

	StoreService.EquippedChanged:Connect(function(player)
		if player.Character then
			dressCharacter(player, player.Character)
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
	Remotes.Event("BossContinue").OnServerEvent:Connect(function(player, keep)
		if GameState.Phase == "BossPause" and type(keep) == "boolean" then
			bossVotes[player] = keep
		end
	end)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end
end

return GameService
