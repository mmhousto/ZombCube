--!strict
-- The cubes (EnemyAI.cs and its subclasses, BossCube.cs). Each chases the closest player like a
-- NavMeshAgent: straight at them when nothing is in the way, otherwise along a computed path.
-- Touching a player destroys the cube and deals its contact damage.
--
-- Getting over things (a Roblox addition: a single-part Humanoid can't take steps): a cube always
-- steps up low ledges such as stairs. It walks normal paths first; only when there's no walking
-- route to the player (a "safe spot") does it take shortcuts, hopping onto ledges up to about its
-- height and climbing anything taller. It never climbs a part with the attribute NoClimb (the
-- levels' outer walls, see Levels/Imported.luau), except on levels with ClimbOuterWalls (the
-- Arena) toward a player standing up on one, all the way to the top. On levels with ClimbWalls (the Arena, whose
-- doorways are too narrow for the cubes) it skips routes and goes straight over any wall. A cube
-- that stays in one spot too long (caught on something) takes shortcuts for a while, too. It only
-- climbs a wall it can get over (not one up to the ceiling or too tall); meeting one it can't, it
-- goes back to the route round for a while.

local PathfindingService = game:GetService("PathfindingService")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local GameState = require(script.Parent.GameState)
local MapService = require(script.Parent.MapService)
local Projectiles = require(script.Parent.Projectiles)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local U = Config.U

export type Enemy = {
	Def: Config.EnemyDef,
	Model: Model,
	Root: BasePart,
	Humanoid: Humanoid,
	Armor: { BasePart }, -- the armor plates still on it (top and bottom)
	Shield: BasePart?,
	Health: number, -- boss only
	MaxHealth: number, -- boss only
	NextThink: number,
	Path: { Vector3 }?,
	PathIndex: number,
	PathTarget: Vector3?,
	PathTime: number,
	Computing: boolean,
	NextAttack: number,
	Climbing: boolean,
	Shortcut: boolean, -- no walking route to the target: hop and climb
	Direct: boolean, -- the walking route is much longer than going straight: go straight, hopping up and dropping down
	Goal: Vector3?, -- where it's walking to (Humanoid.MoveDirection isn't set for MoveTo)
	Spot: Vector3, -- where it was when it last made real progress
	SpotTime: number,
	ForcedUntil: number, -- stuck in one spot: straight at the target, with shortcuts, until then
	ClimbStart: number,
	StuckSince: number?,
	RouteOnlyUntil: number, -- met a wall it can't get over: follow routes, no shortcuts, until then
	OverWall: Instance?, -- the last wall checked by canGoOver, and the answer
	OverResult: boolean,
	OverTime: number,
	Aim: Vector3?, -- the boss looks at this (BossCube: transform.LookAt(target))
}

local EnemyService = {}

local enemies: { [Model]: Enemy } = {}
local partToEnemy: { [BasePart]: Enemy } = {}
local folder: Folder
local frozen = false
local climbWalls = false
local climbOuterWalls = false
local computingPaths = 0
local MAX_PATH_JOBS = 6
local THINK_INTERVAL = 0.25
local FACE_SCALE = 0.7 -- the face sprite's share of the cube's front
local MAX_CLIMB_TIME = 8 -- seconds up one wall before letting go (and trying again)
local STUCK_TIME = 2.5 -- seconds in about the same spot before a cube takes shortcuts
local STUCK_DISTANCE = 2 -- Unity units it must move to count as progress
local FORCED_TIME = 6 -- seconds of shortcuts once stuck
local MAX_OVER = 20 -- Unity units: the highest wall a cube will climb
local DIRECT_RATIO = 1.5 -- a route this many times longer than the straight line...
local DIRECT_MARGIN = 6 -- ... plus this (Unity units) makes a cube go straight instead
local ROUTE_ONLY_TIME = 6 -- seconds of routes only after meeting a wall it can't get over
local FALL_MARGIN = 10 -- Unity units below the level's lowest part: a cube this low fell out

-- Where a cube that fell out of the level comes back (a free spot at a spawn point; GameService).
local respawnAt: ((kind: string) -> Vector3)? = nil

-- Sets where cubes that fell out of the level come back (GameService: a free spot at a spawn point).
function EnemyService.SetRespawn(pick: (kind: string) -> Vector3)
	respawnAt = pick
end

-- The height below which a cube has fallen out of the level, worked out once per loaded map.
local fallMap: Instance? = nil
local fallY = -math.huge
local function fallHeight(): number
	local map = GameState.MapRoot
	if map ~= fallMap then
		fallMap = map
		fallY = -math.huge
		if map and map:IsA("Model") then
			local box, size = map:GetBoundingBox()
			fallY = box.Position.Y - size.Y / 2 - U(FALL_MARGIN)
		end
	end
	return fallY
end

-- The height below which something has fallen out of the current level.
EnemyService.FallHeight = fallHeight

local bossDied = Instance.new("BindableEvent")
EnemyService.BossDied = bossDied.Event -- (killer: Player?)
local bossSpawned = Instance.new("BindableEvent")
EnemyService.BossSpawned = bossSpawned.Event
local bossGone = Instance.new("BindableEvent")
EnemyService.BossGone = bossGone.Event

