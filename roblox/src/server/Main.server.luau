--!strict
-- Server entry point: starts every service. Order matters only where noted.

local Services = script.Parent:WaitForChild("Services")

local DataService = require(Services.DataService)
local PurchaseService = require(Services.PurchaseService)
local StoreService = require(Services.StoreService)
local Projectiles = require(Services.Projectiles)
local EnemyService = require(Services.EnemyService)
local PickupService = require(Services.PickupService)
local CombatService = require(Services.CombatService)
local GameService = require(Services.GameService)

DataService.Start()
PurchaseService.Start() -- set ProcessReceipt early so pending purchases are granted on join
StoreService.Start()
Projectiles.Start()
EnemyService.Start() -- registers collision groups used by GameService
PickupService.Start() -- creates workspace.Pickups before CombatService uses it
CombatService.Start()
GameService.Start()
