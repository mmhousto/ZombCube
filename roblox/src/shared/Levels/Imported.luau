--!strict
-- Levels exported from Unity as FBX and imported into Studio. Each one is a Model in ServerStorage:
--   Arena      "ArenaMap"        (roblox/assets/ArenaMap.rbxm, synced by Rojo)
--   Spaceship  "SpaceshipMap"    (or any ServerStorage child with "spaceship" in its name)
--   Theatre    "TheatreMap"      (or any ServerStorage child with "theatre" or "theater" in its name)
-- When a level's model is there it's used for the geometry; otherwise the level builds its own.
--
-- Lining up: the 3D Importer shrinks each model to fit Roblox's 2048-stud part limit and drops it
-- wherever it lands, so the scale and position differ on every import. The model is lined up
-- automatically by matching uniquely named parts to their Unity positions (the layout's Anchors,
-- from extract_unity_layout.py). Attributes on the ServerStorage model can override that:
--   Scale (number)      Model:ScaleTo factor; setting Scale or RotationY turns automatic lining up off
--   RotationY (number)  degrees about the world origin
--   Offset (Vector3)    studs, applied last (also after automatic lining up)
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
	Anchors: { { Name: string, Position: { number } } }?,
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

-- Anchors every part (imported meshes come in unanchored and fall), removes scripts (a map is
-- geometry only; never run code that came with an import) and removes the Unity minimap icons
-- (flat squares that only the Unity minimap camera saw). Returns how many parts were unanchored.
function Imported.Sanitize(container: Instance): number
	local fixed = 0
	for _, d in container:GetDescendants() do
		local minimapIcon = d:IsA("BasePart") and string.sub(d.Name, 1, 11) == "MinimapIcon"
		if minimapIcon or d:IsA("BaseScript") or d:IsA("ModuleScript") then
			d:Destroy()
		elseif d:IsA("BasePart") and not d.Anchored then
			d.Anchored = true
			fixed += 1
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

local function anchorPairs(map: Model, layout: Layout): ({ BasePart }, { Vector3 })
	local byName: { [string]: BasePart | false } = {}
	for _, d in map:GetDescendants() do
		if d:IsA("BasePart") then
			byName[d.Name] = if byName[d.Name] == nil then d else false -- false: name not unique
		end
	end
	local parts, targets = {}, {}
	for _, a in layout.Anchors or {} do
		local part = byName[a.Name]
		if part then
			table.insert(parts, part)
			table.insert(targets, Config.ToWorld(a.Position[1], a.Position[2], a.Position[3]))
		end
	end
	return parts, targets
end

local function centroid(points: { Vector3 }): Vector3
	local sum = Vector3.zero
	for _, p in points do
		sum += p
	end
	return sum / #points
end

local function positions(parts: { BasePart }): { Vector3 }
	local out = {}
	for _, p in parts do
		table.insert(out, p.Position)
	end
	return out
end

-- Scales, turns and moves the model so its anchor parts sit on their Unity positions.
local function autoAlign(map: Model, layout: Layout, label: string)
	local parts, targets = anchorPairs(map, layout)
	if #parts < 2 then
		warn(`{label}: can't line it up automatically (found {#parts} of its reference parts). Set Scale/RotationY/Offset on it.`)
		return
	end
	local from = positions(parts)
	local pc, qc = centroid(from), centroid(targets)
	local spreadFrom, spreadTo = 0, 0
	local dotX, dotZ = 0, 0
	for i, p in from do
		local a, b = p - pc, targets[i] - qc
		spreadFrom += a.Magnitude
		spreadTo += b.Magnitude
		dotX += a.X * b.X
		dotZ += a.Z * b.Z
	end
	if spreadFrom < 1e-3 then
		return
	end
	if (dotX < 0) ~= (dotZ < 0) then
		warn(`{label} is mirrored compared with the Unity level; re-export it from Unity (the FBX Exporter, default settings).`)
	end
	map:ScaleTo(map:GetScale() * (spreadTo / spreadFrom))
	local turn = if dotX < 0 and dotZ < 0 then CFrame.Angles(0, math.pi, 0) else CFrame.identity
	map:PivotTo(turn * map:GetPivot())
	local moved = positions(parts)
	map:PivotTo(CFrame.new(qc - centroid(moved)) * map:GetPivot())
	local worst = 0
	for i, p in parts do
		worst = math.max(worst, (p.Position - targets[i]).Magnitude)
	end
	if worst > 1 then
		warn(`{label}: lined up, but a reference part is {math.floor(worst)} studs off; the Unity level may have changed (re-run extract_unity_layout.py).`)
	end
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
		local rotation = map:GetAttribute("RotationY")
		if type(scale) == "number" or type(rotation) == "number" then
			if type(scale) == "number" and scale > 0 and scale ~= 1 then
				map:ScaleTo(map:GetScale() * scale)
			end
			local turn = CFrame.Angles(0, math.rad(if type(rotation) == "number" then rotation else 0), 0)
			map:PivotTo(turn * map:GetPivot())
		else
			autoAlign(map, layout, source.Name)
		end
		local offset = map:GetAttribute("Offset")
		if typeof(offset) == "Vector3" then
			map:PivotTo(CFrame.new(offset) * map:GetPivot())
		end
	end
	map.Parent = root
	Imported.AddLights(root, layout.Lights)
	if source:GetAttribute("ShowMarkers") == true and RunService:IsStudio() then
		markers(root, layout)
	end
end

return Imported
