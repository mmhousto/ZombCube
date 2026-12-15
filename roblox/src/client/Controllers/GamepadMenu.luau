--!strict
-- Console menus: the View button (Back/Select), or P on a keyboard, opens a small menu of Shop, Stats, Settings and
-- Invite (the keyboard has B, N, M and I). In any menu the D-pad or left stick moves the
-- highlight, A presses, and B goes back or closes; LB / RB change tabs in the Shop and Stats.
-- Pressing View with a menu open closes it.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local SettingsController = require(script.Parent.SettingsController)
local ShopController = require(script.Parent.ShopController)
local StatsController = require(script.Parent.StatsController)
local UI = require(script.Parent.UI)
local WeaponController = require(script.Parent.WeaponController)

local player = Players.LocalPlayer
local GamepadMenu = {}

function GamepadMenu.Start()
	-- The View button is ours: don't let Roblox also use it to start highlighting buttons.
	GuiService.AutoSelectGuiEnabled = false

	local gui = Instance.new("ScreenGui")
	gui.Name = "ZombCubeMenu"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	UI.AutoScale(gui)
	gui.Parent = player:WaitForChild("PlayerGui")

	local hub = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 320, 0, 380), Visible = false, SelectionGroup = true })
	UI.Corner(hub, 12)
	UI.Label(hub, { Position = UDim2.new(0, 20, 0, 12), Size = UDim2.new(1, -40, 0, 40), Text = "MENU", TextColor3 = UI.Orange })

	local function setHub(open: boolean)
		hub.Visible = open
		WeaponController.MenuOpen = open
		if open then
			GuiService.SelectedObject = nil
			UI.Focus(hub)
		else
			UI.Unfocus(hub)
		end
	end

	local function anyPanelOpen(): boolean
		return ShopController.IsOpen() or StatsController.IsOpen() or SettingsController.IsOpen()
	end

	local function closeAll()
		setHub(false)
		ShopController.SetOpen(false)
		StatsController.SetOpen(false)
		SettingsController.SetOpen(false)
		GuiService.SelectedObject = nil
	end

	local entries: { { Name: string, Run: () -> () } } = {
		{ Name = "Shop", Run = function()
			setHub(false)
			ShopController.SetOpen(true)
		end },
		{ Name = "Stats", Run = function()
			setHub(false)
			StatsController.SetOpen(true)
		end },
		{ Name = "Settings", Run = function()
			setHub(false)
			SettingsController.SetOpen(true)
		end },
		{ Name = "Invite Friends", Run = function()
			setHub(false)
			task.spawn(SettingsController.Invite)
		end },
		{ Name = "Close", Run = function()
			setHub(false)
		end },
	}
	for i, e in entries do
		local b = UI.Button(hub, { Position = UDim2.new(0, 30, 0, 64 + (i - 1) * 60), Size = UDim2.new(1, -60, 0, 48), Text = e.Name }, e.Run)
		if e.Name == "Close" then
			b.Name = "Close"
			b.Modal = true -- frees the mouse from first-person lock while the menu is up (P on PC)
		end
	end

	-- View: open the menu, or close whatever menu is open.
	ContextActionService:BindAction("ZC_GamepadMenu", function(_, state)
		if state == Enum.UserInputState.Begin then
			if hub.Visible or anyPanelOpen() then
				closeAll()
			else
				setHub(true)
			end
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.ButtonSelect, Enum.KeyCode.P) -- P: the same menu on a keyboard

	-- B: back or close in a menu; otherwise it's Reload (passed on).
	ContextActionService:BindActionAtPriority("ZC_GamepadBack", function(_, state)
		if not (hub.Visible or anyPanelOpen()) then
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			if hub.Visible then
				setHub(false)
			elseif ShopController.IsOpen() then
				ShopController.Back()
			elseif StatsController.IsOpen() then
				StatsController.SetOpen(false)
			elseif SettingsController.IsOpen() then
				SettingsController.SetOpen(false)
			end
			if not anyPanelOpen() and not hub.Visible then
				GuiService.SelectedObject = nil
			end
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)

	-- LB / RB: previous / next tab in the Shop or Stats.
	ContextActionService:BindActionAtPriority("ZC_GamepadTabs", function(_, state, input)
		local dir = if input.KeyCode == Enum.KeyCode.ButtonL1 then -1 else 1
		local target = if ShopController.IsOpen() then ShopController.CycleTab
			elseif StatsController.IsOpen() then StatsController.CycleTab
			else nil
		if hub.Visible or not target then
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			target(dir)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1)

	-- On a controller, a hint under the top-right buttons (which a controller can't click).
	local hint = UI.Label(gui, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 204),
		Size = UDim2.new(0, 160, 0, 30),
		Text = "View: Menu",
		TextColor3 = UI.Orange,
		Visible = UI.UsingGamepad(),
	})

	-- Picking up a controller with a menu (or the game-over screen) already up: highlight in it.
	UserInputService.LastInputTypeChanged:Connect(function()
		hint.Visible = UI.UsingGamepad()
		if not UI.UsingGamepad() or GuiService.SelectedObject ~= nil then
			return
		end
		for _, menu in UI.Menus do
			if menu.Visible then
				UI.Focus(menu)
				if GuiService.SelectedObject then
					return
				end
			end
		end
	end)
	UI.RegisterMenu(hub)
end

return GamepadMenu
