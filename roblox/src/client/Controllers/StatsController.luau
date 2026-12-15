--!strict
-- The stats screens (Unity: StatsManager / UI/StatsScreens): your lifetime stats and best waves,
-- the global leaderboards and the achievements. Open with the Stats button or N.
-- Everything shown comes from the server ("Stats" and "Leaderboard" remotes).

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Achievements = require(ReplicatedStorage.Shared.Achievements)
local Leaderboards = require(ReplicatedStorage.Shared.Leaderboards)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UI = require(script.Parent.UI)
local WeaponController = require(script.Parent.WeaponController)

local player = Players.LocalPlayer
local StatsController = {}
-- Set by Start (for GamepadMenu).
StatsController.SetOpen = function(_open: boolean) end
StatsController.CycleTab = function(_dir: number) end
StatsController.IsOpen = function(): boolean
	return false
end

local LEVELS = { { "arena", "Arena" }, { "spaceship", "Spaceship" }, { "theatre", "Theatre" } }
local MODES = { { "Solo", "Solo" }, { "Coop", "CO-OP" }, { "CoopChill", "CO-OP: Chill" } }
local DIM = Color3.fromRGB(170, 170, 180)
local ROW = Color3.fromRGB(32, 35, 44)

local function commas(n: number): string
	local s = tostring(math.floor(n))
	local out = string.reverse((string.gsub(string.reverse(s), "(%d%d%d)", "%1,")))
	return (string.gsub(out, "^,", ""))
end

local function invoke(name: string, ...: any): any
	local ok, result = pcall(function(...)
		return Remotes.Function(name):InvokeServer(...)
	end, ...)
	return if ok then result else nil
end

