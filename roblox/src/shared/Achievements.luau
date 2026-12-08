--!strict
-- Every achievement, in display order (Unity: Core/AchievementCatalog.cs; the Ids match). Stat
-- achievements unlock from the saved stats; event achievements are saved when they happen.
--
-- Each one can also award a Roblox badge: create the badge on the Creator Hub (the experience's
-- Associated Items > Badges), then put its ID in BadgeId. 0 means no badge; the achievement is
-- still earned and shown in-game.
--
-- Changes from Unity: Roblox has no separate Party mode, so "Let's Party" is left out and
-- "Stayin' Alive Together" counts co-op games. Roblox names can't be changed in-game, so "NGamer1"
-- unlocks for a player whose display name is NGamer1.

export type Stat = "CubesEliminated" | "ProjectilesFired" | "TotalPointsEarned" | "ArenaSoloWave" | "ArenaCoopWave"

export type Achievement = {
	Id: string,
	Name: string,
	Description: string,
	Stat: Stat?, -- nil: unlocked by an event
	Target: number,
	BadgeId: number,
}

local Achievements = {}

Achievements.List = {
	{ Id = "lets_play", Name = "Let's Play", Description = "Play a Solo game.", Target = 1, BadgeId = 0 },
	{ Id = "lets_play_together", Name = "Let's Play Together", Description = "Play a CO-OP game.", Target = 1, BadgeId = 0 },
	{ Id = "stayin_alive_solo", Name = "Stayin' Alive Alone", Description = "Reach wave 50 in the Arena in Solo.", Stat = "ArenaSoloWave", Target = 50, BadgeId = 0 },
	{ Id = "stayin_alive_party", Name = "Stayin' Alive Together", Description = "Reach wave 50 in the Arena in CO-OP.", Stat = "ArenaCoopWave", Target = 50, BadgeId = 0 },
	{ Id = "ricochet_king", Name = "Ricochet King", Description = "Eliminate 5 ZombCubes with a single projectile.", Target = 1, BadgeId = 0 },
	{ Id = "n_gamer_1", Name = "NGamer1", Description = "Play as NGamer1.", Target = 1, BadgeId = 0 },
	{ Id = "cube_destroyer_i", Name = "Cube Destroyer I", Description = "Eliminate 10,000 ZombCubes.", Stat = "CubesEliminated", Target = 10000, BadgeId = 0 },
	{ Id = "cube_destroyer_ii", Name = "Cube Destroyer II", Description = "Eliminate 100,000 ZombCubes.", Stat = "CubesEliminated", Target = 100000, BadgeId = 0 },
	{ Id = "cube_destroyer_iii", Name = "Cube Destroyer III", Description = "Eliminate 1,000,000 ZombCubes.", Stat = "CubesEliminated", Target = 1000000, BadgeId = 0 },
	{ Id = "trigger_happy_i", Name = "Trigger Happy I", Description = "Launch 100,000 projectiles.", Stat = "ProjectilesFired", Target = 100000, BadgeId = 0 },
	{ Id = "trigger_happy_ii", Name = "Trigger Happy II", Description = "Launch 1,000,000 projectiles.", Stat = "ProjectilesFired", Target = 1000000, BadgeId = 0 },
	{ Id = "trigger_happy_iii", Name = "Trigger Happy III", Description = "Launch 10,000,000 projectiles.", Stat = "ProjectilesFired", Target = 10000000, BadgeId = 0 },
	{ Id = "point_racker_i", Name = "Point Racker I", Description = "Earn 100,000 total points.", Stat = "TotalPointsEarned", Target = 100000, BadgeId = 0 },
	{ Id = "point_racker_ii", Name = "Point Racker II", Description = "Earn 1,000,000 total points.", Stat = "TotalPointsEarned", Target = 1000000, BadgeId = 0 },
	{ Id = "point_racker_iii", Name = "Point Racker III", Description = "Earn 10,000,000 total points.", Stat = "TotalPointsEarned", Target = 10000000, BadgeId = 0 },
} :: { Achievement }

local byId: { [string]: Achievement } = {}
for _, a in Achievements.List do
	byId[a.Id] = a
end

function Achievements.Get(id: string): Achievement?
	return byId[id]
end

return Achievements
