--!strict
-- Small helpers for building the HUD and menus in code.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Config = require(ReplicatedStorage.Shared.Config)

local UI = {}

UI.Font = Config.Font
UI.Accent = Color3.fromRGB(120, 220, 90) -- ZombCube green
-- Unity's menu colours (MainMenu / HUDCanvas buttons).
UI.Orange = Color3.new(1, 0.64705884, 0) -- panel buttons; menu button text
UI.Cyan = Color3.new(0, 0.95686275, 1) -- selected button
UI.MenuTransparency = 1 - 0.5882353 -- menu buttons: black at 59% opacity
UI.Panel = Color3.fromRGB(20, 22, 28)

function UI.Label(parent: Instance, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = UI.Font
	l.TextColor3 = Color3.new(1, 1, 1)
	l.TextStrokeTransparency = 0.5
	l.TextScaled = true
	for k, v in props do
		(l :: any)[k] = v
	end
	l.Parent = parent
	return l
end

-- A panel button, square like Unity's: orange with black text (cyan when selected; see Select).
function UI.Button(parent: Instance, props: { [string]: any }, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.BackgroundColor3 = UI.Orange
	b.BorderSizePixel = 0
	b.Font = UI.Font
	b.TextColor3 = Color3.new(0, 0, 0)
	b.TextScaled = true
	b.AutoButtonColor = true
	for k, v in props do
		(b :: any)[k] = v
	end
	b.Activated:Connect(onClick)
	b.Parent = parent
	return b
end

-- A menu button (Store, Stats, ...): see-through black with orange text, as in Unity.
function UI.MenuButton(parent: Instance, props: { [string]: any }, onClick: () -> ()): TextButton
	local b = UI.Button(parent, props, onClick)
	b.BackgroundColor3 = Color3.new(0, 0, 0)
	b.BackgroundTransparency = UI.MenuTransparency
	b.TextColor3 = UI.Orange
	return b
end

-- Shows a panel button as selected (cyan) or not (orange).
function UI.Select(b: GuiButton, selected: boolean)
	b.BackgroundColor3 = if selected then UI.Cyan else UI.Orange
end

function UI.Frame(parent: Instance, props: { [string]: any }): Frame
	local f = Instance.new("Frame")
	f.BackgroundColor3 = UI.Panel
	f.BorderSizePixel = 0
	for k, v in props do
		(f :: any)[k] = v
	end
	f.Parent = parent
	return f
end

function UI.Corner(parent: Instance, px: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, px)
	c.Parent = parent
end

return UI
