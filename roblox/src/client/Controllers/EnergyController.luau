--!strict
-- Animates the cosmetic finishes, on this client only, so they move smoothly whatever the server's
-- update rate (Assets.Finish tags what to animate):
--   * energy noise (Legend, OSU, OU, Magma, ...; Unity's ForceField shader scrolled its noise with
--     time): every noise texture is scrolled each frame;
--   * colour effects: Rainbow cycles the part's colour through the hues, Pulse brightens and dims
--     its glow.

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

function EnergyController.Start()
	RunService.RenderStepped:Connect(function()
		local t = os.clock()
		local offsets = {}
		for layer, tile in Assets.ENERGY_LAYERS do
			local d = DRIFT[layer] or DRIFT[1]
			offsets[layer] = { (t * d[1] * tile) % tile, (t * d[2] * tile) % tile }
		end
		for _, inst in CollectionService:GetTagged(Assets.ENERGY_TAG) do
			if inst:IsA("Texture") then
				local o = offsets[inst:GetAttribute("Layer") :: number? or 1] or offsets[1]
				inst.OffsetStudsU = o[1]
				inst.OffsetStudsV = o[2]
			end
		end

		local rainbow = Color3.fromHSV((t / RAINBOW_SECONDS) % 1, 0.65, 1)
		local pulse = PULSE_LOW + (1 - PULSE_LOW) * (0.5 + 0.5 * math.sin(t * PULSE_SPEED))
		for _, inst in CollectionService:GetTagged(Assets.FX_TAG) do
			if inst:IsA("BasePart") then
				local fx = inst:GetAttribute("FX")
				if fx == "Rainbow" then
					inst.Color = rainbow
				elseif fx == "Pulse" then
					local base = inst:GetAttribute("FXColor")
					if typeof(base) == "Color3" then
						inst.Color = Color3.new(0, 0, 0):Lerp(base, pulse)
					end
				end
			end
		end
	end)
end

return EnergyController
