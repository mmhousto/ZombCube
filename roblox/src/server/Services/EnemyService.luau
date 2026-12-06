--!strict
-- The cubes (EnemyAI.cs and its subclasses, BossCube.cs). Each chases the closest player like a
-- NavMeshAgent: straight at them when nothing is in the way, otherwise along a computed path.
-- Touching a player destroys the cube and deals its contact damage.

local PathfindingService = game:GetService("PathfindingService")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local GameState = require(script.Parent.GameState)
local Projectiles = require(script.Parent.Projectiles)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local U = Config.U

export type Enemy = {
	Def: Config.EnemyDef,
	Model: Model,
	Root: BasePart,
	Humanoid: Humanoid,
	Armor: BasePart?,
	Shield: BasePart?,
	Health: number, -- boss only
	NextThink: number,
	Path: { Vector3 }?,
	PathIndex: number,
	PathTarget: Vector3?,
	PathTime: number,
	Computing: boolean,
	NextAttack: number,
}

local EnemyService = {}

local enemies: { [Model]: Enemy } = {}
local partToEnemy: { [BasePart]: Enemy } = {}
local folder: Folder
local frozen = false
local computingPaths = 0
local MAX_PATH_JOBS = 6
local THINK_INTERVAL = 0.25

local bossDied = Instance.new("BindableEvent")
EnemyService.BossDied = bossDied.Event -- (killer: Player?)
local bossSpawned = Instance.new("BindableEvent")
EnemyService.BossSpawned = bossSpawned.Event
local bossGone = Instance.new("BindableEvent")
EnemyService.BossGone = bossGone.Event

local losParams = RaycastParams.new()
losParams.FilterType = Enum.RaycastFilterType.Exclude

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

local function addFace(root: BasePart)
	-- The Unity cubes have a face sprite on the front. Set Config.Enemies[...].Face to an
	-- uploaded rbxassetid to use the original art; until then a simple face is drawn.
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.CanvasSize = Vector2.new(100, 100)
	gui.LightInfluence = 1
	for _, x in { 25, 60 } do
		local eye = Instance.new("Frame")
		eye.BackgroundColor3 = Color3.new(0, 0, 0)
		eye.BorderSizePixel = 0
		eye.Position = UDim2.fromOffset(x, 28)
		eye.Size = UDim2.fromOffset(15, 18)
		eye.Parent = gui
	end
	local mouth = Instance.new("Frame")
	mouth.BackgroundColor3 = Color3.new(0, 0, 0)
	mouth.BorderSizePixel = 0
	mouth.Position = UDim2.fromOffset(25, 65)
	mouth.Size = UDim2.fromOffset(50, 8)
	mouth.Parent = gui
	gui.Parent = root
end

