--!strict
-- Levels exported from Unity as FBX and imported into Studio. Each one is a Model in ServerStorage:
--   Arena      "ArenaMap"        (roblox/assets/ArenaMap.rbxm; see roblox/README.md)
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
--
-- The level's outer walls (parts reaching its outer edge) get the attribute NoClimb, which keeps
-- the cubes from climbing them (EnemyService). Set NoClimb = true on any other part to do the same.

local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local LevelGeometry = require(ReplicatedStorage.Shared.Levels.LevelGeometry)

local Imported = {}

export type LightSpec = { Position: { number }, Color: { number }, Range: number, Intensity: number }
export type Layout = {
	PlayerSpawns: { { number } },
	EnemySpawns: { { number } },
	BossSpawns: { { number } },
	HealthPacks: { { number } }, -- { x, y, z, yaw? }
	Weapons: { { Weapon: string, Position: { number }, Yaw: number? } },
	Lights: { LightSpec }?,
	Anchors: { { Name: string, Position: { number } } }?,
	Boxes: { { any } }?, -- { centre, size, Unity material name, built-in cube? }
	Meshes: { { any } }?, -- { centre, size, Unity material name } of the other meshes
	Stairs: { { any } }?, -- { centre, size, direction down the steps }
	Materials: { [string]: { Texture: string, Color: { number }, Tiling: { number } } }?,
}

-- Maps a Unity material name to the level's surface (colour, material, texture), or nil to keep
-- the imported part's colour. `kind` is what it's for: a rebuilt "Box", Unity's built-in "Cube" (its
-- UVs run 0-1 on every face, so its texture repeats per face rather than per unit), or an imported
-- "Mesh".
export type SurfaceKind = "Box" | "Cube" | "Mesh"
export type SurfaceFor = (material: string, kind: SurfaceKind) -> LevelGeometry.Surface?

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
-- geometry only; never run code that came with an import) and hides the Unity minimap icons (flat
-- squares that only the Unity minimap camera saw; Place reads them for the minimap, then removes
-- them). Returns how many parts were unanchored.
local function isMinimapIcon(d: Instance): boolean
	return d:IsA("BasePart") and string.sub(d.Name, 1, 11) == "MinimapIcon"
end

function Imported.Sanitize(container: Instance): number
	local fixed = 0
	for _, d in container:GetDescendants() do
		if isMinimapIcon(d) then
			local p = d :: BasePart
			p.Anchored = true
			p.Transparency = 1
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
		elseif d:IsA("BaseScript") or d:IsA("ModuleScript") then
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

