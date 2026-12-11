--!strict
-- Client entry point.

local Controllers = script.Parent:WaitForChild("Controllers")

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
