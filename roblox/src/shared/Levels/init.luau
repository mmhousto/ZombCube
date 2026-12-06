--!strict
-- Level registry (Assets/Resources/LevelDatabase.asset: arena, spaceship, theatre).
-- Positions in a level are Unity world units; convert with Config.ToWorld.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type WeaponSpot = { Weapon: string, Position: { number } }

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
}

local Levels = {}

Levels.List = {
	require(ReplicatedStorage.Shared.Levels.Arena) :: Level,
	require(ReplicatedStorage.Shared.Levels.Spaceship) :: Level,
	-- TODO: Movie Theatre (port Assets/Editor/Levels/MovieTheatreLevelBuilder.cs like Spaceship).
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
