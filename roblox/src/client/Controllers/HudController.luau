--!strict
-- The in-game HUD (PlayerManager / GameManager / Spawner UI): score, wave, health, ammo,
-- grenades, multiplier, power-up timers, "Next Wave in N...", boss health, game over screen
-- with the next-level vote.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Crates = require(ReplicatedStorage.Shared.Crates)
local AssetIds = require(ReplicatedStorage.Shared.AssetIds)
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
	UI.AutoScale(gui) -- shrink to fit small screens (UI.AutoScale)
	gui.Name = "ZombCubeHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.Parent = player:WaitForChild("PlayerGui")

	-- The corners under Roblox's own buttons: a ScreenGui that keeps clear of them (y = 0 is just
	-- below Roblox's UI, whatever its height).
	local corner = Instance.new("ScreenGui")
	UI.AutoScale(corner) -- shrink to fit small screens (UI.AutoScale)
	corner.Name = "ZombCubeHudTop"
	corner.ResetOnSpawn = false
	corner.IgnoreGuiInset = false
	corner.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	corner.Parent = gui.Parent
	-- Top left: score, the multiplier under it, then the minimap (MinimapController) and power-ups.
	local score = UI.Label(corner, { Position = UDim2.new(0, 20, 0, 4), Size = UDim2.new(0, 300, 0, 32), TextXAlignment = Enum.TextXAlignment.Left })
	local multiplier = UI.Label(corner, { Position = UDim2.new(0, 20, 0, 38), Size = UDim2.new(0, 300, 0, 22), TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Orange })
	-- Wave: in the top bar itself, at its right end (above Roblox's player list), in the part of the
	-- bar Roblox's buttons leave free.
	local bar = Instance.new("ScreenGui")
	UI.AutoScale(bar) -- shrink to fit small screens (UI.AutoScale)
	bar.Name = "ZombCubeHudBar"
	bar.ResetOnSpawn = false
	bar.ScreenInsets = Enum.ScreenInsets.TopbarSafeInsets
	bar.Parent = gui.Parent
	local wave = UI.Label(bar, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.new(0, 300, 0.7, 0), TextXAlignment = Enum.TextXAlignment.Right })
	-- Active power-ups: the Unity icon and seconds left, one row each, under the minimap.
	local powerupRows = {}
	for i, info in { { "TripleShotUntil", "TripleShot" }, { "FullAutoUntil", "FullyAuto" }, { "SpeedUntil", "SpeedBoost" } } do
		local row = UI.Frame(corner, { Position = UDim2.new(0, 20, 0, 170 + i * 34), Size = UDim2.new(0, 160, 0, 30), BackgroundTransparency = 1, Visible = false })
		local icon = Instance.new("ImageLabel")
		icon.BackgroundTransparency = 1
		icon.Size = UDim2.new(0, 30, 0, 30)
		icon.Image = AssetIds.PowerupIcons[info[2]]
		icon.Parent = row
		local timer = UI.Label(row, { Position = UDim2.new(0, 38, 0, 0), Size = UDim2.new(1, -38, 1, 0), TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Orange })
		powerupRows[i] = { Attribute = info[1], Row = row, Timer = timer }
	end

	-- Top middle: health bar, as in Unity (HUDCanvas HealthBar: red background, green fill).
	local healthBack = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 16), Size = UDim2.new(0, 360, 0, 22), BackgroundColor3 = Color3.new(1, 0, 0) })
	local healthFill = UI.Frame(healthBack, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0.016, 1, 0) })

	-- Bottom right: weapon, ammo and grenades.
	local weaponName = UI.Label(gui, { Position = UDim2.new(1, -320, 1, -110), Size = UDim2.new(0, 300, 0, 26), TextXAlignment = Enum.TextXAlignment.Right })
	local ammo = UI.Label(gui, { Position = UDim2.new(1, -320, 1, -82), Size = UDim2.new(0, 300, 0, 40), TextXAlignment = Enum.TextXAlignment.Right })
	local nadeIcons = {}
	for i = 1, Config.Grenade.MaxCount do
		local icon = Instance.new("ImageLabel")
		icon.BackgroundTransparency = 1
		icon.Position = UDim2.new(1, -20 - i * 30, 1, -36)
		icon.Size = UDim2.new(0, 26, 0, 26)
		icon.Image = AssetIds.GrenadeIcon
		icon.Parent = gui
		nadeIcons[i] = icon
	end
	local charge = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, 30), Size = UDim2.new(0, 0, 0, 6), BackgroundColor3 = Color3.fromRGB(255, 200, 60), Visible = false })

	-- Centre: crosshair, countdown, notifications.
	local crosshair = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 6, 0, 6), BackgroundColor3 = Color3.new(1, 1, 1) })
	UI.Corner(crosshair, 3)
	local countdown = UI.Label(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.18, 0), Size = UDim2.new(0, 500, 0, 50) })
	local notice = UI.Label(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.62, 0), Size = UDim2.new(0, 500, 0, 34), TextColor3 = Color3.fromRGB(255, 230, 120) })
	-- Bottom middle: the free daily case, for as long as it's waiting to be opened.
	local freeCase = Crates.Get(Crates.DailyFree)
	local freeLabel = UI.Label(gui, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -12), Size = UDim2.new(0, 560, 0, 30), TextColor3 = Crates.TierColor.Legendary, Visible = false })
	local downLabel = UI.Label(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.3, 0), Size = UDim2.new(0, 600, 0, 40), Text = "You're down! Back next wave.", Visible = false })

	-- Boss health bars under the player's: one per living boss, oldest on top, each new one under
	-- the last. Past MAX_BOSS_BARS the last bar's label counts the rest.
	local MAX_BOSS_BARS = 5
	local bossBars = {}
	for i = 1, MAX_BOSS_BARS do
		local back = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 74 + (i - 1) * 44), Size = UDim2.new(0, 500, 0, 18), BackgroundColor3 = Color3.fromRGB(30, 30, 30), Visible = false })
		local fill = UI.Frame(back, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 0, 0) })
		local label = UI.Label(back, { Position = UDim2.new(0, 0, 0, -22), Size = UDim2.new(1, 0, 0, 20), Text = "BOSS CUBE" })
		bossBars[i] = { back = back, fill = fill, label = label }
	end

	-- The countdown and the "You're down!" line sit at a fraction of the screen height, but go
	-- below the boss bars when those reach that far (several bosses). Positions are written only
	-- when they change: AutoScale takes a new Position as the new unscaled layout and rescales it.
	local GAP = 12
	local function placeBelow(label: GuiObject, scaleY: number, belowPx: number)
		local s = UI.ScreenScale()
		local want = if belowPx * s > scaleY * gui.AbsoluteSize.Y then UDim2.new(0.5, 0, 0, belowPx) else UDim2.new(0.5, 0, scaleY, 0)
		local placed = label:GetAttribute("PlacedAt")
		if placed ~= want then
			label:SetAttribute("PlacedAt", want)
			label.Position = want
		end
	end

	-- Game over screen.
	local over = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 520, 0, 430), BackgroundTransparency = 0.1, Visible = false, SelectionGroup = true })
	UI.Corner(over, 12)
	UI.RegisterMenu(over)
	UI.Label(over, { Position = UDim2.new(0, 0, 0, 16), Size = UDim2.new(1, 0, 0, 50), Text = "GAME OVER", TextColor3 = Color3.fromRGB(230, 60, 60) })
	local overStats = UI.Label(over, { Position = UDim2.new(0, 20, 0, 76), Size = UDim2.new(1, -40, 0, 60) })
	local overTimer = UI.Label(over, { Position = UDim2.new(0, 20, 0, 140), Size = UDim2.new(1, -40, 0, 28), TextColor3 = Color3.fromRGB(200, 200, 200) })
	UI.Label(over, { Position = UDim2.new(0, 20, 0, 180), Size = UDim2.new(1, -40, 0, 26), Text = "Vote for the next level:" })
	for i, level in Levels.List do
		local picture = Instance.new("ImageLabel")
		picture.BackgroundTransparency = 1
		picture.ScaleType = Enum.ScaleType.Crop
		picture.Position = UDim2.new((i - 1) / #Levels.List, 10, 0, 210)
		picture.Size = UDim2.new(1 / #Levels.List, -20, 0, 70)
		picture.Image = AssetIds.LevelImages[level.Id] or ""
		picture.Parent = over
		UI.Corner(picture, 6)
		local b = UI.Button(over, {
			Position = UDim2.new((i - 1) / #Levels.List, 10, 0, 284),
			Size = UDim2.new(1 / #Levels.List, -20, 0, 40),
			Text = level.DisplayName,
			Modal = true, -- frees the mouse from first-person lock while the screen is up
		}, function()
			Remotes.Event("VoteLevel"):FireServer(level.Id)
		end)
		b.Name = level.Id
	end
	-- Next game's mode: Chill (downed players come back next wave) or Hard (one down ends it).
	local modeLabel = UI.Label(over, { Position = UDim2.new(0, 20, 0, 334), Size = UDim2.new(1, -40, 0, 26), Text = "Next game:" })
	local modes = { { true, "Chill", Color3.fromRGB(90, 170, 230) }, { false, "Hard", Color3.fromRGB(220, 70, 60) } }
	for i, m in modes do
		UI.Button(over, {
			Position = UDim2.new((i - 1) / 2, 10, 0, 366),
			Size = UDim2.new(0.5, -20, 0, 44),
			Text = m[2],
			BackgroundColor3 = m[3],
			Modal = true,
		}, function()
			Remotes.Event("VoteMode"):FireServer(m[1])
		end)
	end

	local noticeUntil = 0
	Remotes.Event("Notify").OnClientEvent:Connect(function(text: string)
		notice.Text = text
		noticeUntil = os.clock() + 2.5
	end)

	RunService.RenderStepped:Connect(function()
		local phase = global("Phase")
		score.Text = "Score: " .. tostring(player:GetAttribute("Score") or 0)
		wave.Text = `Wave: {global("Wave") or 1}` .. if global("Chill") == false then " (Hard)" else " (Chill)"
		local mult = global("Multiplier") or 1
		multiplier.Text = if mult > 1 then `x{mult} points` else ""

		local now = workspace:GetServerTimeNow()
		for _, r in powerupRows do
			local untilTime = player:GetAttribute(r.Attribute) or 0
			r.Row.Visible = untilTime > now
			r.Timer.Text = `{math.ceil(untilTime - now)}s`
		end

		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		local hp = if hum then math.clamp(hum.Health / hum.MaxHealth, 0, 1) else 0
		healthFill.Size = UDim2.fromScale(hp, 1)

		local weaponId = player:GetAttribute("Weapon") or "Pistol"
		local def = Config.Weapons[weaponId]
		weaponName.Text = if def then def.Name else ""
		local clip = player:GetAttribute("Clip") or -1
		if (player:GetAttribute("FullAutoUntil") or 0) > now or (player:GetAttribute("TripleShotUntil") or 0) > now or clip < 0 then
			ammo.Text = "" -- pistol, Fully Auto and Triple Shot: unlimited
		elseif player:GetAttribute("Reloading") then
			ammo.Text = "Reloading..."
		else
			ammo.Text = `{clip}/{player:GetAttribute("Reserve") or 0}`
		end
		local nades = player:GetAttribute("Grenades") or 0
		for i, icon in nadeIcons do
			icon.ImageTransparency = if i <= nades then 0 else 0.8
		end
		local c = WeaponController.GrenadeCharge()
		charge.Visible = c ~= nil
		charge.Size = UDim2.new(0, (c or 0) / Config.Grenade.MaxCharge * 200, 0, 6)

		local t = global("Countdown") or 0
		countdown.Text = if phase == "Countdown" and t > 0 then `Next Wave in {t}...` elseif phase == "Waiting" then "Waiting for players..." else ""
		notice.Visible = os.clock() < noticeUntil
		local lastFree = player:GetAttribute("LastFreeCase")
		local freeReady = freeCase ~= nil and type(lastFree) == "number" and lastFree < Crates.Day(now)
		freeLabel.Visible = freeReady
		if freeReady and freeCase then
			local where = if UI.UsingGamepad() then "Menu (View) > Shop > Cases" elseif UserInputService.KeyboardEnabled then "Shop (B) > Cases" else "Shop > Cases"
			freeLabel.Text = `Free daily {freeCase.Name} ready! {where}`
		end
		downLabel.Visible = player:GetAttribute("Down") == true and phase ~= "GameOver"

		-- "hp/max,hp/max" from EnemyService, oldest boss first.
		local list = global("Bosses")
		local entries = if type(list) == "string" and list ~= "" then string.split(list, ",") else {}
		for i, bossBar in bossBars do
			local entry = entries[i]
			bossBar.back.Visible = entry ~= nil
			if entry then
				local bossHp, bossMax = string.match(entry, "^([%d%.]+)/([%d%.]+)$")
				local frac = (tonumber(bossHp) or 0) / math.max(1, tonumber(bossMax) or 1)
				bossBar.fill.Size = UDim2.fromScale(math.clamp(frac, 0, 1), 1)
				local name = if #entries > 1 then `BOSS CUBE {i}` else "BOSS CUBE"
				if i == MAX_BOSS_BARS and #entries > MAX_BOSS_BARS then
					name ..= ` (+{#entries - MAX_BOSS_BARS} more)`
				end
				bossBar.label.Text = name
			end
		end
		-- Under the last bar shown, in unscaled pixels (bar i's top is 74 + (i - 1) * 44, 18 tall).
		local shown = math.min(#entries, MAX_BOSS_BARS)
		local barsBottom = if shown > 0 then 74 + (shown - 1) * 44 + 18 + GAP else 0
		placeBelow(countdown, 0.18, barsBottom)
		local countdownBottom = if countdown.Text ~= "" then countdown.AbsolutePosition.Y / UI.ScreenScale() + 50 + GAP else 0
		placeBelow(downLabel, 0.3, math.max(barsBottom, countdownBottom))

		local wasOver = over.Visible
		over.Visible = phase == "GameOver"
		-- Gamepad: highlight a vote button when the screen comes up; let go when it closes.
		if over.Visible and not wasOver then
			UI.Focus(over)
		elseif wasOver and not over.Visible then
			UI.Unfocus(over)
		end
		if over.Visible then
			overStats.Text = `Wave {global("Wave") or 1} on {global("Level") or ""}\nPoints are banked for the store.`
			overTimer.Text = `Next game in {t}...`
			local vote = player:GetAttribute("ModeVote")
			modeLabel.Text = `This game: {if global("Chill") == false then "Hard" else "Chill"}. Next game:`
				.. (if vote then ` (you voted {vote})` else "")
		end
		crosshair.Visible = not over.Visible and not WeaponController.MenuOpen and not WeaponController.Aiming
	end)
end

return HudController
