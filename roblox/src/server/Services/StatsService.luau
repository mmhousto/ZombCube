--!strict
-- Stats, achievements and leaderboards (Unity: StatsManager, AchievementCatalog,
-- SteamStatsAndAchievements, LeaderboardManager).
--
--   * Achievements are saved in the profile; each can also award a Roblox badge (Achievements.luau).
--   * The player list shows this game's Score and Cubes (leaderstats).
--   * Global leaderboards are OrderedDataStores, written when a player's best goes up and read
--     through a cache, so clients asking for them can't run the DataStore budget down.
--
-- Clients only ask: "Stats" returns their own numbers, "Leaderboard" one board's top rows.

local BadgeService = game:GetService("BadgeService")
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserService = game:GetService("UserService")

local Achievements = require(ReplicatedStorage.Shared.Achievements)
local Leaderboards = require(ReplicatedStorage.Shared.Leaderboards)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local DataService = require(script.Parent.DataService)

local StatsService = {}

local STORE_PREFIX = "ZombCubeBoard_v1_"
local CACHE_SECONDS = 60
local REQUEST_GAP = 0.5 -- seconds between one player's requests

-- Achievements --------------------------------------------------------------------------------

local function awardBadge(player: Player, badgeId: number)
	if badgeId == 0 then
		return
	end
	task.spawn(function()
		local ok, err = pcall(function()
			if not BadgeService:UserHasBadgeAsync(player.UserId, badgeId) then
				BadgeService:AwardBadge(player.UserId, badgeId)
			end
		end)
		if not ok then
			warn(`[StatsService] Couldn't award badge {badgeId}: {err}`)
		end
	end)
end

-- Unlocks an achievement (once), tells the player and awards its badge.
function StatsService.Unlock(player: Player, id: string)
	local achievement = Achievements.Get(id)
	local profile = DataService.Get(player)
	if not achievement or not profile or profile.Achievements[id] then
		return
	end
	profile.Achievements[id] = true
	Remotes.Event("Notify"):FireClient(player, `Achievement unlocked: {achievement.Name}`)
	awardBadge(player, achievement.BadgeId)
end

local function statValue(profile: DataService.Profile, stat: Achievements.Stat): number
	if stat == "ArenaSoloWave" then
		return profile.BestWaves["arena/Solo"] or 0
	elseif stat == "ArenaCoopWave" then
		return math.max(profile.BestWaves["arena/Coop"] or 0, profile.BestWaves["arena/CoopChill"] or 0)
	end
	return (profile.Stats :: any)[stat] or 0
end

