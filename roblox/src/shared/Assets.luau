--!strict
-- Optional imported models. The game works without them (it falls back to coloured parts), and
-- uses them once they're in the place:
--
--   ReplicatedStorage
--     Assets               (Folder)
--       Blasters           (Folder)
--         Pistol, SMB, AB, Shotblaster, Sniper   (Models, named by Config.WeaponOrder)
--
-- Set each blaster model's pivot (Model → Edit Pivot in Studio) at the grip, with the barrel
-- pointing along the pivot's front (-Z, the blue arrow's opposite). Parts with a Tint attribute
-- set to true take the colour of the player's equipped blaster cosmetic.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Assets = {}

local function folder(name: string): Instance?
	local root = ReplicatedStorage:FindFirstChild("Assets")
	return root and root:FindFirstChild(name)
end

-- Returns a fresh copy of the blaster model for a weapon, set up as a non-colliding visual, or nil.
function Assets.Blaster(weaponId: string, tint: Color3?): Model?
	local blasters = folder("Blasters")
	local source = blasters and blasters:FindFirstChild(weaponId)
	if not source or not source:IsA("Model") then
		return nil
	end
	local model = source:Clone()
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
			d.Massless = true
			if tint and d:GetAttribute("Tint") == true then
				d.Color = tint
			end
		elseif d:IsA("Script") or d:IsA("LocalScript") then
			d:Destroy() -- imported models carry no behaviour; never run scripts that came with one
		end
	end
	return model
end

-- Power-up models in ReplicatedStorage.Assets (the Unity prefab names), by power-up kind.
local POWERUP_MODELS = {
	TripleShot = "TripleShotPowerup",
	FullyAuto = "FullyAutoPowerup",
	MaxNades = "GrenadePowerUp",
	SpeedBoost = "SpeedBoostPowerup",
	x2 = "x2Powerup",
	x3 = "x3Powerup",
}

-- A copy of a power-up's model, scaled so its longest side is `size` studs, or nil if there's no
-- model with parts in it (SpeedBoost is a sprite in Unity; x2 and x3 aren't uploaded).
function Assets.Powerup(kind: string, size: number): Model?
	local root = ReplicatedStorage:FindFirstChild("Assets")
	local name = POWERUP_MODELS[kind]
	local source = root and name and root:FindFirstChild(name)
	if not source or not source:IsA("Model") or not source:FindFirstChildWhichIsA("BasePart", true) then
		return nil
	end
	local model = source:Clone()
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		elseif d:IsA("BaseScript") or d:IsA("ModuleScript") then
			d:Destroy()
		end
	end
	local extents = model:GetExtentsSize()
	local longest = math.max(extents.X, extents.Y, extents.Z)
	if longest > 0 then
		model:ScaleTo(model:GetScale() * size / longest)
	end
	return model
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
