--!strict
-- Settings (Unity SettingsManager / AudioManager): background music and the Music and Effects
-- volumes, saved in the player's profile; an Invite Friends button; and the music's credit (its
-- CC BY licence asks for one). Roblox's own Escape menu already has the master volume, camera
-- sensitivity and graphics quality, which Unity's settings also had.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")
local SoundService = game:GetService("SoundService")

local AssetIds = require(ReplicatedStorage.Shared.AssetIds)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UI = require(script.Parent.UI)
local WeaponController = require(script.Parent.WeaponController)

local player = Players.LocalPlayer
local SettingsController = {}
-- Set by Start (for GamepadMenu).
SettingsController.SetOpen = function(_open: boolean) end
SettingsController.IsOpen = function(): boolean
	return false
end

local MUSIC_LEVEL = 0.4 -- the track's own volume at 100%
local STEP = 0.1

local function group(name: string): SoundGroup
	local g = Instance.new("SoundGroup")
	g.Name = name
	g.Parent = SoundService
	return g
end

-- Opens Roblox's invite prompt if this player may send invites. Returns whether it could.
function SettingsController.Invite(): boolean
	local ok, can = pcall(SocialService.CanSendGameInviteAsync, SocialService, player)
	if not ok or not can then
		return false
	end
	return (pcall(SocialService.PromptGameInvite, SocialService, player))
end

function SettingsController.Start()
	local musicGroup = group("Music")
	local effectsGroup = group("Effects")

	-- Every other sound (weapons, cubes, UI, the server's) plays through Effects.
	local function claim(inst: Instance)
		if inst:IsA("Sound") and inst.SoundGroup == nil then
			inst.SoundGroup = effectsGroup
		end
	end
	for _, root in { workspace, SoundService, player:WaitForChild("PlayerGui") } do
		for _, d in root:GetDescendants() do
			claim(d)
		end
		root.DescendantAdded:Connect(claim)
	end

	-- Music before the Effects sweep would see it: it has its own group.
	local music = Instance.new("Sound")
	music.Name = "BackgroundMusic"
	music.Looped = true
	music.Volume = MUSIC_LEVEL
	music.SoundGroup = musicGroup
	music.Parent = SoundService
	if AssetIds.Music then
		music.SoundId = AssetIds.Music
		music:Play()
	end

	local volumes: { [string]: number } = { Music = 0.5, Effects = 1 }
	local function apply()
		musicGroup.Volume = volumes.Music
		effectsGroup.Volume = volumes.Effects
	end
	local function fromProfile()
		local m, e = player:GetAttribute("MusicVolume"), player:GetAttribute("EffectsVolume")
		if type(m) == "number" then
			volumes.Music = m
		end
		if type(e) == "number" then
			volumes.Effects = e
		end
		apply()
	end
	fromProfile()
	player:GetAttributeChangedSignal("ProfileLoaded"):Connect(fromProfile)

	-- Changes go to the server once the player stops clicking for a moment.
	local sendToken = 0
	local function save()
		sendToken += 1
		local token = sendToken
		task.delay(0.6, function()
			if token == sendToken then
				Remotes.Event("Settings"):FireServer(volumes.Music, volumes.Effects)
			end
		end)
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "ZombCubeSettings"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.DisplayOrder = 5
	UI.AutoScale(gui)
	gui.Parent = player:WaitForChild("PlayerGui")

	local panel = UI.Frame(gui, { Visible = false, SelectionGroup = true })
	UI.FitPanel(panel, Vector2.new(520, 400))
	UI.Corner(panel, 12)
	UI.Label(panel, { Position = UDim2.new(0, 20, 0, 12), Size = UDim2.new(1, -80, 0, 40), Text = "SETTINGS", TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Orange })

	-- A volume row: name, - , percentage, +.
	local function volumeRow(y: number, name: string, key: string)
		UI.Label(panel, { Position = UDim2.new(0, 20, 0, y), Size = UDim2.new(0, 170, 0, 44), Text = name, TextXAlignment = Enum.TextXAlignment.Left })
		local value = UI.Label(panel, { Position = UDim2.new(0, 270, 0, y), Size = UDim2.new(0, 110, 0, 44), Text = "" })
		local function show()
			value.Text = `{math.round(volumes[key] * 100)}%`
		end
		local function nudge(by: number)
			volumes[key] = math.round(math.clamp(volumes[key] + by, 0, 1) * 20) / 20
			apply()
			show()
			save()
		end
		UI.Button(panel, { Position = UDim2.new(0, 200, 0, y), Size = UDim2.new(0, 60, 0, 44), Text = "-" }, function()
			nudge(-STEP)
		end)
		UI.Button(panel, { Position = UDim2.new(0, 390, 0, y), Size = UDim2.new(0, 60, 0, 44), Text = "+" }, function()
			nudge(STEP)
		end)
		show()
		player:GetAttributeChangedSignal("ProfileLoaded"):Connect(show)
	end
	volumeRow(80, "Music", "Music")
	volumeRow(140, "Effects", "Effects")

	local note = UI.Label(panel, {
		Position = UDim2.new(0, 20, 0, 196),
		Size = UDim2.new(1, -40, 0, 22),
		Text = "Master volume, camera sensitivity and graphics are in Roblox's menu (Esc).",
		TextColor3 = Color3.fromRGB(190, 190, 190),
	})
	note.TextWrapped = true

	local inviteStatus = UI.Label(panel, { Position = UDim2.new(0, 20, 0, 288), Size = UDim2.new(1, -40, 0, 22), Text = "", TextColor3 = Color3.fromRGB(255, 230, 120) })
	UI.Button(panel, { Position = UDim2.new(0.5, -120, 0, 232), Size = UDim2.new(0, 240, 0, 48), Text = "Invite Friends", BackgroundColor3 = UI.Accent }, function()
		task.spawn(function()
			inviteStatus.Text = if SettingsController.Invite() then "" else "Invites aren't available for your account."
		end)
	end)

	UI.Label(panel, {
		Position = UDim2.new(0, 20, 1, -44),
		Size = UDim2.new(1, -40, 0, 22),
		Text = AssetIds.MusicCredit,
		TextColor3 = Color3.fromRGB(160, 160, 160),
	})

	local function setOpen(open: boolean)
		panel.Visible = open
		WeaponController.MenuOpen = open
		inviteStatus.Text = ""
		if open then
			UI.Focus(panel)
		else
			UI.Unfocus(panel)
		end
	end
	SettingsController.SetOpen = setOpen
	UI.RegisterMenu(panel)
	SettingsController.IsOpen = function(): boolean
		return panel.Visible
	end
	-- Modal: while the panel is open the mouse is free even in first person.
	UI.Button(panel, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 12), Size = UDim2.new(0, 40, 0, 40), Text = "X", Modal = true, Name = "Close" }, function()
		setOpen(false)
	end)

	UI.MenuButton(gui, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -20, 0, 104), Size = UDim2.new(0, 110, 0, 40), Text = "Settings (M)" }, function()
		setOpen(not panel.Visible)
	end)
	-- Invite straight from the top-right menu, too.
	UI.MenuButton(gui, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -20, 0, 154), Size = UDim2.new(0, 110, 0, 40), Text = "Invite (I)" }, function()
		task.spawn(SettingsController.Invite)
	end)
	ContextActionService:BindAction("ZC_Invite", function(_, state)
		if state == Enum.UserInputState.Begin then
			task.spawn(SettingsController.Invite)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.I)
	ContextActionService:BindAction("ZC_Settings", function(_, state)
		if state == Enum.UserInputState.Begin then
			setOpen(not panel.Visible)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.M)
end

return SettingsController
