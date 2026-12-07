--!strict
-- Optional imported models. The game works without them (it falls back to coloured parts), and
-- uses them once they're in the place:
--
--   ReplicatedStorage
--     Assets               (Folder)
--       Blasters           (Folder)
--         Pistol, SMB, AB, Shotblaster, Sniper   (Models, named by Config.WeaponOrder)
--
-- Set each blaster model's pivot (Model ? Edit Pivot in Studio) at the grip, with the barrel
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

return Assets
