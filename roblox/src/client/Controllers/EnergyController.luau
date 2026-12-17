--!strict
-- Animates the cosmetic finishes, on this client only, so they move smoothly whatever the server's
-- update rate (Assets.Finish tags what to animate):
--   * energy noise (Legend, OSU, OU, Magma, ...; Unity's ForceField shader scrolled its noise with
--     time): every noise texture is scrolled each frame;
--   * colour effects: Rainbow cycles the part's colour through the hues, Pulse brightens and dims
--     its glow, Shift flows through the item's own colours (Mythic); a glowing skin's light
--     (Radiant) follows its colour.
--
-- Cost: an energy character has a dozen textures per body part, so a full server has well over a
-- thousand. The tagged instances are tracked as they come and go (no list built each frame), and
-- only those near the camera are animated; that set is refreshed a few times a second.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Assets = require(ReplicatedStorage.Shared.Assets)

local EnergyController = {}

-- Drift of each noise layer (Assets.ENERGY_LAYERS), in tiles per second along U and V. Slow, and
-- the layers go different ways so the pattern churns rather than slides.
local DRIFT = {
	{ 0.1, 0.15 }, -- half the speed it had before
	{ -0.08, 0.06 },
}

local RAINBOW_SECONDS = 6 -- once round the colour wheel
local PULSE_SPEED = 2.5 -- radians per second
local PULSE_LOW = 0.45 -- the glow's dimmest, as a share of the item's colour
local SHIFT_SECONDS = 5 -- once through a Shift item's colours

-- The colour of a looping ColorSequence at x (0..1).
local function sample(seq: ColorSequence, x: number): Color3
	local keys = seq.Keypoints
	for i = 1, #keys - 1 do
		local a, b = keys[i], keys[i + 1]
		if x <= b.Time then
			local span = b.Time - a.Time
			return a.Value:Lerp(b.Value, if span > 0 then (x - a.Time) / span else 0)
		end
	end
	return keys[#keys].Value
end

local NEAR = 150 -- studs from the camera: farther away the motion can't be seen
local REFRESH = 0.5 -- seconds between rebuilding the nearby sets

-- Every tagged instance, kept up to date by the tag's signals.
local function track(tag: string): { [Instance]: boolean }
	local set: { [Instance]: boolean } = {}
	for _, inst in CollectionService:GetTagged(tag) do
		set[inst] = true
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(inst)
		set[inst] = true
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(inst)
		set[inst] = nil
	end)
	return set
end

-- Where an instance is, for the distance check. One in a ViewportFrame (the shop's preview) is
-- always on screen: it counts as at the camera.
local function positionOf(inst: Instance, camera: Vector3): Vector3?
	if inst:FindFirstAncestorOfClass("ViewportFrame") then
		return camera
	end
	local part = if inst:IsA("BasePart") then inst else inst.Parent
	return if part and part:IsA("BasePart") then part.Position else nil
end

function EnergyController.Start()
	local textures = track(Assets.ENERGY_TAG)
	local fxParts = track(Assets.FX_TAG)
	local nearLayer1: { Texture } = {}
	local nearLayer2: { Texture } = {}
	local nearParts: { BasePart } = {}
	local nextRefresh = 0

	local function refresh(camera: Vector3)
		table.clear(nearLayer1)
		table.clear(nearLayer2)
		table.clear(nearParts)
		for inst in textures do
			local at = positionOf(inst, camera)
			if inst:IsA("Texture") and at and (at - camera).Magnitude < NEAR then
				table.insert(if inst:GetAttribute("Layer") == 2 then nearLayer2 else nearLayer1, inst)
			end
		end
		for inst in fxParts do
			local at = positionOf(inst, camera)
			if inst:IsA("BasePart") and at and (at - camera).Magnitude < NEAR then
				table.insert(nearParts, inst)
			end
		end
	end

	RunService.RenderStepped:Connect(function()
		local t = os.clock()
		if t >= nextRefresh then
			nextRefresh = t + REFRESH
			refresh(workspace.CurrentCamera.CFrame.Position)
		end

		local u1, v1, u2, v2 = 0, 0, 0, 0
		do
			local tile1, tile2 = Assets.ENERGY_LAYERS[1], Assets.ENERGY_LAYERS[2] or Assets.ENERGY_LAYERS[1]
			u1, v1 = (t * DRIFT[1][1] * tile1) % tile1, (t * DRIFT[1][2] * tile1) % tile1
			u2, v2 = (t * DRIFT[2][1] * tile2) % tile2, (t * DRIFT[2][2] * tile2) % tile2
		end
		for _, tex in nearLayer1 do
			tex.OffsetStudsU, tex.OffsetStudsV = u1, v1
		end
		for _, tex in nearLayer2 do
			tex.OffsetStudsU, tex.OffsetStudsV = u2, v2
		end

		if #nearParts > 0 then
			local rainbow = Color3.fromHSV((t / RAINBOW_SECONDS) % 1, 0.65, 1)
			local pulse = PULSE_LOW + (1 - PULSE_LOW) * (0.5 + 0.5 * math.sin(t * PULSE_SPEED))
			for _, part in nearParts do
				local fx = part:GetAttribute("FX")
				if fx == "Rainbow" then
					part.Color = rainbow
				elseif fx == "Pulse" then
					local base = part:GetAttribute("FXColor")
					if typeof(base) == "Color3" then
						part.Color = Color3.new(0, 0, 0):Lerp(base, pulse)
					end
				elseif fx == "Shift" then
					local seq = part:GetAttribute("FXColors")
					if typeof(seq) == "ColorSequence" then
						part.Color = sample(seq, (t / SHIFT_SECONDS) % 1)
					end
				end
				-- A glowing skin's light (Radiant) follows its colour.
				local glow = part:FindFirstChild("SkinGlow")
				if glow and glow:IsA("PointLight") then
					glow.Color = part.Color
				end
			end
		end
	end)
end

return EnergyController
