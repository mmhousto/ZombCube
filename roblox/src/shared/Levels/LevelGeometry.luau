--!strict
-- Port of Assets/Editor/Levels/LevelBuilderKit.cs (LevelGeometry): box-based level pieces.
-- All arguments are real-world metres, exactly as in the Unity builders. Metres become Unity
-- units with S (the 3.4-unit player stands in for a 1.8 m person) and Unity units become
-- studs with Config.ToWorld.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)

export type Surface = {
	Color: Color3,
	Material: Enum.Material,
	Transparency: number?,
	Glow: boolean?, -- emissive in Unity: rendered as Neon
	Texture: string?, -- an uploaded image (rbxassetid://...), tiled over every face
	Tile: { number }?, -- metres per texture repeat {u, v}: 1 / the Unity material's tiling
	TileUnits: { number }?, -- or Unity units per repeat {u, v} (imported levels)
	Repeats: { number }?, -- or repeats across each face {u, v} (Unity's built-in cube: UVs 0-1 per face)
	TextureColor: Color3?, -- tints the texture (Unity: the material colour times its base map)
}

export type Opening = { from: number, to: number, bottom: number, top: number }

export type Kind = "Floor" | "Wall" | "Prop"

local LevelGeometry = {}
LevelGeometry.__index = LevelGeometry

LevelGeometry.S = 3.4 / 1.8
LevelGeometry.Riser = 0.18
LevelGeometry.Tread = 0.3

export type Geometry = typeof(setmetatable(
	{} :: {
		surfaces: { [string]: Surface },
		wallTop: number,
		wallThickness: number,
		slabThickness: number,
		doorHeight: number,
		railHeight: number,
	},
	LevelGeometry
))

function LevelGeometry.new(surfaces: { [string]: Surface }, options: { [string]: number }?): Geometry
	local self = setmetatable({
		surfaces = surfaces,
		wallTop = 10,
		wallThickness = 0.4,
		slabThickness = 0.3,
		doorHeight = 2.6,
		railHeight = 1.1,
	}, LevelGeometry)
	if options then
		for k, v in options do
			(self :: any)[k] = v
		end
	end
	return self
end

-- Metres (Unity builder space) to a Roblox world position.
function LevelGeometry.World(x: number, y: number, z: number): Vector3
	local S = LevelGeometry.S
	return Config.ToWorld(x * S, y * S, z * S)
end

function LevelGeometry.Group(parent: Instance, name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	m.Parent = parent
	return m
end

function LevelGeometry.StairRun(rise: number): number
	return math.ceil(rise / LevelGeometry.Riser - 0.001) * LevelGeometry.Tread
end

function LevelGeometry.Door(self: Geometry, from: number, to: number, floor: number?): Opening
	local f = floor or 0
	return { from = from, to = to, bottom = f, top = f + self.doorHeight }
end

function LevelGeometry.Opening(from: number, to: number, bottom: number, top: number): Opening
	return { from = from, to = to, bottom = bottom, top = top }
end

function LevelGeometry.Box(
	self: Geometry,
	parent: Instance,
	name: string,
	x: number,
	z: number,
	width: number,
	depth: number,
	baseY: number,
	height: number,
	surface: string,
	kind: Kind
): Part
	local S, k = LevelGeometry.S, Config.WORLD_SCALE
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Size = Vector3.new(width * S * k, height * S * k, depth * S * k)
	part.Position = LevelGeometry.World(x, baseY + height / 2, z)

	local s = self.surfaces[surface]
	if s then
		LevelGeometry.ApplySurface(part, s)
	end
	-- Unity: props are not walkable for the enemy NavMesh; floors and walls are level structure.
	part:SetAttribute("LevelKind", kind)
	part.Parent = parent
	return part
end

-- Gives a part a level surface: colour, material, transparency and a tiled texture.
function LevelGeometry.ApplySurface(part: BasePart, s: Surface)
	local S, k = LevelGeometry.S, Config.WORLD_SCALE
	part.Color = s.Color
	part.Material = if s.Glow then Enum.Material.Neon else s.Material
	part.Transparency = s.Transparency or 0
	if s.Texture and not s.Glow then
		local tile = s.Tile or { 4, 4 }
		local studsU, studsV = tile[1] * S * k, tile[2] * S * k
		if s.TileUnits then
			studsU, studsV = Config.U(s.TileUnits[1]), Config.U(s.TileUnits[2])
		end
		local size = part.Size
		for _, face in Enum.NormalId:GetEnumItems() do
			local t = Instance.new("Texture")
			t.Texture = s.Texture
			t.Face = face
			t.StudsPerTileU = studsU
			t.StudsPerTileV = studsV
			if s.Repeats then
				-- The face's width and height: X/Z on top and bottom, Z/Y on the sides, X/Y front and back.
				local w, h = size.X, size.Y
				if face == Enum.NormalId.Top or face == Enum.NormalId.Bottom then
					h = size.Z
				elseif face == Enum.NormalId.Left or face == Enum.NormalId.Right then
					w = size.Z
				end
				t.StudsPerTileU = w / math.max(s.Repeats[1], 1e-3)
				t.StudsPerTileV = h / math.max(s.Repeats[2], 1e-3)
			end
			if s.TextureColor then
				t.Color3 = s.TextureColor
			end
			t.Parent = part
		end
	end
end

-- A floor slab whose top is at `level`.
function LevelGeometry.Slab(self: Geometry, parent: Instance, name: string, x: number, z: number, width: number, depth: number, level: number, surface: string)
	return self:Box(parent, name, x, z, width, depth, level - self.slabThickness, self.slabThickness, surface, "Floor")
end

-- A railing or parapet on a floor at `level`, along X (or Z) centred on (x, z).
function LevelGeometry.Rail(
	self: Geometry,
	parent: Instance,
	name: string,
	x: number,
	z: number,
	length: number,
	alongX: boolean,
	level: number,
	surface: string,
	thickness: number?
)
	local t = thickness or 0.3
	return self:Box(parent, name, x, z, if alongX then length else t, if alongX then t else length, level, self.railHeight, surface, "Wall")
end

-- A solid staircase from (x, z) on its bottom edge, climbing `rise` along `direction` (dx, dz).
function LevelGeometry.Stairs(
	self: Geometry,
	parent: Instance,
	name: string,
	x: number,
	z: number,
	width: number,
	dx: number,
	dz: number,
	baseY: number,
	rise: number,
	surface: string
)
	local group = LevelGeometry.Group(parent, name)
	local steps = math.ceil(rise / LevelGeometry.Riser - 0.001)
	local riser = rise / steps
	local alongZ = math.abs(dz) > math.abs(dx)
	local tread = LevelGeometry.Tread
	for i = 1, steps do
		local along = (i - 0.5) * tread
		local cx = if alongZ then x else x + math.sign(dx) * along
		local cz = if alongZ then z + math.sign(dz) * along else z
		self:Box(group, "Step " .. i, cx, cz, if alongZ then width else tread, if alongZ then tread else width, baseY, riser * i, surface, "Floor")
	end
end

function LevelGeometry.Wall(
	self: Geometry,
	parent: Instance,
	name: string,
	alongX: boolean,
	fixedCoord: number,
	a0: number,
	a1: number,
	baseY: number,
	top: number,
	surface: string,
	openings: { Opening }
)
	local group = LevelGeometry.Group(parent, name)
	local part = 0
	local function piece(from: number, to: number, bottom: number, height: number)
		if to - from < 0.01 or height < 0.01 then
			return
		end
		local mid = (from + to) / 2
		part += 1
		if alongX then
			self:Box(group, name .. " " .. part, mid, fixedCoord, to - from, self.wallThickness, bottom, height, surface, "Wall")
		else
			self:Box(group, name .. " " .. part, fixedCoord, mid, self.wallThickness, to - from, bottom, height, surface, "Wall")
		end
	end

	local sorted = table.clone(openings)
	table.sort(sorted, function(a, b)
		return a.from < b.from
	end)
	local cursor = a0
	for _, o in sorted do
		piece(cursor, o.from, baseY, top - baseY)
		piece(o.from, o.to, baseY, o.bottom - baseY)
		piece(o.from, o.to, o.top, top - o.top)
		cursor = o.to
	end
	piece(cursor, a1, baseY, top - baseY)
end

function LevelGeometry.WallX(self: Geometry, parent: Instance, name: string, z: number, x0: number, x1: number, baseY: number, surface: string, ...: Opening)
	self:Wall(parent, name, true, z, x0, x1, baseY, self.wallTop, surface, { ... })
end

function LevelGeometry.WallZ(self: Geometry, parent: Instance, name: string, x: number, z0: number, z1: number, baseY: number, surface: string, ...: Opening)
	self:Wall(parent, name, false, x, z0, z1, baseY, self.wallTop, surface, { ... })
end

-- A point light at a position in metres (Unity Light: range in metres, intensity ~0-10).
function LevelGeometry.PointLight(parent: Instance, name: string, x: number, y: number, z: number, color: Color3, range: number, intensity: number)
	local anchor = Instance.new("Part")
	anchor.Name = name
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one
	anchor.Position = LevelGeometry.World(x, y, z)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = math.min(60, range * LevelGeometry.S * Config.WORLD_SCALE)
	light.Brightness = intensity / 4
	light.Shadows = false
	light.Parent = anchor
	anchor.Parent = parent
	return anchor
end

return LevelGeometry
