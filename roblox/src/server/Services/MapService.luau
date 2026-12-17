--!strict
-- Builds the current level in workspace.Map and lifts its roof while a boss is alive (BossRoof.cs).

local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Levels = require(ReplicatedStorage.Shared.Levels)
local GameState = require(script.Parent.GameState)

local MapService = {}

-- No bloom: it made the glowing (Neon) finishes flare and fade as Roblox's automatic graphics
-- quality changed, and was hard to look at. Any bloom in Lighting (a place template's) is turned
-- off, and one at zero intensity takes the place of Roblox's built-in Neon glow.
local function noBloom()
	for _, child in Lighting:GetChildren() do
		if child:IsA("BloomEffect") and child.Name ~= "NoBloom" then
			child.Enabled = false
		end
	end
	local bloom = Lighting:FindFirstChild("NoBloom")
	if not (bloom and bloom:IsA("BloomEffect")) then
		bloom = Instance.new("BloomEffect")
		bloom.Name = "NoBloom"
		bloom.Parent = Lighting
	end
	local b = bloom :: BloomEffect
	b.Enabled = true
	b.Intensity = 0
	b.Size = 0
	b.Threshold = 4
end

local LIFT_HEIGHT = 60 -- BossRoof.LiftHeight (world units)
local LIFT_SECONDS = 2.5 -- BossRoof.LiftSeconds

local current: Levels.Level? = nil
local roofParts: { { part: BasePart, rest: CFrame } } = {}
local roofSet: { [Instance]: boolean } = {}
local roofLift = 0 -- studs the roof is lifted by while a boss is alive (liftHeight)

-- Level models left in Workspace (the 3D Importer puts imports there) are unanchored, so they fall
-- and pile up under the real map. The game loads levels from ServerStorage, so take them out of
-- this play session, and anchor anything else loose in Workspace. Runs once, before anyone spawns.
local cleaned = false
function MapService.CleanWorkspace()
	if cleaned then
		return
	end
	cleaned = true
	for _, child in workspace:GetChildren() do
		local lower = string.lower(child.Name)
		local isLevel = string.find(lower, "arena", 1, true)
			or string.find(lower, "spaceship", 1, true)
			or string.find(lower, "theat", 1, true)
		if isLevel and (child:IsA("Model") or child:IsA("Folder") or child:IsA("BasePart")) then
			warn(`Removed Workspace.{child.Name} for this session: levels are loaded from ServerStorage. Delete it from Workspace in Studio.`)
			child:Destroy()
		end
	end
	local loose = {}
	for _, d in workspace:GetDescendants() do
		if d:IsA("BasePart") and not d.Anchored and not d:IsDescendantOf(workspace.Terrain) then
			d.Anchored = true
			table.insert(loose, d:GetFullName())
		end
	end
	if #loose > 0 then
		warn(`Anchored {#loose} loose parts in Workspace, e.g. {table.concat(loose, ", ", 1, math.min(5, #loose))}`)
	end
end

-- The minimap's shapes for clients: the Unity minimap squares of an imported level (Imported.Place),
-- or else the footprints of the level's solid parts taller than a step. Each is
-- { x, z, width, depth, yawDegrees, "rrggbb" }, the colour being the one the level shows there in
-- game (a textured part's tint, as LevelGeometry.ApplySurface sets it, else its colour). A
-- StringValue in ReplicatedStorage, so every client has the whole map whatever streams in.
local MAX_SHAPES = 1500
local DEFAULT_SHAPE_COLOR = "cdd2dc"

local function round1(n: number): number
	return math.floor(n * 10 + 0.5) / 10
end

local function isCeiling(d: Instance): boolean
	return string.sub(d.Name, -8) == " Ceiling" or string.sub(d.Name, -5) == " Roof" or d:GetAttribute("RoofPart") ~= nil
end

-- The colour a part shows in game.
local function shownColor(p: BasePart): Color3
	for _, child in p:GetChildren() do
		if child:IsA("Texture") and child.Color3 ~= Color3.new(1, 1, 1) then
			return child.Color3
		end
	end
	return p.Color
end

-- Props that are round seen from above (by the name Unity gave the mesh: "Pipe", "Pipe__1_", ...).
local ROUND_NAMES = { Torus = true, Pipe = true, Icosphere = true, Sphere = true, Cone = true, Cylinder = true, Barrel = true }

-- Whether a part's footprint is a circle: a ball or cylinder part, or a round prop, about as wide
-- as it is deep (a torus standing on its edge is a bar from above).
local function isRound(p: BasePart, w: number, d: number): boolean
	if w <= 0 or d <= 0 or math.max(w, d) / math.min(w, d) > 1.25 then
		return false
	end
	if p:IsA("Part") and (p.Shape == Enum.PartType.Ball or p.Shape == Enum.PartType.Cylinder) then
		return true
	end
	return ROUND_NAMES[string.match(p.Name, "^%a+") or ""] == true
end

type Footprint = { part: BasePart, minX: number, maxX: number, minZ: number, maxZ: number, area: number }

-- Every visible part's footprint on the ground (its world bounds in X and Z).
local function footprints(root: Instance): { Footprint }
	local out = {}
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 0.9 and not isCeiling(d) then
			local cf, half = d.CFrame, d.Size / 2
			local ex = math.abs(cf.RightVector.X) * half.X + math.abs(cf.UpVector.X) * half.Y + math.abs(cf.LookVector.X) * half.Z
			local ez = math.abs(cf.RightVector.Z) * half.X + math.abs(cf.UpVector.Z) * half.Y + math.abs(cf.LookVector.Z) * half.Z
			table.insert(out, { part = d, minX = cf.X - ex, maxX = cf.X + ex, minZ = cf.Z - ez, maxZ = cf.Z + ez, area = 4 * ex * ez })
		end
	end
	return out
end

-- The part a minimap square stands for: the one under its middle whose footprint is closest to its size.
local function partFor(shape: { any }, parts: { Footprint }): Footprint?
	local x, z, area = shape[1], shape[2], shape[3] * shape[4]
	local best, bestScore = nil, math.huge
	for _, f in parts do
		if x >= f.minX and x <= f.maxX and z >= f.minZ and z <= f.maxZ then
			local score = math.abs(math.log((f.area + 1) / (area + 1)))
			if score < bestScore then
				best, bestScore = f, score
			end
		end
	end
	return best
end

-- Whether a point is on a minimap square { x, z, width, depth, yawDegrees } (with a margin).
local function onShape(shape: { any }, x: number, z: number, margin: number): boolean
	local yaw = math.rad(shape[5])
	local dx, dz = x - shape[1], z - shape[2]
	local lx = dx * math.cos(yaw) - dz * math.sin(yaw)
	local lz = dx * math.sin(yaw) + dz * math.cos(yaw)
	return math.abs(lx) <= shape[3] / 2 + margin and math.abs(lz) <= shape[4] / 2 + margin
end

-- Unity left some things without a minimap square (the Arena's stairs, and the arch, cone and ring
-- by its spawn). Adds the footprint of each solid part standing on the floor that no square covers:
-- not doors (the gap in the wall shows the doorway), nothing floating (door lintels), nothing huge.
local FILL_MAX_SIDE = Config.U(60)
local FILL_MIN_HEIGHT = Config.U(0.5)
local function fillUncovered(parts: { Footprint }, shapes: { { any } })
	local floor, floorArea = -math.huge, 0
	for _, f in parts do
		if f.area > floorArea then
			floor, floorArea = f.part.Position.Y + f.part.Size.Y / 2, f.area
		end
	end
	local icons = table.clone(shapes)
	for _, f in parts do
		local p = f.part
		local cf, half = p.CFrame, p.Size / 2
		local ey = math.abs(cf.RightVector.Y) * half.X + math.abs(cf.UpVector.Y) * half.Y + math.abs(cf.LookVector.Y) * half.Z
		local w, d = f.maxX - f.minX, f.maxZ - f.minZ
		local fits = p.CanCollide and w <= FILL_MAX_SIDE and d <= FILL_MAX_SIDE and 2 * ey >= FILL_MIN_HEIGHT
		local grounded = cf.Y - ey <= floor + Config.U(3)
		if fits and grounded and string.sub(p.Name, 1, 4) ~= "Door" and #shapes < MAX_SHAPES then
			local covered = false
			for _, icon in icons do
				if onShape(icon, cf.X, cf.Z, Config.U(0.5)) then
					covered = true
					break
				end
			end
			if not covered then
				local color = shownColor(p):ToHex()
				if isRound(p, w, d) then
					-- A circle (7th value 1) as wide as the footprint.
					local size = round1(math.max(w, d))
					table.insert(shapes, { round1(cf.X), round1(cf.Z), size, size, 0, color, 1 })
				elseif math.abs(cf.UpVector.Y) > 0.9 then
					local _, yaw = cf:ToOrientation()
					table.insert(shapes, { round1(cf.X), round1(cf.Z), round1(p.Size.X), round1(p.Size.Z), round1(math.deg(yaw)), color })
				else
					table.insert(shapes, { round1(cf.X), round1(cf.Z), round1(w), round1(d), 0, color })
				end
			end
		end
	end
end

local function publishMinimap(root: Instance)
	local shapes = {}
	local json = root:GetAttribute("MinimapShapes")
	local ok, decoded = pcall(function()
		return if type(json) == "string" then HttpService:JSONDecode(json) else nil
	end)
	if ok and type(decoded) == "table" and #decoded > 0 then
		local parts = footprints(root)
		for _, shape in decoded do
			if #shapes < MAX_SHAPES then
				local f = partFor(shape, parts)
				local color = if f then shownColor(f.part):ToHex() else DEFAULT_SHAPE_COLOR
				-- Unity's square icon over a round prop: drawn as a circle.
				local round = f ~= nil and isRound(f.part, f.maxX - f.minX, f.maxZ - f.minZ)
				table.insert(shapes, { shape[1], shape[2], shape[3], shape[4], shape[5], color, if round then 1 else 0 })
			end
		end
		fillUncovered(parts, shapes)
	else
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") and d.Transparency < 0.9 and d.Size.Y >= Config.U(1.5) and not isCeiling(d) and #shapes < MAX_SHAPES then
				local cf, size = d.CFrame, d.Size
				local _, yaw = cf:ToOrientation()
				if math.abs(cf.UpVector.Y) > 0.9 then
					table.insert(shapes, { round1(cf.X), round1(cf.Z), round1(size.X), round1(size.Z), round1(math.deg(yaw)), shownColor(d):ToHex() })
				end
			end
		end
	end
	local value = ReplicatedStorage:FindFirstChild("MinimapShapes")
	if not value then
		value = Instance.new("StringValue")
		value.Name = "MinimapShapes"
		value.Parent = ReplicatedStorage
	end
	(value :: StringValue).Value = HttpService:JSONEncode(shapes)
end

-- Parts the cubes go through but players don't: doors (Arena's "Door", "Door__3_", Spaceship's
-- "Hangar Door", Theatre's "Fire Door East", "Entrance Doors", ...; not their frames or floor
-- stripes), the Theatre's seat rows (cubes wedged between them: they walk over a thinner
-- stand-in for the seats instead, see addSeatCollider) and its Stage Lip trim (cubes caught on it
-- coming off the stage). They join the Doors collision group, which doesn't collide
-- with Enemies (EnemyService's raycasts use that group too, so cubes see through them), and
-- routes may pass through them.
local function isDoor(p: BasePart): boolean
	local name = string.lower(p.Name)
	if string.find(name, "%f[%a]seat") or string.find(name, "%f[%a]lip%f[%A]") or string.sub(name, -4) == " lip" then
		return true -- "Seats Row 1 West Back", "... Seat", "... Arm Ends", "Stage Lip"
	end
	return string.find(name, "%f[%a]door") ~= nil -- "Fire Door", "Door__3_"; not "Indoor"
		and string.find(name, "frame", 1, true) == nil
		and string.find(name, "stripe", 1, true) == nil
end

-- Cube-only colliders live in Workspace.CubeRamps (collision group CubeRamps): stairs ramps and
-- seat rows (addSeatCollider).
-- Stairs are a smooth ramp for the cubes: an invisible slab over each staircase, laid on the
-- steps' edges and run down to the floor in front, that only cubes collide with (collision group
-- CubeRamps). Players walk the steps as before, and shots pass through (Projectiles and the
-- client renderer ignore Workspace.CubeRamps). Staircases are found from the parts named "Step"
-- ("Step 1_2", ...) or "Stairs" (not rails): touching parts form one staircase, and its slope
-- comes from a plane fitted to its surface.
local RAMP_THICKNESS = 1 -- Unity units
local rampFolder: Folder? = nil

