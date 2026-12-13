--!strict
-- Studio-only test tools. Nothing here exists in a live server: Start returns at once unless
-- RunService:IsStudio(), so the "Dev" remote is never created there, and every request is
-- checked again on the server. A game that used them is kept out of saved profiles
-- (GameState.DevGame).
--
-- 1. Dev panel (Play mode, F7): pick a level, jump to a wave, spawn or kill the boss, god mode.
-- 2. Boss smoke test (Run mode, no players): set the Workspace attribute BossSmokeTest = true
--    and press Run. For every level and every boss spawn point it spawns the boss, checks it
--    lands and stays on the floor, that the roof lifts, that it can path to the player spawns,
--    kills it and checks the death signals, the boss bar and that the roof comes back.
--    Results go to the Output window and the Workspace attribute BossSmokeTestResult.

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Levels = require(ReplicatedStorage.Shared.Levels)
local GameState = require(script.Parent.GameState)
local EnemyService = require(script.Parent.EnemyService)
local MapService = require(script.Parent.MapService)
local GameService = require(script.Parent.GameService)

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
			return true, "Boss spawned"
		end
		return false, "A boss is already alive"
	elseif action == "BossLow" then
		if not EnemyService.Boss() then
			return false, "No boss"
		end
		EnemyService.SetBossHealth(5)
		return true, "Boss at 5 health: shoot it"
	elseif action == "KillBoss" then
		local boss = EnemyService.Boss()
		if not boss then
			return false, "No boss"
		end
		EnemyService.SetBossHealth(1)
		EnemyService.HitByProjectile(boss.Root, player)
		return true, "Boss killed"
	elseif action == "ClearCubes" then
		EnemyService.ClearRegular()
		return true, "Cubes cleared"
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
	if (ReplicatedStorage:GetAttribute("BossHealth") or 0) <= 0 then
		fail("boss bar health not set")
	end

	task.wait(SETTLE_WAIT)

	-- Landed and staying put.
	if not root:IsDescendantOf(workspace) then
		fail("boss disappeared before it was killed")
	else
		local mapRoot = GameState.MapRoot :: Model
		local mapCf, mapSize = mapRoot:GetBoundingBox()
		local mapBottom = mapCf.Position.Y - mapSize.Y / 2
		if root.Position.Y < mapBottom then
			fail(`fell through the map (y {math.floor(root.Position.Y)}, map bottom {math.floor(mapBottom)})`)
		elseif math.abs(root.AssemblyLinearVelocity.Y) > 2 then
			fail(`still falling after {SETTLE_WAIT}s (vy {math.floor(root.AssemblyLinearVelocity.Y)})`)
		end
		local hit = workspace:Raycast(root.Position, Vector3.new(0, -(size / 2 + U(2)), 0), rayParams())
		if not hit then
			fail("no floor under the boss")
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
		if (at - root.Position).Magnitude > size * 2 then
			warnf(`moved {math.floor((at - root.Position).Magnitude)} studs from its spawn with no players`)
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
	if index == 1 then
		table.insert(report.notes, `{#roof} roof parts`)
	end

	-- Can it walk to the players? (Levels with ClimbWalls go over walls instead.)
	if root:IsDescendantOf(workspace) then
		for i, target in playerSpawns do
			local path = PathfindingService:CreatePath({
				AgentRadius = size / 2,
				AgentHeight = size,
				AgentCanJump = false,
				WaypointSpacing = 6,
			})
			local ok = pcall(function()
				path:ComputeAsync(root.Position, target)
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
	if (ReplicatedStorage:GetAttribute("BossHealth") or 0) ~= 0 then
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

local function smokeTest()
	print("[BossSmokeTest] starting: every level, every boss spawn point")
	EnemyService.SetFrozen(false)
	GameState.DevGame = true
	local lines = {}
	local failed = 0
	for _, level in Levels.List do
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

	if workspace:GetAttribute("BossSmokeTest") == true then
		task.delay(2, function()
			if #Players:GetPlayers() > 0 then
				warn("[BossSmokeTest] skipped: use Run (F8), not Play; it needs a server with no players")
				return
			end
			smokeTest()
		end)
	end
end

return DevService
