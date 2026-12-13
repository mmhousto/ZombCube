--!strict
-- Server-side projectile simulation. Unity projectiles are physics spheres with a bouncy
-- material (bounciness 1) and gravity; here each one is stepped every frame with a raycast
-- from its last position, and its owner decides what a hit does through onHit.
-- Clients only draw them: they get ProjectileSpawned / ProjectileEnded and simulate the same arc.
--
-- Hitting moving cubes: players see the cubes slightly behind where the server has them, so a shot
-- that visibly hits can miss here. Two things make up for it: against Targets (the cubes) the
-- projectile is a sphere of TargetRadius rather than a line, and the shooter's client reports the
-- hits it sees (CombatService), which count when the cube was close to this projectile's actual
-- path (PathDistance) and are applied with ApplyHit.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)

export type HitResponse = "Bounce" | "Stop" | "Pierce"

export type Spec = {
	Origin: Vector3,
	Velocity: Vector3,
	Gravity: number,
	Lifetime: number,
	Kind: string, -- for client visuals: "Bullet", "Pellet", "Sniper", "Grenade", "Boss"
	Bounciness: number?, -- 1 = perfect bounce (default)
	Ignore: { Instance }?,
	HitCharacters: boolean?, -- player projectiles pass through players; the boss's hit them
	OnHit: ((result: RaycastResult, position: Vector3) -> HitResponse)?,
	OnExpire: ((position: Vector3) -> ())?,
	Owner: Player?, -- whose client may report hits for it
	Targets: Instance?, -- a folder whose parts are hit as a sphere of TargetRadius
	TargetRadius: number?,
}

type Live = {
	id: number,
	pos: Vector3,
	vel: Vector3,
	gravity: number,
	bounciness: number,
	dies: number,
	params: RaycastParams,
	onHit: ((RaycastResult, Vector3) -> HitResponse)?,
	onExpire: ((Vector3) -> ())?,
	pierced: { [Instance]: boolean },
	owner: Player?,
	targetParams: RaycastParams?,
	targets: Instance?,
	targetRadius: number,
	history: { { t: number, pos: Vector3 } }, -- recent positions, for checking reported hits
}

local HISTORY_SECONDS = 1.5

local Projectiles = {}

local live: { [number]: Live } = {}
local nextId = 0
local spawnedEvent: RemoteEvent
local endedEvent: RemoteEvent
local bouncedEvent: RemoteEvent

-- Folders whose parts projectiles never collide with (characters are added per projectile).
Projectiles.IgnoreFolders = {} :: { Instance }

local function finish(p: Live, position: Vector3)
	live[p.id] = nil
	endedEvent:FireAllClients(p.id, position)
end

function Projectiles.Spawn(spec: Spec): number
	nextId += 1
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = table.clone(Projectiles.IgnoreFolders)
	local ramps = workspace:FindFirstChild("CubeRamps") -- invisible, for the cubes only (MapService)
	if ramps then
		table.insert(ignore, ramps)
	end
	for _, inst in spec.Ignore or {} do
		table.insert(ignore, inst)
	end
	if not spec.HitCharacters then
		for _, plr in game:GetService("Players"):GetPlayers() do
			if plr.Character then
				table.insert(ignore, plr.Character)
			end
		end
	end
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = false

	local p: Live = {
		id = nextId,
		pos = spec.Origin,
		vel = spec.Velocity,
		gravity = spec.Gravity,
		bounciness = spec.Bounciness or 1,
		dies = os.clock() + spec.Lifetime,
		params = params,
		onHit = spec.OnHit,
		onExpire = spec.OnExpire,
		pierced = {},
		owner = spec.Owner,
		targetParams = nil,
		targets = spec.Targets,
		targetRadius = spec.TargetRadius or 0.5,
		history = { { t = os.clock(), pos = spec.Origin } },
	}
	if spec.Targets then
		local tp = RaycastParams.new()
		tp.FilterType = Enum.RaycastFilterType.Include
		tp.FilterDescendantsInstances = { spec.Targets }
		tp.RespectCanCollide = false
		p.targetParams = tp
	end
	live[p.id] = p
	spawnedEvent:FireAllClients(
		p.id,
		spec.Origin,
		spec.Velocity,
		spec.Kind,
		spec.Gravity,
		spec.Bounciness or 1,
		if spec.Owner then spec.Owner.UserId else 0
	)
	return p.id
end

function Projectiles.Remove(id: number)
	local p = live[id]
	if p then
		finish(p, p.pos)
	end
end

-- The projectile's owner, or nil if it isn't live.
function Projectiles.Owner(id: number): Player?
	local p = live[id]
	return p and p.owner
end

-- How close the projectile has come to `point` over the last HISTORY_SECONDS (studs), or nil if it
-- isn't live or has already gone through that part.
function Projectiles.PathDistance(id: number, point: Vector3, part: Instance): number?
	local p = live[id]
	if not p or p.pierced[part] then
		return nil
	end
	local best = (p.pos - point).Magnitude
	local points = p.history
	for i = 1, #points do
		local a = points[i].pos
		local b = if i < #points then points[i + 1].pos else p.pos
		local ab = b - a
		local t = if ab.Magnitude > 1e-6 then math.clamp((point - a):Dot(ab) / ab:Dot(ab), 0, 1) else 0
		best = math.min(best, (a + ab * t - point).Magnitude)
	end
	return best