local function isStep(p: BasePart): boolean
	local name = p.Name
	return (string.match(name, "^Step%f[%W]") ~= nil or string.find(name, "Stairs", 1, true) ~= nil)
		and string.find(name, "Rail", 1, true) == nil
end

local function worldBounds(p: BasePart): (Vector3, Vector3)
	local cf, half = p.CFrame, p.Size / 2
	local e = Vector3.new(
		math.abs(cf.RightVector.X) * half.X + math.abs(cf.UpVector.X) * half.Y + math.abs(cf.LookVector.X) * half.Z,
		math.abs(cf.RightVector.Y) * half.X + math.abs(cf.UpVector.Y) * half.Y + math.abs(cf.LookVector.Y) * half.Z,
		math.abs(cf.RightVector.Z) * half.X + math.abs(cf.UpVector.Z) * half.Y + math.abs(cf.LookVector.Z) * half.Z
	)
	return cf.Position - e, cf.Position + e
end

-- Groups touching step parts into staircases.
local function staircases(root: Instance): { { BasePart } }
	local steps: { BasePart } = {}
	local lo: { Vector3 } = {}
	local hi: { Vector3 } = {}
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and d.CanCollide and isStep(d) then
			table.insert(steps, d)
			local a, b = worldBounds(d)
			table.insert(lo, a)
			table.insert(hi, b)
		end
	end
	local parent: { number } = {}
	for i = 1, #steps do
		parent[i] = i
	end
	local function find(i: number): number
		while parent[i] ~= i do
			parent[i] = parent[parent[i]]
			i = parent[i]
		end
		return i
	end
	local gap = Config.U(0.3)
	for i = 1, #steps do
		for j = i + 1, #steps do
			local a1, b1, a2, b2 = lo[i], hi[i], lo[j], hi[j]
			if a1.X <= b2.X + gap and a2.X <= b1.X + gap and a1.Y <= b2.Y + gap and a2.Y <= b1.Y + gap
				and a1.Z <= b2.Z + gap and a2.Z <= b1.Z + gap then
				parent[find(i)] = find(j)
			end
		end
	end
	local byRoot: { [number]: { BasePart } } = {}
	for i, p in steps do
		local r = find(i)
		byRoot[r] = byRoot[r] or {}
		table.insert(byRoot[r], p)
	end
	local out = {}
	for _, list in byRoot do
		table.insert(out, list)
	end
	return out
