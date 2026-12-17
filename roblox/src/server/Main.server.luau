--!strict
-- Server entry point: starts every service. Order matters only where noted.

local Services = script.Parent:WaitForChild("Services")

local DataService = require(Services.DataService)
local PurchaseService = require(Services.PurchaseService)
local StoreService = require(Services.StoreService)
local AvatarSkinService = require(Services.AvatarSkinService)
local CrateService = require(Services.CrateService)
local Projectiles = require(Services.Projectiles)
local EnemyService = require(Services.EnemyService)
local PickupService = require(Services.PickupService)
local CombatService = require(Services.CombatService)
local GameService = require(Services.GameService)
local StatsService = require(Services.StatsService)
local DevService = require(Services.DevService)

DataService.Start()
PurchaseService.Start() -- set ProcessReceipt early so pending purchases are granted on join
StoreService.Start()
AvatarSkinService.Start() -- each player's avatar, for the My Avatar skin
CrateService.Start()
StatsService.Start() -- leaderstats and the stats remotes
Projectiles.Start()
EnemyService.Start() -- registers collision groups used by GameService
PickupService.Start() -- creates workspace.Pickups before CombatService uses it
CombatService.Start()
GameService.Start()
DevService.Start() -- Studio only: test tools; does nothing in a live server