function StatsController.Start()
	local gui = Instance.new("ScreenGui")
	UI.AutoScale(gui) -- shrink to fit small screens (UI.AutoScale)
	gui.Name = "ZombCubeStats"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- y = 0 is just below Roblox's UI
	gui.DisplayOrder = 5
	gui.Parent = player:WaitForChild("PlayerGui")

	local panel = UI.Frame(gui, { Visible = false, SelectionGroup = true })
	UI.FitPanel(panel, Vector2.new(900, 620)) -- shrinks evenly to fit phones
	UI.Corner(panel, 12)
	UI.Label(panel, { Position = UDim2.new(0, 20, 0, 12), Size = UDim2.new(0.5, 0, 0, 40), Text = "STATS", TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Orange })

	-- Board picker (leaderboards tab only), down the left.
	local picker = Instance.new("ScrollingFrame")
	picker.Position = UDim2.new(0, 20, 0, 110)
	picker.Size = UDim2.new(0, 220, 1, -130)
	picker.BackgroundTransparency = 1
	picker.BorderSizePixel = 0
	picker.ScrollBarThickness = 6
	picker.AutomaticCanvasSize = Enum.AutomaticSize.Y
	picker.CanvasSize = UDim2.new()
	picker.Visible = false
	picker.Parent = panel
	local pickerLayout = Instance.new("UIListLayout")
	pickerLayout.Padding = UDim.new(0, 6)
	pickerLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pickerLayout.Parent = picker

	local content = Instance.new("ScrollingFrame")
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.ScrollBarThickness = 8
	content.AutomaticCanvasSize = Enum.AutomaticSize.Y
	content.CanvasSize = UDim2.new()
	content.Parent = panel
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = content

	local tab = "Stats"
	local board = Leaderboards.List[1].Key
	local token = 0 -- ignores answers to requests made before the last refresh

	local function clear()
		for _, child in content:GetChildren() do
			if not child:IsA("UIListLayout") then
				child:Destroy()
			end
		end
	end

	local function row(order: number, left: string, right: string, color: Color3?): Frame
		local f = UI.Frame(content, { Size = UDim2.new(1, -12, 0, 34), BackgroundColor3 = ROW, LayoutOrder = order })
		UI.Corner(f, 6)
		UI.Label(f, { Position = UDim2.new(0, 12, 0, 5), Size = UDim2.new(0.65, -12, 1, -10), Text = left, TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = color or Color3.new(1, 1, 1) })
		UI.Label(f, { Position = UDim2.new(0.65, 0, 0, 5), Size = UDim2.new(0.35, -12, 1, -10), Text = right, TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = color or Color3.new(1, 1, 1) })
		return f
	end

	local function heading(order: number, text: string)
		UI.Label(content, { Size = UDim2.new(1, -12, 0, 28), Text = text, TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Orange, LayoutOrder = order })
	end

	local function message(text: string)
		clear()
		UI.Label(content, { Size = UDim2.new(1, -12, 0, 30), Text = text, TextColor3 = DIM })
	end

	local function showStats(data: any)
		clear()
		heading(1, "Lifetime")
		row(2, "Cubes Eliminated", commas(data.Stats.CubesEliminated or 0))
		row(3, "Projectiles Launched", commas(data.Stats.ProjectilesFired or 0))
		row(4, "Total Points Earned", commas(data.Stats.TotalPointsEarned or 0))
		local order = 10
		for _, level in LEVELS do
			heading(order, `Best Waves: {level[2]}`)
			for _, mode in MODES do
				order += 1
				local wave = data.BestWaves[level[1] .. "/" .. mode[1]] or 0
				row(order, mode[2], if wave > 0 then tostring(wave) else "-")
			end
			order += 10
		end
	end

	local function showAchievements(data: any)
		clear()
		local unlockedCount = 0
		for i, a in Achievements.List do
			local unlocked = data.Unlocked[a.Id] == true
			if unlocked then
				unlockedCount += 1
			end
			local f = UI.Frame(content, { Size = UDim2.new(1, -12, 0, 64), BackgroundColor3 = ROW, LayoutOrder = i + 1 })
			UI.Corner(f, 6)
			UI.Label(f, { Position = UDim2.new(0, 12, 0, 6), Size = UDim2.new(0.7, -12, 0, 26), Text = a.Name, TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = if unlocked then UI.Orange else Color3.new(1, 1, 1) })
			UI.Label(f, { Position = UDim2.new(0, 12, 0, 34), Size = UDim2.new(0.7, -12, 0, 22), Text = a.Description, TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = DIM, TextStrokeTransparency = 1 })
			local status = if unlocked then "Unlocked" elseif a.Stat then `{commas(math.min(data.Progress[a.Id] or 0, a.Target))} / {commas(a.Target)}` else "Locked"
			UI.Label(f, { Position = UDim2.new(0.7, 0, 0, 6), Size = UDim2.new(0.3, -12, 0, 26), Text = status, TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = if unlocked then UI.Orange else DIM })
			if a.Stat and not unlocked then
				local back = UI.Frame(f, { Position = UDim2.new(0.7, 0, 0, 42), Size = UDim2.new(0.3, -12, 0, 8), BackgroundColor3 = Color3.fromRGB(55, 58, 70) })
				UI.Corner(back, 4)
				local fill = UI.Frame(back, { Size = UDim2.fromScale(math.clamp((data.Progress[a.Id] or 0) / a.Target, 0, 1), 1), BackgroundColor3 = UI.Orange })
				UI.Corner(fill, 4)
			end
		end
		heading(1, `{unlockedCount} of {#Achievements.List} unlocked`)
	end

	local function showBoard(data: any)
		clear()
		local info = Leaderboards.Get(data.Key)
		heading(1, if info then `{info.Group}: {info.Name}` else "")
		row(2, "You", if (data.Mine or 0) > 0 then commas(data.Mine) else "-", UI.Orange)
		if #data.Rows == 0 then
			UI.Label(content, { Size = UDim2.new(1, -12, 0, 30), Text = "No scores yet.", TextColor3 = DIM, LayoutOrder = 3 })
		end
		for _, r in data.Rows do
			row(10 + r.Rank, `{r.Rank}. {r.Name}`, commas(r.Value), if r.UserId == player.UserId then UI.Orange else nil)
		end
	end

	local function refresh()
		token += 1
		local mine = token
		picker.Visible = tab == "Leaderboards"
		if tab == "Leaderboards" then
			content.Position = UDim2.new(0, 250, 0, 110)
			content.Size = UDim2.new(1, -270, 1, -130)
		else
			content.Position = UDim2.new(0, 20, 0, 110)
			content.Size = UDim2.new(1, -40, 1, -130)
		end
		message("Loading...")
		task.spawn(function()
			local data = if tab == "Leaderboards" then invoke("Leaderboard", board) else invoke("Stats")
			if mine ~= token or not panel.Visible then
				return
			end
			if not data then
				message(if tab == "Leaderboards" then "Couldn't load the leaderboard. Try again in a moment." else "Your stats aren't loaded yet.")
			elseif tab == "Stats" then
				showStats(data)
			elseif tab == "Achievements" then
				showAchievements(data)
			else
				showBoard(data)
			end
		end)
	end

	local boardButtons: { [string]: TextButton } = {}
	local tabButtons: { [string]: TextButton } = {}
	local function paint()
		for key, btn in boardButtons do
			UI.Select(btn, key == board)
		end
		for name, btn in tabButtons do
			UI.Select(btn, name == tab)
		end
	end

	local lastGroup = ""
	for i, b in Leaderboards.List do
		if b.Group ~= lastGroup then
			lastGroup = b.Group
			UI.Label(picker, { Size = UDim2.new(1, -10, 0, 24), Text = b.Group, TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Orange, LayoutOrder = i * 2 - 1 })
		end
		boardButtons[b.Key] = UI.Button(picker, { Size = UDim2.new(1, -10, 0, 32), Text = b.Name, LayoutOrder = i * 2, TextScaled = true }, function()
			board = b.Key
			paint()
			refresh()
		end)
	end

	local tabs = { "Stats", "Leaderboards", "Achievements" }
	for i, name in tabs do
		tabButtons[name] = UI.Button(panel, {
			Position = UDim2.new((i - 1) / #tabs, 20, 0, 60),
			Size = UDim2.new(1 / #tabs, -30, 0, 38),
			Text = name,
		}, function()
			tab = name
			paint()
			refresh()
		end)
	end
	paint()

	-- LB / RB on a gamepad: the previous / next tab (wrapping round). A highlighted tab button
	-- moves along with it; a highlight that went with the old tab's content comes back to the panel.
	StatsController.CycleTab = function(dir: number)
		local index = table.find(tabs, tab) or 1
		local onTab = false
		for _, b in tabButtons do
			if GuiService.SelectedObject == b then
				onTab = true
			end
		end
		tab = tabs[(index - 1 + dir) % #tabs + 1]
		paint()
		refresh()
		if onTab then
			GuiService.SelectedObject = tabButtons[tab]
		else
			UI.Focus(panel)
		end
	end

	local function setOpen(open: boolean)
		panel.Visible = open
		WeaponController.MenuOpen = open
		if open then
			refresh()
			UI.Focus(panel)
		else
			UI.Unfocus(panel)
		end
	end
	StatsController.SetOpen = setOpen
	UI.RegisterMenu(panel)
	StatsController.IsOpen = function(): boolean
		return panel.Visible
	end

	-- Modal: while the screen is open the mouse is free even in first person.
	UI.Button(panel, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 12), Size = UDim2.new(0, 40, 0, 40), Text = "X", Modal = true, Name = "Close" }, function()
		setOpen(false)
	end)
	UI.MenuButton(gui, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -20, 0, 54), Size = UDim2.new(0, 110, 0, 40), Text = "Stats (N)" }, function()
		setOpen(not panel.Visible)
	end)
	ContextActionService:BindAction("ZC_Stats", function(_, state)
		if state == Enum.UserInputState.Begin then
			setOpen(not panel.Visible)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.N)
end

return StatsController
