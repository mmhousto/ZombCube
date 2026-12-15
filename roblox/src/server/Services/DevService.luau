--!strict
-- Studio-only test tools. Nothing here exists in a live server: Start returns at once unless
-- RunService:IsStudio(), so the "Dev" remote is never created there, and every request is
-- checked again on the server. A game that used them is kept out of saved profiles
-- (GameState.DevGame).
--
-- 1. Dev panel (Play mode; the Dev button or K): pick a level, jump to a wave, spawn or kill the boss,
--    god mode, a random full loadout; the client side also toggles the mobile controls.
-- 2. Boss smoke test (Run mode, no players): set the Workspace attribute BossSmokeTest = true
--    and press Run. For every level and every boss spawn point it spawns the boss, checks it
--    hovers at its height over the floor (as in Unity), that the roof lifts, that it can path
--    to the player spawns, kills it and checks the death signals, the boss bar and that the roof comes back.
--    Then it spawns two bosses at once and checks there are two bars and the roof waits for the last one.
--    Results go to the Output window and the Workspace attribute BossSmokeTestResult.

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Levels = require(ReplicatedStorage.Shared.Levels)
local GameState = require(script.Parent.GameState)
local DataService = require(script.Parent.DataService)
local EnemyService = require(script.Parent.EnemyService)
local MapService = require(script.Parent.MapService)
local GameService = require(script.Parent.GameService)
local PickupService = require(script.Parent.PickupService)

local U = Config.U

local DevService = {}

local MAX_WAVE = 200
local LIFT_WAIT = 3.5 -- MapService lifts the roof over 2.5 s
local SETTLE_WAIT = 5

-- Dev panel ----------------------------------------------------------------------------------

local lastRequest: { [Player]: number } = {}

local function playing(): boolean
	return GameState.Phase == "Playing" or GameState.Phase == "Countdown"
end

