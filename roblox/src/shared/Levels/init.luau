--!strict
-- Level registry (Assets/Resources/LevelDatabase.asset: arena, spaceship, theatre).
-- Positions in a level are Unity world units; convert with Config.ToWorld.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type WeaponSpot = { Weapon: string, Position: { number }, Yaw: number? } -- Yaw: Unity degrees

export type Level = {
	Id: string,
	DisplayName: string,
	PlayerSpawns: { { number } },
	EnemySpawns: { { number } },
	BossSpawns: { { number } },
	HealthPacks: { { number } },
	Weapons: { WeaponSpot },
	Lighting: { Ambient: Color3, Brightness: number, ClockTime: number },
	Build: (root: Instance) -> (),
	-- The cubes go straight for the player over any wall (except NoClimb outer walls) instead of
	-- walking routes: the Arena's doorways are too narrow for them.
	ClimbWalls: boolean?,
	-- The cubes may climb the outer (NoClimb) walls too, toward a player standing higher up (on
	-- top of them); never toward one on the ground, so they don't wander out of the level.
	ClimbOuterWalls: boolean?,
	-- Standing on top of an outer (NoClimb) wall is out of bounds: a player up there is sent back
	-- to a spawn point (a safe spot the cubes can't reach).
	OuterWallsOutOfBounds: boolean?,
}

local Levels = {}

Levels.List = {
	require(ReplicatedStorage.Shared.Levels.Arena) :: Level,
	require(ReplicatedStorage.Shared.Levels.Spaceship) :: Level,
	require(ReplicatedStorage.Shared.Levels.Theatre) :: Level,
}

function Levels.Get(id: string): Level?
	for _, level in Levels.List do
		if level.Id == id then
			return level
		end
	end
	return nil
end

return Levels
