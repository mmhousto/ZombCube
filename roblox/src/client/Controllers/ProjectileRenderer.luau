--!strict
-- Draws projectiles the server simulates: same arc and bounces, run locally for smoothness.
-- The server says when each one ends, so a local miss can't keep it alive.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")

local AssetIds = require(ReplicatedStorage.Shared.AssetIds)
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local U = Config.U
local ProjectileRenderer = {}

local STYLE: { [string]: { Size: number, Color: Color3 } } = {
	Bullet = { Size = U(0.2), Color = Color3.fromRGB(255, 240, 120) },
	Pellet = { Size = U(0.12), Color = Color3.fromRGB(255, 200, 90) },
	Sniper = { Size = U(0.2), Color = Color3.fromRGB(120, 220, 255) },
	Grenade = { Size = U(0.35), Color = Color3.fromRGB(60, 90, 50) },
	Boss = { Size = U(3), Color = Color3.fromRGB(200, 40, 40) },
}

-- The fire trail every projectile but the grenade has in Unity (Trail.prefab): 15 particles per
-- unit travelled, living 1.5 s, 0.3 units across, one pass through the flipbook. Capped per frame
-- so fast shots don't flood the screen.
local TRAIL_PER_STUD = 15 / U(1)
local TRAIL_MAX_PER_FRAME = 3
local TRAIL_LIFETIME = 1.5

local function addTrail(part: BasePart, kind: string, size: number): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = "Trail"
	e.Texture = AssetIds.Particles.Fire
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2
	e.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	e.Rate = 0 -- emitted by distance in the render loop
	e.Lifetime = NumberRange.new(TRAIL_LIFETIME)
	e.Speed = NumberRange.new(U(1.1))
	e.SpreadAngle = Vector2.new(45, 45)
	e.Size = NumberSequence.new(if kind == "Boss" then size else U(0.3))
	e.Transparency = NumberSequence.new(0, 1)
	e.LightEmission = 1
	e.Rotation = NumberRange.new(0, 360)
	e.EmissionDirection = Enum.NormalId.Back
	e.Parent = part
	return e
end

type Shown = {
	kind: string,
	part: BasePart,
	pos: Vector3,
	vel: Vector3,
	gravity: number,
	bounciness: number,
	params: RaycastParams,
	born: number,
	trail: ParticleEmitter?,
	owed: number,
	claims: RaycastParams?, -- own shots: reports the cubes it hits to the server
	claimed: { [Instance]: boolean },
}

-- Same as CombatService's HIT_RADIUS.
local HIT_RADIUS = 0.6
local shown: { [number]: Shown } = {}
local claimEvent = Remotes.Event("ClaimHit")

-- Spent projectile parts (with their trail emitters), by kind, ready for the next shot: firing
-- doesn't create and destroy an instance per bullet.
type Pooled = { part: BasePart, trail: ParticleEmitter? }
local pools: { [string]: { Pooled } } = {}
local POOL_MAX = 40 -- per kind; beyond this spent parts are destroyed

local function takePart(kind: string): Pooled
	local pool = pools[kind]
	local item = pool and table.remove(pool)
	if item then
		item.part.Transparency = 0
		return item
	end
	local style = STYLE[kind] or STYLE.Bullet
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.one * style.Size
	p.Color = style.Color
	p.Material = if kind == "Grenade" then Enum.Material.SmoothPlastic else Enum.Material.Neon
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = workspace.CurrentCamera
	return { part = p, trail = if kind == "Grenade" then nil else addTrail(p, kind, style.Size) }
end

local function returnPart(kind: string, item: Pooled)
	local pool = pools[kind]
	if not pool then
		pool = {}
		pools[kind] = pool
	end
	if #pool >= POOL_MAX or not item.part.Parent then
		item.part:Destroy()
		return
	end
	item.part.Transparency = 1
	table.insert(pool, item)
end