end

local function addRamp(root: Instance, stairs: { BasePart }, folder: Folder)
	local minV, maxV = Vector3.one * math.huge, -Vector3.one * math.huge
	for _, p in stairs do
		local a, b = worldBounds(p)
		minV, maxV = minV:Min(a), maxV:Max(b)
	end
	-- Sample the staircase's surface from above.
	local only = RaycastParams.new()
	only.FilterType = Enum.RaycastFilterType.Include
	only.FilterDescendantsInstances = stairs
	local spacing = Config.U(0.25)
	local nx = math.clamp(math.floor((maxV.X - minV.X) / spacing), 2, 32)
	local nz = math.clamp(math.floor((maxV.Z - minV.Z) / spacing), 2, 32)
	local samples: { Vector3 } = {}
	for i = 0, nx do
		for j = 0, nz do
			local x = minV.X + (maxV.X - minV.X) * (0.02 + 0.96 * i / nx)
			local z = minV.Z + (maxV.Z - minV.Z) * (0.02 + 0.96 * j / nz)
			local hit = workspace:Raycast(Vector3.new(x, maxV.Y + 1, z), Vector3.new(0, -(maxV.Y - minV.Y + 2), 0), only)
			if hit and hit.Normal.Y > 0.7 then
				table.insert(samples, hit.Position)
			end
		end
	end
	if #samples < 6 then
		return
	end
	-- Least-squares plane y = my + b (x - mx) + c (z - mz).
	local mx, my, mz = 0, 0, 0
	for _, s in samples do
		mx += s.X
		my += s.Y
		mz += s.Z
	end
	mx, my, mz = mx / #samples, my / #samples, mz / #samples
	local sxx, szz, sxz, sxy, szy = 0, 0, 0, 0, 0
	for _, s in samples do
		local x, y, z = s.X - mx, s.Y - my, s.Z - mz
		sxx += x * x
		szz += z * z
		sxz += x * z
		sxy += x * y
		szy += z * y
	end
	local det = sxx * szz - sxz * sxz
	if math.abs(det) < 1e-6 then
		return
	end
	local b = (szz * sxy - sxz * szy) / det
	local c = (sxx * szy - sxz * sxy) / det
	local k = math.sqrt(b * b + c * c) -- rise per stud
	if k < 0.15 or k > 1.5 then
		return -- flat (a landing) or a wall, not a flight of steps
	end
	local u = Vector3.new(b, 0, c) / k -- uphill
	local w = Vector3.new(-u.Z, 0, u.X)
	-- Lift the plane onto the steps' edges, and find the flight's extent along and across it.
	local lift = 0
	local sMin, sMax, tMin, tMax, top = math.huge, -math.huge, math.huge, -math.huge, -math.huge
	for _, s in samples do
		local x, z = s.X - mx, s.Z - mz
		lift = math.max(lift, s.Y - (my + b * x + c * z))
		local along, across = x * u.X + z * u.Z, x * w.X + z * w.Z
		sMin, sMax = math.min(sMin, along), math.max(sMax, along)
		tMin, tMax = math.min(tMin, across), math.max(tMax, across)
		top = math.max(top, s.Y)
	end
	local y0 = my + lift
	local function at(along: number, across: number): Vector3
		return Vector3.new(mx, 0, mz) + u * along + w * across + Vector3.new(0, y0 + k * along, 0)
	end
	-- The floor in front of the flight (not the steps themselves).
	local floorParams = RaycastParams.new()
	floorParams.FilterType = Enum.RaycastFilterType.Include
	floorParams.FilterDescendantsInstances = { root }
	floorParams.RespectCanCollide = true
	local front = at(sMin, (tMin + tMax) / 2) - u * Config.U(0.5)
	local origin = Vector3.new(front.X, maxV.Y + 1, front.Z)
	local floorY = minV.Y
	for _ = 1, 8 do
		local hit = workspace:Raycast(origin, Vector3.new(0, -(maxV.Y - minV.Y) - Config.U(10), 0), floorParams)
		if not hit then
			break
		end
		if not table.find(stairs, hit.Instance :: BasePart) then
			floorY = hit.Position.Y
			break
		end
		origin = hit.Position - Vector3.new(0, 0.05, 0)
	end
	local sLow = (floorY - y0) / k
	local sHigh = math.min(sMax, (top - y0) / k)
	if sHigh - sLow < Config.U(1) then
		return
	end
	local mid = (tMin + tMax) / 2
	local low, high = at(sLow, mid), at(sHigh, mid)
	local thickness = Config.U(RAMP_THICKNESS)
	local ramp = Instance.new("Part")
	ramp.Name = "Cube Ramp"
	ramp.Anchored = true
	ramp.CanTouch = false
	ramp.Transparency = 1
	ramp.CastShadow = false
	ramp.CollisionGroup = "CubeRamps"
	ramp.Size = Vector3.new(tMax - tMin, thickness, (high - low).Magnitude)
	-- Up the slope, its top face on the line along the steps' edges.
	ramp.CFrame = CFrame.lookAt((low + high) / 2, high) * CFrame.new(0, -thickness / 2, 0)
	ramp.Parent = folder
