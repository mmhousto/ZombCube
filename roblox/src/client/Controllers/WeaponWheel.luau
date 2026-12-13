--!strict
-- The weapon wheel (Unity's weapon-select UI): opens while Q / gamepad Y / the Swap button is held
-- for 0.75 s and closes on the next press. Four slots as in Unity's SwapManager: up the Pistol,
-- right the grenades (thrown with G here, so the slot only shows how many), down and left the two
-- bought weapons. Click or tap a slot, press the D-pad toward it, point the left stick and press A,
-- or press 1-3. The mouse is free while the wheel is open (a Modal button).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Assets = require(ReplicatedStorage.Shared.Assets)
local Config = require(ReplicatedStorage.Shared.Config)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local UI = require(script.Parent.UI)

local player = Players.LocalPlayer
local WeaponWheel = {}

local RADIUS = 150 -- px from the centre to each slot's centre
local SLOT = 140 -- slot size in px
local STICK_DEAD = 0.5

-- Slot layout: { offset direction, D-pad key }. Slot 1 is the Pistol, 2 the grenades, 3 and 4 the
-- bought weapons (Unity's currentWeaponImages order).
local LAYOUT = {
	{ Vector2.new(0, -1), Enum.KeyCode.DPadUp },
	{ Vector2.new(1, 0), Enum.KeyCode.DPadRight },
	{ Vector2.new(0, 1), Enum.KeyCode.DPadDown },
	{ Vector2.new(-1, 0), Enum.KeyCode.DPadLeft },
}
local GRENADE_SLOT = 2

type Slot = { frame: TextButton, label: TextLabel, view: ViewportFrame, stroke: UIStroke, shows: string? }

local gui: ScreenGui? = nil
local slots: { Slot } = {}
local open = false
local picked: ((string) -> ())? = nil
local stickChoice: number? = nil

-- The weapon in each wheel slot (nil when empty); slot 2 is the grenades.
local function contents(): { [number]: string }
	local owned = string.split(player:GetAttribute("OwnedWeapons") or "Pistol", ",")
	local out: { [number]: string } = { [1] = "Pistol", [GRENADE_SLOT] = "Grenade" }
	local next = 3
	for _, id in owned do
		if id ~= "Pistol" and next <= #LAYOUT then
			out[next] = id
			next += 1
		end
	end
	return out
end

-- Frames a model in a ViewportFrame, side on.
local function fillView(view: ViewportFrame, id: string?)
	view:ClearAllChildren()
	local cam = Instance.new("Camera")
	cam.FieldOfView = 30
	cam.Parent = view
	view.CurrentCamera = cam
	if not id then
		return
	end
	local model: Model?
	if id == "Grenade" then
		model = Assets.Grenade()
	else
		local blaster = Cosmetics.Get(player:GetAttribute("Blaster") or Cosmetics.Default)
		model = Assets.Blaster(id, if blaster then blaster.Color else nil, blaster and blaster.Texture, blaster)
	end
	if not model then
		return
	end
	model:PivotTo(CFrame.identity)
	model.Parent = view
	local box, size = model:GetBoundingBox()
	local reach = size.Magnitude / 2 / math.tan(math.rad(cam.FieldOfView / 2))
	-- The barrel points along -Z: look from the +X side, slightly above.
	cam.CFrame = CFrame.lookAt(box.Position + Vector3.new(1, 0.25, 0).Unit * reach, box.Position)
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

	for i, layout in LAYOUT do
		local dir = layout[1]
		local frame = UI.MenuButton(centre, {
			Name = "Slot" .. i,
			Text = "",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, RADIUS * dir.X, 0.5, RADIUS * dir.Y),
			Size = UDim2.fromOffset(SLOT, SLOT),
			AutoButtonColor = false,
		}, function()
			WeaponWheel.PickSlot(i)
		end)
		UI.Corner(frame, SLOT // 2)
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Thickness = 3
		stroke.Color = UI.Orange
		stroke.Parent = frame
		local view = Instance.new("ViewportFrame")
		view.AnchorPoint = Vector2.new(0.5, 0.5)
		view.Position = UDim2.fromScale(0.5, 0.45)
		view.Size = UDim2.fromScale(0.75, 0.6)
		view.BackgroundTransparency = 1
		view.Ambient = Color3.fromRGB(170, 170, 170)
		view.LightColor = Color3.new(1, 1, 1)
		view.LightDirection = Vector3.new(-1, -1, -0.5)
		view.Parent = frame
		local label = UI.Label(frame, {
			Text = "",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.74),
			Size = UDim2.fromScale(0.8, 0.14),
			TextColor3 = UI.Orange,
		})
		slots[i] = { frame = frame, label = label, view = view, stroke = stroke, shows = nil }
	end

	g.Parent = player:WaitForChild("PlayerGui")
	gui = g
end

local function refresh()
	local content = contents()
	local current = player:GetAttribute("Weapon") or "Pistol"
	local cosmetic = player:GetAttribute("Blaster") or Cosmetics.Default
	for i, s in slots do
		local id = content[i]
		local key = if id then id .. "|" .. tostring(cosmetic) else nil
		if s.shows ~= key then
			s.shows = key
			fillView(s.view, id)
		end
		local text = ""
		if id == "Grenade" then
			text = string.format("Grenade x%d (G)", player:GetAttribute("Grenades") or 0)
		elseif id then
			local weapon = Config.Weapons[id]
			text = string.format("%d  %s", if i == 1 then 1 else i - 1, if weapon then weapon.Name else id)
		end
		s.label.Text = text
		local colour = if id == current then UI.Cyan elseif i == stickChoice then Color3.new(1, 1, 1) else UI.Orange
		local usable = id ~= nil and i ~= GRENADE_SLOT
		s.label.TextColor3 = colour
		s.stroke.Color = colour
		s.stroke.Transparency = if usable then 0 else 0.7
		s.label.TextTransparency = if usable then 0 else 0.4
		s.frame.Active = usable
	end
end

function WeaponWheel.IsOpen(): boolean
	return open
end

-- Opens the wheel; onPick gets the chosen weapon id.
function WeaponWheel.Open(onPick: (string) -> ())
	if not gui then
		build()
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

-- Picks wheel slot i (1 Pistol, 2 grenades, 3-4 bought weapons); empty and grenade slots do nothing.
function WeaponWheel.PickSlot(i: number)
	local id = contents()[i]
	if not open or not id or i == GRENADE_SLOT then
		return
	end
	local onPick = picked
	WeaponWheel.Close()
	if onPick then
		onPick(id)
	end
end

-- Gamepad: the D-pad picks a slot (as in Unity); the left stick points at one and A picks it.
UserInputService.InputChanged:Connect(function(input)
	if not open or input.KeyCode ~= Enum.KeyCode.Thumbstick1 then
		return
	end
	local v = Vector2.new(input.Position.X, -input.Position.Y) -- screen space: down is +Y
	if v.Magnitude < STICK_DEAD then
		return
	end
	local best, bestDot = nil, -math.huge
	for i, layout in LAYOUT do
		local d = layout[1]:Dot(v.Unit)
		if d > bestDot then
			best, bestDot = i, d
		end
	end
	if best ~= stickChoice then
		stickChoice = best
		refresh()
	end
end)
UserInputService.InputBegan:Connect(function(input)
	if not open then
		return
	end
	if input.KeyCode == Enum.KeyCode.ButtonA and stickChoice then
		WeaponWheel.PickSlot(stickChoice)
		return
	end
	for i, layout in LAYOUT do
		if input.KeyCode == layout[2] then
			WeaponWheel.PickSlot(i)
			return
		end
	end
end)
for _, attr in { "OwnedWeapons", "Weapon", "Grenades" } do
	player:GetAttributeChangedSignal(attr):Connect(function()
		if open then
			refresh()
		end
	end)
end

return WeaponWheel
