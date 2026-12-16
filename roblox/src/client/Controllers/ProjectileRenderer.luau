--!strict
-- Draws projectiles the server simulates: same arc and bounces, run locally for smoothness.
-- The server says when each one ends, so a local miss can't keep it alive.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local UserInputService = game:GetService("UserInputService")

local AssetIds = require(ReplicatedStorage.Shared.AssetIds)
local Assets = require(ReplicatedStorage.Shared.Assets)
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
-- unit travelled, spread through a 0.5-unit sphere, living 1.5 s. Unity sizes and picks each
-- particle's flipbook frame from its own speed: it's born with a tenth of the shot's speed
-- (InheritVelocity), clamped back to 1 unit/s (ClampVelocity, dampen 0.47). So it starts big and
-- blue-white, then drops to small pink specks shrinking to nothing (SizeOverLifetime (1-t)^2).
-- Roblox can't drive size or frame by speed, so the same curves are worked out per launch speed:
-- the size as a NumberSequence, the frames baked over time into BulletTrail.png (8x8).
local TRAIL_PER_STUD = 15 / U(1)
local TRAIL_MAX_PER_FRAME = 5 -- spaced along the frame's path, so fast shots don't leave gaps
local TRAIL_LIFETIME = 1.5
local TRAIL_RADIUS = U(0.04) -- tight to the path, so the specks read as one line
local rng = Random.new()
local TRAIL_SIZE = 0.3 * 0.8 -- startSize (units), a little smaller than Unity's 0.3
-- BossProjectile.prefab uses the same Trail with startSize 1 and a 1.5-unit emission sphere.
local BOSS_TRAIL_SIZE = 1 * 0.8

-- A limit on trail particles alive at once (Unity had none): with many players firing, a full
-- trail on every shot is thousands of particles. Phones and tablets get fewer, and a thinner
-- trail to start with. As the count nears the limit, every trail thins out evenly; at the limit
-- no more are emitted until some fade.
local MOBILE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local TRAIL_BUDGET = if MOBILE then 250 else 700
local TRAIL_DENSITY = if MOBILE then 0.5 else 1 -- of Unity's particles per unit
if MOBILE then
	TRAIL_MAX_PER_FRAME = 3
end
local liveTrail = 0 -- particles emitted in the last TRAIL_LIFETIME seconds
local BOSS_TRAIL_RADIUS = U(1.5)
local INHERIT = 0.1 -- InheritVelocityModule multiplier
local START_SPEED = 1.1 -- startSpeed (backward, cone of 25 degrees)
local CLAMP = 1 -- ClampVelocityModule magnitude (units/s)
local DAMPEN = 0.47 -- fraction of the excess removed per 1/30 s
local SIZE_SPEED_MAX = 5 -- SizeBySpeed range 0..5: linear

-- A particle's speed (units/s) t seconds after it's born with speed v0.
local function particleSpeed(v0: number, t: number): number
	if v0 <= CLAMP then
		return v0
	end
	return CLAMP + (v0 - CLAMP) * (1 - DAMPEN) ^ (30 * t)
end

local SIZE_TIMES = { 0, 0.01, 0.02, 0.035, 0.05, 0.07, 0.1, 0.13, 0.17, 0.22, 0.3, 0.4, 0.55, 0.7, 0.85, 1 }
local sizeCache: { [number]: NumberSequence } = {}

-- Size over a particle's life for a shot moving at `shotSpeed` studs/s (cached per unit/s),
-- from a start size of `startSize` units.
local function trailSize(shotSpeed: number, startSize: number): NumberSequence
	local v0 = math.max(INHERIT * shotSpeed / U(1) - START_SPEED * math.cos(math.rad(12.5)), START_SPEED)
	local key = math.floor(v0) + startSize * 100000
	local cached = sizeCache[key]
	if cached then
		return cached
	end
	local points = {}
	for _, tau in SIZE_TIMES do
		local v = particleSpeed(math.floor(v0) + 0.5, tau * TRAIL_LIFETIME)
		local size = startSize * math.min(v / SIZE_SPEED_MAX, 1) * (1 - tau) ^ 2
		table.insert(points, NumberSequenceKeypoint.new(tau, U(size)))
	end
	local seq = NumberSequence.new(points)
	sizeCache[key] = seq
	return seq
end

local trailTexture: string? = AssetIds.Particles.Trail