-- Rebuilds the meshes that are plain boxes in Unity (the layout's Boxes) as Parts, once the map is
-- lined up. Huge imported box meshes (the Arena's 750-stud walls) flicker and show through in
-- Roblox; Parts render and collide exactly, and take the level's textures (the FBX has none).
-- Set KeepMeshes = true on the map to skip this.
local function rebuildBoxes(map: Instance, layout: Layout, surfaceFor: SurfaceFor?): number
	local boxes = layout.Boxes
	if not boxes or #boxes == 0 then
		return 0
	end
	local targets = {}
	for _, b in boxes do
		local c, z = b[1], b[2]
		table.insert(targets, {
			centre = Config.ToWorld(c[1], c[2], c[3]),
			size = Vector3.new(Config.U(z[1]), Config.U(z[2]), Config.U(z[3])),
			material = b[3] or "",
			builtin = b[4] == true,
		})
	end
	local rebuilt = 0
	for _, d in map:GetDescendants() do
		if d:IsA("MeshPart") then
			local tolerance = 0.05 + 0.002 * math.max(d.Size.X, d.Size.Y, d.Size.Z)
			for i, t in targets do
				local dz = (d.Size - t.size):Abs()
				if (d.Position - t.centre).Magnitude < tolerance and math.max(dz.X, dz.Y, dz.Z) < tolerance then
					local part = Instance.new("Part")
					part.Name = d.Name
					part.Anchored = true
					part.Size = t.size
					part.CFrame = CFrame.new(t.centre)
					part.Color = d.Color
					part.Material = d.Material
					part.MaterialVariant = d.MaterialVariant
					part.Transparency = d.Transparency
					part.Reflectance = d.Reflectance
					part.CastShadow = d.CastShadow
					part.CanCollide = d.CanCollide
					part.TopSurface = Enum.SurfaceType.Smooth
					part.BottomSurface = Enum.SurfaceType.Smooth
					for name, value in d:GetAttributes() do
						part:SetAttribute(name, value)
					end
					local surface = surfaceFor and surfaceFor(t.material, if t.builtin then "Cube" else "Box")
					if surface then
						LevelGeometry.ApplySurface(part, surface)
					end
					part.Parent = d.Parent
					for _, child in d:GetChildren() do
						child.Parent = part -- imports can nest meshes under a mesh; keep them
					end
					d:Destroy()
					table.remove(targets, i)
					rebuilt += 1
					break
				end
			end
		end
	end
	return rebuilt
end

-- Gives the imported MeshParts that aren't boxes (the layout's Meshes) their Unity material: the
-- part at each mesh's centre. Its texture goes on as Textures, which Roblox projects onto the mesh
-- from each side, so they can be tinted like the boxes' (a MeshPart's own TextureID can't be).
local function paintMeshes(map: Instance, layout: Layout, surfaceFor: SurfaceFor?): number
	local meshes = layout.Meshes
	if not surfaceFor or not meshes or #meshes == 0 then
		return 0
	end
	local parts: { MeshPart } = {}
	for _, d in map:GetDescendants() do
		if d:IsA("MeshPart") then
			table.insert(parts, d)
		end
	end
	local painted = 0
	for _, m in meshes do
		local c, z = m[1], m[2]
		local centre = Config.ToWorld(c[1], c[2], c[3])
		local tolerance = 0.05 + 0.002 * Config.U(math.max(z[1], z[2], z[3]))
		local best, bestDistance = nil, tolerance
		for i, part in parts do
			local distance = (part.Position - centre).Magnitude
			if distance < bestDistance then
				best, bestDistance = i, distance
			end
		end
		local surface = best and surfaceFor(m[3] or "", "Mesh")
		if best and surface then
			LevelGeometry.ApplySurface(table.remove(parts, best) :: MeshPart, surface)
			painted += 1
		end
	end
	return painted
end

-- Covers each staircase with an invisible ramp, and takes collision off the imported stairs mesh.
-- The importer gives a mesh a simplified collision shape (stairs come out as a solid block that
-- nothing can step onto) and a script can't change it; a ramp is walkable by players and cubes.
local function addStairRamps(map: Instance, root: Instance, layout: Layout): number
	local stairs = layout.Stairs
	if not stairs or #stairs == 0 then
		return 0
	end
	local meshes: { MeshPart } = {}
	for _, d in map:GetDescendants() do
		if d:IsA("MeshPart") then
			table.insert(meshes, d)
		end
	end
	local folder = Instance.new("Folder")
	folder.Name = "StairRamps"
	for i, st in stairs do
		local c, z, down = st[1], st[2], st[3]
		local centre = Config.ToWorld(c[1], c[2], c[3])
		local tolerance = 0.05 + 0.002 * Config.U(math.max(z[1], z[2], z[3]))
		for k, mesh in meshes do
			if (mesh.Position - centre).Magnitude < tolerance then
				mesh.CanCollide = false
				mesh.CanQuery = false -- the ramp stands in for it (raycasts, projectiles)
				table.remove(meshes, k)
				break
			end
		end
		local alongX = down[1] ~= 0
		local run = Config.U(if alongX then z[1] else z[3])
		local width = Config.U(if alongX then z[3] else z[1])
		local ramp = Instance.new("WedgePart")
		ramp.Name = "Stairs Ramp " .. i
		ramp.Anchored = true
		ramp.Transparency = 1
		ramp.CastShadow = false
		ramp.Size = Vector3.new(width, Config.U(z[2]), run)
		-- A wedge's low edge is its front (-Z) face: face it down the steps.
		local downWorld = Vector3.new(down[1], 0, -down[3])
		ramp.CFrame = CFrame.lookAt(centre, centre + downWorld)
		ramp.Parent = folder
	end
	folder.Parent = root
	return #stairs
end

-- Marks the parts that reach the level's outer edge, and stand taller than a step, as NoClimb.
-- The edge comes from the layout's boxes, leaving out flat ones (floors) that run under the walls.
local OUTER_MARGIN = 3 -- Unity units
function Imported.MarkOuterWalls(map: Instance, layout: Layout): number
	local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
	for _, b in layout.Boxes or {} do
		local c, z = b[1], b[2]
		if z[2] >= 2 then
			local centre = Config.ToWorld(c[1], c[2], c[3])
			local half = Vector3.new(Config.U(z[1]), 0, Config.U(z[3])) / 2
			lo, hi = lo:Min(centre - half), hi:Max(centre + half)
		end
	end
	if lo.X == math.huge then
		return 0
	end
	local margin = Config.U(OUTER_MARGIN)
	local marked = 0
	for _, d in map:GetDescendants() do
		if d:IsA("BasePart") and d.Size.Y >= Config.U(2) then
			local half = d.Size / 2
			local a, b = d.Position - half, d.Position + half
			if a.X <= lo.X + margin or b.X >= hi.X - margin or a.Z <= lo.Z + margin or b.Z >= hi.Z - margin then
				d:SetAttribute("NoClimb", true)
				marked += 1
			end
		end
	end
	return marked
end

-- Gives the imported parts named `partName` (under `root`) a surface of their own, replacing what
-- their material gave them. A flat mesh (a floor) is swapped for a Part of the same size first, so
-- the texture tiles on it exactly as on the rebuilt floors. Returns how many it changed.
function Imported.Restyle(root: Instance, partName: string, surface: LevelGeometry.Surface): number
	local changed = 0
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and d.Name == partName then
			local target: BasePart = d
			local size = d.Size
			if d:IsA("MeshPart") and math.min(size.X, size.Y, size.Z) < 0.1 * math.max(size.X, size.Y, size.Z) then
				local part = Instance.new("Part")
				part.Name = d.Name
				part.Anchored = true
				part.Size = size
				part.CFrame = d.CFrame
				part.CanCollide = d.CanCollide
				part.TopSurface = Enum.SurfaceType.Smooth
				part.BottomSurface = Enum.SurfaceType.Smooth
				part.Parent = d.Parent
				d:Destroy()
				target = part
			else
				for _, child in d:GetChildren() do
					if child:IsA("Texture") then
						child:Destroy()
					end
				end
			end
			LevelGeometry.ApplySurface(target, surface)
			changed += 1
		end
	end
	if changed == 0 then
		warn(`Imported.Restyle: no part named "{partName}" in the level.`)
	end
	return changed
end

-- Hides the named children of the imported part `parentName` but keeps them solid: blockers that
-- in Unity have their mesh renderer off and only a collider (warns about any not found).
function Imported.HideChildren(root: Instance, parentName: string, childNames: { string })
	local parent = root:FindFirstChild(parentName, true)
	for _, name in childNames do
		local child = parent and parent:FindFirstChild(name)
		if child and child:IsA("BasePart") then
			child.Transparency = 1
			child.CastShadow = false
			child.CanCollide = true
			child.CanQuery = true
			for _, d in child:GetChildren() do
				if d:IsA("Decal") or d:IsA("Texture") or d:IsA("SurfaceAppearance") then
					d:Destroy()
				end
			end
		else
			warn(`Imported.HideChildren: no part "{name}" under "{parentName}" in the level.`)
		end
	end
end

-- Swaps an imported part (by name) for plain boxes, each { centre, size } in Unity units, with
-- `surface`: for a piece whose imported mesh is broken. The first box keeps its attributes and
-- children; the rest copy its attributes.
function Imported.ReplaceWithBoxes(root: Instance, partName: string, boxes: { { { number } } }, surface: LevelGeometry.Surface): boolean
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and d.Name == partName then
			for i, box in boxes do
				local centre, size = box[1], box[2]
				local part = Instance.new("Part")
				part.Name = d.Name
				part.Anchored = true
				part.Size = Vector3.new(Config.U(size[1]), Config.U(size[2]), Config.U(size[3]))
				part.CFrame = CFrame.new(Config.ToWorld(centre[1], centre[2], centre[3]))
				part.CanCollide = d.CanCollide
				part.TopSurface = Enum.SurfaceType.Smooth
				part.BottomSurface = Enum.SurfaceType.Smooth
				for name, value in d:GetAttributes() do
					part:SetAttribute(name, value)
				end
				LevelGeometry.ApplySurface(part, surface)
				part.Parent = d.Parent
				if i == 1 then
					for _, child in d:GetChildren() do
						if not child:IsA("Texture") then
							child.Parent = part
						end
					end
				end
			end
			d:Destroy()
			return true
		end
	end
	warn(`Imported.ReplaceWithBoxes: no part named "{partName}" in the level.`)
	return false
end

-- The minimap shapes: each Unity minimap square's footprint { x, z, width, depth, yaw degrees } in
-- world studs, read once the map is lined up. The squares are removed afterwards.
local function takeMinimapShapes(map: Instance): { { number } }
	local shapes = {}
	local function r(n: number): number
		return math.floor(n * 10 + 0.5) / 10
	end
	for _, d in map:GetDescendants() do
		if isMinimapIcon(d) then
			local p = d :: BasePart
			local _, yaw = p.CFrame:ToOrientation()
			local right = p.CFrame.RightVector
			local look = p.CFrame.LookVector
			-- The flat side may face up along any local axis; use the two lying flat.
			local w, depth = p.Size.X, p.Size.Z
			if math.abs(right.Y) > 0.7 then
				w = p.Size.Y
			elseif math.abs(look.Y) > 0.7 then
				depth = p.Size.Y
			end
			table.insert(shapes, { r(p.Position.X), r(p.Position.Z), r(w), r(depth), r(math.deg(yaw)) })
			p:Destroy()
		end
	end
	return shapes
end

-- Copies the level's model into the map root, anchored and aligned, with the scene's lights.
function Imported.Place(source: Instance, root: Instance, layout: Layout, surfaceFor: SurfaceFor?)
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
	local shapes = takeMinimapShapes(map)
	if #shapes > 0 then
		root:SetAttribute("MinimapShapes", game:GetService("HttpService"):JSONEncode(shapes))
	end
	if source:GetAttribute("KeepMeshes") ~= true then
		rebuildBoxes(map, layout, surfaceFor)
	end
	paintMeshes(map, layout, surfaceFor)
	Imported.MarkOuterWalls(map, layout)
	addStairRamps(map, root, layout)
	map.Parent = root
	Imported.AddLights(root, layout.Lights)
	if source:GetAttribute("ShowMarkers") == true and RunService:IsStudio() then
		markers(root, layout)
	end
end

return Imported
