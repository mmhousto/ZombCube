--!strict
-- Levels exported from Unity as FBX and imported into Studio. Each one is a Model in ServerStorage:
--   Arena      "ArenaMap"        (roblox/assets/ArenaMap.rbxm, synced by Rojo)
--   Spaceship  "SpaceshipMap"    (or any ServerStorage child with "spaceship" in its name)
--   Theatre    "TheatreMap"      (or any ServerStorage child with "theatre" in its name)
-- When a level's model is there it's used for the geometry; otherwise the level builds its own.
--
-- Attributes on the ServerStorage model, to line it up with the Unity spawn points:
--   Scale (number)      Model:ScaleTo factor, e.g. to undo the importer's metre→stud scale
--   RotationY (number)  degrees about the world origin; 180 if the exporter mirrored X, not Z
--   Offset (Vector3)    studs, applied last
--   ShowMarkers (bool)  draw the spawn points and pickups as neon markers (Studio only)

local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local Imported = {}

export type LightSpec = { Position: { number }, Color: { number }, Range: number, Intensity: number }
export type Layout = {
	PlayerSpawns: { { number } },
	EnemySpawns: { { number } },
	BossSpawns: { { number } },
	HealthPacks: { { number } },
	Weapons: { { Weapon: string, Position: { number } } },
	Lights: { LightSpec }?,
}

-- The level's model in ServerStorage: the exact name first, then any Model or Folder whose name
-- contains the keyword (case ignored).
function Imported.Find(exactName: string, keyword: string): Instance?
	local exact = ServerStorage:FindFirstChild(exactName)
	if exact then
		return exact
	end
	for _, child in ServerStorage:GetChildren() do
		if (child:IsA("Model") or child:IsA("Folder")) and string.find(string.lower(child.Name), keyword, 1, true) then
			return child
		end
	end
	return nil
end

-- Anchors every part (imported meshes come in unanchored and fall) and removes scripts (a map is
-- geometry only; never run code that came with an import). Returns how many parts were unanchored.
function Imported.Sanitize(container: Instance): number
	local fixed = 0
	for _, d in container:GetDescendants() do
		if d:IsA("BasePart") then
			if not d.Anchored then
				d.Anchored = true
				fixed += 1
			end
		elseif d:IsA("BaseScript") or d:IsA("ModuleScript") then
			d:Destroy()
		end
	end
	return fixed
end

local function markers(root: Instance, layout: Layout)
	local folder = Instance.new("Folder")
	folder.Name = "AlignmentMarkers"
	local function add(list: { { number } }, color: Color3)
		for _, p in list do
			local m = Instance.new("Part")
			m.Anchored = true
			m.CanCollide = false
			m.CanQuery = false
			m.CanTouch = false
			m.Material = Enum.Material.Neon
			m.Color = color
			m.Size = Vector3.new(1, 6, 1)
			m.Position = Config.ToWorld(p[1], p[2], p[3]) + Vector3.new(0, 3, 0)
			m.Parent = folder
		end
	end
	add(layout.PlayerSpawns, Color3.fromRGB(0, 255, 0))
	add(layout.EnemySpawns, Color3.fromRGB(255, 0, 0))
	add(layout.BossSpawns, Color3.fromRGB(170, 0, 255))
	add(layout.HealthPacks, Color3.fromRGB(255, 255, 255))
	local weapons = {}
	for _, w in layout.Weapons do
		table.insert(weapons, w.Position)
	end
	add(weapons, Color3.fromRGB(255, 150, 0))
	folder.Parent = root
end

-- The Unity scene's point and spot lights, which an FBX export drops.
function Imported.AddLights(root: Instance, lights: { LightSpec }?)
	if not lights or #lights == 0 then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "Lights"
	for i, l in lights do
		local holder = Instance.new("Part")
		holder.Name = "Point Light " .. i
		holder.Anchored = true
		holder.CanCollide = false
		holder.CanQuery = false
		holder.CanTouch = false
		holder.Transparency = 1
		holder.Size = Vector3.new(0.2, 0.2, 0.2)
		holder.Position = Config.ToWorld(l.Position[1], l.Position[2], l.Position[3])
		local light = Instance.new("PointLight")
		light.Color = Color3.new(l.Color[1], l.Color[2], l.Color[3])
		light.Range = math.min(60, Config.U(l.Range))
		light.Brightness = math.clamp(l.Intensity * 0.5, 0.5, 5) -- Unity intensity → Roblox brightness, by eye
		light.Shadows = true
		light.Parent = holder
		holder.Parent = folder
	end
	folder.Parent = root
end

-- Copies the level's model into the map root, anchored and aligned, with the scene's lights.
function Imported.Place(source: Instance, root: Instance, layout: Layout)
	local map = source:Clone()
	local fixed = Imported.Sanitize(map)
	if fixed > 0 then
		warn(`{source.Name}: anchored {fixed} unanchored parts. Anchor them in ServerStorage and save to keep it that way.`)
	end
	if map:IsA("Model") then
		local scale = map:GetAttribute("Scale")
		if type(scale) == "number" and scale > 0 and scale ~= 1 then
			map:ScaleTo(map:GetScale() * scale)
		end
		local rotation = map:GetAttribute("RotationY")
		local offset = map:GetAttribute("Offset")
		local turn = CFrame.Angles(0, math.rad(if type(rotation) == "number" then rotation else 0), 0)
		local move = if typeof(offset) == "Vector3" then offset else Vector3.zero
		map:PivotTo(CFrame.new(move) * turn * map:GetPivot())
	end
	map.Parent = root
	Imported.AddLights(root, layout.Lights)
	if source:GetAttribute("ShowMarkers") == true and RunService:IsStudio() then
		markers(root, layout)
	end
end

return Imported