end

-- A seat row's bottom ("Seats Row 1 West Seat", "Circle Seats 2 East Seat") for the cubes: a
-- cube-only box as tall as the seat cushion but only SEAT_DEPTH of its depth, centred on it.
-- Cubes step up onto it and walk over the rows, and have more room between them. The real seat,
-- armrests and backrest are passable for cubes (isDoor); players collide with them as before.
local SEAT_DEPTH = 0.6

local function isSeatBottom(p: BasePart): boolean
	local name = string.lower(p.Name)
	return string.find(name, "%f[%a]seat") ~= nil and string.sub(name, -5) == " seat"
end

local function addSeatCollider(seat: BasePart, folder: Folder)
	local size = seat.Size
	-- A row is long and shallow: its depth is the shorter of its flat sides.
	local shrunk = if size.X >= size.Z
		then Vector3.new(size.X, size.Y, size.Z * SEAT_DEPTH)
		else Vector3.new(size.X * SEAT_DEPTH, size.Y, size.Z)
	local box = Instance.new("Part")
	box.Name = "Cube Seat"
	box.Anchored = true
	box.CanTouch = false
	box.Transparency = 1
	box.CastShadow = false
	box.CollisionGroup = "CubeRamps"
	box.Size = shrunk
	box.CFrame = seat.CFrame
	box.Parent = folder