-- The live bosses, oldest first (several can be alive: boss waves don't wait for the last one).
local bosses: { Enemy } = {}

-- Tells the HUD every boss's health: the global "Bosses" is "health/max,health/max,..." in the
-- order they came, "" with none.
local function publishBosses()
	local parts = {}
	for _, b in bosses do
		table.insert(parts, `{math.max(0, b.Health)}/{b.MaxHealth}`)
	end
	GameState.SetGlobal("Bosses", table.concat(parts, ","))
end

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude
losParams.CollisionGroup = "Enemies" -- what cubes collide with: they see through doors (MapService)

local function part(name: string, size: Vector3, color: Color3, cf: CFrame, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.CFrame = cf
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CollisionGroup = "Enemies"
	p.CanTouch = false
	p.Parent = parent
	return p
end

local function weld(a: BasePart, b: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = a
	w.Part1 = b
	w.Parent = a
end

local function addFace(root: BasePart, def: any)
	-- The Unity cubes have the face sprite on the front, which is the way the cube walks. It covers
	-- the middle of the face, with a border of the cube's colour around it.
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Face"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 50
	gui.LightInfluence = 1
	gui.Parent = root
	local image = Instance.new("ImageLabel")
	image.Name = "Image"
	image.BackgroundTransparency = 1
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.Size = UDim2.fromScale(FACE_SCALE, FACE_SCALE)
	image.Image = def.Face or Config.EnemyFace
	image.Parent = gui
end

function EnemyService.Spawn(kind: string, position: Vector3, armored: boolean?): Enemy?
	local def = Config.Enemies[kind]
	if not def then
		return nil
	end
	local size = U(def.Size)
	local model = Instance.new("Model")
	model.Name = kind

	local isBoss = kind == "BossCube"
	local cf = CFrame.new(position + Vector3.new(0, if isBoss then U(Config.Boss.HoverHeight) else size / 2, 0))
	local root = part("HumanoidRootPart", Vector3.one * size, def.Color, cf, model)
	root.Material = if def.Glow then Enum.Material.Neon else Enum.Material.SmoothPlastic
	addFace(root, def)
	model.PrimaryPart = root

	local hum = Instance.new("Humanoid")
	hum.RigType = Enum.HumanoidRigType.R15
	hum.HipHeight = 0.1
	hum.WalkSpeed = U(def.Speed)
	hum.AutoJumpEnabled = false
	hum.UseJumpPower = true
	hum.JumpPower = 0
	hum.MaxHealth = math.huge
	hum.Health = math.huge
	hum.BreakJointsOnDeath = false
	hum.RequiresNeck = false
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	for _, state in { Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Ragdoll, Enum.HumanoidStateType.Climbing, Enum.HumanoidStateType.Seated, Enum.HumanoidStateType.Swimming, Enum.HumanoidStateType.Dead } do
		hum:SetStateEnabled(state, false)
	end
	hum.Parent = model

	local enemy: Enemy = {
		Def = def,
		Model = model,
		Root = root,
		Humanoid = hum,
		Armor = {},
		Shield = nil,
		Health = 0,
		MaxHealth = 0,
		NextThink = os.clock() + math.random() * THINK_INTERVAL,
		Path = nil,
		PathIndex = 1,
		PathTarget = nil,
		PathTime = 0,
		Computing = false,
		NextAttack = 0,
		Climbing = false,
		Shortcut = false,
		Direct = false,
		Goal = nil,
		Spot = position,
		SpotTime = os.clock(),
		ForcedUntil = 0,
		ClimbStart = 0,
		StuckSince = nil,
		RouteOnlyUntil = 0,
		OverWall = nil,
		OverResult = false,
		OverTime = 0,
	}

	if armored then
		-- Armor.prefab: two black 1.2 x 0.5 x 1.2 plates, centred 0.5 above and 0.275 below the
		-- cube's middle. The band of cube between them is open: a shot there still destroys it.
		-- Each plate breaks on its own.
		for _, y in { 0.5, -0.275 } do
			local armor = part("Armor", Vector3.new(size * 1.2, size * 0.5, size * 1.2), Color3.new(0, 0, 0), cf * CFrame.new(0, size * y, 0), model)
			armor.Material = Enum.Material.SmoothPlastic
			armor.Massless = true
			armor.CanCollide = false -- shots still hit it (CanQuery); the cube moves as before
			weld(root, armor)
			table.insert(enemy.Armor, armor)
			partToEnemy[armor] = enemy
		end
	end

	if kind == "ShieldedCube" then
		-- ShieldedCube.prefab's ShieldCube: a glowing red cube a third the size, sitting on its head
		-- (local y 0.663). It has to be shot first: until then hits on the body do nothing.
		local shield = part("Shield", Vector3.one * size * 0.33, Color3.new(1, 0, 0), cf * CFrame.new(0, size * 0.663, 0), model)
		shield.Material = Enum.Material.Neon -- ProjectilePowerup: red with emission
		shield.CanCollide = false -- still hit by shots (CanQuery); doesn't snag on walls when climbing
		shield.Massless = true
		weld(root, shield)
		enemy.Shield = shield
		partToEnemy[shield] = enemy
	end

	if kind == "BossCube" then
		local players = math.max(1, #GameState.ActivePlayers())
		enemy.Health = Config.Boss.BaseHealth + players * Config.Boss.HealthPerPlayer
		enemy.NextAttack = os.clock() + Config.Boss.FirstAttackDelay
		enemy.MaxHealth = enemy.Health
	end

	partToEnemy[root] = enemy
	enemies[model] = enemy
	if isBoss then
		-- It hovers (moved by moveBoss, not physics), so nothing can knock it down.
		root.Anchored = true
	end
	model.Parent = folder
	if not isBoss then
		root:SetNetworkOwner(nil)
	end
	if isBoss then
		table.insert(bosses, enemy)
		publishBosses()
		bossSpawned:Fire()
	end
	return enemy
end

local function remove(enemy: Enemy)
	if not enemies[enemy.Model] then
		return
	end
	enemies[enemy.Model] = nil
	partToEnemy[enemy.Root] = nil
	for _, armor in enemy.Armor do
		partToEnemy[armor] = nil
	end
	if enemy.Shield then
		partToEnemy[enemy.Shield] = nil
	end
	enemy.Model:Destroy()
	if enemy.Def.Id == "BossCube" then
		local i = table.find(bosses, enemy)
		if i then
			table.remove(bosses, i)
		end
		publishBosses()
		bossGone:Fire()
	end
end

-- DupeCube.Dupe(): two small cubes at +/- (right + up).
local function dupe(enemy: Enemy)
	local offset = Vector3.new(U(1), 0, 0)
	local base = enemy.Root.Position - Vector3.new(0, enemy.Root.Size.Y / 2, 0) + Vector3.new(0, U(1), 0)
	EnemyService.Spawn("DupedCube", base + offset)
	EnemyService.Spawn("DupedCube", base - offset)
end

-- Destroys a cube the way Projectile.HitEnemy / Grenade.Explode do: dupe, points, stats.
function EnemyService.Kill(enemy: Enemy, killer: Player?)
	if not enemies[enemy.Model] then
		return
	end
	if enemy.Def.Id == "DupeCube" then
		dupe(enemy)
	end
	remove(enemy)
	GameState.AddPoints(killer, GameState.PointsPerHit)
	GameState.CubeEliminated(killer)
end

export type HitResult = "None" | "Blocked" | "Armor" | "Shield" | "Killed" | "Boss"

-- What a player projectile hitting `hitPart` does (Projectile.OnCollisionEnter).
function EnemyService.HitByProjectile(hitPart: BasePart, shooter: Player?): (HitResult, Enemy?)
	local enemy = partToEnemy[hitPart]
	if not enemy then
		return "None", nil
	end
	local plate = table.find(enemy.Armor, hitPart)
	if plate then
		-- CheckHitArmor: that plate breaks; no points.
		partToEnemy[hitPart] = nil
		table.remove(enemy.Armor, plate)
		hitPart:Destroy()
		return "Armor", enemy
	elseif hitPart == enemy.Shield then
		-- CheckHitShield: the shield counts as a cube (points and stats).
		partToEnemy[hitPart] = nil
		enemy.Shield = nil
		hitPart:Destroy()
		GameState.AddPoints(shooter, GameState.PointsPerHit)
		GameState.CubeEliminated(shooter)
		return "Shield", enemy
	elseif enemy.Def.Id == "BossCube" then
		enemy.Health -= 1
		if enemy.Health <= 0 then
			remove(enemy)
			GameState.AddPoints(shooter, Config.Boss.KillPoints)
			GameState.CubeEliminated(shooter)
			bossDied:Fire(shooter)
		else
			publishBosses()
		end
		return "Boss", enemy
	elseif enemy.Shield then
		return "Blocked", enemy
	end
	EnemyService.Kill(enemy, shooter)
	return "Killed", enemy
end

-- The oldest live boss, if any.
function EnemyService.Boss(): Enemy?
	return bosses[1]
end

-- How many bosses are alive.
function EnemyService.BossCount(): number
	return #bosses
end

-- Studio dev tools: sets the oldest boss's remaining health.
function EnemyService.SetBossHealth(health: number)
	local boss = EnemyService.Boss()
	if boss then
		boss.Health = health
		publishBosses()
	end
end

-- Regular cubes within `radius` studs of a point (bosses aren't tagged "Enemy" in Unity).
function EnemyService.InRadius(position: Vector3, radius: number): { Enemy }
	local list = {}
	for _, e in enemies do
		if e.Def.Id ~= "BossCube" and (e.Root.Position - position).Magnitude <= radius + e.Root.Size.X / 2 then
			table.insert(list, e)
		end
	end
	return list
end

-- A spot near `center` (a spawn point, on the floor) where a `kind` cube can spawn without
-- landing inside another cube or a wall: the point itself if it's clear, else the clearest of
-- some random points around it on the same floor. Cubes don't collide with each other, so ones
-- spawned on the same spot would move as one stack.
local SPREAD_RADIUS = 8 -- Unity units around the spawn point
local SPREAD_TRIES = 16
function EnemyService.FreeSpot(center: Vector3, kind: string): Vector3
	local def = Config.Enemies[kind]
	local mapRoot = GameState.MapRoot
	if not def or not mapRoot then
		return center
	end
	local size = U(def.Size)
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = { mapRoot }
	rayParams.RespectCanCollide = true
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	overlap.FilterDescendantsInstances = { mapRoot }
	overlap.RespectCanCollide = true

	-- How crowded a spot is: 0 when clear; nil if a cube can't stand there.
	local function crowding(spot: Vector3): number?
		local body = CFrame.new(spot + Vector3.new(0, size / 2 + 0.1, 0))
		if #workspace:GetPartBoundsInBox(body, Vector3.one * size * 0.9, overlap) > 0 then
			return nil -- in a wall
		end
		local n = 0
		for _, e in enemies do
			local d = e.Root.Position - body.Position
			local apart = (size + e.Root.Size.X) / 2
			if math.abs(d.Y) < apart and Vector3.new(d.X, 0, d.Z).Magnitude < apart * 1.1 then
				n += 1
			end
		end
		return n
	end

	local best, bestCrowd = center, crowding(center) or math.huge
	if bestCrowd == 0 then
		return center
	end
	for _ = 1, SPREAD_TRIES do
		local angle = math.random() * math.pi * 2
		local r = U(SPREAD_RADIUS) * math.sqrt(math.random())
		local guess = center + Vector3.new(math.cos(angle) * r, 0, math.sin(angle) * r)
		-- Onto the floor there, close to the spawn point's height (not up on a ledge or down a hole).
		local hit = workspace:Raycast(guess + Vector3.new(0, U(3), 0), Vector3.new(0, -U(6), 0), rayParams)
		if hit and hit.Normal.Y > 0.7 then
			local spot = hit.Position
			local crowd = crowding(spot)
			if crowd and crowd < bestCrowd then
				best, bestCrowd = spot, crowd
				if crowd == 0 then
					break
				end
			end
		end
	end
	return best
end

function EnemyService.CountRegular(): number
	local n = 0
	for _, e in enemies do
		if e.Def.Id ~= "BossCube" then
			n += 1
		end
	end
	return n
end

function EnemyService.Count(): number
	local n = 0
	for _ in enemies do
		n += 1
	end
	return n
end

function EnemyService.ClearAll()
	local list = {}
	for _, e in enemies do
		table.insert(list, e)
	end
	for _, e in list do
		remove(e)
	end
end

-- Studio dev tools: removes every cube but the boss (no dupes, no points).
function EnemyService.ClearRegular()
	local list = {}
	for _, e in enemies do
		if e.Def.Id ~= "BossCube" then
			table.insert(list, e)
		end
	end
	for _, e in list do
		remove(e)
	end
end

function EnemyService.SetFrozen(value: boolean)
	frozen = value
	for _, e in enemies do
		e.Root.Anchored = value or e.Def.Id == "BossCube"
	end
end

-- Whether the cubes go straight over walls on this level (Level.ClimbWalls) instead of routing,
-- and whether they may climb its outer walls toward a player up high (Level.ClimbOuterWalls).
function EnemyService.SetClimbWalls(value: boolean, outer: boolean?)
	climbWalls = value
	climbOuterWalls = outer == true
end

-- The cube a part belongs to (its body, armor or shield), or nil.
function EnemyService.EnemyOf(inst: Instance): Enemy?
	return partToEnemy[inst :: any]
end

function EnemyService.Folder(): Folder
	return folder
end

local function closestPlayer(position: Vector3, players: { Player }): (Player?, BasePart?)
	local best, bestRoot, bestDist = nil, nil, math.huge
	for _, p in players do
		local r = GameState.RootPart(p)
		if r then
			local d = (r.Position - position).Magnitude
			if d < bestDist then
				best, bestRoot, bestDist = p, r, d
			end
		end
	end
	return best, bestRoot
end

local function requestPath(enemy: Enemy, target: Vector3)
	if enemy.Computing or computingPaths >= MAX_PATH_JOBS then
		return
	end
	enemy.Computing = true
	computingPaths += 1
	-- The boss's route is worked out on the floor below it.
	local start = if enemy.Def.Id == "BossCube"
		then enemy.Root.Position - Vector3.new(0, U(Config.Boss.HoverHeight), 0)
		else enemy.Root.Position
	task.spawn(function()
		local size = enemy.Root.Size.X
		local path = PathfindingService:CreatePath({
			AgentRadius = size / 2,
			AgentHeight = size,
			AgentCanJump = false,
			WaypointSpacing = 6,
		})
		local ok = pcall(function()
			path:ComputeAsync(start, target)
		end)
		computingPaths -= 1
		enemy.Computing = false
		if not enemies[enemy.Model] then
			return
		end
		enemy.PathTarget = target
		enemy.PathTime = os.clock()
		if ok and path.Status == Enum.PathStatus.Success then
			local points = {}
			for _, wp in path:GetWaypoints() do
				table.insert(points, wp.Position)
			end
			enemy.Path = points
			enemy.PathIndex = math.min(2, #points)
			-- A path that stops short of the player means they're somewhere it can't walk to: follow
			-- it as far as it goes, then take shortcuts.
			local last = points[#points]
			enemy.Shortcut = last == nil or (last - target).Magnitude > math.max(U(3), size)
			-- Much shorter to go straight (up onto the stage, off a ledge, ...) and not too high to
			-- hop up: go straight. Not just after it met a wall it couldn't get over (routeOnly).
			local length = 0
			for i = 2, #points do
				length += (points[i] - points[i - 1]).Magnitude
			end
			local straight = (target - start).Magnitude
			enemy.Direct = not enemy.Shortcut
				and os.clock() >= enemy.RouteOnlyUntil
				and length > straight * DIRECT_RATIO + U(DIRECT_MARGIN)
				and target.Y - start.Y <= size * 1.5
		else
			enemy.Path = nil
			enemy.Shortcut = true
			enemy.Direct = false
		end
	end)
end

local function bossAttack(enemy: Enemy, target: BasePart)
	-- BossCube.AttackPlayer: velocity equals the vector to the target (per second), with gravity.
	local origin = enemy.Root.Position
	local velocity = (target.Position - origin) * (Config.Boss.ProjectileForce * Config.Projectile.ForceToSpeed)
	Projectiles.Spawn({
		Origin = origin,
		Velocity = velocity,
		Gravity = Config.Projectile.Gravity,
		Lifetime = 10,
		Kind = "Boss",
		HitCharacters = true,
		Ignore = { folder },
		OnHit = function(_, position)
			-- BossProjectile.Explode: 20 damage to every player within 8 units.
			Remotes.Event("Explosion"):FireAllClients(position, U(Config.Boss.BlastRadius), "Boss")
			for _, p in GameState.ActivePlayers() do
				local r = GameState.RootPart(p)
				if r and (r.Position - position).Magnitude <= U(Config.Boss.BlastRadius) then
					GameState.DamagePlayer(p, Config.Boss.BlastDamage)
				end
			end
			return "Stop"
		end,
	})
end

-- Cubes don't collide with each other (they'd climb onto each other and jam doorways), so they
-- steer apart instead, like Unity's NavMeshAgent avoidance: a cube overlapping others walks a
-- little away from them on its way to its goal. Only the direction changes, at walking speed,
-- so it stays smooth. Neighbours are found through a grid rebuilt every frame (positions only).
local SEPARATION_WEIGHT = 1.5 -- how hard a fully overlapped cube steers away, against its goal (1)
local SEPARATION_CELL = 2.4 -- Unity units: the biggest regular cube
local grid: { [number]: { Enemy } } = {}

local function cellKey(cx: number, cz: number): number
	return (cx + 32768) * 65536 + (cz + 32768)
end

local function buildGrid(list: { Enemy })
	local cell = U(SEPARATION_CELL)
	-- Buckets are emptied and reused rather than made anew every frame (no garbage). A new map
	-- starts a fresh grid.
	if next(enemies) == nil then
		table.clear(grid)
	end
	for _, bucket in grid do
		table.clear(bucket)
	end
	for _, e in list do
		if e.Def.Id ~= "BossCube" then
			local p = e.Root.Position
			local key = cellKey(math.floor(p.X / cell), math.floor(p.Z / cell))
			local bucket = grid[key]
			if not bucket then
				bucket = {}
				grid[key] = bucket
			end
			table.insert(bucket, e)
		end
	end
end

-- Which way (flat) and how strongly a cube should steer to get out of the cubes it overlaps.
local function separation(enemy: Enemy): Vector3
	local cell = U(SEPARATION_CELL)
	local p = enemy.Root.Position
	local cx, cz = math.floor(p.X / cell), math.floor(p.Z / cell)
	local away = Vector3.zero
	for dx = -1, 1 do
		for dz = -1, 1 do
			local near = grid[cellKey(cx + dx, cz + dz)]
			if near then
				for _, o in near do
					if o ~= enemy and enemies[o.Model] then
						local d = p - o.Root.Position
						local apart = (enemy.Root.Size.X + o.Root.Size.X) / 2
						local flat = Vector3.new(d.X, 0, d.Z)
						local dist = flat.Magnitude
						if dist < apart and math.abs(d.Y) < apart then
							-- Exactly on top of each other: split them in a random direction.
							local dir = if dist > 0.01 then flat / dist else Vector3.new(math.cos(math.random() * 6.283), 0, math.sin(math.random() * 6.283))
							away += dir * (1 - dist / apart)
						end
					end
				end
			end
		end
	end
	return away
end

local function walkTo(enemy: Enemy, point: Vector3)
	enemy.Goal = point -- the real goal (negotiate climbs toward it)
	if enemy.Def.Id ~= "BossCube" then
		local pos = enemy.Root.Position
		local flat = Vector3.new(point.X - pos.X, 0, point.Z - pos.Z)
		local dist = flat.Magnitude
		local away = separation(enemy)
		if dist > 0.1 and away.Magnitude > 0.01 then
			local dir = flat / dist + away * SEPARATION_WEIGHT
			if dir.Magnitude > 0.01 then
				-- As far off as the goal, so it doesn't stop short before its next think.
				local reach = math.max(dist, enemy.Root.Size.X * 2)
				point = pos + dir.Unit * reach + Vector3.new(0, point.Y - pos.Y, 0)
			end
		end
	end
	enemy.Humanoid:MoveTo(point)
end

-- Puts a cube that fell out of the level back at a spawn point, as it is (health, armor and
-- shield kept), with its route and climbing forgotten. Without a spawn point it's removed.
local function respawn(enemy: Enemy, now: number)
	local ok, position = pcall(function()
		return if respawnAt then respawnAt(enemy.Def.Id) else nil
	end)
	if not ok or typeof(position) ~= "Vector3" then
		remove(enemy)
		return
	end
	local root = enemy.Root
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	enemy.Model:PivotTo(CFrame.new(position + Vector3.new(0, root.Size.Y / 2, 0)))
	enemy.Climbing = false
	enemy.Direct = false
	enemy.Shortcut = false
	enemy.Path = nil
	enemy.PathTime = 0
	enemy.Goal = nil
	enemy.ForcedUntil = 0
	enemy.RouteOnlyUntil = 0
	enemy.StuckSince = nil
	enemy.Spot, enemy.SpotTime = root.Position, now
	enemy.NextThink = now
end

local function think(enemy: Enemy, players: { Player }, now: number)
	local _, targetRoot = closestPlayer(enemy.Root.Position, players)
	if not targetRoot then
		enemy.Goal = nil
		enemy.Humanoid:Move(Vector3.zero)
		return
	end
	local target = targetRoot.Position
	local isBoss = enemy.Def.Id == "BossCube"
	if isBoss then
		enemy.Aim = target
	end

	if isBoss and now >= enemy.NextAttack then
		enemy.NextAttack = now + Config.Boss.AttackInterval
		bossAttack(enemy, targetRoot)
	end

	local from = enemy.Root.Position
	-- Stuck in about the same spot while chasing: take shortcuts for a while.
	if (from - enemy.Spot).Magnitude > U(STUCK_DISTANCE) then
		enemy.Spot, enemy.SpotTime = from, now
	elseif now - enemy.SpotTime > STUCK_TIME and (target - from).Magnitude > enemy.Root.Size.X * 2 then
		enemy.ForcedUntil = now + FORCED_TIME
		enemy.Spot, enemy.SpotTime = from, now
	end
	if (climbWalls or now < enemy.ForcedUntil) and now >= enemy.RouteOnlyUntil then
		enemy.Path = nil
		enemy.Shortcut = true
		walkTo(enemy, target)
		return
	end
	-- As wide as the cube, so a corner it would catch on counts as in the way. The boss looks
	-- across at its own height, where it flies.
	local toward = if isBoss then Vector3.new(target.X, from.Y, target.Z) - from else target - from
	local hit = workspace:Spherecast(from, enemy.Root.Size.X * 0.45, toward, losParams)
	if hit and isBoss and MapService.IsRoof(hit.Instance) then
		hit = nil -- the roof lifting past it
	end
	-- Straight at them when they're in sight and about level; anything higher needs a route.
	if not hit and (isBoss or math.abs(target.Y - from.Y) < enemy.Root.Size.Y) then
		enemy.Path = nil
		enemy.Shortcut = false
		walkTo(enemy, target)
		return
	end

	local stale = enemy.PathTime == 0
		or now - enemy.PathTime > 2
		or (enemy.PathTarget ~= nil and (enemy.PathTarget - target).Magnitude > U(6))
	if stale then
		requestPath(enemy, target)
	end
	if enemy.Direct and now >= enemy.RouteOnlyUntil then
		walkTo(enemy, target)
		return
	end
	local path = enemy.Path
	if path and path[enemy.PathIndex] then
		local wp = path[enemy.PathIndex]
		if (Vector3.new(wp.X, from.Y, wp.Z) - from).Magnitude < math.max(U(1.5), enemy.Root.Size.X * 0.6) then
			enemy.PathIndex += 1
			wp = path[enemy.PathIndex] or target
		end
		walkTo(enemy, wp)
	else
		walkTo(enemy, target)
	end
end

-- A wall (anything steeper than a walkable slope) ahead of the cube at height y within `look`:
-- three rays, from its middle and both sides, so a corner it would catch on is seen too.
local function wallAhead(root: BasePart, y: number, dir: Vector3, look: number): RaycastResult?
	local side = Vector3.new(-dir.Z, 0, dir.X) * (root.Size.X * 0.45)
	local origin = Vector3.new(root.Position.X, y, root.Position.Z)
	for _, offset in { Vector3.zero, side, -side } do
		local hit = workspace:Raycast(origin + offset, dir * look, losParams)
		if hit and hit.Normal.Y <= 0.7 then
			return hit
		end
	end
	return nil
end

-- Whether a cube may not climb this part: a NoClimb (outer) wall, unless the level lets cubes climb
-- those toward a player standing well above the cube (up on the wall). Once climbing, it keeps on
-- while the player is still above its bottom, so it gets all the way up (near the top the player
-- is no longer well above it).
local function noClimb(enemy: Enemy, wall: Instance): boolean
	if wall:GetAttribute("NoClimb") ~= true then
		return false
	end
	if not climbOuterWalls then
		return true
	end
	local goal = enemy.Goal
	local root = enemy.Root
	local above = if enemy.Climbing then -root.Size.Y else root.Size.Y
	return not (goal and goal.Y > root.Position.Y + above)
end

-- How far up the top of whatever is just ahead (at `ahead`) is, from `bottom`; nil if there's
-- nothing to stand on within `reach`.
local function ledgeHeight(ahead: Vector3, bottom: number, reach: number): number?
	local top = Vector3.new(ahead.X, bottom + reach, ahead.Z)
	local down = workspace:Raycast(top, Vector3.new(0, -reach, 0), losParams)
	return if down then down.Position.Y - bottom else nil
end

-- Whether a cube can climb the wall ahead and get over it: the wall's top is within MAX_OVER and
-- there's room for the cube between it and whatever is overhead (a wall up to the ceiling has none).
-- Feels up the wall's face with rays until they pass over it. Remembered for a moment per wall.
local function canGoOver(enemy: Enemy, wall: RaycastResult, dir: Vector3, bottom: number, now: number): boolean
	if noClimb(enemy, wall.Instance) then
		return false
	end
	if enemy.OverWall == wall.Instance and now - enemy.OverTime < 2 then
		return enemy.OverResult
	end
	local root = enemy.Root
	local size = root.Size.Y
	local reach = size * 0.75 + U(1)
	-- The ceiling over the wall's face (not over the cube, which may stand under an overhang).
	local face = Vector3.new(wall.Position.X, root.Position.Y, wall.Position.Z) - dir * 0.2
	local up = workspace:Raycast(face, Vector3.new(0, U(MAX_OVER) + size, 0), losParams)
	local ceiling = if up then up.Position.Y else face.Y + U(MAX_OVER) + size
	local result = false
	local y = bottom + size * 0.5
	while y + size < ceiling - 0.1 and y - bottom <= U(MAX_OVER) do
		if not wallAhead(root, y, dir, reach) and not wallAhead(root, y + size * 0.9, dir, reach) then
			result = true
			break
		end
		y += size * 0.5
	end
	enemy.OverWall, enemy.OverResult, enemy.OverTime = wall.Instance, result, now
	return result
end

-- Gives up on shortcuts for a while and goes back to routing round (a wall it can't get over).
local function routeOnly(enemy: Enemy, now: number)
	enemy.Climbing = false
	enemy.Direct = false
	enemy.ForcedUntil = 0
	enemy.RouteOnlyUntil = now + ROUTE_ONLY_TIME
	enemy.PathTime = 0 -- ask for a fresh route on the next think
	enemy.StuckSince = nil
end

-- Steps up, hops or climbs over whatever blocks a moving cube. Runs every frame for each cube.
local function negotiate(enemy: Enemy, now: number)
	local hum, root = enemy.Humanoid, enemy.Root
	local size = root.Size.Y
	local goal = enemy.Goal
	local dir = if goal then Vector3.new(goal.X - root.Position.X, 0, goal.Z - root.Position.Z) else Vector3.zero
	if dir.Magnitude < 0.5 then -- not trying to go anywhere
		enemy.Climbing = false
		enemy.StuckSince = nil
		return
	end
	dir = dir.Unit
	local half = size / 2
	local bottom = root.Position.Y - half - hum.HipHeight
	-- Far enough to see a wall met at an angle (a corner reaches out to half * sqrt 2) before it
	-- stops the cube.
	local look = half * 1.45 + U(0.6)
	-- Something in the way at foot height? (Walkable slopes such as stair ramps don't count.)
	local foot = bottom + 0.3
	local blocked = wallAhead(root, foot, dir, look)
	local speed = Vector3.new(root.AssemblyLinearVelocity.X, 0, root.AssemblyLinearVelocity.Z).Magnitude
	if speed < hum.WalkSpeed * 0.2 then
		enemy.StuckSince = enemy.StuckSince or now
	else
		enemy.StuckSince = nil
	end
	local stuck = enemy.StuckSince ~= nil and now - enemy.StuckSince > 0.5
	if stuck and not blocked then
		-- A ridge lower than the foot ray (the Theatre's Stage Lip, door sills, trims) can still
		-- catch a cube: it only floats HipHeight off the floor. Look right at floor level.
		blocked = wallAhead(root, bottom + 0.03, dir, look)
	end
	-- Taking shortcuts: stuck for a while, a much shorter way straight, or a level where the cubes
	-- always go straight over walls (ClimbWalls).
	local forced = (now < enemy.ForcedUntil or enemy.Direct or climbWalls) and now >= enemy.RouteOnlyUntil
	if forced and not blocked then
		-- Something its feet don't see (an overhanging ledge, a raised box): look higher up.
		blocked = wallAhead(root, bottom + size * 0.5, dir, look) or wallAhead(root, bottom + size * 0.9, dir, look)
	end

	if enemy.Climbing then
		-- Keep climbing while the wall is still there, then step forward onto the top.
		local wall = wallAhead(root, bottom + size * 0.5, dir, look) or wallAhead(root, foot, dir, look)
		local climbable = wall ~= nil and not noClimb(enemy, wall.Instance)
		-- Pressed against something overhead (a ceiling or overhang): it isn't getting over this way.
		local head = workspace:Raycast(root.Position, Vector3.new(0, half + U(0.3), 0), losParams)
		if climbable and head and now - enemy.ClimbStart > 0.3 then
			routeOnly(enemy, now)
			return
		end
		if climbable and (enemy.Shortcut or forced) and now - enemy.ClimbStart < MAX_CLIMB_TIME then
			root.AssemblyLinearVelocity = dir * U(2) + Vector3.new(0, math.max(hum.WalkSpeed, U(8)), 0)
		else
			enemy.Climbing = false
			root.AssemblyLinearVelocity = dir * hum.WalkSpeed + Vector3.new(0, U(2), 0)
		end
		return
	end
	if not blocked and not stuck then
		return
	end
	local outerWall = blocked ~= nil and noClimb(enemy, blocked.Instance)
	local grounded = hum.FloorMaterial ~= Enum.Material.Air
	local ahead = (if blocked then blocked.Position else root.Position + dir * look) + dir * 0.2
	local rise = ledgeHeight(ahead, bottom, size * 1.6)
	local close = blocked == nil or blocked.Distance <= half + U(0.6)
	if rise and rise > 0.05 and rise <= size * 0.45 and grounded and not outerWall then
		if not close then
			return -- a step a little way ahead: lift onto it once there
		end
		-- A step (stairs, kerbs): lift onto it.
		root.CFrame += Vector3.new(0, rise + 0.05, 0) + dir * 0.2
	elseif not (enemy.Shortcut or forced) or outerWall then
		return -- a normal route goes around it (or it's an outer wall)
	elseif rise and rise > 0.05 and rise <= size * 0.75 and grounded then
		-- Shortcut, a low ledge or box: hop. (Anything taller is climbed: a hop against a wall
		-- about the cube's height catches its edge and drops back.)
		hum.JumpPower = math.sqrt(2 * workspace.Gravity * (rise + 0.5))
		hum.Jump = true
	elseif blocked and not canGoOver(enemy, blocked, dir, bottom, now) then
		-- Too tall, or up to the ceiling: go round by the route instead.
		if (forced or climbWalls) and now >= enemy.RouteOnlyUntil then
			routeOnly(enemy, now)
		end
	elseif blocked then
		-- Shortcut, a wall or anything taller that it can get over: climb it.
		enemy.Climbing = true
		enemy.ClimbStart = now
		enemy.StuckSince = nil
	elseif forced and stuck and grounded then
		-- Caught on something it can't see at all: hop clear of it.
		hum.JumpPower = math.sqrt(2 * workspace.Gravity * (size + 0.5))
		hum.Jump = true
		enemy.StuckSince = nil
	end
end

-- The height of the floor under the boss (skipping the roof parts lifting past it and anything
-- you can walk through), or nil if there's none within reach.
local function floorBelow(position: Vector3): number?
	local origin = position
	local reach = U(Config.Boss.HoverHeight) + U(40)
	for _ = 1, 8 do
		local hit = workspace:Raycast(origin, Vector3.new(0, -reach, 0), losParams)
		if not hit then
			return nil
		end
		local p = hit.Instance
		if not (MapService.IsRoof(p) or (p:IsA("BasePart") and not p.CanCollide)) then
			return hit.Position.Y
		end
		reach -= origin.Y - hit.Position.Y + 0.05
		origin = hit.Position - Vector3.new(0, 0.05, 0)
	end
	return nil
end

-- Whether the boss can fly from `from` along `step` (walls stop it; the lifting roof doesn't).
local function bossClear(enemy: Enemy, from: Vector3, step: Vector3): boolean
	local hit = workspace:Spherecast(from, enemy.Root.Size.X * 0.45, step, losParams)
	return hit == nil or MapService.IsRoof(hit.Instance)
end

-- BossCube: a NavMeshAgent with a base offset, so it glides at a fixed height above the floor
-- toward its goal and turns to look at the player. Runs every frame.
local function moveBoss(enemy: Enemy, dt: number)
	local root = enemy.Root
	local pos = root.Position
	local goal = enemy.Goal
	if goal then
		local flat = Vector3.new(goal.X - pos.X, 0, goal.Z - pos.Z)
		local dist = flat.Magnitude
		if dist > 0.1 then
			local step = flat.Unit * math.min(dist, enemy.Humanoid.WalkSpeed * dt)
			if bossClear(enemy, pos, step) then
				pos += step
			else
				-- Slide along the wall instead of stopping dead.
				local hit = workspace:Spherecast(pos, root.Size.X * 0.45, step, losParams)
				local n = if hit then Vector3.new(hit.Normal.X, 0, hit.Normal.Z) else Vector3.zero
				local slide = step - n * step:Dot(n)
				if slide.Magnitude > 0.01 and bossClear(enemy, pos, slide) then
					pos += slide
				end
			end
		end
	end
	-- Several bosses chasing one player would end up inside each other and look like one:
	-- each is pushed off the others (toward a different side each if they're exactly together).
	if #bosses > 1 then
		local push = Vector3.zero
		local me = table.find(bosses, enemy) or 1
		for _, other in bosses do
			if other ~= enemy then
				local d = pos - other.Root.Position
				d = Vector3.new(d.X, 0, d.Z)
				local apart = (root.Size.X + other.Root.Size.X) / 2 * 1.1
				if d.Magnitude < apart then
					local dir = if d.Magnitude > 0.01 then d.Unit else Vector3.new(math.cos(me * 2.4), 0, math.sin(me * 2.4))
					push += dir * (apart - d.Magnitude)
				end
			end
		end
		if push.Magnitude > 0.01 then
			local step = push.Unit * math.min(push.Magnitude, enemy.Humanoid.WalkSpeed * dt)
			if bossClear(enemy, pos, step) then
				pos += step
			end
		end
	end
	local floor = floorBelow(pos)
	if floor then
		local want = floor + U(Config.Boss.HoverHeight)
		pos = Vector3.new(pos.X, pos.Y + (want - pos.Y) * math.min(1, dt * Config.Boss.HoverClimbRate), pos.Z)
	end
	local aim = enemy.Aim
	if aim and (aim - pos).Magnitude > 0.5 then
		root.CFrame = CFrame.lookAt(pos, aim)
	else
		root.CFrame = root.CFrame.Rotation + pos
	end
end

-- Contact: OnTriggerEnter with a player destroys the cube and damages the player.
-- `roots`: each active player's root part, looked up once per frame.
local function checkContact(enemy: Enemy, players: { Player }, roots: { BasePart }): boolean
	if enemy.Def.ContactDamage <= 0 then
		return false
	end
	local half = enemy.Root.Size.X / 2
	local here = enemy.Root.Position
	for i, p in players do
		local r = roots[i]
		if r then
			local d = r.Position - here
			if math.abs(d.X) < half + 1.5 and math.abs(d.Z) < half + 1.5 and math.abs(d.Y) < half + 3 then
				local damage = enemy.Def.ContactDamage
				if #enemy.Armor > 0 then
					damage += Config.ArmorDamage
				end
				if enemy.Def.Id == "DupeCube" then
					dupe(enemy)
				end
				remove(enemy)
				GameState.DamagePlayer(p, damage)
				return true
			end
		end
	end
	return false
end

function EnemyService.Start()
	pcall(function()
		PhysicsService:RegisterCollisionGroup("Enemies")
		PhysicsService:RegisterCollisionGroup("Players")
	end)
	PhysicsService:CollisionGroupSetCollidable("Enemies", "Enemies", false)
	PhysicsService:CollisionGroupSetCollidable("Enemies", "Players", false)

	folder = Instance.new("Folder")
	folder.Name = "Enemies"
	folder.Parent = workspace

	-- The raycast filter (cubes, players' characters, projectile folders) is only rebuilt when it
	-- changes: setting FilterDescendantsInstances copies the list, so not every frame.
	local ignoring: { Instance } = {}
	local function updateIgnore(players: { Player })
		local ignore: { Instance } = { folder }
		for _, p in players do
			if p.Character then
				table.insert(ignore, p.Character)
			end
		end
		for _, f in Projectiles.IgnoreFolders do
			table.insert(ignore, f)
		end
		local same = #ignore == #ignoring
		if same then
			for i, inst in ignore do
				if ignoring[i] ~= inst then
					same = false
					break
				end
			end
		end
		if not same then
			ignoring = ignore
			losParams.FilterDescendantsInstances = ignore
		end
	end

	local frame = 0
	local list: { Enemy } = {}
	RunService.Heartbeat:Connect(function(dt)
		local active = GameState.Phase == "Playing" or GameState.Phase == "Countdown"
		if frozen or not active then
			return
		end
		local players = GameState.ActivePlayers()
		local roots: { BasePart } = {}
		for i, p in players do
			roots[i] = GameState.RootPart(p) :: BasePart
		end
		updateIgnore(players)

		local now = os.clock()
		frame += 1
		-- Snapshot first: contact can destroy cubes and DupeCubes add new ones.
		table.clear(list)
		for _, enemy in enemies do
			table.insert(list, enemy)
		end
		buildGrid(list)
		-- Cubes that fell out of the level (over an outer wall, through a gap) come back at a spawn point.
		local lowest = fallHeight()
		for _, enemy in list do
			if enemy.Def.Id ~= "BossCube" and enemy.Root.Position.Y < lowest then
				respawn(enemy, now)
			end
		end
		for i, enemy in list do
			if enemies[enemy.Model] and not checkContact(enemy, players, roots) then
				if now >= enemy.NextThink then
					enemy.NextThink = now + THINK_INTERVAL
					think(enemy, players, now)
				end
				-- Getting over things: half the cubes each frame (about 30 times a second each),
				-- which halves the raycasts; a climbing cube is steered every frame.
				if enemy.Def.Id == "BossCube" then
					moveBoss(enemy, dt)
				elseif enemy.Climbing or (i + frame) % 2 == 0 then
					negotiate(enemy, now)
				end
			end
		end
	end)
end

return EnemyService
