--!strict
-- The minimap (Unity: MinimapCamera.prefab, MiniMapBorder, MinimapIcon/MinimapIconSqaure). Unity's
-- was an orthographic camera above the player, turning with them, 40 units across, that saw only
-- the level's minimap squares and a dot on each player and cube. Here it's drawn in 2D: the
-- level's shapes in their in-game colours (ReplicatedStorage.MinimapShapes, from MapService),
-- your arrow in the middle, teammates and cubes as dots, with the map turning so you always face up.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Config = require(ReplicatedStorage.Shared.Config)
local UI = require(script.Parent.UI)

local player = Players.LocalPlayer
local MinimapController = {}

local SIZE = 130 -- pixels across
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

-- Shapes and dots are flat parts in a ViewportFrame seen from straight above: a ViewportFrame
-- only ever draws inside its own frame, so nothing spills over the screen.
local FOV = 10 -- degrees; narrow so the view is nearly flat
local HEIGHT = (VIEW / 2) / math.tan(math.rad(FOV / 2))
local SHAPE_THICKNESS = 0.2
local LAYERS = 20
local LAYER_GAP = 0.12 -- studs; depth precision at HEIGHT is about 0.07
local DOT_Y = LAYERS * LAYER_GAP + 1

local function flatPart(color: Color3): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Color = color
	return p
end

local function hexColor(value: any): Color3
	if type(value) == "string" and string.match(value, "^%x%x%x%x%x%x$") then
		return Color3.fromHex(value)
	end
	return SHAPE
end

function MinimapController.Start()
	local gui = Instance.new("ScreenGui")
	UI.AutoScale(gui) -- shrink to fit small screens (UI.AutoScale)
	gui.Name = "ZombCubeMinimap"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- y = 0 is just below Roblox's UI
	gui.Parent = player:WaitForChild("PlayerGui")

	local map = Instance.new("ViewportFrame")
	map.Name = "Minimap"
	map.Position = UDim2.fromOffset(20, 64) -- top left, under the score and multiplier (HudController)
	map.Size = UDim2.fromOffset(SIZE, SIZE)
	map.BackgroundColor3 = BACKGROUND
	map.BorderSizePixel = 0
	-- Flat, even light, so each part shows its own colour.
	map.Ambient = Color3.new(1, 1, 1)
	map.LightColor = Color3.new(0, 0, 0)
	map.Parent = gui
	local border = Instance.new("UIStroke")
	border.Color = Color3.new(0, 0, 0) -- MiniMapBorder
	border.Thickness = 3
	border.Parent = map

	local camera = Instance.new("Camera")
	camera.FieldOfView = FOV
	camera.Parent = map
	map.CurrentCamera = camera
	local shapes = Instance.new("Model")
	shapes.Name = "Shapes"
	shapes.Parent = map
	local dots = Instance.new("Model")
	dots.Name = "Dots"
	dots.Parent = map

	UI.Label(map, {
		Name = "You",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(12, 12),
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
		local valid = {}
		for _, s in list do
			if type(s) == "table" and #s >= 5 and type(s[1]) == "number" and type(s[2]) == "number"
				and type(s[3]) == "number" and type(s[4]) == "number" and type(s[5]) == "number" then
				table.insert(valid, s)
			end
		end
		-- Bigger shapes underneath, smaller on top, in a few layers far enough apart not to flicker.
		table.sort(valid, function(a, b)
			return a[3] * a[4] > b[3] * b[4]
		end)
		for i, s in valid do
			local part = flatPart(hexColor(s[6]))
			local layer = math.floor((i - 1) / #valid * LAYERS)
			if s[7] == 1 then
				-- Round props: a flat disc (a cylinder on end; its axis is X).
				local diameter = math.max(0.05, s[3], s[4])
				part.Shape = Enum.PartType.Cylinder
				part.Size = Vector3.new(SHAPE_THICKNESS, diameter, diameter)
				part.CFrame = CFrame.new(s[1], layer * LAYER_GAP, s[2]) * CFrame.Angles(0, 0, math.rad(90))
			else
				part.Size = Vector3.new(math.max(0.05, s[3]), SHAPE_THICKNESS, math.max(0.05, s[4]))
				part.CFrame = CFrame.new(s[1], layer * LAYER_GAP, s[2]) * CFrame.Angles(0, math.rad(s[5]), 0)
			end
			part.Parent = shapes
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

	-- Dots for teammates and cubes, reused frame to frame. Sizes are in pixels on the minimap. Each
	-- remembers what it was last set to, so only its position is written every frame.
	type Dot = { part: Part, pixels: number, color: Color3, shown: boolean }
	local pool: { Dot } = {}
	local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- a cylinder's axis is its X: stand it on end
	local function dot(i: number, position: Vector3, pixels: number, color: Color3)
		local d = pool[i]
		if not d then
			local p = flatPart(color)
			p.Shape = Enum.PartType.Cylinder
			p.Parent = dots
			d = { part = p, pixels = -1, color = color, shown = true }
			pool[i] = d
		end
		local p = d.part
		if not d.shown then
			d.shown = true
			p.Transparency = 0
		end
		if d.pixels ~= pixels then
			d.pixels = pixels
			local studs = pixels / SCALE
			p.Size = Vector3.new(SHAPE_THICKNESS, studs, studs)
		end
		if d.color ~= color then
			d.color = color
			p.Color = color
		end
		p.CFrame = CFrame.new(position.X, DOT_Y, position.Z) * UPRIGHT
	end
	-- Only what can be on the map: out to the square's corners (it turns with you) plus a big dot's half.
	local REACH = VIEW / 2 * math.sqrt(2) + 24 / SCALE / 2

	RunService.RenderStepped:Connect(function()
		local phase = global("Phase")
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		map.Visible = root ~= nil and phase ~= "GameOver" and phase ~= "Waiting"
		if not map.Visible or not root then
			return
		end
		local here = root.Position
		-- Straight down on you, turned so the way the camera faces is up (Unity's minimap camera turned with you).
		local look = workspace.CurrentCamera.CFrame.LookVector
		local forward = Vector3.new(look.X, 0, look.Z)
		if forward.Magnitude < 1e-3 then
			forward = camera.CFrame.UpVector
		end
		camera.CFrame = CFrame.lookAt(Vector3.new(here.X, HEIGHT, here.Z), Vector3.new(here.X, 0, here.Z), forward.Unit)

		local function onMap(at: Vector3): boolean
			local dx, dz = at.X - here.X, at.Z - here.Z
			return dx * dx + dz * dz < REACH * REACH
		end
		local n = 0
		for _, other in Players:GetPlayers() do
			local r = other ~= player and other.Character and other.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if r and onMap(r.Position) then
				n += 1
				dot(n, r.Position, 7, TEAMMATE)
			end
		end
		local enemies = workspace:FindFirstChild("Enemies")
		if enemies then
			for _, model in enemies:GetChildren() do
				local body = model:IsA("Model") and model.PrimaryPart
				if body and onMap(body.Position) then
					n += 1
					dot(n, body.Position, math.clamp(body.Size.X * SCALE, 4, 24), if model.Name == "FastCube" then FAST_CUBE else CUBE)
				end
			end
		end
		for i = n + 1, #pool do
			local d = pool[i]
			if d.shown then
				d.shown = false
				d.part.Transparency = 1
			end
		end
	end)
end

return MinimapController