end

local function buildRamps(root: Instance)
	if not PhysicsService:IsCollisionGroupRegistered("CubeRamps") then
		PhysicsService:RegisterCollisionGroup("CubeRamps")
	end
	for _, g in PhysicsService:GetRegisteredCollisionGroups() do
		if g.name ~= "Enemies" then
			PhysicsService:CollisionGroupSetCollidable("CubeRamps", g.name, false)
		end
	end
	PhysicsService:CollisionGroupSetCollidable("CubeRamps", "Enemies", true)
	local folder = rampFolder
	if not folder or not folder.Parent then
		local f = Instance.new("Folder")
		f.Name = "CubeRamps"
		f.Parent = workspace
		folder = f
		rampFolder = f
	end
	(folder :: Folder):ClearAllChildren()
	for _, stairs in staircases(root) do
		addRamp(root, stairs, folder :: Folder)
	end
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and isSeatBottom(d) then
			addSeatCollider(d, folder :: Folder)
		end
	end
end

local function openDoorsToCubes(root: Instance)
	for _, group in { "Doors", "Enemies" } do
		if not PhysicsService:IsCollisionGroupRegistered(group) then
			PhysicsService:RegisterCollisionGroup(group)
		end
	end
	PhysicsService:CollisionGroupSetCollidable("Doors", "Enemies", false)
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and isDoor(d) then
			d.CollisionGroup = "Doors"
			if not d:FindFirstChildOfClass("PathfindingModifier") then
				local modifier = Instance.new("PathfindingModifier")
				modifier.PassThrough = true
				modifier.Parent = d
			end
		end
	end
