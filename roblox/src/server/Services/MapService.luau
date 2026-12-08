--!strict
-- Builds the current level in workspace.Map and lifts its roof while a boss is alive (BossRoof.cs).

local HttpService = game:GetService("HttpService")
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

-- Level models left in Workspace (the 3D Importer puts imports there) are unanchored, so they fall
-- and pile up under the real map. The game loads levels from ServerStorage, so take them out of
-- this play session, and anchor anything else loose in Workspace. Runs once, before anyone spawns.
local cleaned = false
function MapService.CleanWorkspace()
	if cleaned then
		return
	end
	cleaned = true
	for _, child in workspace:GetChildren() do
		local lower = string.lower(child.Name)
		local isLevel = string.find(lower, "arena", 1, true)
			or string.find(lower, "spaceship", 1, true)
			or string.find(lower, "theat", 1, true)
		if isLevel and (child:IsA("Model") or child:IsA("Folder") or child:IsA("BasePart")) then
			warn(`Removed Workspace.{child.Name} for this session: levels are loaded from ServerStorage. Delete it from Workspace in Studio.`)
			child:Destroy()
		end
	end
	local loose = {}
	for _, d in workspace:GetDescendants() do
		if d:IsA("BasePart") and not d.Anchored and not d:IsDescendantOf(workspace.Terrain) then
			d.Anchored = true
			table.insert(loose, d:GetFullName())
		end
	end
	if #loose > 0 then
		warn(`Anchored {#loose} loose parts in Workspace, e.g. {table.concat(loose, ", ", 1, math.min(5, #loose))}`)
	end
end

-- The minimap's shapes for clients: the Unity minimap squares of an imported level (Imported.Place),
-- or else the footprints of the level's solid parts taller than a step. A StringValue in
-- ReplicatedStorage, so every client has the whole map whatever streams in.
local MAX_SHAPES = 1500
local function publishMinimap(root: Instance)
	local json = root:GetAttribute("MinimapShapes")
	if type(json) ~= "string" then
		local shapes = {}
		local function r(n: number): number
			return math.floor(n * 10 + 0.5) / 10
		end
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") and d.Transparency < 0.9 and d.Size.Y >= Config.U(1.5) and #shapes < MAX_SHAPES then
				local cf, size = d.CFrame, d.Size
				local _, yaw = cf:ToOrientation()
				if math.abs(cf.UpVector.Y) > 0.9 then
					table.insert(shapes, { r(cf.X), r(cf.Z), r(size.X), r(size.Z), r(math.deg(yaw)) })
				end
			end
		end
		json = HttpService:JSONEncode(shapes)
	end
	local value = ReplicatedStorage:FindFirstChild("MinimapShapes")
	if not value then
		value = Instance.new("StringValue")
		value.Name = "MinimapShapes"
		value.Parent = ReplicatedStorage
	end
	(value :: StringValue).Value = json :: string
end

function MapService.Load(levelId: string): Levels.Level
	local level = Levels.Get(levelId) or Levels.List[1]
	local old = workspace:FindFirstChild("Map")
	if old then
		old:Destroy()
	end
	MapService.CleanWorkspace()
	local root = Instance.new("Model")
	root.Name = "Map"
	level.Build(root)
	publishMinimap(root)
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

-- Ceilings ("* Ceiling" / "* Roof", also in imported maps, with their "Light *" / "Point Light *" siblings) and parts with the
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
			if string.sub(d.Name, -8) == " Ceiling" or string.sub(d.Name, -5) == " Roof" then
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