local function onSpawned(id: number, origin: Vector3, velocity: Vector3, kind: string, gravity: number, bounciness: number, ownerId: number?)
	local item = takePart(kind)
	local p = item.part
	p.Position = origin

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = { workspace.CurrentCamera }
	-- Same rules as the server: bullets and pellets bounce off cubes; sniper shots pierce them;
	-- grenades and boss shots ignore them. Only boss shots stop at players.
	local folders = { "Pickups" }
	if kind == "Sniper" or kind == "Grenade" or kind == "Boss" then
		table.insert(folders, "Enemies")
	end
	for _, name in folders do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(ignore, f)
		end
	end
	if kind ~= "Boss" then
		for _, plr in Players:GetPlayers() do
			if plr.Character then
				table.insert(ignore, plr.Character)
			end
		end
	end
	params.FilterDescendantsInstances = ignore
	shown[id] = {
		kind = kind,
		part = p,
		pos = origin,
		vel = velocity,
		gravity = gravity,
		bounciness = bounciness or 1,
		params = params,
		born = os.clock(),
		trail = item.trail,
		owed = 0,
		claims = nil,
		claimed = {},
	}
	local enemies = workspace:FindFirstChild("Enemies")
	if ownerId == Players.LocalPlayer.UserId and kind ~= "Grenade" and enemies then
		local cp = RaycastParams.new()
		cp.FilterType = Enum.RaycastFilterType.Include
		cp.FilterDescendantsInstances = { enemies }
		shown[id].claims = cp
	end
end

local function onEnded(id: number, _position: Vector3?)
	local s = shown[id]
	if s then
		shown[id] = nil
		local item: Pooled = { part = s.part, trail = s.trail }
		if s.trail then
			-- Hidden now; back in the pool once the trail's particles have faded.
			s.part.Transparency = 1
			task.delay(TRAIL_LIFETIME, returnPart, s.kind, item)
		else
			returnPart(s.kind, item)
		end
	end
end

-- The server's shot bounced off a cube: follow it from there (carried forward to now).
local function onBounced(id: number, position: Vector3, velocity: Vector3, serverTime: number)
	local s = shown[id]
	if not s then
		return
	end
	local dt = math.clamp(workspace:GetServerTimeNow() - serverTime, 0, 0.5)
	s.vel = velocity - Vector3.new(0, s.gravity * dt, 0)
	s.pos = position + velocity * dt - Vector3.new(0, 0.5 * s.gravity * dt * dt, 0)
	s.part.Position = s.pos
end

local function onExplosion(position: Vector3, radius: number)
	local e = Instance.new("Explosion")
	e.Position = position
	e.BlastRadius = radius
	e.BlastPressure = 0 -- visual only; the server already applied the damage
	e.DestroyJointRadiusPercent = 0
	e.Parent = workspace
	Debris:AddItem(e, 2)
end

function ProjectileRenderer.Start()
	Remotes.Event("ProjectileSpawned").OnClientEvent:Connect(onSpawned)
	Remotes.Event("ProjectileEnded").OnClientEvent:Connect(onEnded)
	Remotes.Event("ProjectileBounced").OnClientEvent:Connect(onBounced)
	Remotes.Event("Explosion").OnClientEvent:Connect(onExplosion)

	RunService.RenderStepped:Connect(function(dt)
		local now = os.clock()
		for id, s in shown do
			if now - s.born > 12 then
				onEnded(id)
				continue
			end
			local vel = s.vel - Vector3.new(0, s.gravity * dt, 0)
			local move = (s.vel + vel) / 2 * dt
			if s.claims then
				-- Own shot: tell the server which cube it hit here (it checks the claim).
				local c = workspace:Spherecast(s.pos, HIT_RADIUS, move, s.claims)
				if c and not s.claimed[c.Instance] then
					s.claimed[c.Instance] = true
					claimEvent:FireServer(id, c.Instance)
				end
			end
			local hit = workspace:Raycast(s.pos, move, s.params)
			if hit then
				local n = hit.Normal
				local r = vel - 2 * vel:Dot(n) * n
				if s.bounciness < 1 then
					local normalPart = r:Dot(n) * n
					r = (r - normalPart) * (0.5 + 0.5 * s.bounciness) + normalPart * s.bounciness
				end
				s.vel = r
				s.pos = hit.Position + n * 0.05
			else
				s.pos += move
				s.vel = vel
			end
			s.part.CFrame = CFrame.lookAt(s.pos, s.pos + (if s.vel.Magnitude > 1e-3 then s.vel else Vector3.zAxis))
			if s.trail then
				s.owed += move.Magnitude * TRAIL_PER_STUD
				local n = math.min(math.floor(s.owed), TRAIL_MAX_PER_FRAME)
				if n > 0 then
					s.trail:Emit(n)
				end
				s.owed -= math.floor(s.owed)
			end
		end
	end)
end

return ProjectileRenderer
