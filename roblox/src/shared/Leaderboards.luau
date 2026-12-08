--!strict
-- The global leaderboards (Unity: Core/WaveLeaderboards.cs). Highest wave per level and mode,
-- plus lifetime totals. Each is an OrderedDataStore that the server writes when a player's best
-- goes up (StatsService).

export type Board = {
	Key: string, -- "arena/Solo" (a BestWaves key), or "stat/CubesEliminated"
	Name: string,
	Group: string, -- the tab it's listed under
}

local Leaderboards = {}

local LEVELS = { { "arena", "Arena" }, { "spaceship", "Spaceship" }, { "theatre", "Theatre" } }
local MODES = { { "Solo", "Solo" }, { "Coop", "CO-OP" }, { "CoopChill", "CO-OP: Chill" } }

Leaderboards.List = {} :: { Board }
for _, level in LEVELS do
	for _, mode in MODES do
		table.insert(Leaderboards.List, {
			Key = level[1] .. "/" .. mode[1],
			Name = `Highest {mode[2]} Wave`,
			Group = level[2],
		})
	end
end
table.insert(Leaderboards.List, { Key = "stat/CubesEliminated", Name = "Cubes Eliminated", Group = "Totals" })
table.insert(Leaderboards.List, { Key = "stat/TotalPointsEarned", Name = "Total Points Earned", Group = "Totals" })

local byKey: { [string]: Board } = {}
for _, b in Leaderboards.List do
	byKey[b.Key] = b
end

function Leaderboards.Get(key: string): Board?
	return byKey[key]
end

Leaderboards.Size = 25 -- rows shown

return Leaderboards
