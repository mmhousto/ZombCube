--!strict
-- The mouse cursor: hidden while actually playing (first person, mouse locked to the centre, the
-- HUD's crosshair aims), shown whenever it's useful: any menu (Shop, Stats, Settings, the View/P
-- menu, the weapon wheel, the Dev panel, case reveals), the game-over vote, between games, and
-- while down and spectating. Every menu frees the mouse with a Modal button, so "the mouse is
-- locked to the centre" is the test for "no menu is open". Roblox's own Esc menu shows its own.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local WeaponController = require(script.Parent.WeaponController)
local WeaponWheel = require(script.Parent.WeaponWheel)

local player = Players.LocalPlayer
local CursorController = {}

local function playing(): boolean
	local phase = ReplicatedStorage:GetAttribute("Phase")
	return (phase == "Playing" or phase == "Countdown")
		and not player:GetAttribute("Down")
		and player.Character ~= nil
		and not WeaponController.MenuOpen
		and not WeaponWheel.IsOpen()
		and UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
end

function CursorController.Start()
	RunService.RenderStepped:Connect(function()
		local show = not playing()
		if UserInputService.MouseIconEnabled ~= show then
			UserInputService.MouseIconEnabled = show
		end
	end)
end

return CursorController
