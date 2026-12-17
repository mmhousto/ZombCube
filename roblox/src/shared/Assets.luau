--!strict
-- Imported models in ReplicatedStorage.Assets (a copy is roblox/assets/Assets.rbxm). The game
-- works without them (it falls back to coloured parts):
--
--   ReplicatedStorage
--     Assets                 (Folder)
--       Blasters             (Folder)
--         Pistol, SMB, AB, Shotblaster, Sniper   (Folders or Models of the imported parts)
--       TripleShotPowerup, FullyAutoPowerup, GrenadePowerUp   (power-up models)
--       Grenade              (the thrown grenade)
--
-- Imports lose their colours, so each part gets its Unity material (BlasterLook, generated from
-- the prefabs); DefaultBlaster parts take the player's blaster cosmetic. A blaster is built with
-- its pivot at the grip and its barrel facing the pivot's front (-Z), at Unity size. Set the
-- attribute KeepPivot = true on a blaster Model to keep a pivot and size you set in Studio.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AssetIds = require(script.Parent.AssetIds)
local BlasterLook = require(script.Parent.BlasterLook)
local Config = require(script.Parent.Config)

local Assets = {}

-- The 3D Importer brought the blasters in at 100 studs per Unity unit (the pistol is 60 studs).
local IMPORT_STUDS_PER_UNIT = 100

local function folder(name: string): Instance?
	local root = ReplicatedStorage:FindFirstChild("Assets")
	return root and root:FindFirstChild(name)
end

-- Copies a Model, or the parts in a Folder, into a new Model of plain, non-colliding visuals.
local function copyAsModel(source: Instance): Model?
	if not source:FindFirstChildWhichIsA("BasePart", true) then
		return nil
	end
	local model: Model
	if source:IsA("Model") then
		model = source:Clone()
	else
		model = Instance.new("Model")
		model.Name = source.Name
		for _, child in source:GetChildren() do
			child:Clone().Parent = model
		end
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
			d.Massless = true
		elseif d:IsA("BaseScript") or d:IsA("ModuleScript") then
			d:Destroy() -- imported models carry no behaviour; never run scripts that came with one
		end
	end
	return model
end

-- A metal finish for a blaster colour or skin (Cosmetics: Material, Reflectance).
export type Finish = { Material: Enum.Material?, Reflectance: number?, Energy: boolean?, Animate: string?, Color: Color3?, Colors: { Color3 }? }

