--!strict
-- Spectating while down (Unity NetworkSpectatorManager): a downed player watches a teammate who is
-- still up, from just behind them, until they're back next wave. Click (or the Next button, R1 or
-- A) to watch the next teammate. Only the camera changes; nothing is sent to the server.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local UI = require(script.Parent.UI)

local player = Players.LocalPlayer
local SpectateController = {}

local BEHIND = 7 -- studs behind the watched player's head
local ABOVE = 2
local ACTION = "ZC_SpectateNext"

-- Teammates still up, in join order.
local function upTeammates(): { Player }
	local list = {}
	for _, p in Players:GetPlayers() do
		local char = p.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if p ~= player and p:GetAttribute("Down") ~= true and hum and hum.Health > 0 and char:FindFirstChild("Head") then
			table.insert(list, p)
		end
	end
	return list
end

function SpectateController.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "ZombCubeSpectate"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	UI.AutoScale(gui)
	gui.Parent = player:WaitForChild("PlayerGui")
	local label = UI.Label(gui, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -110),
		Size = UDim2.new(0, 600, 0, 34),
		Text = "",
		Visible = false,
	})

	local watching: Player? = nil
	local spectating = false
	local wantNext = false
	local ignore = RaycastParams.new()
	ignore.FilterType = Enum.RaycastFilterType.Exclude
	ignore.RespectCanCollide = true

	local function stop()
		if not spectating then
			return
		end
		spectating = false
		watching = nil
		label.Visible = false
		ContextActionService:UnbindAction(ACTION)
		local camera = workspace.CurrentCamera
		camera.CameraType = Enum.CameraType.Custom
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			camera.CameraSubject = hum
		end
	end

	local function start()
		spectating = true
		ContextActionService:BindAction(ACTION, function(_, state)
			if state == Enum.UserInputState.Begin then
				wantNext = true
			end
			return Enum.ContextActionResult.Sink
		end, true, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR1, Enum.KeyCode.ButtonA)
		ContextActionService:SetTitle(ACTION, "Next")
		ContextActionService:SetPosition(ACTION, UDim2.new(1, -170, 1, -170))
	end

	RunService.RenderStepped:Connect(function()
		local phase = ReplicatedStorage:GetAttribute("Phase")
		local down = player:GetAttribute("Down") == true and (phase == "Playing" or phase == "Countdown")
		local mates = if down then upTeammates() else {}
		if #mates == 0 then
			stop()
			return
		end
		if not spectating then
			start()
		end

		-- Keep the one being watched while they're up; else, or on Next, move along the list.
		local index = table.find(mates, watching :: any)
		if not index then
			index = 1
		elseif wantNext then
			index = index % #mates + 1
		end
		wantNext = false
		local target = mates[index]
		watching = target
		label.Text = `Spectating: {target.DisplayName}   (click for next)`
		label.Visible = true

		local char = target.Character :: Model
		local head = char:FindFirstChild("Head") :: BasePart
		local camera = workspace.CurrentCamera
		camera.CameraType = Enum.CameraType.Scriptable
		local look = head.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		local back = if flat.Magnitude > 0.01 then -flat.Unit else Vector3.zAxis
		local want = head.Position + back * BEHIND + Vector3.new(0, ABOVE, 0)
		-- Not through walls: stop just short of anything between the head and the camera.
		-- Only the level blocks the view: not the players, cubes or pickups.
		local filter: { Instance } = { char }
		for _, other in { player.Character, workspace:FindFirstChild("Enemies"), workspace:FindFirstChild("Pickups") } do
			if other then
				table.insert(filter, other)
			end
		end
		ignore.FilterDescendantsInstances = filter
		local hit = workspace:Raycast(head.Position, want - head.Position, ignore)
		local at = if hit then hit.Position + (head.Position - hit.Position).Unit * 0.5 else want
		camera.CFrame = CFrame.lookAt(at, head.Position + Vector3.new(0, 0.5, 0))
	end)
end

return SpectateController
