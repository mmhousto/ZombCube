--!strict
-- Moves the noise on energy finishes (Legend, OSU, OU; Unity's ForceField shader scrolled its noise
-- with time). The noise textures (Assets.Finish) carry a tag; here every one is scrolled each frame,
-- on this client only, so it moves smoothly whatever the server's update rate.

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
	end)
end

return EnergyController
