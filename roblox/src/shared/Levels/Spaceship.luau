--!strict
-- Port of Assets/Editor/Levels/SpaceshipLevelBuilder.cs: the derelict starship, box for box.
-- Coordinates are real-world metres: x port (-) to starboard (+), z aft (hangar) to bow (bridge).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LevelGeometry = require(ReplicatedStorage.Shared.Levels.LevelGeometry)
local Imported = require(ReplicatedStorage.Shared.Levels.Imported)
local Layout = require(ReplicatedStorage.Shared.Levels.SpaceshipLayout)

type Geometry = LevelGeometry.Geometry

local CatwalkLevel = 4.5
local DeckLevel = 1.2
local HullTop = 10

-- Materials/Levels/Spaceship/*.mat: base colour, Sci-Fi Texture Pack texture => Roblox material,
-- emission => Neon. Upload the textures and switch these to SurfaceAppearance for the exact look.
-- Sci-Fi Texture Pack 1 diffuse maps, uploaded to Roblox. Paste each image's asset ID here; 0 leaves
-- that surface as a plain Roblox material.
local TextureIds = {
	Texture_1 = 96305351067332, -- Ship_Floor
	Texture_3 = 138754615648567, -- Ship_Wall
	Texture_4 = 74641860483577, -- Ship_Bulkhead, Ship_Console
	Texture_5 = 93493323203544, -- Ship_Panel (also Ship_Light and Ship_Window, which glow, so stay untextured)
}

local function tex(name: string): string?
	local id = TextureIds[name]
	return if id and id ~= 0 then `rbxassetid://{id}` else nil
end

local Surfaces: { [string]: LevelGeometry.Surface } = {
	Ship_Floor = { Color = Color3.fromRGB(70, 74, 82), Material = Enum.Material.DiamondPlate, Texture = tex("Texture_1"), Tile = { 1 / 0.13, 1 / 0.13 } },
	Ship_Wall = { Color = Color3.fromRGB(150, 160, 175), Material = Enum.Material.Metal, Texture = tex("Texture_3"), Tile = { 1 / 0.12, 1 / 0.17 } },
	Ship_Bulkhead = { Color = Color3.fromRGB(120, 130, 145), Material = Enum.Material.Metal, Texture = tex("Texture_4"), Tile = { 1 / 0.15, 1 / 0.15 } },
	Ship_Panel = { Color = Color3.fromRGB(165, 170, 178), Material = Enum.Material.Metal, Texture = tex("Texture_5"), Tile = { 1 / 0.2, 1 / 0.2 } },
	Ship_Grate = { Color = Color3.fromRGB(110, 114, 120), Material = Enum.Material.DiamondPlate },
	Ship_Console = { Color = Color3.fromRGB(0, 170, 220), Material = Enum.Material.Glass, Glow = true },
	Ship_Core = { Color = Color3.fromRGB(255, 140, 26), Material = Enum.Material.Neon, Glow = true },
	Ship_Light = { Color = Color3.fromRGB(230, 247, 255), Material = Enum.Material.Neon, Glow = true },
	Ship_Window = { Color = Color3.fromRGB(5, 8, 20), Material = Enum.Material.Glass, Transparency = 0.2 },
	Ship_TrimBlue = { Color = Color3.fromRGB(0, 109, 255), Material = Enum.Material.SmoothPlastic },
	Ship_TrimOrange = { Color = Color3.fromRGB(255, 115, 0), Material = Enum.Material.SmoothPlastic },
	Ship_TrimRed = { Color = Color3.fromRGB(255, 0, 0), Material = Enum.Material.SmoothPlastic },
	Ship_TrimYellow = { Color = Color3.fromRGB(254, 254, 16), Material = Enum.Material.SmoothPlastic },
}

local CoolWhite = Color3.new(0.8, 0.92, 1)

local function Ceiling(t: Instance, g: Geometry, name: string, x: number, z: number, width: number, depth: number, height: number)
	g:Box(t, name .. " Ceiling", x, z, width, depth, height, 0.3, "Ship_Panel", "Wall")
end

local function CeilingLight(t: Instance, g: Geometry, name: string, x: number, z: number, ceiling: number, color: Color3, range: number?, intensity: number?)
	g:Box(t, "Light " .. name, x, z, 1.6, 0.4, ceiling - 0.08, 0.08, "Ship_Light", "Prop")
	LevelGeometry.PointLight(t, "Point Light " .. name, x, ceiling - 0.4, z, color, range or 9, intensity or 6)
end

local function Machinery(t: Instance, g: Geometry, name: string, x: number, z: number, width: number, depth: number)
	g:Box(t, name, x, z, width, depth, 0, HullTop, "Ship_Panel", "Wall")
end

local function CrateStack(t: Instance, g: Geometry, name: string, x: number, z: number)
	g:Box(t, name .. " 1", x, z, 1.6, 1.6, 0, 1.6, "Ship_Panel", "Prop")
	g:Box(t, name .. " 2", x + 1.7, z + 0.1, 1.4, 1.4, 0, 1.4, "Ship_TrimOrange", "Prop")
	g:Box(t, name .. " 3", x + 0.2, z - 0.1, 1.2, 1.2, 1.6, 1.2, "Ship_Panel", "Prop")
end

local function BuildBulkheads(t: Instance, g: Geometry)
	local O, D = LevelGeometry.Opening, function(a: number, b: number)
		return g:Door(a, b)
	end
	g:WallX(t, "Hull Aft", -36, -20, 20, 0, "Ship_Bulkhead")
	g:WallX(t, "Hull Bow", 42, -20, 20, 0, "Ship_Bulkhead", O(-14, 14, 1.2, 4.5))
	g:WallZ(t, "Hull Port", -20, -36, 42, 0, "Ship_Wall")
	g:WallZ(t, "Hull Starboard", 20, -36, 42, 0, "Ship_Wall")

	g:WallX(t, "Hangar Fore Wall", -12, -20, 20, 0, "Ship_Bulkhead", D(-19.5, -16.5), D(-2, 2), D(16.5, 19.5))

	g:WallZ(t, "Corridor Port Wall", -3, -12, 28, 0, "Ship_Wall", D(-1.5, 1.5), D(15, 18))
	g:WallZ(t, "Corridor Starboard Wall", 3, -12, 28, 0, "Ship_Wall", D(-1.5, 1.5), D(17, 20.5))

	g:WallZ(t, "Port Service Wall", -16, -12, 28, 0, "Ship_Wall", D(1, 3.5), D(12, 14.5))
	g:WallZ(t, "Starboard Service Wall", 16, -12, 10, 0, "Ship_Wall", D(-6, -3.5))

	g:WallX(t, "Bridge Aft Wall", 28, -20, 20, 0, "Ship_Bulkhead", D(-19.5, -16.5), D(-2, 2), D(10, 13))

	Machinery(t, g, "Machinery Port Aft", -9.5, -10, 13, 4)
	Machinery(t, g, "Machinery Starboard Aft", 9.5, -10, 13, 4)
	Machinery(t, g, "Machinery Port Mid", -9.5, 8, 13, 4)
	Machinery(t, g, "Machinery Starboard Mid", 9.5, 8, 13, 4)
	Machinery(t, g, "Machinery Port Fore", -9.5, 26, 13, 4)

	for _, d in { { -18, -12 }, { 0, -12 }, { 18, -12 }, { -18, 28 }, { 0, 28 }, { 11.5, 28 } } do
		g:Box(t, "Door Stripe", d[1], d[2], 3, 0.8, 0, 0.02, "Ship_TrimYellow", "Floor")
	end
end

local function BuildHangar(t: Instance, g: Geometry)
	Ceiling(t, g, "Hangar", 0, -24, 40, 24, HullTop)

	g:Box(t, "Shuttle Hull", 0, -24, 6, 10, 0.8, 3, "Ship_Panel", "Prop")
	g:Box(t, "Shuttle Cockpit", 0, -18.2, 4, 1.8, 1.4, 2, "Ship_Window", "Prop")
	g:Box(t, "Shuttle Wing Port", -5, -24.5, 4, 3, 1.6, 0.4, "Ship_Panel", "Prop")
	g:Box(t, "Shuttle Wing Starboard", 5, -24.5, 4, 3, 1.6, 0.4, "Ship_Panel", "Prop")
	g:Box(t, "Shuttle Stripe", 0, -24, 6.05, 1, 2.4, 0.4, "Ship_TrimOrange", "Prop")
	g:Box(t, "Shuttle Engine", 0, -29.4, 3, 0.8, 1.2, 2, "Ship_Core", "Prop")
	for _, leg in { { -2, -21 }, { 2, -21 }, { -2, -27 }, { 2, -27 } } do
		g:Box(t, "Shuttle Leg", leg[1], leg[2], 0.4, 0.4, 0, 0.8, "Ship_Grate", "Prop")
	end

	CrateStack(t, g, "Crate Hangar Port", -16, -20)
	CrateStack(t, g, "Crate Hangar Starboard", 15, -22)
	CrateStack(t, g, "Crate Hangar Aft", -15, -29)

	g:Box(t, "Hangar Door", 0, -35.6, 14, 0.3, 0, 3.9, "Ship_Bulkhead", "Prop")
	g:Box(t, "Hangar Door Stripe", 0, -35.4, 14, 0.1, 1.6, 0.6, "Ship_TrimYellow", "Prop")

	local run = LevelGeometry.StairRun(CatwalkLevel)
	g:Slab(t, "Hangar Catwalk", 0, -34, 40, 4, CatwalkLevel, "Ship_Grate")
	g:Rail(t, "Hangar Catwalk Rail Port", -16, -32, 8, true, CatwalkLevel, "Ship_TrimBlue", 0.15)
	g:Rail(t, "Hangar Catwalk Rail Middle", 0, -32, 18, true, CatwalkLevel, "Ship_TrimBlue", 0.15)
	g:Rail(t, "Hangar Catwalk Rail Starboard", 16, -32, 8, true, CatwalkLevel, "Ship_TrimBlue", 0.15)
	g:Stairs(t, "Hangar Stairs Port", -10.5, -32 + run, 3, 0, -1, 0, CatwalkLevel, "Ship_Grate")
	g:Stairs(t, "Hangar Stairs Starboard", 10.5, -32 + run, 3, 0, -1, 0, CatwalkLevel, "Ship_Grate")
	for _, x in { -12.1, -8.9, 8.9, 12.1 } do
		g:Box(t, "Hangar Stairs Rail", x, -32 + run / 2, 0.15, run, 0, CatwalkLevel + g.railHeight, "Ship_TrimBlue", "Wall")
	end

	for i = 0, 2 do
		for j = 0, 1 do
			CeilingLight(t, g, `Hangar {i}{j}`, -12 + i * 12, -30 + j * 12, HullTop, CoolWhite, 14, 10)
		end
	end
end

local function BuildCorridor(t: Instance, g: Geometry)
	Ceiling(t, g, "Corridor", 0, 8, 6, 40, 4.5)
	g:Box(t, "Corridor Runner", 0, 8, 2, 40, 0, 0.02, "Ship_Grate", "Floor")
	for i = 0, 3 do
		CeilingLight(t, g, "Corridor " .. i, 0, -8 + i * 11, 4.5, CoolWhite)
	end
	g:Box(t, "Pipe Corridor Port", -2.6, 8, 0.3, 40, 3.6, 0.3, "Ship_TrimRed", "Prop")
	g:Box(t, "Pipe Corridor Starboard", 2.6, 8, 0.3, 40, 3.8, 0.3, "Ship_TrimBlue", "Prop")
end

local function BuildCrewQuarters(t: Instance, g: Geometry)
	Ceiling(t, g, "Crew Quarters", -9.5, -1, 13, 14, 4)
	for i = 0, 2 do
		local z = -6.5 + i * 3.3
		g:Box(t, "Bunk Lower " .. i, -11, z, 4, 1.2, 0, 0.6, "Ship_Panel", "Prop")
		g:Box(t, "Bunk Upper " .. i, -11, z, 4, 1.2, 1.6, 0.3, "Ship_Panel", "Prop")
		g:Box(t, "Bunk Frame " .. i, -13.05, z, 0.1, 1.2, 0, 1.9, "Ship_Grate", "Prop")
	end
	for i = 0, 3 do
		g:Box(t, "Locker " .. i, -15.5, -6 + i * 1.1, 0.8, 1, 0, 2.2, "Ship_TrimBlue", "Prop")
	end
	g:Box(t, "Table Crew", -11, 3.5, 2.4, 1.2, 0, 0.9, "Ship_Panel", "Prop")
	CeilingLight(t, g, "Crew Quarters", -9.5, -1, 4, Color3.new(1, 0.9, 0.75))
end

local function BuildMedBay(t: Instance, g: Geometry)
	Ceiling(t, g, "Med Bay", 9.5, -1, 13, 14, 4)
	for i = 0, 2 do
		g:Box(t, "Bed " .. i, 6.5 + i * 3.2, -6.2, 1.2, 2.4, 0, 0.8, "Ship_Panel", "Prop")
	end
	g:Box(t, "Pod Med 1", 14.5, 0, 1.4, 1.4, 0, 2.4, "Ship_Window", "Prop")
	g:Box(t, "Pod Med 2", 12.5, 0, 1.4, 1.4, 0, 2.4, "Ship_Window", "Prop")
	g:Box(t, "Console Med", 6, 4.8, 2.4, 0.8, 0, 1.1, "Ship_Console", "Prop")
	CeilingLight(t, g, "Med Bay", 9.5, -1, 4, Color3.new(0.75, 1, 0.9))
end

local function BuildArmory(t: Instance, g: Geometry)
	Ceiling(t, g, "Armory", -9.5, 17, 13, 14, 4)
	for i = 0, 2 do
		g:Box(t, "Rack " .. i, -9 + i * 3, 23.2, 2.4, 0.6, 0, 2.2, "Ship_Bulkhead", "Prop")
	end
	CrateStack(t, g, "Crate Armory", -14, 17)
	g:Box(t, "Table Armory", -8, 15, 3, 1.2, 0, 0.9, "Ship_TrimOrange", "Prop")
	CeilingLight(t, g, "Armory", -9.5, 17, 4, Color3.new(1, 0.6, 0.45))
end

local function BuildReactor(t: Instance, g: Geometry)
	Ceiling(t, g, "Reactor", 11.5, 19, 17, 18, HullTop)

	g:Box(t, "Reactor Base", 11.5, 19, 6, 6, 0, 0.8, "Ship_TrimOrange", "Prop")
	g:Box(t, "Reactor Core", 11.5, 19, 3.2, 3.2, 0.8, HullTop - 0.8, "Ship_Core", "Prop")
	for _, y in { 2.5, 5.5, 8.5 } do
		g:Box(t, "Reactor Ring", 11.5, 19, 4, 4, y, 0.4, "Ship_Bulkhead", "Prop")
	end

	local run = LevelGeometry.StairRun(CatwalkLevel)
	g:Slab(t, "Reactor Catwalk Fore", 11.5, 26, 17, 4, CatwalkLevel, "Ship_Grate")
	g:Slab(t, "Reactor Catwalk Starboard", 18, 17, 4, 14, CatwalkLevel, "Ship_Grate")
	g:Stairs(t, "Reactor Stairs", 6.5, 24 - run, 3, 0, 1, 0, CatwalkLevel, "Ship_Grate")
	g:Box(t, "Reactor Stairs Rail", 8.1, 24 - run / 2, 0.15, run, 0, CatwalkLevel + g.railHeight, "Ship_TrimBlue", "Wall")
	g:Rail(t, "Reactor Catwalk Rail Fore", 12.5, 24.05, 9, true, CatwalkLevel, "Ship_TrimBlue", 0.15)
	g:Rail(t, "Reactor Catwalk Rail Starboard", 15.95, 17, 14, false, CatwalkLevel, "Ship_TrimBlue", 0.15)
	g:Rail(t, "Reactor Catwalk Rail Fore West", 4.15, 24.05, 1.7, true, CatwalkLevel, "Ship_TrimBlue", 0.15)
	g:Rail(t, "Reactor Catwalk Rail Aft", 18, 10.1, 4, true, CatwalkLevel, "Ship_TrimBlue", 0.15)

	CeilingLight(t, g, "Reactor Port", 6, 13, HullTop, Color3.new(1, 0.6, 0.3), 14, 8)
	CeilingLight(t, g, "Reactor Fore", 11.5, 26, HullTop, CoolWhite, 12, 8)
	LevelGeometry.PointLight(t, "Point Light Reactor Core", 11.5, 3, 19, Color3.new(1, 0.55, 0.15), 12, 10)
end

local function BuildServiceCorridors(t: Instance, g: Geometry)
	Ceiling(t, g, "Port Service", -18, 8, 4, 40, 3.5)
	Ceiling(t, g, "Starboard Service", 18, -1, 4, 22, 3.5)
	for i = 0, 3 do
		CeilingLight(t, g, "Port Service " .. i, -18, -8 + i * 11, 3.5, Color3.new(1, 0.45, 0.35), 8, 4)
	end
	for i = 0, 1 do
		CeilingLight(t, g, "Starboard Service " .. i, 18, -7 + i * 12, 3.5, Color3.new(1, 0.45, 0.35), 8, 4)
	end
	g:Box(t, "Pipe Port Service", -19.6, 8, 0.4, 40, 2.6, 0.4, "Ship_TrimOrange", "Prop")
	g:Box(t, "Pipe Starboard Service", 19.6, -1, 0.4, 22, 2.6, 0.4, "Ship_TrimOrange", "Prop")
	g:Box(t, "Crate Port Service", -19.1, 18, 1.1, 1.1, 0, 1.1, "Ship_TrimOrange", "Prop")
end

local function BuildBridge(t: Instance, g: Geometry)
	Ceiling(t, g, "Bridge", 0, 35, 40, 14, 6)

	g:Box(t, "Window Bow", 0, 41.85, 28, 0.1, 1.2, 3.3, "Ship_Window", "Wall")
	for i = 0, 4 do
		g:Box(t, "Console Bow " .. i, -10 + i * 5, 40.6, 3.6, 1, 0, 1.1, "Ship_Console", "Prop")
	end
	g:Box(t, "Console Port", -17, 34, 1, 4, 0, 1.1, "Ship_Console", "Prop")
	g:Box(t, "Console Starboard", 17, 34, 1, 4, 0, 1.1, "Ship_Console", "Prop")

	local run = LevelGeometry.StairRun(DeckLevel)
	g:Box(t, "Command Deck", 0, 36.5, 12, 5, 0, DeckLevel, "Ship_Floor", "Floor")
	g:Box(t, "Command Deck Edge", 0, 34.05, 12, 0.1, DeckLevel - 0.15, 0.2, "Ship_TrimBlue", "Prop")
	g:Stairs(t, "Command Deck Steps", 0, 34 - run, 4, 0, 1, 0, DeckLevel, "Ship_Grate")
	g:Box(t, "Chair Captain", 0, 37.5, 1.2, 1.2, DeckLevel, 1.2, "Ship_TrimRed", "Prop")

	CeilingLight(t, g, "Bridge Port", -10, 34, 6, CoolWhite, 10, 6)
	CeilingLight(t, g, "Bridge Middle", 0, 34, 6, CoolWhite, 10, 6)
	CeilingLight(t, g, "Bridge Starboard", 10, 34, 6, CoolWhite, 10, 6)
end

local Spaceship = {
	Id = "spaceship",
	DisplayName = "Spaceship",
	-- Positions below are Unity world units (metres * S), the same space as ArenaLayout.
	-- Spawn points and pickups from the Unity scene (SpaceshipScene), which is newer than the builder script.
	PlayerSpawns = Layout.PlayerSpawns,
	EnemySpawns = Layout.EnemySpawns,
	BossSpawns = Layout.BossSpawns,
	HealthPacks = Layout.HealthPacks,
	Weapons = Layout.Weapons,
	Lighting = { Ambient = Color3.fromRGB(40, 45, 60), Brightness = 0.5, ClockTime = 0 },
}

function Spaceship.Build(root: Instance)
	-- The current Unity level, exported as FBX into ServerStorage, if it's there (see Imported.luau).
	local imported = Imported.Find("SpaceshipMap", "spaceship")
	if imported then
		Imported.Place(imported, root, Layout, function(material: string)
			return Surfaces[(string.gsub(material, " %d+$", ""))] -- "Ship_Bulkhead 1" is Ship_Bulkhead
		end)
		-- The middle hallway's runner (a grate in Unity) uses the floors' texture.
		Imported.Restyle(root, "Corridor Runner", Surfaces.Ship_Floor)
		-- Over the starboard hangar door: the panel, and the block running from it forward along the
		-- starboard side to the bow, above the catwalk (one ProBuilder mesh in Unity, pb_Mesh-38838).
		-- Its exported mesh doesn't take a texture, so rebuild it from the Unity mesh as two boxes.
		Imported.ReplaceWithBoxes(root, "Hangar Fore Wall 6", {
			{ { 34, 13.233, -22.667 }, { 5.667, 13.222, 0.944 } }, -- the panel over the door
			{ { 33.91, 13.053, -1.872 }, { 7.68, 12.86, 41.59 } }, -- the block forward of it
		}, Surfaces.Ship_Bulkhead)
		return
	end
	-- Otherwise the builder-script version (older: a few pickups may not sit on its floors).
	local g = LevelGeometry.new(Surfaces, { wallTop = HullTop, wallThickness = 0.5, doorHeight = 3 })
	local hull = LevelGeometry.Group(root, "Hull")
	g:Box(hull, "Deck", 0, 3, 40, 78, -0.5, 0.5, "Ship_Floor", "Floor")
	BuildBulkheads(LevelGeometry.Group(root, "Bulkheads"), g)
	BuildHangar(LevelGeometry.Group(root, "Hangar Bay"), g)
	BuildCorridor(LevelGeometry.Group(root, "Main Corridor"), g)
	BuildCrewQuarters(LevelGeometry.Group(root, "Crew Quarters"), g)
	BuildMedBay(LevelGeometry.Group(root, "Med Bay"), g)
	BuildArmory(LevelGeometry.Group(root, "Armory"), g)
	BuildReactor(LevelGeometry.Group(root, "Reactor Room"), g)
	BuildServiceCorridors(LevelGeometry.Group(root, "Service Corridors"), g)
	BuildBridge(LevelGeometry.Group(root, "Bridge"), g)
end

return Spaceship
