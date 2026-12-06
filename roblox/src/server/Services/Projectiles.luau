--!strict
-- Server-side projectile simulation. Unity projectiles are physics spheres with a bouncy
-- material (bounciness 1) and gravity; here each one is stepped every frame with a raycast
-- from its last position, and its owner decides what a hit does through onHit.
-- Clients only draw them: they get ProjectileSpawned / ProjectileEnded and simulate the same arc.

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
}

local Projectiles = {}

local live: { [number]: Live } = {}
local nextId = 0
local spawnedEvent: RemoteEvent
local endedEvent: RemoteEvent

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
	}
	live[p.id] = p
	spawnedEvent:FireAllClients(p.id, spec.Origin, spec.Velocity, spec.Kind, spec.Gravity, spec.Bounciness or 1)
	return p.id
end

function Projectiles.Remove(id: number)
	local p = live[id]
	if p then
		finish(p, p.pos)
	end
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
		if not result then
			p.pos += move
			p.vel = vel
			return
		end

		local fraction = (result.Position - p.pos).Magnitude / math.max(move.Magnitude, 1e-6)
		local hitPos = result.Position
		local response: HitResponse = "Bounce"
		if p.onHit then
			response = p.onHit(result, hitPos)
		end
		if not live[p.id] then
			return -- removed by onHit
		end
		if response == "Stop" then
			finish(p, hitPos)
			return
		elseif response == "Pierce" then
			-- Keep flying through this object.
			p.pierced[result.Instance] = true
			local list = p.params.FilterDescendantsInstances
			table.insert(list, result.Instance)
			p.params.FilterDescendantsInstances = list
			p.pos = hitPos
			p.vel = vel
		else
			local n = result.Normal
			local reflected = vel - 2 * vel:Dot(n) * n
			if p.bounciness < 1 then
				-- Damp the part of the velocity along the normal.
				local normalPart = reflected:Dot(n) * n
				reflected = (reflected - normalPart) * (0.5 + 0.5 * p.bounciness) + normalPart * p.bounciness
			end
			p.vel = reflected
			p.pos = hitPos + n * 0.05
		end
		remaining *= (1 - fraction)
	end
end

function Projectiles.Start()
	spawnedEvent = Remotes.Event("ProjectileSpawned")
	endedEvent = Remotes.Event("ProjectileEnded")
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
			end
		end
	end)
end

return Projectiles
