--!strict
-- Builds the current level in workspace.Map and lifts its roof while a boss is alive (BossRoof.cs).

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Levels = require(ReplicatedStorage.Shared.Levels)
local GameState = require(script.Parent.GameState)

local MapService = {}

local LIFT_HEIGHT = 60 -- BossRoof.LiftHeight (world units)
local LIFT_SECONDS = 2.5 -- BossRoof.LiftSeconds

local current: Levels.Level? = nil
local roofParts: { { part: BasePart, rest: CFrame } } = {}

function MapService.Load(levelId: string): Levels.Level
	local level = Levels.Get(levelId) or Levels.List[1]
	local old = workspace:FindFirstChild("Map")
	if old then
		old:Destroy()
	end
	-- A copy of the Arena left in Workspace (from importing it there) would fall and sit under the
	-- real map. The game loads ServerStorage.ArenaMap itself, so remove it for this play session.
	local stray = workspace:FindFirstChild("ArenaMap")
	if stray then
		warn("Removing Workspace.ArenaMap for this session: the game loads ServerStorage.ArenaMap (assets/ArenaMap.rbxm).")
		stray:Destroy()
	end
	local root = Instance.new("Model")
	root.Name = "Map"
	level.Build(root)
	root.Parent = workspace
	GameState.MapRoot = root
	GameState.LevelId = level.Id
	GameState.SetGlobal("Level", level.DisplayName)

	Lighting.Ambient = level.Lighting.Ambient
	Lighting.OutdoorAmbient = level.Lighting.Ambient
	Lighting.Brightness = level.Lighting.Brightness
	Lighting.ClockTime = level.Lighting.ClockTime

	table.clear(roofParts)
	current = level
	return level
end

function MapService.Current(): Levels.Level?
	return current
end

local function toWorld(list: { { number } }): { Vector3 }
	local out = {}
	for _, p in list do
		table.insert(out, Config.ToWorld(p[1], p[2], p[3]))
	end
	return out
end

function MapService.PlayerSpawns(): { Vector3 }
	return toWorld(if current then current.PlayerSpawns else {})
end

function MapService.EnemySpawns(): { Vector3 }
	return toWorld(if current then current.EnemySpawns else {})
end

function MapService.BossSpawns(): { Vector3 }
	if current and #current.BossSpawns > 0 then
		return toWorld(current.BossSpawns)
	end
	return MapService.EnemySpawns()
end

-- Ceilings ("* Ceiling" with their "Light *" / "Point Light *" siblings) and parts with the
-- RoofPart attribute lift away while a boss is alive, then come back.
local function collectRoof()
	table.clear(roofParts)
	local root = GameState.MapRoot
	if not root then
		return
	end
	local found: { [BasePart]: boolean } = {}
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			if string.sub(d.Name, -8) == " Ceiling" then
				found[d] = true
				for _, sibling in (d.Parent :: Instance):GetChildren() do
					if sibling:IsA("BasePart") and (string.sub(sibling.Name, 1, 6) == "Light " or string.sub(sibling.Name, 1, 12) == "Point Light ") then
						found[sibling] = true
					end
				end
			elseif d:GetAttribute("RoofPart") then
				found[d] = true
			end
		end
	end
	for p in found do
		table.insert(roofParts, { part = p, rest = p.CFrame })
	end
end

function MapService.LiftRoof(off: boolean)
	if off then
		collectRoof()
	end
	local info = TweenInfo.new(LIFT_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	local lift = Config.U(LIFT_HEIGHT)
	for _, r in roofParts do
		local goal = if off then r.rest + Vector3.new(0, lift, 0) else r.rest
		if not off then
			r.part.CanCollide = true
		end
		local tween = TweenService:Create(r.part, info, { CFrame = goal })
		tween:Play()
		if off then
			tween.Completed:Once(function()
				r.part.CanCollide = false
			end)
		end
	end
end

return MapService
