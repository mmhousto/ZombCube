--!strict
-- Moves the noise on energy finishes (Legend, OSU, OU; Unity's ForceField shader scrolled its noise
-- with time). The noise textures (Assets.Finish) carry a tag; here every one is scrolled each frame,
-- on this client only, so it moves smoothly whatever the server's update rate.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Assets = require(ReplicatedStorage.Shared.Assets)

local EnergyController = {}

-- Unity: _Scroll_Speed 0.1 (a tenth of the noise per second). Two directions at different speeds,
-- so it drifts rather than slides.
local SPEED_U = 0.1 * Assets.ENERGY_TILE * 2 -- studs per second
local SPEED_V = 0.1 * Assets.ENERGY_TILE * 3

function EnergyController.Start()
	RunService.RenderStepped:Connect(function()
		local tile = Assets.ENERGY_TILE
		local t = os.clock()
		local u, v = (t * SPEED_U) % tile, (t * SPEED_V) % tile
		for _, inst in CollectionService:GetTagged(Assets.ENERGY_TAG) do
			if inst:IsA("Texture") then
				inst.OffsetStudsU = u
				inst.OffsetStudsV = v
			end
		end
	end)
end

return EnergyController