-- Unlocks the stat achievements the player's numbers have reached.
function StatsService.Check(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	for _, a in Achievements.List do
		if a.Stat and not profile.Achievements[a.Id] and statValue(profile, a.Stat) >= a.Target then
			StatsService.Unlock(player, a.Id)
		end
	end
end

-- A game started for this player: solo or with others.
function StatsService.GameStarted(player: Player)
	StatsService.Unlock(player, if #Players:GetPlayers() <= 1 then "lets_play" else "lets_play_together")
end

-- Leaderboards --------------------------------------------------------------------------------

local stores: { [string]: OrderedDataStore } = {}
local function store(key: string): OrderedDataStore?
	if stores[key] then
		return stores[key]
	end
	local ok, s = pcall(function()
		return DataStoreService:GetOrderedDataStore(STORE_PREFIX .. string.gsub(key, "/", "_"))
	end)
	if ok and s then
		stores[key] = s
		return s
	end
	return nil
end

-- Raises the player's entry on a board to `value` if that's higher.
local function submit(player: Player, key: string, value: number)
	if value <= 0 or not Leaderboards.Get(key) then
		return
	end
	local s = store(key)
	if not s then
		return
	end
	local userId = player.UserId
	task.spawn(function()
		local ok, err = pcall(function()
			s:UpdateAsync(tostring(userId), function(old)
				local current = if type(old) == "number" then old else 0
				return if value > current then math.floor(value) else nil
			end)
		end)
		if not ok then
			warn(`[StatsService] Leaderboard {key} not updated: {err}`)
		end
	end)
end

-- A game ended for this player (GameState.BankRun): submit their bests and check achievements.
function StatsService.GameEnded(player: Player, waveKey: string, improved: boolean)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	if improved then
		submit(player, waveKey, profile.BestWaves[waveKey] or 0)
	end
	submit(player, "stat/CubesEliminated", profile.Stats.CubesEliminated)
	submit(player, "stat/TotalPointsEarned", profile.Stats.TotalPointsEarned)
	StatsService.GameStarted(player) -- in case the profile wasn't loaded when the game began
	StatsService.Check(player)
end

type Row = { Rank: number, Name: string, Value: number, UserId: number }
type Cached = { Time: number, Rows: { Row }, Fetching: boolean }
local cache: { [string]: Cached } = {}
local names: { [number]: string } = {}

local function fillNames(rows: { Row })
	local missing = {}
	for _, r in rows do
		if not names[r.UserId] then
			table.insert(missing, r.UserId)
		end
	end
	if #missing > 0 then
		local ok, infos = pcall(function()
			return UserService:GetUserInfosByUserIdsAsync(missing)
		end)
		if ok and type(infos) == "table" then
			for _, info in infos do
				names[info.Id] = if info.DisplayName ~= "" then info.DisplayName else info.Username
			end
		end
	end
	for _, r in rows do
		r.Name = names[r.UserId] or "Player"
	end
end

local function topRows(key: string): { Row }
	local entry = cache[key]
	if entry and (os.clock() - entry.Time < CACHE_SECONDS or entry.Fetching) then
		while entry.Fetching do
			task.wait(0.1)
		end
		return entry.Rows
	end
	entry = entry or { Time = 0, Rows = {}, Fetching = false }
	cache[key] = entry
	entry.Fetching = true
	local s = store(key)
	local rows: { Row } = {}
	if s then
		local ok, page = pcall(function()
			return s:GetSortedAsync(false, Leaderboards.Size):GetCurrentPage()
		end)
		if ok and type(page) == "table" then
			for i, item in page do
				local userId = tonumber(item.key)
				if userId then
					table.insert(rows, { Rank = i, Name = "", Value = item.value, UserId = userId })
				end
			end
			fillNames(rows)
		else
			warn(`[StatsService] Leaderboard {key} not read: {page}`)
		end
	end
	entry.Rows, entry.Time, entry.Fetching = rows, os.clock(), false
	return rows
end

local function playerValue(profile: DataService.Profile, key: string): number
	local stat = string.match(key, "^stat/(.+)$")
	if stat then
		return (profile.Stats :: any)[stat] or 0
	end
	return profile.BestWaves[key] or 0
end

-- Remote handlers -----------------------------------------------------------------------------

local lastRequest: { [Player]: number } = {}
local function allowed(player: Player): boolean
	local now = os.clock()
	if now - (lastRequest[player] or 0) < REQUEST_GAP then
		return false
	end
	lastRequest[player] = now
	return true
end

local function getStats(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return nil
	end
	local progress = {}
	for _, a in Achievements.List do
		progress[a.Id] = if a.Stat then statValue(profile, a.Stat) else 0
	end
	return {
		Stats = table.clone(profile.Stats),
		BestWaves = table.clone(profile.BestWaves),
		Unlocked = table.clone(profile.Achievements),
		Progress = progress,
	}
end

local function getBoard(player: Player, key: any)
	if type(key) ~= "string" or not Leaderboards.Get(key) or not allowed(player) then
		return nil
	end
	local profile = DataService.Get(player)
	return {
		Key = key,
		Rows = topRows(key),
		Mine = if profile then playerValue(profile, key) else 0,
	}
end

-- In-game player list ---------------------------------------------------------------------------

local function addLeaderstats(player: Player)
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local score = Instance.new("IntValue")
	score.Name = "Score"
	score.Parent = folder
	local cubes = Instance.new("IntValue")
	cubes.Name = "Cubes"
	cubes.Parent = folder
	local function sync()
		score.Value = tonumber(player:GetAttribute("Score")) or 0
		cubes.Value = tonumber(player:GetAttribute("RunCubes")) or 0
	end
	player:GetAttributeChangedSignal("Score"):Connect(sync)
	player:GetAttributeChangedSignal("RunCubes"):Connect(sync)
	sync()
	folder.Parent = player
end

local function onLoaded(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	if player.DisplayName == "NGamer1" or player.Name == "NGamer1" then
		StatsService.Unlock(player, "n_gamer_1")
	end
	StatsService.Check(player)
	-- Badges created after the achievement was earned.
	for id in profile.Achievements do
		local a = Achievements.Get(id)
		if a then
			awardBadge(player, a.BadgeId)
		end
	end
end

function StatsService.Start()
	Players.PlayerAdded:Connect(addLeaderstats)
	for _, p in Players:GetPlayers() do
		addLeaderstats(p)
	end
	Players.PlayerRemoving:Connect(function(player)
		lastRequest[player] = nil
	end)
	DataService.Loaded:Connect(onLoaded)
	for _, p in Players:GetPlayers() do
		if DataService.Get(p) then
			task.spawn(onLoaded, p)
		end
	end
	Remotes.Function("Stats").OnServerInvoke = getStats
	Remotes.Function("Leaderboard").OnServerInvoke = getBoard
end

return StatsService
