--!strict
-- Sniper aim down sights (a Roblox addition): hold the right mouse button, click the right stick
-- (a toggle) or tap the Aim touch button (a toggle; it only shows with the Sniper in hand). The
-- camera zooms in behind a scope, the first-person blaster hides and the mouse turns slower to
-- match the zoom. Moving and jumping work as usual. Only the camera changes: shots still go where
-- the screen's centre points, and the server checks them as always.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local TouchControls = require(script.Parent.TouchControls)
local UI = require(script.Parent.UI)
local WeaponController = require(script.Parent.WeaponController)
local WeaponWheel = require(script.Parent.WeaponWheel)

local player = Players.LocalPlayer
local AimController = {}

local AIM_FOV = 30 -- vertical field of view while scoped (normal: Config.FieldOfView)
local ZOOM_SPEED = 12 -- how fast the zoom eases in and out
local WEAPON = "Sniper"

local function holdingSniper(): boolean
	return player:GetAttribute("Weapon") == WEAPON
end

-- Aiming is allowed only in play: alive, a game on, no menu or weapon wheel open.
local function canAim(): boolean
	local phase = ReplicatedStorage:GetAttribute("Phase")
	return holdingSniper()
		and (phase == "Playing" or phase == "Countdown")
		and not player:GetAttribute("Down")
		and not WeaponController.MenuOpen
		and not WeaponWheel.IsOpen()
end

function AimController.Start()
	-- The scope: a clear circle in the middle of the screen, black around it (a round frame's
	-- border stroke drawn very thick), and thin crosshairs.
	local gui = Instance.new("ScreenGui")
	gui.Name = "ZombCubeScope"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 1 -- under the HUD
	gui.Enabled = false
	gui.Parent = player:WaitForChild("PlayerGui")
	local ring = Instance.new("Frame")
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.fromScale(0.5, 0.5)
	ring.Size = UDim2.fromScale(0.9, 0.9)
	ring.SizeConstraint = Enum.SizeConstraint.RelativeYY
	ring.BackgroundTransparency = 1
	ring.Parent = gui
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0.5, 0)
	round.Parent = ring
	local shade = Instance.new("UIStroke")
	shade.Thickness = 4000
	shade.Color = Color3.new(0, 0, 0)
	shade.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	shade.Parent = ring
	for _, size in { UDim2.new(1, 0, 0, 2), UDim2.new(0, 2, 1, 0) } do
		local line = Instance.new("Frame")
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.Position = UDim2.fromScale(0.5, 0.5)
		line.Size = size
		line.BorderSizePixel = 0
		line.BackgroundColor3 = Color3.new(0, 0, 0)
		line.BackgroundTransparency = 0.2
		line.Parent = ring
	end

	local wantAim = false -- held (mouse) or toggled (stick click, touch)

	-- PC: hold the right mouse button. Console: click the right stick to toggle.
	ContextActionService:BindAction("ZC_Aim", function(_, state, input)
		if not holdingSniper() then
			return Enum.ContextActionResult.Pass
		end
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			if state == Enum.UserInputState.Begin then
				wantAim = true
			elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
				wantAim = false
			end
		elseif state == Enum.UserInputState.Begin then
			wantAim = not wantAim
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.UserInputType.MouseButton2, Enum.KeyCode.ButtonR3)

	-- Touch: a toggle button, only with the Sniper in hand.
	local aimButton = TouchControls.Bind("Aim", "Aim", UDim2.new(1, -290, 1, -280), 64, function(_, state)
		if state == Enum.UserInputState.Begin and holdingSniper() then
			wantAim = not wantAim
		end
	end)
	local function showButton()
		aimButton.Visible = holdingSniper()
	end
	showButton()
	player:GetAttributeChangedSignal("Weapon"):Connect(function()
		showButton()
		if not holdingSniper() then
			wantAim = false
		end
	end)

	local baseSensitivity = UserInputService.MouseDeltaSensitivity
	local zoom = 0 -- 0: normal view, 1: fully scoped
	RunService.RenderStepped:Connect(function(dt)
		if wantAim and not canAim() then
			wantAim = false
		end
		local aiming = wantAim
		WeaponController.Aiming = aiming
		local target = if aiming then 1 else 0
		if zoom ~= target then
			zoom += (target - zoom) * math.min(1, dt * ZOOM_SPEED)
			if math.abs(target - zoom) < 0.01 then
				zoom = target
			end
			local camera = workspace.CurrentCamera
			camera.FieldOfView = Config.FieldOfView + (AIM_FOV - Config.FieldOfView) * zoom
			-- Turn slower when zoomed, so the view moves across the screen at the same speed.
			UserInputService.MouseDeltaSensitivity = baseSensitivity * camera.FieldOfView / Config.FieldOfView
		end
		gui.Enabled = aiming and zoom > 0.6
		if aimButton.BackgroundTransparency ~= (if aiming then 0.2 else UI.MenuTransparency) then
			aimButton.BackgroundTransparency = if aiming then 0.2 else UI.MenuTransparency
		end
	end)
end

return AimController