function EnemyService.Spawn(kind: string, position: Vector3, armored: boolean?): Enemy?
	local def = Config.Enemies[kind]
	if not def then
		return nil
	end
	local size = U(def.Size)
	local model = Instance.new("Model")
	model.Name = kind

	local cf = CFrame.new(position + Vector3.new(0, size / 2, 0))
	local root = part("HumanoidRootPart", Vector3.one * size, def.Color, cf, model)
	root.Material = Enum.Material.SmoothPlastic
	addFace(root)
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
		Armor = nil,
		Shield = nil,
		Health = 0,
		NextThink = os.clock() + math.random() * THINK_INTERVAL,
		Path = nil,
		PathIndex = 1,
		PathTarget = nil,
		PathTime = 0,
		Computing = false,
		NextAttack = 0,
	}

	if armored then
		-- Armor.prefab: a 1.2 x 0.5 x 1.2 plate on top of the cube.
		local armor = part("Armor", Vector3.new(size * 1.2, size * 0.5, size * 1.2), Color3.fromRGB(120, 120, 130), cf * CFrame.new(0, size * 0.75, 0), model)
		armor.Material = Enum.Material.Metal
		armor.Massless = true
		weld(root, armor)
		enemy.Armor = armor
		partToEnemy[armor] = enemy
	end

	if kind == "ShieldedCube" then
		local shield = part("Shield", Vector3.one * size * 1.6, Color3.fromRGB(80, 170, 255), cf, model)
		shield.Shape = Enum.PartType.Ball
		shield.Material = Enum.Material.ForceField
		shield.Transparency = 0.3
		shield.Massless = true
		weld(root, shield)
		enemy.Shield = shield
		partToEnemy[shield] = enemy
	end

	if kind == "BossCube" then
		local players = math.max(1, #GameState.ActivePlayers())
		enemy.Health = Config.Boss.BaseHealth + players * Config.Boss.HealthPerPlayer
		enemy.NextAttack = os.clock() + Config.Boss.FirstAttackDelay
		GameState.SetGlobal("BossMaxHealth", enemy.Health)
		GameState.SetGlobal("BossHealth", enemy.Health)
	end

	partToEnemy[root] = enemy
	enemies[model] = enemy
	model.Parent = folder
	root:SetNetworkOwner(nil)
	if kind == "BossCube" then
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
	if enemy.Armor then
		partToEnemy[enemy.Armor] = nil
	end
	if enemy.Shield then
		partToEnemy[enemy.Shield] = nil
	end
	enemy.Model:Destroy()
	if enemy.Def.Id == "BossCube" then
		GameState.SetGlobal("BossHealth", 0)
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
	if hitPart == enemy.Armor then
		-- CheckHitArmor: the armor breaks; no points.
		partToEnemy[hitPart] = nil
		enemy.Armor = nil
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
		GameState.SetGlobal("BossHealth", math.max(0, enemy.Health))
		if enemy.Health <= 0 then
			remove(enemy)
			GameState.AddPoints(shooter, Config.Boss.KillPoints)
			GameState.CubeEliminated(shooter)
			bossDied:Fire(shooter)
		end
		return "Boss", enemy
	elseif enemy.Shield then
		return "Blocked", enemy
	end
	EnemyService.Kill(enemy, shooter)
	return "Killed", enemy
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

function EnemyService.SetFrozen(value: boolean)
	frozen = value
	for _, e in enemies do
		e.Root.Anchored = value
	end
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
	task.spawn(function()
		local size = enemy.Root.Size.X
		local path = PathfindingService:CreatePath({
			AgentRadius = size / 2,
			AgentHeight = size,
			AgentCanJump = false,
			WaypointSpacing = 6,
		})
		local ok = pcall(function()
			path:ComputeAsync(enemy.Root.Position, target)
		end)
		computingPaths -= 1
		enemy.Computing = false
		if ok and path.Status == Enum.PathStatus.Success and enemies[enemy.Model] then
			local points = {}
			for _, wp in path:GetWaypoints() do
				table.insert(points, wp.Position)
			end
			enemy.Path = points
			enemy.PathIndex = math.min(2, #points)
			enemy.PathTarget = target
			enemy.PathTime = os.clock()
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
			Remotes.Event("Explosion"):FireAllClients(position, U(Config.Boss.BlastRadius))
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

local function think(enemy: Enemy, players: { Player }, now: number)
	local _, targetRoot = closestPlayer(enemy.Root.Position, players)
	if not targetRoot then
		enemy.Humanoid:Move(Vector3.zero)
		return
	end
	local target = targetRoot.Position

	if enemy.Def.Id == "BossCube" and now >= enemy.NextAttack then
		enemy.NextAttack = now + Config.Boss.AttackInterval
		bossAttack(enemy, targetRoot)
	end

	local from = enemy.Root.Position
	local hit = workspace:Raycast(from, target - from, losParams)
	if not hit then
		enemy.Path = nil
		enemy.Humanoid:MoveTo(target)
		return
	end

	local stale = not enemy.Path
		or now - enemy.PathTime > 2
		or (enemy.PathTarget and (enemy.PathTarget - target).Magnitude > U(6))
	if stale then
		requestPath(enemy, target)
	end
	local path = enemy.Path
	if path and path[enemy.PathIndex] then
		local wp = path[enemy.PathIndex]
		if (Vector3.new(wp.X, from.Y, wp.Z) - from).Magnitude < math.max(U(1.5), enemy.Root.Size.X * 0.6) then
			enemy.PathIndex += 1
			wp = path[enemy.PathIndex] or target
		end
		enemy.Humanoid:MoveTo(wp)
	else
		enemy.Humanoid:MoveTo(target)
	end
end

-- Contact: OnTriggerEnter with a player destroys the cube and damages the player.
local function checkContact(enemy: Enemy, players: { Player }): boolean
	if enemy.Def.ContactDamage <= 0 then
		return false
	end
	local half = enemy.Root.Size.X / 2
	for _, p in players do
		local r = GameState.RootPart(p)
		if r then
			local d = r.Position - enemy.Root.Position
			if math.abs(d.X) < half + 1.5 and math.abs(d.Z) < half + 1.5 and math.abs(d.Y) < half + 3 then
				local damage = enemy.Def.ContactDamage
				if enemy.Armor then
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

	RunService.Heartbeat:Connect(function()
		local active = GameState.Phase == "Playing" or GameState.Phase == "Countdown"
		if frozen or not active then
			return
		end
		local players = GameState.ActivePlayers()
		local ignore: { Instance } = { folder }
		for _, p in players do
			if p.Character then
				table.insert(ignore, p.Character)
			end
		end
		for _, f in Projectiles.IgnoreFolders do
			table.insert(ignore, f)
		end
		losParams.FilterDescendantsInstances = ignore

		local now = os.clock()
		-- Snapshot first: contact can destroy cubes and DupeCubes add new ones.
		local list = {}
		for _, enemy in enemies do
			table.insert(list, enemy)
		end
		for _, enemy in list do
			if enemies[enemy.Model] and not checkContact(enemy, players) and now >= enemy.NextThink then
				enemy.NextThink = now + THINK_INTERVAL
				think(enemy, players, now)
			end
		end
	end)
end

return EnemyService