end

-- offCube: the hit part is one of the Targets (checked before onHit, which may remove it).
local function respond(p: Live, response: HitResponse, instance: Instance, hitPos: Vector3, normal: Vector3, vel: Vector3, offCube: boolean): boolean
	if response == "Stop" then
		finish(p, hitPos)
		return true
	elseif response == "Pierce" then
		-- Keep flying through this object.
		p.pierced[instance] = true
		local list = p.params.FilterDescendantsInstances
		table.insert(list, instance)
		p.params.FilterDescendantsInstances = list
		p.pos = hitPos
		p.vel = vel
	else
		local reflected = vel - 2 * vel:Dot(normal) * normal
		if p.bounciness < 1 then
			-- Damp the part of the velocity along the normal.
			local normalPart = reflected:Dot(normal) * normal
			reflected = (reflected - normalPart) * (0.5 + 0.5 * p.bounciness) + normalPart * p.bounciness
		end
		p.vel = reflected
		p.pos = hitPos + normal * 0.05
		-- Off a cube: clients may no longer have that cube (the hit removed it before their copy of
		-- the shot got there), so tell them about the bounce. Walls they bounce off by themselves.
		if offCube then
			bouncedEvent:FireAllClients(p.id, p.pos, p.vel, workspace:GetServerTimeNow())
		end
	end
	return false
end

-- Applies a hit the shooter's client reported (already checked by the caller), as if the
-- projectile had struck `part` now. Returns false if the projectile isn't live.
function Projectiles.ApplyHit(id: number, part: BasePart): boolean
	local p = live[id]
	if not p or p.pierced[part] or not p.onHit then
		return false
	end
	local offCube = p.targets ~= nil and part:IsDescendantOf(p.targets)
	local response = p.onHit({ Instance = part, Position = p.pos, Normal = Vector3.yAxis } :: any, p.pos)
	if not live[p.id] then
		return true
	end
	-- Bounce off the face of the part nearest the projectile.
	local rel = part.CFrame:PointToObjectSpace(p.pos) / (part.Size / 2)
	local ax = Vector3.new(math.abs(rel.X), math.abs(rel.Y), math.abs(rel.Z))
	local localNormal = if ax.X >= ax.Y and ax.X >= ax.Z
		then Vector3.new(math.sign(rel.X), 0, 0)
		elseif ax.Y >= ax.Z then Vector3.new(0, math.sign(rel.Y), 0)
		else Vector3.new(0, 0, math.sign(rel.Z))
	local normal = part.CFrame:VectorToWorldSpace(localNormal)
	if normal.Magnitude < 0.5 then
		normal = -p.vel.Unit
	end
	if response ~= "Pierce" then
		p.pierced[part] = true -- one reported hit per part
	end
	respond(p, response, part, p.pos, normal, p.vel, offCube)
	return true
end

local function step(p: Live, dt: number)
	local remaining = dt
	-- A few sub-steps so a fast bounce off a wall continues in the same frame.
	for _ = 1, 4 do
		if remaining <= 0 then
			return
		end
		local vel = p.vel - Vector3.new(0, p.gravity * remaining, 0)
		local move = (p.vel + vel) / 2 * remaining
		local result = workspace:Raycast(p.pos, move, p.params)
		if p.targetParams then
			-- Against the cubes the projectile has a radius, so grazing shots count.
			local t = workspace:Spherecast(p.pos, p.targetRadius, move, p.targetParams)
			if t and not p.pierced[t.Instance] and (not result or (t.Position - p.pos).Magnitude < (result.Position - p.pos).Magnitude) then
				result = t
			end
		end
		if not result then
			p.pos += move
			p.vel = vel
			return
		end

		local fraction = (result.Position - p.pos).Magnitude / math.max(move.Magnitude, 1e-6)
		local hitPos = result.Position
		local offCube = p.targets ~= nil and result.Instance:IsDescendantOf(p.targets)
		local response: HitResponse = "Bounce"
		if p.onHit then
			response = p.onHit(result, hitPos)
		end
		if not live[p.id] then
			return -- removed by onHit
		end
		if respond(p, response, result.Instance, hitPos, result.Normal, vel, offCube) then
			return
		end
		remaining *= (1 - fraction)
	end
end

function Projectiles.Start()
	spawnedEvent = Remotes.Event("ProjectileSpawned")
	endedEvent = Remotes.Event("ProjectileEnded")
	bouncedEvent = Remotes.Event("ProjectileBounced")
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		for id, p in live do
			if now >= p.dies then
				live[id] = nil
				if p.onExpire then
					p.onExpire(p.pos)
				end
				endedEvent:FireAllClients(id, p.pos)
			else
				step(p, dt)
				if live[id] then
					table.insert(p.history, { t = now, pos = p.pos })
					while #p.history > 2 and now - p.history[1].t > HISTORY_SECONDS do
						table.remove(p.history, 1)
					end
				end
			end
		end
	end)
end

return Projectiles
