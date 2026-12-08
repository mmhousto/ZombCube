--!strict
-- The minimap (Unity: MinimapCamera.prefab, MiniMapBorder, MinimapIcon/MinimapIconSqaure). Unity's
-- was an orthographic camera above the player, turning with them, 40 units across, that saw only
-- the level's minimap squares and a dot on each player and cube. Here it's drawn in 2D: the
-- level's shapes (ReplicatedStorage.MinimapShapes, from MapService), your arrow in the middle,
-- teammates and cubes as dots, with the map turning so you always face up.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Config = require(ReplicatedStorage.Shared.Config)
local UI = require(script.Parent.UI)

local player = Players.LocalPlayer
local MinimapController = {}

local SIZE = 200 -- pixels across
local VIEW = Config.U(40) -- studs across (Unity: orthographic size 20)
local SCALE = SIZE / VIEW -- pixels per stud
local BACKGROUND = Color3.fromRGB(49, 77, 121) -- the Unity minimap camera's background
local SHAPE = Color3.fromRGB(205, 210, 220)
local TEAMMATE = UI.Accent
-- Unity's cube icons: red, and dark green for the fast cube.
local CUBE = Color3.fromRGB(255, 0, 0)
local FAST_CUBE = Color3.fromRGB(12, 82, 0)

local function global(name: string): any
	return ReplicatedStorage:GetAttribute(name)
end

function MinimapController.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "ZombCubeMinimap"
	gui.ResetOnSpawn = false
	gui.Parent = player:WaitForChild("PlayerGui")

	-- A CanvasGroup clips its (rotated) contents to the round frame.
	local map = Instance.new("CanvasGroup")
	map.Name = "Minimap"
	map.AnchorPoint = Vector2.new(0, 1)
	map.Position = UDim2.new(0, 20, 1, -84)
	map.Size = UDim2.fromOffset(SIZE, SIZE)
	map.BackgroundColor3 = BACKGROUND
	map.BorderSizePixel = 0
	map.Parent = gui
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0.5, 0)
	round.Parent = map
	local border = Instance.new("UIStroke")
	border.Color = Color3.new(0, 0, 0) -- MiniMapBorder
	border.Thickness = 3
	border.Parent = map

	-- pivot: at the centre, turned with the camera. world: under it, moved so you're at the centre.
	local pivot = Instance.new("Frame")
	pivot.Name = "Pivot"
	pivot.AnchorPoint = Vector2.new(0.5, 0.5)
	pivot.Position = UDim2.fromScale(0.5, 0.5)
	pivot.Size = UDim2.fromOffset(0, 0)
	pivot.BackgroundTransparency = 1
	pivot.Parent = map
	local world = Instance.new("Frame")
	world.Name = "World"
	world.Size = UDim2.fromOffset(0, 0)
	world.BackgroundTransparency = 1
	world.Parent = pivot
	local shapes = Instance.new("Folder")
	shapes.Name = "Shapes"
	shapes.Parent = world
	local dots = Instance.new("Folder")
	dots.Name = "Dots"
	dots.Parent = world

	UI.Label(map, {
		Name = "You",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(16, 16),
		Text = "▲",
		TextStrokeTransparency = 0,
		ZIndex = 3,
	})

	local function drawShapes()
		shapes:ClearAllChildren()
		local value = ReplicatedStorage:FindFirstChild("MinimapShapes")
		if not value or not value:IsA("StringValue") then
			return
		end
		local ok, list = pcall(HttpService.JSONDecode, HttpService, value.Value)
		if not ok or type(list) ~= "table" then
			return
		end
		for _, s in list do
			if type(s) == "table" and #s >= 5 then
				local f = Instance.new("Frame")
				f.AnchorPoint = Vector2.new(0.5, 0.5)
				f.Position = UDim2.fromOffset(s[1] * SCALE, s[2] * SCALE)
				f.Size = UDim2.fromOffset(math.max(1, s[3] * SCALE), math.max(1, s[4] * SCALE))
				f.Rotation = -s[5]
				f.BackgroundColor3 = SHAPE
				f.BorderSizePixel = 0
				f.Parent = shapes
			end
		end
	end

	local function watchShapes(value: Instance)
		if value:IsA("StringValue") then
			value.Changed:Connect(drawShapes)
			drawShapes()
		end
	end
	local existing = ReplicatedStorage:FindFirstChild("MinimapShapes")
	if existing then
		watchShapes(existing)
	end
	ReplicatedStorage.ChildAdded:Connect(function(child)
		if child.Name == "MinimapShapes" then
			watchShapes(child)
		end
	end)

	-- Dots for teammates and cubes, reused frame to frame.
	local pool: { Frame } = {}
	local function dot(i: number, position: Vector3, size: number, color: Color3)
		local f = pool[i]
		if not f then
			f = Instance.new("Frame")
			f.AnchorPoint = Vector2.new(0.5, 0.5)
			f.BorderSizePixel = 0
			f.ZIndex = 2
			UI.Corner(f, 99)
			f.Parent = dots
			pool[i] = f
		end
		f.Visible = true
		f.Position = UDim2.fromOffset(position.X * SCALE, position.Z * SCALE)
		f.Size = UDim2.fromOffset(size, size)
		f.BackgroundColor3 = color
	end

	RunService.RenderStepped:Connect(function()
		local phase = global("Phase")
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		map.Visible = root ~= nil and phase ~= "GameOver" and phase ~= "Waiting"
		if not map.Visible or not root then
			return
		end
		local here = root.Position
		world.Position = UDim2.fromOffset(-here.X * SCALE, -here.Z * SCALE)
		-- Turn the map so the way the camera faces is up (Unity's minimap camera turned with you).
		local look = workspace.CurrentCamera.CFrame.LookVector
		if Vector2.new(look.X, look.Z).Magnitude > 1e-3 then
			pivot.Rotation = -math.deg(math.atan2(look.X, -look.Z))
		end

		local n = 0
		for _, other in Players:GetPlayers() do
			local r = other ~= player and other.Character and other.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if r then
				n += 1
				dot(n, r.Position, 9, TEAMMATE)
			end
		end
		local enemies = workspace:FindFirstChild("Enemies")
		if enemies then
			for _, model in enemies:GetChildren() do
				local body = model:IsA("Model") and model.PrimaryPart
				if body then
					n += 1
					dot(n, body.Position, math.clamp(body.Size.X * SCALE, 6, 30), if model.Name == "FastCube" then FAST_CUBE else CUBE)
				end
			end
		end
		for i = n + 1, #pool do
			pool[i].Visible = false
		end
	end)
end

return MinimapController