-- Emits from an attachment on the shot, moved along the frame's path for each particle (an
-- attachment's emitter spawns where the attachment is when Emit runs).
local function addTrail(part: BasePart): ParticleEmitter
	local holder = Instance.new("Attachment")
	holder.Name = "Trail"
	holder.Parent = part

	local e = Instance.new("ParticleEmitter")
	e.Name = "Trail"
	e.Rate = 0 -- emitted by distance in the render loop
	e.Lifetime = NumberRange.new(TRAIL_LIFETIME)
	e.EmissionDirection = Enum.NormalId.Front -- forward: the inherited speed outweighs startSpeed
	e.SpreadAngle = Vector2.new(1, 1)
	e.Drag = 8 -- slows like the clamp: about 2 units travelled over the life, as in Unity
	e.LightEmission = 0.4
	e.LightInfluence = 0
	if trailTexture then
		e.Texture = trailTexture
		e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid8x8
		e.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	else
		-- Not uploaded yet: the whole sheet, held on its first (blue-white) frame.
		e.Texture = AssetIds.Particles.Fire
		e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2
		e.FlipbookMode = Enum.ParticleFlipbookMode.Loop
		e.FlipbookFramerate = NumberRange.new(0)
	end
	e.Parent = holder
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
	trailAt: Attachment?,
	model: Model?, -- grenades: the imported model, drawn in place of the ball
	spinAxis: Vector3,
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
type Pooled = { part: BasePart, trail: ParticleEmitter?, model: Model? }
local GRENADE_SPIN = 6 -- rad/s: a thrown grenade tumbles

local function holderOf(item: Pooled): Attachment?
	local t = item.trail
	return if t then (t.Parent :: any) else nil
end
local pools: { [string]: { Pooled } } = {}
local POOL_MAX = 40 -- per kind; beyond this spent parts are destroyed

local function takePart(kind: string): Pooled
	local pool = pools[kind]
	local item = pool and table.remove(pool)
	if item then
		if item.model then
			item.model.Parent = workspace.CurrentCamera
		else
			item.part.Transparency = 0
		end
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
	local model = if kind == "Grenade" then Assets.Grenade() else nil
	if model then
		p.Transparency = 1 -- the ball still carries the position; the model is what's seen
		model.Parent = workspace.CurrentCamera
	end
	return { part = p, trail = if kind == "Grenade" then nil else addTrail(p), model = model }
end

local function returnPart(kind: string, item: Pooled)
	local pool = pools[kind]
	if not pool then
		pool = {}
		pools[kind] = pool
	end
	if #pool >= POOL_MAX or not item.part.Parent then
		item.part:Destroy()
		if item.model then
			item.model:Destroy()
		end
		return
	end
	if item.model then
		item.model.Parent = nil
	end
	item.part.Transparency = 1
	table.insert(pool, item)
end

local function onSpawned(id: number, origin: Vector3, velocity: Vector3, kind: string, gravity: number, bounciness: number, ownerId: number?)
	local item = takePart(kind)
	local p = item.part
	p.Position = origin
	local trail = item.trail
	if trail then
		trail.Speed = NumberRange.new(INHERIT * velocity.Magnitude)
		trail.Size = trailSize(velocity.Magnitude, if kind == "Boss" then BOSS_TRAIL_SIZE else TRAIL_SIZE)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = { workspace.CurrentCamera }
	-- Same rules as the server: bullets and pellets bounce off cubes; sniper shots pierce them;
	-- grenades and boss shots ignore them. Only boss shots stop at players.
	local folders = { "Pickups", "CubeRamps" } -- CubeRamps: invisible stairs ramps for the cubes only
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
		trail = trail,
		trailAt = holderOf(item),
		model = item.model,
		spinAxis = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5).Unit,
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
		local item: Pooled = { part = s.part, trail = s.trail, model = s.model }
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
		local emitted = 0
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
			local from = s.pos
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
			local model = s.model
			if model then
				model:PivotTo(CFrame.new(s.pos) * CFrame.fromAxisAngle(s.spinAxis, (now - s.born) * GRENADE_SPIN))
			end
			local trail, holder = s.trail, s.trailAt
			if trail and holder then
				local path = s.pos - from
				-- Full density below half the budget, thinning to none at the budget.
				local room = math.clamp((TRAIL_BUDGET - liveTrail) / (TRAIL_BUDGET * 0.5), 0, 1)
				s.owed += path.Magnitude * TRAIL_PER_STUD * TRAIL_DENSITY * room
				local n = math.min(math.floor(s.owed), TRAIL_MAX_PER_FRAME, TRAIL_BUDGET - liveTrail)
				s.owed -= math.floor(s.owed)
				if n > 0 then
					liveTrail += n
					emitted += n
					-- Spread along the path like Unity's distance-rate emission, kept close to it.
					local facing = s.part.CFrame.Rotation
					for k = 1, n do
						local radius = if s.kind == "Boss" then BOSS_TRAIL_RADIUS else TRAIL_RADIUS
						local offset = rng:NextUnitVector() * (radius * rng:NextNumber() ^ (1 / 3))
						holder.WorldCFrame = facing + from + path * (k / n) + offset
						trail:Emit(1)
					end
					holder.CFrame = CFrame.identity
				end
			end
		end
		-- This frame's particles stop counting when they fade.
		if emitted > 0 then
			task.delay(TRAIL_LIFETIME, function()
				liveTrail -= emitted
			end)
		end
	end)
end

return ProjectileRenderer
