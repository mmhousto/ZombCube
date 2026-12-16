--!strict
-- On-screen action buttons for touch screens (Fire, Reload, Swap, Nade). They show on touch
-- devices, or anywhere when Forced (the Dev panel's "Mobile controls", to test them on a PC: the
-- mouse is freed so the buttons can be clicked; hold the right mouse button to look around).
-- Each button calls its handler with Begin when pressed and End when let go, wherever the finger
-- ends up, like a ContextActionService action.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local UI = require(script.Parent.UI)

type Handler = (string, Enum.UserInputState, InputObject?) -> any

local TouchControls = {}
TouchControls.Forced = false

local gui: ScreenGui? = nil
local modal: TextButton? = nil

local function ensureGui(): ScreenGui
	if gui then
		return gui
	end
	local g = Instance.new("ScreenGui")
	g.Name = "ZombCubeTouch"
	UI.AutoScale(g, 0.7) -- shrink on small screens, but stay easy to hit
	g.ResetOnSpawn = false
	g.DisplayOrder = 5
	g.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	-- Modal (only while forced on a non-touch device): frees the mouse in first person.
	local m = Instance.new("TextButton")
	m.Name = "FreeMouse"
	m.Text = ""
	m.BackgroundTransparency = 1
	m.Size = UDim2.fromOffset(1, 1)
	m.Modal = true
	m.Visible = false
	m.Selectable = false
	m.Parent = g
	modal = m
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = g
	return g
end

local function refresh()
	local g = ensureGui()
	g.Enabled = UserInputService.TouchEnabled or TouchControls.Forced
	if modal then
		modal.Visible = TouchControls.Forced and not UserInputService.TouchEnabled
	end
end

-- A round button at `position` (its centre) calling handler(name, state). Returns the button
-- (to hide it when it doesn't apply).
function TouchControls.Bind(name: string, title: string, position: UDim2, size: number, handler: Handler): TextButton
	local g = ensureGui()
	local b = Instance.new("TextButton")
	b.Name = name
	b.Text = title
	b.Font = UI.Font
	b.TextScaled = true
	b.TextColor3 = UI.Orange
	b.BackgroundColor3 = Color3.new(0, 0, 0)
	b.BackgroundTransparency = UI.MenuTransparency
	b.AutoButtonColor = false
	b.AnchorPoint = Vector2.new(0.5, 0.5)
	b.Position = position
	b.Size = UDim2.fromOffset(size, size)
	b.Selectable = false
	UI.Corner(b, size // 2)
	local pad = Instance.new("UIPadding")
	for _, side in { "PaddingTop", "PaddingBottom", "PaddingLeft", "PaddingRight" } do
		(pad :: any)[side] = UDim.new(0.22, 0)
	end
	pad.Parent = b
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Thickness = 2
	stroke.Color = UI.Orange
	stroke.Parent = b
	b.Parent = g

	local held = 0
	b.InputBegan:Connect(function(input)
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then
			return
		end
		held += 1
		b.BackgroundTransparency = 0.2
		handler(name, Enum.UserInputState.Begin, input)
		-- Let go anywhere, even after sliding off the button.
		local conn: RBXScriptConnection
		conn = input:GetPropertyChangedSignal("UserInputState"):Connect(function()
			if input.UserInputState == Enum.UserInputState.End or input.UserInputState == Enum.UserInputState.Cancel then
				conn:Disconnect()
				held -= 1
				if held <= 0 then
					held = 0
					b.BackgroundTransparency = UI.MenuTransparency
				end
				handler(name, input.UserInputState, input)
			end
		end)
	end)
	refresh()
	return b
end

function TouchControls.SetForced(on: boolean)
	TouchControls.Forced = on
	refresh()
end

UserInputService:GetPropertyChangedSignal("TouchEnabled"):Connect(refresh)

return TouchControls
