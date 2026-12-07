--!strict
-- Port of Assets/Editor/Levels/MovieTheatreLevelBuilder.cs: the abandoned picture palace, box for box.
-- Coordinates are real-world metres: x across, z from the entrance (south) to the stage (north), y up.
-- The theatre has no roof (like the Unity level), so it is lit by the sky.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LevelGeometry = require(ReplicatedStorage.Shared.Levels.LevelGeometry)

type Geometry = LevelGeometry.Geometry

local S = LevelGeometry.S
local WallTop = 10
local BalconyLevel = 4 -- lobby balcony and upper circle floor
local StageLevel = 1.2 -- stage and backstage floor
local GalleryLevel = 5.2 -- dressing-room gallery floor
local SlabThickness = 0.3
local RailHeight = 1.1
local Riser = LevelGeometry.Riser
local StairRun = LevelGeometry.StairRun

-- Materials/Levels/MovieTheatre/*.mat: flat base colours (no textures), so these match exactly.
local Surfaces: { [string]: LevelGeometry.Surface } = {
	carpet = { Color = Color3.new(0.42, 0.04, 0.06), Material = Enum.Material.Carpet },
	curtain = { Color = Color3.new(0.35, 0.02, 0.05), Material = Enum.Material.Fabric },
	debris = { Color = Color3.new(0.27, 0.24, 0.22), Material = Enum.Material.Slate },
	floor = { Color = Color3.new(0.38, 0.24, 0.13), Material = Enum.Material.WoodPlanks },
	marble = { Color = Color3.new(0.78, 0.74, 0.68), Material = Enum.Material.Marble },
	plaster = { Color = Color3.new(0.55, 0.46, 0.4), Material = Enum.Material.Plaster },
	screen = { Color = Color3.new(0.92, 0.92, 0.88), Material = Enum.Material.SmoothPlastic },
	seat = { Color = Color3.new(0.55, 0.05, 0.09), Material = Enum.Material.Fabric },
	stage = { Color = Color3.new(0.28, 0.16, 0.08), Material = Enum.Material.WoodPlanks },
	trim = { Color = Color3.new(0.85, 0.65, 0.2), Material = Enum.Material.Metal },
	wall = { Color = Color3.new(0.2, 0.17, 0.18), Material = Enum.Material.Brick },
	wood = { Color = Color3.new(0.2, 0.11, 0.06), Material = Enum.Material.Wood },
}

local function m(x: number, y: number, z: number): { number }
	return { x * S, y * S, z * S } -- metres to Unity units
end

local function Door(g: Geometry, from: number, to: number, floor: number?): LevelGeometry.Opening
	return g:Door(from, to, floor)
end

-- The theatre's own rail: a 0.15 m bar with a 0.3 m cap (differs from LevelGeometry.Rail).
local function Rail(t: Instance, g: Geometry, name: string, x: number, z: number, length: number, alongX: boolean, level: number, surface: string)
	g:Box(t, name, x, z, if alongX then length else 0.15, if alongX then 0.15 else length, level, RailHeight, surface, "Wall")
	g:Box(t, name .. " Cap", x, z, if alongX then length else 0.3, if alongX then 0.3 else length, level + RailHeight, 0.06, surface, "Prop")
end

local function Column(t: Instance, g: Geometry, name: string, x: number, z: number, baseY: number, top: number)
	g:Box(t, name .. " Base", x, z, 0.9, 0.9, baseY, 0.3, "trim", "Wall")
	g:Box(t, name, x, z, 0.6, 0.6, baseY + 0.3, top - baseY - 0.6, "marble", "Wall")
	g:Box(t, name .. " Capital", x, z, 0.9, 0.9, top - 0.3, 0.3, "trim", "Wall")
end

-- A row of cinema seats facing the stage (+z) on a floor at `level`.
local function SeatRow(t: Instance, g: Geometry, name: string, x: number, z: number, length: number, level: number)
	g:Box(t, name .. " Seat", x, z, length, 0.55, level, 0.45, "seat", "Prop")
	g:Box(t, name .. " Back", x, z - 0.35, length, 0.15, level, 1, "seat", "Prop")
	g:Box(t, name .. " Arm Ends", x, z - 0.1, length + 0.2, 0.6, level + 0.45, 0.08, "wood", "Prop")
end

-- Footprint: x -21..21, z -30..26. Lobby x -16..16 z -30..-12, auditorium x -16..16 z -12..20,
-- corridors x ±16..±21 z -30..20, backstage x -21..21 z 20..26.
local function BuildShell(t: Instance, g: Geometry)
	g:Box(t, "Ground", 0, -2, 42, 56, -0.5, 0.5, "floor", "Floor")

	g:WallX(t, "Outer South", -30, -21, 21, 0, "wall")
	g:WallX(t, "Outer North", 26, -21, 21, 0, "wall")
	g:WallZ(t, "Outer West", -21, -30, 26, 0, "wall")
	g:WallZ(t, "Outer East", 21, -30, 26, 0, "wall")

	g:WallZ(t, "West Inner", -16, -30, 20, 0, "plaster", Door(g, -16, -13), Door(g, -2, 1), Door(g, 10, 13))
	g:WallZ(t, "East Inner", 16, -30, 20, 0, "plaster", Door(g, -16, -13), Door(g, -2, 1), Door(g, 10, 13))

	g:WallX(t, "Lobby North", -12, -16, 16, 0, "plaster", Door(g, -3, 3), Door(g, -15.5, -12.5, BalconyLevel), Door(g, 12.5, 15.5, BalconyLevel))

	g:WallX(t, "Stage Back", 20, -16, 16, 0, "wall", Door(g, -15, -12, StageLevel), Door(g, 12, 15, StageLevel))
end

local function BuildLobby(t: Instance, g: Geometry)
	g:Box(t, "Marble Floor", 0, -21, 32, 18, 0, 0.02, "marble", "Floor")
	g:Box(t, "Entrance Rug", 0, -27, 6, 5, 0.02, 0.02, "carpet", "Floor")

	g:Slab(t, "Balcony South", 0, -28, 32, 4, BalconyLevel, "carpet")
	g:Slab(t, "Balcony West", -14, -19, 4, 14, BalconyLevel, "carpet")
	g:Slab(t, "Balcony East", 14, -19, 4, 14, BalconyLevel, "carpet")

	Rail(t, g, "Balcony Rail South 1", -10.8, -26, 2.4, true, BalconyLevel, "trim")
	Rail(t, g, "Balcony Rail South 2", 0, -26, 12.8, true, BalconyLevel, "trim")
	Rail(t, g, "Balcony Rail South 3", 10.8, -26, 2.4, true, BalconyLevel, "trim")
	Rail(t, g, "Balcony Rail West", -12, -19, 14, false, BalconyLevel, "trim")
	Rail(t, g, "Balcony Rail East", 12, -19, 14, false, BalconyLevel, "trim")

	local run = StairRun(BalconyLevel)
	g:Stairs(t, "Grand Stairs West", -8, -26 + run, 3, 0, -1, 0, BalconyLevel, "carpet")
	g:Stairs(t, "Grand Stairs East", 8, -26 + run, 3, 0, -1, 0, BalconyLevel, "carpet")
	for _, rail in { { "Stair Rail West Outer", -9.6 }, { "Stair Rail West Inner", -6.4 }, { "Stair Rail East Inner", 6.4 }, { "Stair Rail East Outer", 9.6 } } do
		g:Box(t, rail[1] :: string, rail[2] :: number, -26 + run / 2, 0.15, run, 0, BalconyLevel + RailHeight, "trim", "Wall")
	end

	for _, c in { { -12, -26 }, { -12, -19 }, { -12, -12.6 }, { 12, -26 }, { 12, -19 }, { 12, -12.6 }, { -3, -26 }, { 3, -26 } } do
		Column(t, g, "Column", c[1], c[2], 0, BalconyLevel - SlabThickness)
	end

	g:Box(t, "Entrance Doors", 0, -29.75, 5, 0.1, 0, 3.2, "wood", "Prop")
	g:Box(t, "Entrance Doors Frame", 0, -29.7, 5.6, 0.15, 3.2, 0.3, "trim", "Prop")
	g:Box(t, "Ticket Booth", 0, -28.2, 3, 1.4, 0, 1.2, "wood", "Prop")
	g:Box(t, "Ticket Booth Top", 0, -28.2, 3.2, 1.6, 1.2, 0.08, "trim", "Prop")
	g:Box(t, "Ticket Booth Glass Frame", 0, -27.5, 3, 0.08, 1.28, 1.2, "trim", "Wall")
	g:Box(t, "Concession Counter", -14.4, -21.5, 1.2, 6, 0, 1.1, "wood", "Prop")
	g:Box(t, "Concession Counter Top", -14.4, -21.5, 1.4, 6.2, 1.1, 0.06, "marble", "Prop")
	g:Box(t, "Concession Back Shelf", -15.6, -21.5, 0.6, 6, 0, 2.2, "wood", "Wall")
	g:Box(t, "Poster Case West", -15.75, -27, 0.1, 2, 1, 2.5, "trim", "Prop")
	g:Box(t, "Poster Case East", 15.75, -27, 0.1, 2, 1, 2.5, "trim", "Prop")
	g:Box(t, "Debris West 1", -5, -29, 2, 1.2, 0, 0.8, "debris", "Prop")
	g:Box(t, "Debris West 2", -4.5, -28.6, 1.2, 1, 0.8, 0.6, "wood", "Prop")
	g:Box(t, "Debris East 1", 5, -28.8, 1.6, 1.4, 0, 0.7, "debris", "Prop")

	g:Box(t, "Chandelier", 0, -19, 2.6, 2.6, 7, 0.5, "trim", "Prop")
	g:Box(t, "Chandelier Tier", 0, -19, 1.6, 1.6, 6.5, 0.5, "trim", "Prop")
	g:Box(t, "Chandelier Chain", 0, -19, 0.1, 0.1, 7.5, WallTop - 7.5, "trim", "Prop")
end

local function BuildUpperCircle(t: Instance, g: Geometry)
	g:Slab(t, "Circle Floor", 0, -8, 32, 8, BalconyLevel, "carpet")
	Rail(t, g, "Circle Rail", 0, -4, 32, true, BalconyLevel, "trim")
	Column(t, g, "Circle Column", -8, -4.4, 0, BalconyLevel - SlabThickness)
	Column(t, g, "Circle Column", 8, -4.4, 0, BalconyLevel - SlabThickness)

	-- Projection booth against the lobby wall (walls 3 m tall).
	local boothTop = BalconyLevel + 3
	g:Wall(t, "Booth West", false, -3, -12, -10, BalconyLevel, boothTop, "wall", {})
	g:Wall(t, "Booth East", false, 3, -12, -10, BalconyLevel, boothTop, "wall", {})
	g:Wall(t, "Booth Front", true, -10, -3, 3, BalconyLevel, boothTop, "wall", {
		Door(g, -0.6, 0.6, BalconyLevel),
		LevelGeometry.Opening(1.2, 2.6, BalconyLevel + 1.2, BalconyLevel + 2),
	})
	g:Box(t, "Booth Roof", 0, -11, 6.4, 2.4, boothTop, 0.2, "wall", "Wall")
	g:Box(t, "Projector", 1.9, -10.8, 0.8, 1.2, BalconyLevel, 1.3, "debris", "Prop")
	g:Box(t, "Projector Lens", 1.9, -10.1, 0.3, 0.3, BalconyLevel + 1.4, 0.3, "trim", "Prop")

	-- Tiered seats either side of the centre aisle: one stair riser per tier.
	local rows = { -9.2, -7.4 }
	for r, z in rows do
		local tier = BalconyLevel + Riser * (#rows - (r - 1))
		g:Box(t, `Circle Tier {r} West`, -9.5, z, 10, 1.8, BalconyLevel, tier - BalconyLevel, "carpet", "Floor")
		g:Box(t, `Circle Tier {r} East`, 9.5, z, 10, 1.8, BalconyLevel, tier - BalconyLevel, "carpet", "Floor")
		SeatRow(t, g, `Circle Seats {r} West`, -9.5, z, 9, tier)
		SeatRow(t, g, `Circle Seats {r} East`, 9.5, z, 9, tier)
	end
end

local function BuildAuditorium(t: Instance, g: Geometry)
	g:Box(t, "Centre Aisle Carpet", 0, 0, 3, 22, 0, 0.02, "carpet", "Floor")
	g:Box(t, "Cross Aisle Carpet", 0, 10.4, 32, 2, 0, 0.02, "carpet", "Floor")

	for r = 0, 5 do
		local z = -1 + r * 2
		SeatRow(t, g, `Seats Row {r + 1} West`, -7.75, z, 11.5, 0)
		SeatRow(t, g, `Seats Row {r + 1} East`, 7.75, z, 11.5, 0)
	end

	local run = StairRun(StageLevel)
	g:Box(t, "Stage", 0, 16.5, 32, 7, 0, StageLevel, "stage", "Floor")
	g:Box(t, "Stage Lip", 0, 13.05, 32, 0.1, StageLevel - 0.2, 0.25, "trim", "Prop")
	g:Stairs(t, "Stage Steps West", -9.5, 13 - run, 3, 0, 1, 0, StageLevel, "stage")
	g:Stairs(t, "Stage Steps East", 9.5, 13 - run, 3, 0, 1, 0, StageLevel, "stage")

	g:Box(t, "Proscenium West", -15, 13.4, 2, 0.8, StageLevel, WallTop - StageLevel, "plaster", "Wall")
	g:Box(t, "Proscenium East", 15, 13.4, 2, 0.8, StageLevel, WallTop - StageLevel, "plaster", "Wall")
	g:Box(t, "Proscenium Arch", 0, 13.4, 28, 0.8, 8.5, WallTop - 8.5, "plaster", "Wall")
	g:Box(t, "Proscenium Trim", 0, 12.95, 28, 0.1, 8.3, 0.2, "trim", "Prop")
	g:Box(t, "Screen", 0, 19.7, 18, 0.2, StageLevel + 1.8, 5, "screen", "Prop")
	g:Box(t, "Screen Frame", 0, 19.75, 18.6, 0.2, StageLevel + 1.5, 5.6, "wood", "Prop")
	g:Box(t, "Curtain West", -12.5, 14.4, 3, 0.6, StageLevel, 7.3, "curtain", "Wall")
	g:Box(t, "Curtain East", 12.5, 14.4, 3, 0.6, StageLevel, 7.3, "curtain", "Wall")
	g:Box(t, "Curtain Valance", 0, 14.1, 28, 0.4, 7.5, 1, "curtain", "Prop")
	g:Box(t, "Stage Crate", 6, 17.5, 1.4, 1.4, StageLevel, 1.2, "wood", "Prop")
	g:Box(t, "Stage Piano", -6, 16.5, 2.2, 1.4, StageLevel, 1.1, "debris", "Prop")

	for i = 0, 3 do
		local z = -2.5 + i * 4.5
		g:Box(t, "Sconce West", -15.7, z, 0.2, 0.6, 3.2, 0.5, "trim", "Prop")
		g:Box(t, "Sconce East", 15.7, z, 0.2, 0.6, 3.2, 0.5, "trim", "Prop")
	end
end

local function BuildCorridors(t: Instance, g: Geometry)
	for _, side in { -1, 1 } do
		local name = if side < 0 then "West" else "East"
		local x = side * 18.5
		g:Box(t, `Corridor Runner {name}`, x, -5, 2.4, 48, 0, 0.02, "carpet", "Floor")

		g:Stairs(t, `Backstage Steps {name}`, x, 20 - StairRun(StageLevel), 4, 0, 1, 0, StageLevel, "wood")

		g:Box(t, `Crates {name} 1`, side * 20, -22, 1.4, 1.4, 0, 1.4, "wood", "Prop")
		g:Box(t, `Crates {name} 2`, side * 17.2, -6, 1.2, 1.2, 0, 1.2, "wood", "Prop")
		g:Box(t, `Crates {name} 3`, side * 20.1, 6, 1.2, 2.2, 0, 0.9, "debris", "Prop")
		g:Box(t, `Boarded Window {name} 1`, side * 20.75, -28.5, 0.1, 2.4, 1, 1.6, "wood", "Prop")
		g:Box(t, `Boarded Window {name} 2`, side * 20.75, 4, 0.1, 2.4, 1, 1.6, "wood", "Prop")
		g:Box(t, `Fire Door {name}`, side * 20.75, -10, 0.1, 1.6, 0, 2.4, "debris", "Prop")
	end
end

local function BuildBackstage(t: Instance, g: Geometry)
	g:Box(t, "Backstage Floor", 0, 23, 42, 6, 0, StageLevel, "stage", "Floor")

	-- Back staircase up to the dressing-room gallery, along the north wall rising east.
	local galleryRise = GalleryLevel - StageLevel
	local run = StairRun(galleryRise)
	local stairStart = 15 - run
	g:Stairs(t, "Back Stairs", stairStart, 24.6, 2.6, 1, 0, StageLevel, galleryRise, "wood")
	g:Box(t, "Back Stairs Rail", stairStart + run / 2, 23.25, run, 0.15, StageLevel, galleryRise + RailHeight, "trim", "Wall")

	g:Slab(t, "Gallery Floor South", 0, 21.5, 42, 3, GalleryLevel, "floor")
	g:Slab(t, "Gallery Floor North West", -7, 24.5, 28, 3, GalleryLevel, "floor")
	g:Slab(t, "Gallery Floor North East", 18, 24.5, 6, 3, GalleryLevel, "floor")
	local wellLength = 15 - stairStart + 0.5
	Rail(t, g, "Gallery Rail Stairwell", stairStart - 0.5 + wellLength / 2, 23.1, wellLength, true, GalleryLevel, "trim")
	Rail(t, g, "Gallery Rail Stairwell End", 7, 24.5, 3, false, GalleryLevel, "trim")

	g:WallX(t, "Dressing Rooms Front", 22.6, -21, 7, GalleryLevel, "plaster",
		Door(g, -18.5, -17, GalleryLevel), Door(g, -11.5, -10, GalleryLevel), Door(g, -4.5, -3, GalleryLevel), Door(g, 2.5, 4, GalleryLevel))
	g:WallZ(t, "Dressing Room Wall 1", -14, 22.6, 26, GalleryLevel, "plaster")
	g:WallZ(t, "Dressing Room Wall 2", -7, 22.6, 26, GalleryLevel, "plaster")
	g:WallZ(t, "Dressing Room Wall 3", 0, 22.6, 26, GalleryLevel, "plaster")
	for _, x in { -17.5, -10.5, -3.5, 3.5 } do
		g:Box(t, "Vanity", x, 25.5, 3, 0.7, GalleryLevel, 0.9, "wood", "Prop")
		g:Box(t, "Vanity Mirror", x, 25.75, 2.4, 0.1, GalleryLevel + 1.1, 1.1, "screen", "Prop")
		g:Box(t, "Wardrobe", x + 2.4, 24.2, 0.8, 1.6, GalleryLevel, 2.2, "wood", "Prop")
	end

	g:Box(t, "Prop Crates 1", -6, 24.5, 1.6, 1.6, StageLevel, 1.6, "wood", "Prop")
	g:Box(t, "Prop Crates 2", -4.5, 25, 1.2, 1.2, StageLevel, 1, "wood", "Prop")
	g:Box(t, "Rope Rack", 3, 25.7, 3, 0.4, StageLevel, 3, "trim", "Wall")
	g:Box(t, "Scenery Flat", -12, 25.6, 4, 0.2, StageLevel, 3.4, "plaster", "Wall")
end

local Theatre = {
	Id = "theatre",
	DisplayName = "Movie Theatre",
	-- Positions are Unity world units (metres * S), the same space as ArenaLayout.
	PlayerSpawns = { m(-3, 0, -20), m(3, 0, -20), m(-3, 0, -16), m(3, 0, -16) },
	EnemySpawns = {
		m(-6, 0, -29), m(6, 0, -29), -- lobby entrance
		m(-14.5, BalconyLevel, -29), m(14.5, BalconyLevel, -29), -- lobby balcony
		m(-18.5, 0, -28.5), m(-18.5, 0, 4), -- west corridor
		m(18.5, 0, -28.5), m(18.5, 0, 4), -- east corridor
		m(-14.5, BalconyLevel, -5), m(14.5, BalconyLevel, -5), -- upper circle
		m(-19.5, StageLevel, 24.5), m(3, StageLevel, 25), -- backstage
		m(-19.5, GalleryLevel, 25), m(19.5, GalleryLevel, 21.5), -- gallery
	},
	BossSpawns = {}, -- none in the Unity level: bosses use the regular spawn points
	HealthPacks = {
		m(12, 0, -22), -- lobby, under the east balcony
		m(-18.5, 0, -12), -- west corridor
		m(18.5, 0, 10), -- east corridor
		m(0, BalconyLevel, -5), -- upper circle
		m(0, StageLevel, 23), -- backstage
	},
	Weapons = {
		{ Weapon = "SMB", Position = m(10, BalconyLevel, -28) }, -- lobby balcony
		{ Weapon = "AB", Position = m(-10, BalconyLevel, -5) }, -- upper circle
		{ Weapon = "Shotblaster", Position = m(-10, StageLevel, 23) }, -- backstage
		{ Weapon = "Sniper", Position = m(-17.5, GalleryLevel, 21) }, -- dressing-room gallery
	},
	Lighting = { Ambient = Color3.fromRGB(110, 100, 100), Brightness = 2, ClockTime = 15 },
}

function Theatre.Build(root: Instance)
	local g = LevelGeometry.new(Surfaces, { wallTop = WallTop, wallThickness = 0.4, slabThickness = SlabThickness, doorHeight = 2.6, railHeight = RailHeight })
	BuildShell(LevelGeometry.Group(root, "Shell"), g)
	BuildLobby(LevelGeometry.Group(root, "Lobby"), g)
	BuildUpperCircle(LevelGeometry.Group(root, "Upper Circle"), g)
	BuildAuditorium(LevelGeometry.Group(root, "Auditorium"), g)
	BuildCorridors(LevelGeometry.Group(root, "Side Corridors"), g)
	BuildBackstage(LevelGeometry.Group(root, "Backstage"), g)
end

return Theatre
