--!strict
-- Draws projectiles the server simulates: same arc and bounces, run locally for smoothness.
-- The server says when each one ends, so a local miss can't keep it alive.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")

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

type Shown = { part: BasePart, pos: Vector3, vel: Vector3, gravity: number, bounciness: number, params: RaycastParams, born: number }
local shown: { [number]: Shown } = {}

local function onSpawned(id: number, origin: Vector3, velocity: Vector3, kind: string, gravity: number, bounciness: number)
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
	p.Position = origin
	p.Parent = workspace.CurrentCamera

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
	shown[id] = { part = p, pos = origin, vel = velocity, gravity = gravity, bounciness = bounciness or 1, params = params, born = os.clock() }
end

local function onEnded(id: number, _position: Vector3?)
	local s = shown[id]
	if s then
		s.part:Destroy()
		shown[id] = nil
	end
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
			s.part.Position = s.pos
		end
	end)
end

return ProjectileRenderer
