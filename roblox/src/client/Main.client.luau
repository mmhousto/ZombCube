--!strict
-- Client entry point.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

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

-- Roblox's own health bar (top right) duplicates the HUD's; hide it. The call can fail while the
-- core scripts are still starting, so it retries.
task.spawn(function()
	for _ = 1, 20 do
		if pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Health, false) then
			return
		end
		task.wait(0.5)
	end
end)

require(Controllers.ProjectileRenderer).Start()
require(Controllers.WeaponController).Start()
require(Controllers.AimController).Start()
require(Controllers.CursorController).Start() -- hidden in play, shown in menus
require(Controllers.HudController).Start()
require(Controllers.MinimapController).Start()
require(Controllers.ShopController).Start()
require(Controllers.StatsController).Start()
require(Controllers.SoundController).Start()
require(Controllers.SettingsController).Start() -- music, volumes, invite
require(Controllers.SpectateController).Start()
require(Controllers.NameplateController).Start()
require(Controllers.GamepadMenu).Start() -- after Shop, Stats and Settings
require(Controllers.MovementController).Start()
require(Controllers.EnergyController).Start()
require(Controllers.PickupController).Start()
require(Controllers.DevController).Start() -- Studio only
