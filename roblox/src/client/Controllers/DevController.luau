--!strict
-- Studio-only dev panel (Dev button, K or F7) for the server's DevService: pick a level, jump to a wave, spawn or
-- kill the boss, god mode. Only shown when the server made the "Dev" remote, which it does only
-- in Studio; the server checks every request itself.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContextActionService = game:GetService("ContextActionService")
local RunService = game:GetService("RunService")

local Levels = require(ReplicatedStorage.Shared.Levels)
local TouchControls = require(script.Parent.TouchControls)
local UI = require(script.Parent.UI)

local DevController = {}

function DevController.Start()
	if not RunService:IsStudio() then
		return
	end
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes")
		local remote = remotes:WaitForChild("Dev", 10)
		if not remote or not remote:IsA("RemoteFunction") then
			warn("[Dev] no Dev remote from the server: the dev panel is off (see DevService in Output)")
			return
		end
		local dev = remote :: RemoteFunction

		local gui = Instance.new("ScreenGui")
		UI.AutoScale(gui) -- shrink to fit small screens (UI.AutoScale)
		gui.Name = "ZombCubeDev"
		gui.ResetOnSpawn = false
		gui.DisplayOrder = 50
		gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets

		local panel = Instance.new("Frame")
		panel.AnchorPoint = Vector2.new(0, 1)
		panel.Position = UDim2.new(0, 20, 1, -20)
		panel.Size = UDim2.fromOffset(230, 0)
		panel.AutomaticSize = Enum.AutomaticSize.Y
		panel.BackgroundColor3 = UI.Panel
		panel.BackgroundTransparency = 0.15
		panel.BorderSizePixel = 0
		panel.Visible = false
		panel.Parent = gui
		local pad = Instance.new("UIPadding")
		for _, side in { "PaddingTop", "PaddingBottom", "PaddingLeft", "PaddingRight" } do
			(pad :: any)[side] = UDim.new(0, 8)
		end
		pad.Parent = panel
		local list = Instance.new("UIListLayout")
		list.Padding = UDim.new(0, 4)
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Parent = panel

		local order = 0
		local function nextOrder(): number
			order += 1
			return order
		end
		UI.Label(panel, { Text = "DEV (Studio only) - K", Size = UDim2.new(1, 0, 0, 20), TextColor3 = UI.Orange, LayoutOrder = nextOrder() })
		local status = UI.Label(panel, { Text = "Not saved to your profile", Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1000 })

		local busy = false
		local function send(action: string, arg: any?)
			if busy then
				return
			end
			busy = true
			local ok, result, message = pcall(dev.InvokeServer, dev, action, arg)
			busy = false
			if not ok then
				status.Text = "Request failed"
			else
				status.Text = (if result then "" else "No: ") .. tostring(message)
			end
		end
		local function act(action: string, arg: any?): () -> ()
			return function()
				send(action, arg)
			end
		end
		local function row(buttons: { { string | () -> () } }): { TextButton }
			local made = {}
			local frame = Instance.new("Frame")
			frame.BackgroundTransparency = 1
			frame.Size = UDim2.new(1, 0, 0, 28)
			frame.LayoutOrder = nextOrder()
			frame.Parent = panel
			local n = #buttons
			for i, b in buttons do
				table.insert(
					made,
					UI.Button(frame, {
						Text = b[1] :: string,
						Position = UDim2.new((i - 1) / n, if i > 1 then 2 else 0, 0, 0),
						Size = UDim2.new(1 / n, if n > 1 then -2 else 0, 1, 0),
					}, b[2] :: () -> ())
				)
			end
			return made
		end

		local levelButtons = {}
		for _, level in Levels.List do
			table.insert(levelButtons, { level.DisplayName, act("Level", level.Id) })
		end
		row(levelButtons)
		row({
			{ "Wave 49", act("Wave", 49) },
			{ "Wave 50", act("Wave", 50) },
		})
		local waveRow = Instance.new("Frame")
		waveRow.BackgroundTransparency = 1
		waveRow.Size = UDim2.new(1, 0, 0, 28)
		waveRow.LayoutOrder = nextOrder()
		waveRow.Parent = panel
		local box = Instance.new("TextBox")
		box.PlaceholderText = "wave"
		box.Text = ""
		box.Font = UI.Font
		box.TextScaled = true
		box.TextColor3 = Color3.new(1, 1, 1)
		box.BackgroundColor3 = Color3.new(0, 0, 0)
		box.BorderSizePixel = 0
		box.ClearTextOnFocus = false
		box.Size = UDim2.new(0.5, -2, 1, 0)
		box.Parent = waveRow
		UI.Button(waveRow, { Text = "Go to wave", Position = UDim2.new(0.5, 2, 0, 0), Size = UDim2.new(0.5, -2, 1, 0) }, function()
			local n = tonumber(box.Text)
			if n then
				send("Wave", math.floor(n))
			else
				status.Text = "Type a wave number"
			end
		end)
		row({
			{ "Spawn boss", act("Boss") },
			{ "Boss 5 HP", act("BossLow") },
		})
		row({
			{ "Kill boss", act("KillBoss") },
			{ "Clear cubes", act("ClearCubes") },
		})
		local mobileButton: TextButton
		mobileButton = row({
			{ "3 random weapons", act("RandomWeapons") },
			{
				"Mobile controls",
				function()
					TouchControls.SetForced(not TouchControls.Forced)
					UI.Select(mobileButton, TouchControls.Forced)
					status.Text = if TouchControls.Forced
						then "Mobile controls on (hold right mouse to look)"
						else "Mobile controls off"
				end,
			},
		})[2]
		row({
			{ "Unlock all cosmetics (not saved)", act("UnlockCosmetics") },
		})
		-- Modal: while the panel is open the mouse is free even in first person.
		row({ { "God mode", act("God") } })[1].Modal = true

		-- A button under Stats, Settings and Invite, and K (F7 is a media key on many keyboards without Fn).
		local function toggle()
			panel.Visible = not panel.Visible
		end
		UI.MenuButton(gui, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -20, 0, 204),
			Size = UDim2.new(0, 110, 0, 40),
			Text = "Dev (K)",
		}, toggle)
		gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
		ContextActionService:BindAction("ZC_Dev", function(_, state)
			if state == Enum.UserInputState.Begin then
				toggle()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.KeyCode.K, Enum.KeyCode.F7)
		print("[Dev] Studio dev panel ready: click Dev or press K")
	end)
end

return DevController
