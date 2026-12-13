--!strict
-- The weapon wheel (Unity's weapon-select UI): opens while Q / gamepad Y / the Swap button is held
-- for 0.75 s and closes on the next press. Each weapon sits round a ring with a 3D view of its
-- blaster; weapons not owned yet are dimmed. Click or tap a slot, point the left stick at one and
-- press A, or press 1-5. The mouse is free while the wheel is open (a Modal button).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Assets = require(ReplicatedStorage.Shared.Assets)
local Config = require(ReplicatedStorage.Shared.Config)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local UI = require(script.Parent.UI)

local player = Players.LocalPlayer
local WeaponWheel = {}

local RADIUS = 170 -- px from the centre to each slot's centre
local SLOT = 150 -- slot size in px
local STICK_DEAD = 0.5

local gui: ScreenGui? = nil
local slots: { [string]: { frame: TextButton, label: TextLabel, view: ViewportFrame } } = {}
local builtFor: string? = nil -- the Blaster cosmetic the views were built with
local open = false
local picked: ((string) -> ())? = nil
local stickChoice: string? = nil

local function owned(): { string }
	return string.split(player:GetAttribute("OwnedWeapons") or "Pistol", ",")
end

-- Frames a blaster model in a ViewportFrame, side on.
local function fillView(view: ViewportFrame, weaponId: string)
	view:ClearAllChildren()
	local blaster = Cosmetics.Get(player:GetAttribute("Blaster") or Cosmetics.Default)
	local model = Assets.Blaster(weaponId, if blaster then blaster.Color else nil, blaster and blaster.Texture, blaster)
	local cam = Instance.new("Camera")
	cam.FieldOfView = 30
	cam.Parent = view
	view.CurrentCamera = cam
	if not model then
		return
	end
	model:PivotTo(CFrame.identity)
	model.Parent = view
	local box, size = model:GetBoundingBox()
	local reach = size.Magnitude / 2 / math.tan(math.rad(cam.FieldOfView / 2))
	-- The barrel points along -Z: look from the +X side, slightly above.
	local eye = box.Position + Vector3.new(1, 0.25, 0).Unit * reach
	cam.CFrame = CFrame.lookAt(eye, box.Position)
end

local function build()
	local g = Instance.new("ScreenGui")
	g.Name = "ZombCubeWeaponWheel"
	g.ResetOnSpawn = false
	g.DisplayOrder = 20
	g.IgnoreGuiInset = true
	g.Enabled = false

	-- A full-screen Modal button: frees the mouse in first person and closes the wheel on a miss.
	local back = Instance.new("TextButton")
	back.Name = "Back"
	back.Text = ""
	back.Size = UDim2.fromScale(1, 1)
	back.BackgroundColor3 = Color3.new(0, 0, 0)
	back.BackgroundTransparency = 0.6
	back.AutoButtonColor = false
	back.Modal = true
	back.Selectable = false
	back.Parent = g
	back.Activated:Connect(function()
		WeaponWheel.Close()
	end)

	local centre = Instance.new("Frame")
	centre.AnchorPoint = Vector2.new(0.5, 0.5)
	centre.Position = UDim2.fromScale(0.5, 0.5)
	centre.Size = UDim2.fromOffset(2 * RADIUS + SLOT, 2 * RADIUS + SLOT)
	centre.BackgroundTransparency = 1
	centre.Parent = back
	local scale = Instance.new("UIScale")
	scale.Parent = centre
	local function fit()
		local cam = workspace.CurrentCamera
		local view = if cam then cam.ViewportSize else Vector2.new(1000, 1000)
		scale.Scale = math.min(1, 0.9 * math.min(view.X, view.Y) / (2 * RADIUS + SLOT))
	end
	fit()
	if workspace.CurrentCamera then
		workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
	end

	local n = #Config.WeaponOrder
	for i, id in Config.WeaponOrder do
		-- Slot 1 at the top, going clockwise.
		local angle = (i - 1) / n * 2 * math.pi
		local slot = UI.MenuButton(centre, {
			Name = id,
			Text = "",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, RADIUS * math.sin(angle), 0.5, -RADIUS * math.cos(angle)),
			Size = UDim2.fromOffset(SLOT, SLOT),
			AutoButtonColor = false,
		}, function()
			WeaponWheel.Pick(id)
		end)
		UI.Corner(slot, SLOT // 2)
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Thickness = 3
		stroke.Color = UI.Orange
		stroke.Parent = slot
		local view = Instance.new("ViewportFrame")
		view.AnchorPoint = Vector2.new(0.5, 0.5)
		view.Position = UDim2.fromScale(0.5, 0.45)
		view.Size = UDim2.fromScale(0.75, 0.6)
		view.BackgroundTransparency = 1
		view.Ambient = Color3.fromRGB(170, 170, 170)
		view.LightColor = Color3.new(1, 1, 1)
		view.LightDirection = Vector3.new(-1, -1, -0.5)
		view.Parent = slot
		local weapon = Config.Weapons[id]
		local label = UI.Label(slot, {
			Text = string.format("%d  %s", i, if weapon then weapon.Name else id),
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.74),
			Size = UDim2.fromScale(0.8, 0.14),
			TextColor3 = UI.Orange,
		})
		slots[id] = { frame = slot, label = label, view = view }
	end

	g.Parent = player:WaitForChild("PlayerGui")
	gui = g
