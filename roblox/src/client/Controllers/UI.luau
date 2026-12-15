--!strict
-- Small helpers for building the HUD and menus in code.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Config = require(ReplicatedStorage.Shared.Config)

local UI = {}

-- Controller navigation ------------------------------------------------------------------
-- On a gamepad, a menu that opens highlights a button (GuiService.SelectedObject); the D-pad or
-- left stick moves the highlight and A presses it. Menus are SelectionGroups, so the highlight
-- stays inside the open one. Close buttons are named "Close" and aren't picked first.

function UI.UsingGamepad(): boolean
	return string.sub(UserInputService:GetLastInputType().Name, 1, 7) == "Gamepad"
end

local function shown(obj: Instance, root: Instance): boolean
	local o: Instance? = obj
	while o and o ~= root.Parent do
		if o:IsA("GuiObject") and not o.Visible then
			return false
		end
		o = o.Parent
	end
	return o ~= nil
end

-- Highlights `preferred`, else the top-left button shown in `root`, when the player is on a
-- gamepad and the highlight isn't already on something shown in root.
function UI.Focus(root: GuiObject, preferred: GuiObject?)
	if not UI.UsingGamepad() or not shown(root, root) then
		return
	end
	local current = GuiService.SelectedObject
	if current and current:IsDescendantOf(root) and shown(current, root) then
		return
	end
	if preferred and preferred:IsDescendantOf(root) and shown(preferred, root) then
		GuiService.SelectedObject = preferred
		return
	end
	local best: GuiButton? = nil
	local bestKey = math.huge
	for _, d in root:GetDescendants() do
		if d:IsA("GuiButton") and d.Selectable and shown(d, root) then
			local p = d.AbsolutePosition
			-- Rows first, then left to right; Close only if there's nothing else.
			local key = math.floor(p.Y / 8) * 100000 + p.X + (if d.Name == "Close" then 1e9 else 0)
			if key < bestKey then
				best, bestKey = d, key
			end
		end
	end
	GuiService.SelectedObject = best
end

-- Every menu a controller can be in (GamepadMenu highlights in the open one when a gamepad is
-- picked up).
UI.Menus = {} :: { GuiObject }
function UI.RegisterMenu(menu: GuiObject)
	table.insert(UI.Menus, menu)
end

-- Drops the highlight if it's in `root` (call when closing it).
function UI.Unfocus(root: Instance)
	local current = GuiService.SelectedObject
	if current and (current == root or current:IsDescendantOf(root)) then
		GuiService.SelectedObject = nil
	end
end

UI.Font = Config.Font
UI.Accent = Color3.fromRGB(120, 220, 90) -- ZombCube green
-- Unity's menu colours (MainMenu / HUDCanvas buttons).
UI.Orange = Config.Orange -- panel buttons; menu button text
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

-- Screen scaling, like Unity's CanvasScaler: the HUD and menus are laid out in pixels for a
-- 1280 x 720 screen and shrink on smaller ones (phones), never grow. Each element whose size is in
-- pixels gets a UIScale, and its offset from the screen edge it's placed against shrinks by the same
-- amount, so the layout keeps its shape. Elements sized as a fraction of the screen both ways
-- (full-screen backdrops) are left alone and the elements inside them are scaled instead.

local REFERENCE = Vector2.new(1280, 720)

function UI.ScreenScale(minScale: number?): number
	local cam = workspace.CurrentCamera
	local view = if cam then cam.ViewportSize else REFERENCE
	local s = math.sqrt((view.X / REFERENCE.X) * (view.Y / REFERENCE.Y))
	return math.clamp(s, minScale or 0.5, 1)
end

type Scaled = { obj: GuiObject, base: UDim2, scale: UIScale, written: UDim2 }
local scaledGuis: { { items: { Scaled }, min: number? } } = {}

local function place(item: Scaled, s: number)
	local b = item.base
	item.written = UDim2.new(b.X.Scale, b.X.Offset * s, b.Y.Scale, b.Y.Offset * s)
	item.obj.Position = item.written
	item.scale.Scale = s
end

-- Scales everything in a ScreenGui to the screen, now and as elements are added.
function UI.AutoScale(gui: LayerCollector, minScale: number?)
	local entry = { items = {} :: { Scaled }, min = minScale }
	table.insert(scaledGuis, entry)
	local function track(obj: Instance)
		if not obj:IsA("GuiObject") or obj:FindFirstChild("AutoScale") then
			return
		end
		-- Only containers sized to the screen both ways (full-screen backdrops) are looked into;
		-- anything else, even sized to the screen one way (the wave label's height), is scaled.
		local size = obj.Size
		if size.X.Scale ~= 0 and size.Y.Scale ~= 0 then
			for _, child in obj:GetChildren() do
				track(child)
			end
			obj.ChildAdded:Connect(track)
			return
		end
		local uiScale = Instance.new("UIScale")
		uiScale.Name = "AutoScale"
		uiScale.Parent = obj
		local item: Scaled = { obj = obj, base = obj.Position, scale = uiScale, written = obj.Position }
		table.insert(entry.items, item)
		-- A position set later (a panel moving over) is the new unscaled layout. Signals are
		-- deferred, so our own writes are told apart by value, not by a flag set while writing.
		obj:GetPropertyChangedSignal("Position"):Connect(function()
			if obj.Position ~= item.written then
				item.base = obj.Position
				place(item, UI.ScreenScale(entry.min))
			end
		end)
		place(item, UI.ScreenScale(entry.min))
	end
	for _, child in gui:GetChildren() do
		track(child)
	end
	gui.ChildAdded:Connect(track)
end

-- A centred menu panel laid out at a fixed size in pixels (`size`), scaled as one piece to fit its
-- ScreenGui with a margin, so on a phone the whole panel shrinks evenly instead of its contents
-- crowding into a smaller box. AutoScale leaves it alone (it has its own "AutoScale" UIScale).
function UI.FitPanel(panel: GuiObject, size: Vector2)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(size.X, size.Y)
	local uiScale = Instance.new("UIScale")
	uiScale.Name = "AutoScale"
	uiScale.Parent = panel
	local function fit()
		local holder = panel.Parent
		local space = if holder and holder:IsA("GuiBase2d") then holder.AbsoluteSize else Vector2.zero
		if space.X <= 0 or space.Y <= 0 then
			return
		end
		uiScale.Scale = math.min(1, 0.96 * space.X / size.X, 0.94 * space.Y / size.Y)
	end
	local conn: RBXScriptConnection? = nil
	local function watch()
		if conn then
			conn:Disconnect()
			conn = nil
		end
		local holder = panel.Parent
		if holder and holder:IsA("GuiBase2d") then
			conn = holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		end
		fit()
	end
	panel.AncestryChanged:Connect(watch)
	watch()
end

local function rescaleAll()
	for _, entry in scaledGuis do
		local s = UI.ScreenScale(entry.min)
		for _, item in entry.items do
			place(item, s)
		end
	end
end

local viewportConn: RBXScriptConnection? = nil
local function watchCamera()
	if viewportConn then
		viewportConn:Disconnect()
		viewportConn = nil
	end
	local cam = workspace.CurrentCamera
	if cam then
		viewportConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescaleAll)
	end
	rescaleAll()
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
watchCamera()

return UI
