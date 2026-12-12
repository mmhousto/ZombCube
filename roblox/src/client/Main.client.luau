--!strict
-- Client entry point.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Controllers = script.Parent:WaitForChild("Controllers")

-- Camera field of view (Unity's 90), kept if the camera is ever replaced.
local function setFov()
	local camera = workspace.CurrentCamera
	if camera then
		camera.FieldOfView = Config.FieldOfView
	end
end
setFov()
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(setFov)

require(Controllers.ProjectileRenderer).Start()
require(Controllers.WeaponController).Start()
require(Controllers.HudController).Start()
require(Controllers.MinimapController).Start()
require(Controllers.ShopController).Start()
require(Controllers.StatsController).Start()
require(Controllers.SoundController).Start()
require(Controllers.MovementController).Start()
require(Controllers.EnergyController).Start()
require(Controllers.PickupController).Start()