end

function MapService.Load(levelId: string): Levels.Level
	local level = Levels.Get(levelId) or Levels.List[1]
	local old = workspace:FindFirstChild("Map")
	if old then
		old:Destroy()
	end
	MapService.CleanWorkspace()
	local root = Instance.new("Model")
	root.Name = "Map"
	level.Build(root)
	openDoorsToCubes(root)
	publishMinimap(root)
	root.Parent = workspace -- the ramps are found by raycasting the steps
	buildRamps(root)
	GameState.MapRoot = root
	GameState.LevelId = level.Id
	GameState.SetGlobal("Level", level.DisplayName)

	Lighting.Ambient = level.Lighting.Ambient
	Lighting.OutdoorAmbient = level.Lighting.Ambient
	Lighting.Brightness = level.Lighting.Brightness
	Lighting.ClockTime = level.Lighting.ClockTime
	noBloom()

	table.clear(roofParts)
	table.clear(roofSet)
	current = level
	return level
end

function MapService.Current(): Levels.Level?
	return current
end

local function toWorld(list: { { number } }): { Vector3 }
	local out = {}
	for _, p in list do
		table.insert(out, Config.ToWorld(p[1], p[2], p[3]))
	end
	return out
end

function MapService.PlayerSpawns(): { Vector3 }
	return toWorld(if current then current.PlayerSpawns else {})