local function handle(player: Player, action: unknown, arg: unknown): (boolean, string)
	if not RunService:IsStudio() then
		return false, "Studio only"
	end
	local now = os.clock()
	if now - (lastRequest[player] or 0) < 0.2 then
		return false, "Too fast"
	end
	lastRequest[player] = now
	if type(action) ~= "string" then
		return false, "Bad request"
	end

	if action == "Level" then
		if type(arg) ~= "string" or not Levels.Get(arg) then
			return false, "Unknown level"
		end
		GameService.StartGame(arg)
		GameState.DevGame = true
		return true, `Started {arg}`
	elseif action == "UnlockCosmetics" then
		local n = DataService.DevUnlockCosmetics(player)
		return true, `Unlocked {n} blaster colours and skins for this session (not saved)`
	elseif action == "God" then
		GameState.God[player] = not GameState.God[player] or nil
		GameState.DevGame = true
		return true, if GameState.God[player] then "God mode on" else "God mode off"
	end

	if not playing() then
		return false, "Start a game first"
	end
	GameState.DevGame = true
	if action == "Wave" then
		if type(arg) ~= "number" or arg ~= arg or arg % 1 ~= 0 or arg < 1 or arg > MAX_WAVE then
			return false, `Wave must be 1-{MAX_WAVE}`
		end
		GameService.DevJumpToWave(arg)
		return true, `Wave {arg} after the countdown`
	elseif action == "Boss" then
		if GameService.DevSpawnBoss() then
			return true, `Boss spawned ({EnemyService.BossCount()} alive)`
		end
		return false, "Couldn't spawn a boss"
	elseif action == "BossLow" then
		if not EnemyService.Boss() then
			return false, "No boss"
		end
		EnemyService.SetBossHealth(5)
		return true, "Oldest boss at 5 health: shoot it"
	elseif action == "KillBoss" then
		local boss = EnemyService.Boss()
		if not boss then
			return false, "No boss"
		end
		EnemyService.SetBossHealth(1)
		EnemyService.HitByProjectile(boss.Root, player)
		return true, `Boss killed ({EnemyService.BossCount()} left)`
	elseif action == "ClearCubes" then
		EnemyService.ClearRegular()
		return true, "Cubes cleared"
	elseif action == "RandomWeapons" then
		local run = GameState.Runs[player]
		if not run or run.Down then
			return false, "You're not in the game"
		end
		-- Drop the bought weapons, then buy a random full set (fresh ammo) as if from the pickups.
		for _, id in run.Slots do
			local w = run.Weapons[id]
			if w then
				w.Owned = false
				w.Reserve = Config.Weapons[id].StartReserve or 0 -- as in a new run
			end
		end
		table.clear(run.Slots)
		run.Current = "Pistol"
		local pool = {}
		for _, id in Config.WeaponOrder do
			if id ~= "Pistol" then
				table.insert(pool, id)
			end
		end
		local picked = {}
		for _ = 1, math.min(Config.WeaponSlots, #pool) do
			local id = table.remove(pool, math.random(#pool))
			PickupService.GiveWeapon(player, run, id)
			table.insert(picked, id)
		end
		return true, table.concat(picked, ", ")
	end
	return false, "Unknown action"
end

-- Boss smoke test ------------------------------------------------------------------------------

type Report = { level: string, fails: { string }, warns: { string }, notes: { string } }

local function rayParams(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { GameState.MapRoot :: Instance }
	return params
end

-- The floor under a point: the first solid map part below it that isn't part of the roof.
local function floorUnder(position: Vector3): number?
	local params = rayParams()
	params.RespectCanCollide = true
	local origin = position
	for _ = 1, 8 do
		local hit = workspace:Raycast(origin, Vector3.new(0, -U(200), 0), params)
		if not hit then
			return nil
		end
		if not MapService.IsRoof(hit.Instance) then
			return hit.Position.Y
		end
		origin = hit.Position - Vector3.new(0, 0.05, 0)
	end
	return nil
end

local function testSpawn(report: Report, level: Levels.Level, index: number, at: Vector3, playerSpawns: { Vector3 })
	local tag = `spawn {index}`
	local function fail(msg: string)
		table.insert(report.fails, `{tag}: {msg}`)
	end
	local function warnf(msg: string)
		table.insert(report.warns, `{tag}: {msg}`)
	end

	local died, gone = false, false
	local c1 = EnemyService.BossDied:Connect(function()
		died = true
	end)
	local c2 = EnemyService.BossGone:Connect(function()
		gone = true
	end)

	local boss = EnemyService.Spawn("BossCube", at)
	if not boss then
		fail("Spawn returned nothing")
		c1:Disconnect()
		c2:Disconnect()
		return
	end
	local root = boss.Root
	local size = root.Size.Y
	if (ReplicatedStorage:GetAttribute("Bosses") or "") == "" then
		fail("boss bar health not set")
	end

	task.wait(SETTLE_WAIT)

	-- Hovering at its height above the floor (BossCube's NavMeshAgent base offset).
	local floorY: number? = nil
	if not root:IsDescendantOf(workspace) then
		fail("boss disappeared before it was killed")
	else
		local mapRoot = GameState.MapRoot :: Model
		if not root.Anchored then
			fail("boss isn't anchored: it would fall")
		end
		floorY = floorUnder(root.Position)
		local hover = U(Config.Boss.HoverHeight)
		if not floorY then
			fail("no floor under the boss")
		elseif math.abs(root.Position.Y - floorY - hover) > U(5) then
			fail(`hovers {math.floor(root.Position.Y - floorY)} studs above the floor; expected {math.floor(hover)}`)
		end
		-- Spawned inside a wall: it would be stuck there.
		local overlap = OverlapParams.new()
		overlap.FilterType = Enum.RaycastFilterType.Include
		overlap.FilterDescendantsInstances = { mapRoot }
		overlap.RespectCanCollide = true
		local inside = workspace:GetPartBoundsInBox(root.CFrame, root.Size * 0.8, overlap)
		if #inside > 0 then
			warnf(`overlaps {inside[1]:GetFullName()} ({#inside} part(s))`)
		end
		local drift = Vector3.new(at.X - root.Position.X, 0, at.Z - root.Position.Z).Magnitude
		if drift > size * 2 then
			warnf(`moved {math.floor(drift)} studs from its spawn with no players`)
		end
	end

	-- The roof lifted (BossRoof).
	local roof = MapService.RoofParts()
	local lift = U(60) * 0.95
	local stuck = 0
	for _, r in roof do
		if r.part.Position.Y < r.rest.Position.Y + lift or r.part.CanCollide then
			stuck += 1
		end
	end
	if stuck > 0 then
		fail(`{stuck} of {#roof} roof parts didn't lift`)
	end
	-- Lifted clear of the boss: nothing of the roof over it hangs below its top.
	if root:IsDescendantOf(workspace) then
		local top = root.Position.Y + size / 2
		local low = 0
		for _, r in roof do
			local p = r.part
			local lp = p.CFrame:PointToObjectSpace(Vector3.new(root.Position.X, p.Position.Y, root.Position.Z))
			if math.abs(lp.X) <= p.Size.X / 2 and math.abs(lp.Z) <= p.Size.Z / 2 and p.Position.Y - p.Size.Y / 2 < top then
				low += 1
			end
		end
		if low > 0 then
			fail(`{low} lifted roof part(s) still hang below the boss's top`)
		end
	end
	if index == 1 then
		table.insert(report.notes, `{#roof} roof parts`)
	end

	-- Can it walk to the players? (Levels with ClimbWalls go over walls instead.)
	if root:IsDescendantOf(workspace) and floorY then
		local start = Vector3.new(root.Position.X, floorY + 1, root.Position.Z)
		for i, target in playerSpawns do
			local path = PathfindingService:CreatePath({
				AgentRadius = size / 2,
				AgentHeight = size,
				AgentCanJump = false,
				WaypointSpacing = 6,
			})
			local ok = pcall(function()
				path:ComputeAsync(start, target)
			end)
			local points = if ok and path.Status == Enum.PathStatus.Success then path:GetWaypoints() else {}
			local last = points[#points]
			if not last or (last.Position - target).Magnitude > math.max(U(3), size) then
				local msg = `no walking path to player spawn {i} (it takes shortcuts there)`
				if level.ClimbWalls then
					table.insert(report.notes, `{tag}: {msg}; ClimbWalls level`)
				else
					warnf(msg)
				end
			end
		end
	end

	-- Kill it the way shots do.
	local hits = 0
	while EnemyService.Boss() == boss and hits < 5000 do
		EnemyService.HitByProjectile(root, nil)
		hits += 1
	end
	task.wait()
	if not died then
		fail(`BossDied didn't fire after {hits} hits`)
	end
	if not gone then
		fail("BossGone didn't fire")
	end
	if EnemyService.Boss() then
		fail("boss still alive after dying")
		EnemyService.ClearAll()
	end
	if root:IsDescendantOf(workspace) then
		fail("boss model not removed")
	end
	if (ReplicatedStorage:GetAttribute("Bosses") or "") ~= "" then
		fail("boss bar not cleared")
	end

	-- The roof came back.
	task.wait(LIFT_WAIT)
	local open = 0
	for _, r in roof do
		if (r.part.Position - r.rest.Position).Magnitude > 0.05 or not r.part.CanCollide then
			open += 1
		end
	end
	if open > 0 then
		fail(`{open} of {#roof} roof parts didn't come back`)
	end
	c1:Disconnect()
	c2:Disconnect()
end

-- Two bosses at once: two health bars, and the roof stays up until the last one is gone.
local function testTwoBosses(report: Report, at: Vector3)
	local function fail(msg: string)
		table.insert(report.fails, `two bosses: {msg}`)
	end
	EnemyService.ClearAll()
	task.wait(LIFT_WAIT) -- roof back down from the last test
	local first = EnemyService.Spawn("BossCube", at)
	local second = EnemyService.Spawn("BossCube", at + Vector3.new(U(6), 0, 0))
	if not first or not second then
		fail("Spawn returned nothing")
		EnemyService.ClearAll()
		return
	end
	local function bars(): number
		local list = ReplicatedStorage:GetAttribute("Bosses") or ""
		return if list == "" then 0 else #string.split(list, ",")
	end
	if EnemyService.BossCount() ~= 2 or bars() ~= 2 then
		fail(`expected 2 bosses and 2 bars, got {EnemyService.BossCount()} and {bars()}`)
	end
	task.wait(LIFT_WAIT)

	local function kill(boss)
		local hits = 0
		while boss.Root:IsDescendantOf(workspace) and hits < 5000 do
			EnemyService.HitByProjectile(boss.Root, nil)
			hits += 1
		end
		task.wait()
	end
	local roof = MapService.RoofParts()
	local function down(): number
		local n = 0
		for _, r in roof do
			if (r.part.Position - r.rest.Position).Magnitude < 0.05 and r.part.CanCollide then
				n += 1
			end
		end
		return n
	end

	kill(first)
	if EnemyService.BossCount() ~= 1 or bars() ~= 1 then
		fail(`after the first died: {EnemyService.BossCount()} boss(es) and {bars()} bar(s); expected 1 and 1`)
	end
	task.wait(LIFT_WAIT)
	if #roof > 0 and down() > 0 then
		fail(`{down()} of {#roof} roof parts came back while a boss was still alive`)
	end

	kill(second)
	if EnemyService.BossCount() ~= 0 or bars() ~= 0 then
		fail(`after both died: {EnemyService.BossCount()} boss(es) and {bars()} bar(s)`)
	end
	task.wait(LIFT_WAIT)
	if down() ~= #roof then
		fail(`{#roof - down()} of {#roof} roof parts didn't come back`)
	end
	EnemyService.ClearAll()
end

local function smokeTest()
	print("[BossSmokeTest] starting: every level, every boss spawn point")
	EnemyService.SetFrozen(false)
	GameState.DevGame = true
	local lines = {}
	local failed = 0
	for _, level in Levels.List do
		if #Players:GetPlayers() > 0 then
			table.insert(lines, "[BossSmokeTest] stopped: a player joined")
			break
		end
		local report: Report = { level = level.Id, fails = {}, warns = {}, notes = {} }
		local ok, err = pcall(function()
			EnemyService.ClearAll()
			local loaded = MapService.Load(level.Id)
			EnemyService.SetClimbWalls(loaded.ClimbWalls == true)
			task.wait(1) -- let the map settle
			if #loaded.BossSpawns == 0 then
				table.insert(report.warns, "no BossSpawns: the boss uses enemy spawns")
			end
			local playerSpawns = MapService.PlayerSpawns()
			if #playerSpawns == 0 then
				table.insert(report.fails, "no player spawns")
			end
			for i, at in MapService.BossSpawns() do
				testSpawn(report, loaded, i, at, playerSpawns)
			end
			local first = MapService.BossSpawns()[1]
			if first then
				testTwoBosses(report, first)
			end
		end)
		if not ok then
			table.insert(report.fails, `error: {err}`)
		end
		local status = if #report.fails > 0 then "FAIL" elseif #report.warns > 0 then "WARN" else "PASS"
		if status == "FAIL" then
			failed += 1
		end
		local line = `[BossSmokeTest] {status} {level.Id}`
		if #report.notes > 0 then
			line ..= ` ({table.concat(report.notes, "; ")})`
		end
		table.insert(lines, line)
		for _, f in report.fails do
			table.insert(lines, `    FAIL {f}`)
		end
		for _, w in report.warns do
			table.insert(lines, `    WARN {w}`)
		end
	end
	EnemyService.ClearAll()
	local summary = if failed == 0 then "PASS" else `FAIL ({failed} level(s))`
	table.insert(lines, `[BossSmokeTest] done: {summary}`)
	for _, line in lines do
		if string.find(line, "FAIL", 1, true) then
			warn(line)
		else
			print(line)
		end
	end
	workspace:SetAttribute("BossSmokeTestResult", table.concat(lines, "\n"))
	if #Players:GetPlayers() > 0 then
		GameService.StartGame(Levels.List[1].Id) -- someone joined mid-test: give them a real game
	end
end

function DevService.Start()
	if not RunService:IsStudio() then
		return
	end
	local remote = Instance.new("RemoteFunction")
	remote.Name = "Dev"
	remote.OnServerInvoke = function(player, action, arg)
		local ok, result, message = pcall(handle, player, action, arg)
		if not ok then
			warn(`[DevService] {result}`)
			return false, "Error (see Output)"
		end
		return result, message
	end
	remote.Parent = ReplicatedStorage:WaitForChild("Remotes")
	Players.PlayerRemoving:Connect(function(player)
		lastRequest[player] = nil
		GameState.God[player] = nil
	end)

	-- Run (F8) only: in Play a player joins and the test would fight the real game for the map.
	if workspace:GetAttribute("BossSmokeTest") == true then
		if not RunService:IsRunMode() or RunService:IsClient() then
			warn("[BossSmokeTest] skipped: press Run (F8), not Play. The attribute does nothing in Play.")
			return
		end
		task.delay(3, function()
			if #Players:GetPlayers() > 0 then
				warn("[BossSmokeTest] skipped: a player is in the game. Press Run (F8), not Play.")
				return
			end
			smokeTest()
		end)
	end
end

return DevService