-- Colours each part with its Unity material. DefaultBlaster parts take `tint`, `pattern` and `finish`.
local function applyLook(model: Model, look: string, tint: Color3?, pattern: string?, finish: Finish?)
	local parts = BlasterLook.Parts[look] or {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local name = string.gsub(d.Name, "_%d+$", "") -- the importer's "Trigger_1" is "Trigger"
			local material = parts[name]
				or (if string.match(name, "^Projectile") then "ProjectilePowerup" else "DefaultBlaster")
			local m = BlasterLook.Materials[material] or BlasterLook.Materials.DefaultBlaster
			d.Color = if material == "DefaultBlaster" and tint then tint else Color3.new(m[1], m[2], m[3])
			d.Transparency = 1 - m[4]
			d.Material = if m[5] then Enum.Material.Neon else Enum.Material.SmoothPlastic
			if material == "DefaultBlaster" then
				Assets.Pattern(d, pattern, 0.4)
				Assets.Finish(d, finish)
			end
		end
	end
end

local function centreOf(model: Model, prefix: string): Vector3?
	local sum, n = Vector3.zero, 0
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and string.sub(d.Name, 1, #prefix) == prefix then
			sum += d.Position
			n += 1
		end
	end
	return if n > 0 then sum / n else nil
end

-- Builds the box-shaped parts the 3D importer dropped (the pistol's Hand Guard, Trigger and Trigger
-- Guards) from the prefab's geometry (BlasterLook.Boxes, in the import's space). Parts already in
-- the model are left as they are.
local function addDroppedParts(model: Model, weaponId: string)
	local boxes = BlasterLook.Boxes[weaponId]
	if not boxes then
		return
	end
	local have: { [string]: boolean } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			have[(string.gsub(d.Name, "_%d+$", ""))] = true
		end
	end
	for _, b in boxes do
		local name = b[1] :: string
		if not have[name] then
			local c, e1, e2, e3 = b[3] :: { number }, b[4] :: { number }, b[5] :: { number }, b[6] :: { number }
			local x, y = Vector3.new(e1[1], e1[2], e1[3]), Vector3.new(e2[1], e2[2], e2[3])
			local z = Vector3.new(e3[1], e3[2], e3[3])
			local p = Instance.new("Part")
			p.Name = name
			p.Size = Vector3.new(x.Magnitude, y.Magnitude, z.Magnitude)
			p.CFrame = CFrame.fromMatrix(Vector3.new(c[1], c[2], c[3]), x.Unit, y.Unit) -- z = x cross y
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.CastShadow = false
			p.Massless = true
			p.Parent = model
		end
	end
end

-- A fresh copy of a weapon's blaster model, coloured, with its pivot at the grip, or nil.
function Assets.Blaster(weaponId: string, tint: Color3?, pattern: string?, finish: Finish?): Model?
	local blasters = folder("Blasters")
	local source = blasters and blasters:FindFirstChild(weaponId)
	local model = source and copyAsModel(source)
	if not model or not source then
		return nil
	end
	if source:GetAttribute("KeepPivot") ~= true then
		addDroppedParts(model, weaponId)
		local box, size = model:GetBoundingBox()
		local centre = box.Position
		local grip = centreOf(model, "Grip") or centreOf(model, "Trigger") or centre
		local muzzle = centreOf(model, "Inner Muzzle") or centreOf(model, "Muzzle")
		-- The barrel runs along Z; face it toward -Z (the pivot's front).
		local turn = if muzzle and muzzle.Z > grip.Z then CFrame.Angles(0, math.pi, 0) else CFrame.identity
		local scale = if size.Magnitude > 0 then Config.U(1) / IMPORT_STUDS_PER_UNIT else 1
		-- Where everything was in the import, for the viewmodel's animations (BlasterAnimator).
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				d:SetAttribute("ImportCFrame", d.CFrame)
			end
		end
		model:SetAttribute("ImportGrip", grip)
		model:SetAttribute("ImportTurn", turn)
		model:SetAttribute("ImportScale", scale)
		model.WorldPivot = CFrame.new(grip) * turn
		if scale ~= 1 then
			model:ScaleTo(model:GetScale() * scale)
		end
	end
	applyLook(model, weaponId, tint, pattern, finish) -- after scaling, so the pattern's tile size holds
	return model
end

-- A thrown grenade (ReplicatedStorage.Assets.Grenade, Grenade.prefab) at Unity size (the prefab is
-- scaled 2x), pivoted at its centre, or nil.
function Assets.Grenade(): Model?
	local source = folder("Grenade")
	local model = source and copyAsModel(source)
	if not model then
		return nil
	end
	local box = model:GetBoundingBox()
	model.WorldPivot = box
	model:ScaleTo(model:GetScale() * 2 * Config.U(1) / IMPORT_STUDS_PER_UNIT)
	applyLook(model, "Grenade", nil, nil)
	return model
end

-- Power-up models in ReplicatedStorage.Assets (the Unity prefab names), by power-up kind, and the
-- part materials they use.
local POWERUP_MODELS = {
	TripleShot = { Model = "TripleShotPowerup", Look = "Pistol" },
	FullyAuto = { Model = "FullyAutoPowerup", Look = "Pistol" },
	MaxNades = { Model = "GrenadePowerUp", Look = "GrenadePowerUp" },
}

-- A copy of a power-up's model, scaled so its longest side is `size` studs, or nil. SpeedBoost
-- (a sprite in Unity), x2 and x3 have no model: the pickup shows their icon or text instead.
function Assets.Powerup(kind: string, size: number): Model?
	local info = POWERUP_MODELS[kind]
	local source = info and folder(info.Model)
	local model = source and copyAsModel(source)
	if not model or not info then
		return nil
	end
	local extents = model:GetExtentsSize()
	local longest = math.max(extents.X, extents.Y, extents.Z)
	if longest > 0 then
		model:ScaleTo(model:GetScale() * size / longest)
	end
	applyLook(model, info.Look, Color3.new(1, 1, 1), nil)
	return model
end

-- The energy finish (Unity's ForceField shader: glow in the item's colour, broken up by scrolling
-- noise): a Neon part under a noise texture on every face. The textures carry the ENERGY_TAG tag;
-- each client scrolls them (EnergyController), so they move smoothly for everyone.
Assets.ENERGY_TAG = "EnergyNoise"
Assets.FX_TAG = "ColorFX" -- parts whose colour is animated (attributes FX and FXColor)
-- Two layers of the noise, of different sizes (studs per tile), drifting different ways
-- (EnergyController): where they overlap the glow goes darker, and the pattern doesn't repeat.
Assets.ENERGY_LAYERS = { 3, 4.7 }

local function setEnergy(part: BasePart, on: boolean)
	for _, child in part:GetChildren() do
		if child:IsA("Texture") and child.Name == "EnergyNoise" then
			child:Destroy()
		end
	end
	if not on or not AssetIds.ForceFieldNoise then
		return
	end
	for layer, tile in Assets.ENERGY_LAYERS do
		for _, face in Enum.NormalId:GetEnumItems() do
			local t = Instance.new("Texture")
			t.Name = "EnergyNoise"
			t.Texture = AssetIds.ForceFieldNoise
			t.Face = face
			t.StudsPerTileU = tile
			t.StudsPerTileV = tile
			t:SetAttribute("Layer", layer)
			t:AddTag(Assets.ENERGY_TAG)
			t.Parent = part
		end
	end
end

-- Gives a part a special finish (gold, energy, ...), or with none puts back the material it had
-- before the first finish (so a character keeps its own look when the skin changes back).
function Assets.Finish(part: BasePart, finish: Finish?)
	if part:GetAttribute("BaseMaterial") == nil then
		part:SetAttribute("BaseMaterial", part.Material.Name)
		part:SetAttribute("BaseReflectance", part.Reflectance)
	end
	local energy = finish ~= nil and finish.Energy == true
	setEnergy(part, energy)
	-- Animated colour (rainbow, pulse): EnergyController changes the part's colour on each client,
	-- from the colour kept here.
	local animate = finish and finish.Animate
	if animate then
		part:SetAttribute("FX", animate)
		part:SetAttribute("FXColor", finish and finish.Color or part.Color)
		-- Shift: the colours as a looping ColorSequence (attributes can't hold lists).
		local colors = finish and finish.Colors
		if colors and #colors > 0 then
			local keys = {}
			for i, c in colors do
				table.insert(keys, ColorSequenceKeypoint.new((i - 1) / #colors, c))
			end
			table.insert(keys, ColorSequenceKeypoint.new(1, colors[1]))
			part:SetAttribute("FXColors", ColorSequence.new(keys))
		else
			part:SetAttribute("FXColors", nil)
		end
		part:AddTag(Assets.FX_TAG)
	else
		part:SetAttribute("FX", nil)
		part:SetAttribute("FXColor", nil)
		part:SetAttribute("FXColors", nil)
		part:RemoveTag(Assets.FX_TAG)
	end
	if energy then
		-- Without the uploaded noise, Roblox's own (see-through, shimmering) ForceField material.
		part.Material = if AssetIds.ForceFieldNoise then Enum.Material.Neon else Enum.Material.ForceField
		part.Reflectance = 0
	elseif finish and finish.Material then
		part.Material = finish.Material
		part.Reflectance = finish.Reflectance or 0
	else
		local name = part:GetAttribute("BaseMaterial")
		local ok, material = pcall(function()
			return (Enum.Material :: any)[name]
		end)
		part.Material = if ok and material then material else Enum.Material.Plastic
		part.Reflectance = tonumber(part:GetAttribute("BaseReflectance")) or 0
	end
end

-- Light given off by a glowing skin (Radiant), in the part's colour; EnergyController keeps it
-- matching while the colour changes.
function Assets.Glow(part: BasePart, on: boolean, color: Color3)
	local old = part:FindFirstChild("SkinGlow")
	if old then
		old:Destroy()
	end
	if not on then
		return
	end
	local light = Instance.new("PointLight")
	light.Name = "SkinGlow"
	light.Color = color
	light.Brightness = 2
	light.Range = 10
	light.Shadows = false
	light.Parent = part
end

-- Sparkles on a skin (Diamond): a few small glints drifting off the body. The image is Roblox's own
-- built-in sparkle texture.
function Assets.Sparkle(part: BasePart, on: boolean, color: Color3?)
	local old = part:FindFirstChild("SkinSparkle")
	if old then
		old:Destroy()
	end
	if not on then
		return
	end
	local e = Instance.new("ParticleEmitter")
	e.Name = "SkinSparkle"
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.Color = ColorSequence.new(Color3.new(1, 1, 1), color or Color3.new(1, 1, 1))
	e.LightEmission = 1
	e.Rate = 6
	e.Lifetime = NumberRange.new(0.4, 0.8)
	e.Speed = NumberRange.new(0.5, 1.5)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.3, 0.35), NumberSequenceKeypoint.new(1, 0) })
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-90, 90)
	e.Parent = part
end

-- Covers a part with a patterned cosmetic's texture (Unity: the cosmetic material's texture).
-- Removes an earlier pattern first; textureId nil just removes it.
function Assets.Pattern(part: BasePart, textureId: string?, studsPerTile: number?)
	for _, child in part:GetChildren() do
		if child:IsA("Texture") and child.Name == "Pattern" then
			child:Destroy()
		end
	end
	if not textureId then
		return
	end
	local tile = studsPerTile or 1
	for _, face in Enum.NormalId:GetEnumItems() do
		local t = Instance.new("Texture")
		t.Name = "Pattern"
		t.Texture = textureId
		t.Face = face
		t.StudsPerTileU = tile
		t.StudsPerTileV = tile
		t.Parent = part
	end
end

return Assets