end

function MapService.EnemySpawns(): { Vector3 }
	return toWorld(if current then current.EnemySpawns else {})
end

function MapService.BossSpawns(): { Vector3 }
	if current and #current.BossSpawns > 0 then
		return toWorld(current.BossSpawns)
	end
	return MapService.EnemySpawns()
end

-- Ceilings ("* Ceiling" / "* Roof", also in imported maps, with their "Light *" / "Point Light *" siblings) and parts with the
-- RoofPart attribute lift away while a boss is alive, then come back.
local function collectRoof()
	table.clear(roofParts)
	local root = GameState.MapRoot
	if not root then
		return
	end
	local found: { [BasePart]: boolean } = {}
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			if string.sub(d.Name, -8) == " Ceiling" or string.sub(d.Name, -5) == " Roof" then
				found[d] = true
				for _, sibling in (d.Parent :: Instance):GetChildren() do
					if sibling:IsA("BasePart") and (string.sub(sibling.Name, 1, 6) == "Light " or string.sub(sibling.Name, 1, 12) == "Point Light ") then
						found[sibling] = true
					end
				end
			elseif d:GetAttribute("RoofPart") then
				found[d] = true
			end
		end
	end
	table.clear(roofSet)
	for p in found do
		table.insert(roofParts, { part = p, rest = p.CFrame })
		roofSet[p] = true
	end
end

-- Whether a part is one of the roof parts lifted for the boss.
function MapService.IsRoof(part: Instance): boolean
	return roofSet[part] == true
end

-- The parts LiftRoof moves, with their resting CFrames (for the boss smoke test).
function MapService.RoofParts(): { { part: BasePart, rest: CFrame } }
	return table.clone(roofParts)
end

-- How far the roof lifts: Unity's 60 units, or more where that wouldn't clear the hovering boss
-- (the Spaceship's ceilings are higher off its decks than the boss's 60-unit clearance assumes).
-- Every roof part's bottom ends above the top of a boss hovering over the floor beneath it.
local function liftHeight(): number
	local lift = Config.U(LIFT_HEIGHT)
	local root = GameState.MapRoot
	if not root then
		return lift
	end
	local bossTop = Config.U(Config.Boss.HoverHeight) + Config.U(Config.Enemies.BossCube.Size) / 2 + Config.U(2)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { root }
	params.RespectCanCollide = true
	for _, r in roofParts do
		local part = r.part
		local cf, half = part.CFrame, part.Size / 2
		local ey = math.abs(cf.RightVector.Y) * half.X + math.abs(cf.UpVector.Y) * half.Y + math.abs(cf.LookVector.Y) * half.Z
		local bottom = cf.Y - ey
		-- The floor under it, skipping the rest of the roof.
		local origin = Vector3.new(cf.X, bottom - 0.05, cf.Z)
		for _ = 1, 8 do
			local hit = workspace:Raycast(origin, Vector3.new(0, -Config.U(300), 0), params)
			if not hit then
				break
			end
			if not roofSet[hit.Instance] then
				lift = math.max(lift, hit.Position.Y + bossTop - bottom)
				break
			end
			origin = hit.Position - Vector3.new(0, 0.05, 0)
		end
	end
	return lift
end

function MapService.LiftRoof(off: boolean)
	if off then
		collectRoof()
		roofLift = liftHeight()
	end
	local info = TweenInfo.new(LIFT_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	local lift = roofLift
	for _, r in roofParts do
		local goal = if off then r.rest + Vector3.new(0, lift, 0) else r.rest
		if not off then
			r.part.CanCollide = true
		end
		local tween = TweenService:Create(r.part, info, { CFrame = goal })
		tween:Play()
		if off then
			tween.Completed:Once(function()
				r.part.CanCollide = false
			end)
		end
	end
end

return MapService
