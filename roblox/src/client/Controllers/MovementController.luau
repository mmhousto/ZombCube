--!strict
-- Keeps the player's character to the speeds walking and jumping can give (Unity's
-- CharacterController never went faster than its move and jump speeds). Roblox Humanoids can pick up
-- extra speed from collisions: jumping again and again into the underside or edge of a mesh pushes
-- the character up a little more each time, enough to get on top of walls and blockers that close
-- off safe spots. Nothing in the game pushes players on purpose, so anything faster is clipped.
--
-- The client simulates its own character, so this runs here.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local MovementController = {}

local MARGIN = 1.1 -- a little over the limits, so normal movement is never touched

function MovementController.Start()
	RunService.PostSimulation:Connect(function()
		local character = player.Character
		local hum = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not hum or not root or hum.Health <= 0 or root.Anchored then
			return
		end
		local v = root.AssemblyLinearVelocity
		local changed = false

		-- Up: no faster than a jump leaves the ground (v = sqrt(2 g h)).
		local maxUp = math.sqrt(2 * workspace.Gravity * hum.JumpHeight) * MARGIN
		local y = v.Y
		if y > maxUp then
			y = maxUp
			changed = true
		end

		-- Sideways: no faster than the current walk speed (speed boosts included).
		local flat = Vector3.new(v.X, 0, v.Z)
		local maxFlat = hum.WalkSpeed * MARGIN
		if flat.Magnitude > maxFlat then
			flat = flat.Unit * maxFlat
			changed = true
		end

		if changed then
			root.AssemblyLinearVelocity = Vector3.new(flat.X, y, flat.Z)
		end
	end)
end

return MovementController