end

local function refresh()
	local have = owned()
	local current = player:GetAttribute("Weapon") or "Pistol"
	for id, s in slots do
		local isOwned = table.find(have, id) ~= nil
		local colour = if id == current then UI.Cyan elseif id == stickChoice then Color3.new(1, 1, 1) else UI.Orange
		s.label.TextColor3 = colour
		local stroke = s.frame:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Color = colour
			stroke.Transparency = if isOwned then 0 else 0.7
		end
		s.view.ImageTransparency = if isOwned then 0 else 0.75
		s.label.TextTransparency = if isOwned then 0 else 0.6
		s.frame.Active = isOwned
	end
end

function WeaponWheel.IsOpen(): boolean
	return open
end

-- Opens the wheel; onPick gets the chosen (owned) weapon id.
function WeaponWheel.Open(onPick: (string) -> ())
	if not gui then
		build()
	end
	local cosmetic = player:GetAttribute("Blaster") or Cosmetics.Default
	if builtFor ~= cosmetic then
		builtFor = cosmetic
		for id, s in slots do
			fillView(s.view, id)
		end
	end
	picked = onPick
	stickChoice = nil
	open = true
	refresh()
	if gui then
		gui.Enabled = true
	end
end

function WeaponWheel.Close()
	open = false
	picked = nil
	stickChoice = nil
	if gui then
		gui.Enabled = false
	end
end

function WeaponWheel.Pick(id: string)
	if not open or not table.find(owned(), id) then
		return
	end
	local onPick = picked
	WeaponWheel.Close()
	if onPick then
		onPick(id)
	end
end

-- Gamepad: the left stick points at a slot, A picks it.
UserInputService.InputChanged:Connect(function(input)
	if not open or input.KeyCode ~= Enum.KeyCode.Thumbstick1 then
		return
	end
	local v = Vector2.new(input.Position.X, input.Position.Y)
	if v.Magnitude < STICK_DEAD then
		return
	end
	-- Clockwise from up, matching the slot layout.
	local angle = math.atan2(v.X, v.Y) % (2 * math.pi)
	local n = #Config.WeaponOrder
	stickChoice = Config.WeaponOrder[math.floor(angle / (2 * math.pi) * n + 0.5) % n + 1]
	refresh()
end)
UserInputService.InputBegan:Connect(function(input)
	if open and input.KeyCode == Enum.KeyCode.ButtonA and stickChoice then
		WeaponWheel.Pick(stickChoice)
	end
end)
player:GetAttributeChangedSignal("OwnedWeapons"):Connect(function()
	if open then
		refresh()
	end
end)

return WeaponWheel
