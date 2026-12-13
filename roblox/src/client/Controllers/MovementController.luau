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

local TouchControls = require(script.Parent.TouchControls)

local player = Players.LocalPlayer
local MovementController = {}

local MARGIN = 1.1 -- a little over the limits, so normal movement is never touched

-- Roblox's touch jump button sits in the very corner, over the ammo and grenade counters, and
-- doesn't look like the other buttons: it's hidden, and a TouchControls Jump button takes its place.
local jumpHeld = false

local function hideRobloxJump()
	task.spawn(function()
		local gui = player:WaitForChild("PlayerGui")
		local touchGui = gui:WaitForChild("TouchGui", 60)
		local frame = touchGui and touchGui:WaitForChild("TouchControlFrame", 10)
		local jump = frame and frame:WaitForChild("JumpButton", 10)
		if jump and jump:IsA("GuiObject") then
			jump.Visible = false
			-- Roblox's touch scripts show it again when the character changes.
			jump:GetPropertyChangedSignal("Visible"):Connect(function()
				if jump.Visible then
					jump.Visible = false
				end
			end)
		end
	end)
end

function MovementController.Start()
	TouchControls.Bind("Jump", "Jump", UDim2.new(1, -70, 1, -170), 80, function(_, state)
		jumpHeld = state == Enum.UserInputState.Begin
	end)
	hideRobloxJump()
	-- Held: jump again on landing, as Roblox's button does.
	RunService.RenderStepped:Connect(function()
		if jumpHeld then
			local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if hum and hum.Health > 0 then
				hum.Jump = true
			end
		end
	end)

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
