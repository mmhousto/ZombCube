--!strict
-- The in-game HUD (PlayerManager / GameManager / Spawner UI): score, wave, health, ammo,
-- grenades, multiplier, power-up timers, "Next Wave in N...", boss health, game over screen
-- with the next-level vote, and the boss "Continue?" screen.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Levels = require(ReplicatedStorage.Shared.Levels)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UI = require(script.Parent.UI)
local WeaponController = require(script.Parent.WeaponController)

local player = Players.LocalPlayer
local HudController = {}

local function global(name: string): any
	return ReplicatedStorage:GetAttribute(name)
end

function HudController.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "ZombCubeHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.Parent = player:WaitForChild("PlayerGui")

	-- Top left: score and wave.
	local score = UI.Label(gui, { Position = UDim2.new(0, 20, 0, 50), Size = UDim2.new(0, 300, 0, 36), TextXAlignment = Enum.TextXAlignment.Left })
	local wave = UI.Label(gui, { Position = UDim2.new(0, 20, 0, 88), Size = UDim2.new(0, 300, 0, 30), TextXAlignment = Enum.TextXAlignment.Left })
	local multiplier = UI.Label(gui, { Position = UDim2.new(0, 20, 0, 120), Size = UDim2.new(0, 300, 0, 26), TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Accent })
	local powerups = UI.Label(gui, { Position = UDim2.new(0, 20, 0, 150), Size = UDim2.new(0, 300, 0, 80), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextScaled = false, TextSize = 18, TextWrapped = true })

	-- Bottom left: health bar.
	local healthBack = UI.Frame(gui, { Position = UDim2.new(0, 20, 1, -50), Size = UDim2.new(0, 300, 0, 22), BackgroundColor3 = Color3.fromRGB(50, 10, 10) })
	UI.Corner(healthBack, 6)
	local healthFill = UI.Frame(healthBack, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(220, 50, 50) })
	UI.Corner(healthFill, 6)

	-- Bottom right: weapon, ammo and grenades.
	local weaponName = UI.Label(gui, { Position = UDim2.new(1, -320, 1, -110), Size = UDim2.new(0, 300, 0, 26), TextXAlignment = Enum.TextXAlignment.Right })
	local ammo = UI.Label(gui, { Position = UDim2.new(1, -320, 1, -82), Size = UDim2.new(0, 300, 0, 40), TextXAlignment = Enum.TextXAlignment.Right })
	local nadeIcons = {}
	for i = 1, Config.Grenade.MaxCount do
		local icon = UI.Frame(gui, { Position = UDim2.new(1, -20 - i * 30, 1, -34), Size = UDim2.new(0, 22, 0, 22), BackgroundColor3 = Color3.fromRGB(70, 110, 60) })
		UI.Corner(icon, 11)
		nadeIcons[i] = icon
	end
	local charge = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, 30), Size = UDim2.new(0, 0, 0, 6), BackgroundColor3 = Color3.fromRGB(255, 200, 60), Visible = false })

	-- Centre: crosshair, countdown, notifications.
	local crosshair = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 6, 0, 6), BackgroundColor3 = Color3.new(1, 1, 1) })
	UI.Corner(crosshair, 3)
	local countdown = UI.Label(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.18, 0), Size = UDim2.new(0, 500, 0, 50) })
	local notice = UI.Label(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.62, 0), Size = UDim2.new(0, 500, 0, 34), TextColor3 = Color3.fromRGB(255, 230, 120) })
	local downLabel = UI.Label(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.3, 0), Size = UDim2.new(0, 600, 0, 40), Text = "You're down! Back next wave.", Visible = false })

	-- Boss health bar.
	local bossBack = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 50), Size = UDim2.new(0, 500, 0, 18), BackgroundColor3 = Color3.fromRGB(30, 30, 30), Visible = false })
	UI.Corner(bossBack, 6)
	local bossFill = UI.Frame(bossBack, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(170, 40, 200) })
	UI.Corner(bossFill, 6)
	UI.Label(bossBack, { Position = UDim2.new(0, 0, 0, -22), Size = UDim2.new(1, 0, 0, 20), Text = "BOSS CUBE" })

	-- Game over screen.
	local over = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 520, 0, 340), BackgroundTransparency = 0.1, Visible = false })
	UI.Corner(over, 12)
	UI.Label(over, { Position = UDim2.new(0, 0, 0, 16), Size = UDim2.new(1, 0, 0, 50), Text = "GAME OVER", TextColor3 = Color3.fromRGB(230, 60, 60) })
	local overStats = UI.Label(over, { Position = UDim2.new(0, 20, 0, 76), Size = UDim2.new(1, -40, 0, 60) })
	local overTimer = UI.Label(over, { Position = UDim2.new(0, 20, 0, 140), Size = UDim2.new(1, -40, 0, 28), TextColor3 = Color3.fromRGB(200, 200, 200) })
	UI.Label(over, { Position = UDim2.new(0, 20, 0, 180), Size = UDim2.new(1, -40, 0, 26), Text = "Vote for the next level:" })
	for i, level in Levels.List do
		local b = UI.Button(over, {
			Position = UDim2.new((i - 1) / #Levels.List, 10, 0, 220),
			Size = UDim2.new(1 / #Levels.List, -20, 0, 50),
			Text = level.DisplayName,
			Modal = true, -- frees the mouse from first-person lock while the screen is up
		}, function()
			Remotes.Event("VoteLevel"):FireServer(level.Id)
		end)
		b.Name = level.Id
	end

	-- Boss defeated: keep going or end the game (GameManager.PauseForContinue).
	local bossPause = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 480, 0, 200), BackgroundTransparency = 0.1, Visible = false })
	UI.Corner(bossPause, 12)
	UI.Label(bossPause, { Position = UDim2.new(0, 0, 0, 16), Size = UDim2.new(1, 0, 0, 44), Text = "BOSS DEFEATED! Continue?" })
	UI.Button(bossPause, { Position = UDim2.new(0, 20, 1, -80), Size = UDim2.new(0.5, -30, 0, 56), Text = "Keep Playing", Modal = true }, function()
		Remotes.Event("BossContinue"):FireServer(true)
	end)
	UI.Button(bossPause, { Position = UDim2.new(0.5, 10, 1, -80), Size = UDim2.new(0.5, -30, 0, 56), Text = "End Game", BackgroundColor3 = Color3.fromRGB(220, 70, 60) }, function()
		Remotes.Event("BossContinue"):FireServer(false)
	end)

	local noticeUntil = 0
	Remotes.Event("Notify").OnClientEvent:Connect(function(text: string)
		notice.Text = text
		noticeUntil = os.clock() + 2.5
	end)

	RunService.RenderStepped:Connect(function()
		local phase = global("Phase")
		score.Text = "Score: " .. tostring(player:GetAttribute("Score") or 0)
		wave.Text = "Wave: " .. tostring(global("Wave") or 1)
		local mult = global("Multiplier") or 1
		multiplier.Text = if mult > 1 then `x{mult} points` else ""

		local now = workspace:GetServerTimeNow()
		local lines = {}
		for _, info in { { "TripleShotUntil", "Triple Shot" }, { "FullAutoUntil", "Fully Auto" }, { "SpeedUntil", "Speed Boost" } } do
			local untilTime = player:GetAttribute(info[1]) or 0
			if untilTime > now then
				table.insert(lines, `{info[2]}: {math.ceil(untilTime - now)}s`)
			end
		end
		powerups.Text = table.concat(lines, "\n")

		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		local hp = if hum then math.clamp(hum.Health / hum.MaxHealth, 0, 1) else 0
		healthFill.Size = UDim2.fromScale(hp, 1)

		local weaponId = player:GetAttribute("Weapon") or "Pistol"
		local def = Config.Weapons[weaponId]
		weaponName.Text = if def then def.Name else ""
		local clip = player:GetAttribute("Clip") or -1
		if (player:GetAttribute("FullAutoUntil") or 0) > now or clip < 0 then
			ammo.Text = "" -- pistol and Fully Auto: unlimited
		elseif player:GetAttribute("Reloading") then
			ammo.Text = "Reloading..."
		else
			ammo.Text = `{clip}/{player:GetAttribute("Reserve") or 0}`
		end
		local nades = player:GetAttribute("Grenades") or 0
		for i, icon in nadeIcons do
			icon.BackgroundTransparency = if i <= nades then 0 else 0.8
		end
		local c = WeaponController.GrenadeCharge()
		charge.Visible = c ~= nil
		charge.Size = UDim2.new(0, (c or 0) / Config.Grenade.MaxCharge * 200, 0, 6)

		local t = global("Countdown") or 0
		countdown.Text = if phase == "Countdown" and t > 0 then `Next Wave in {t}...` elseif phase == "Waiting" then "Waiting for players..." else ""
		notice.Visible = os.clock() < noticeUntil
		downLabel.Visible = player:GetAttribute("Down") == true and phase ~= "GameOver"

		local bossHp, bossMax = global("BossHealth") or 0, global("BossMaxHealth") or 1
		bossBack.Visible = bossHp > 0
		bossFill.Size = UDim2.fromScale(math.clamp(bossHp / math.max(1, bossMax), 0, 1), 1)

		over.Visible = phase == "GameOver"
		if over.Visible then
			overStats.Text = `Wave {global("Wave") or 1} on {global("Level") or ""}\nPoints are banked for the store.`
			overTimer.Text = `Next game in {t}...`
		end
		bossPause.Visible = phase == "BossPause"
		crosshair.Visible = not over.Visible and not bossPause.Visible and not WeaponController.MenuOpen
	end)
end

return HudController
