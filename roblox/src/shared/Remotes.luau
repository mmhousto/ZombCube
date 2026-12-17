--!strict
-- RemoteEvents/Functions shared by server and client. The server creates them; the client waits.
-- Client -> server remotes carry intents only; the server validates every argument and owns
-- all game state (points, coins, ammo, health, purchases).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local EVENTS = {
	-- client -> server
	"Fire", -- (origin: Vector3, direction: Vector3)
	"Reload", -- ()
	"Swap", -- (weaponId: string)
	"ThrowGrenade", -- (origin: Vector3, direction: Vector3, charge: number)
	"VoteLevel", -- (levelId: string) vote for the next level on the game-over screen
	"VoteMode", -- (chill: boolean) vote for the next game's mode (Chill or Hard) on the game-over screen
	"ClaimHit", -- (projectileId: number, part: BasePart) the shooter's client saw its shot hit a cube
	"Settings", -- (music: number, effects: number) the player's volume settings, 0-1, saved in their profile
	"Reset", -- () Roblox's Reset Character (Esc menu): go down, as if killed
	"AimPitch", -- (degrees: number) how far up (+) or down (-) the player looks; tilts their avatar's arm (My Avatar)
	-- server -> client
	"ProjectileSpawned", -- (id, origin, velocity, kind, gravity, bounciness, ownerUserId: number (0: none))
	"ProjectileEnded", -- (id: number, position: Vector3?)
	"ProjectileBounced", -- (id: number, position: Vector3, velocity: Vector3, serverTime: number) off a cube
	"Explosion", -- (position: Vector3, radius: number, kind: "Grenade" | "Boss")
	"Notify", -- (text: string)
	"CrateOpened", -- (results: { Crates.Result }) cases the player opened (one, or a bundle's)
	"WeaponFired", -- (player: Player, weaponId: string) for sounds
	"Sound", -- (name: "HitHurt" | "Click" | "FriendlyFire", position: Vector3?) a one-shot sound
}

local FUNCTIONS = {
	"Store", -- (action: "Buy" | "Equip", slot: "Blaster" | "Skin", cosmeticId: string) | ("Convert") -> (ok, message)
	"Crate", -- (action: "Open" (points case) | "Free" (daily case) | "Buy" | "BuyBundle" (Robux case: prompts), crateId: string) -> (ok, message)
	"Stats", -- () -> { Stats, BestWaves, Unlocked, Progress }? the caller's own stats and achievements
	"Leaderboard", -- (boardKey: string) -> { Key, Rows: { {Rank, Name, Value, UserId} }, Mine }?
}

local folder: Folder
if RunService:IsServer() then
	folder = Instance.new("Folder")
	folder.Name = "Remotes"
	for _, name in EVENTS do
		local e = Instance.new("RemoteEvent")
		e.Name = name
		e.Parent = folder
	end
	for _, name in FUNCTIONS do
		local f = Instance.new("RemoteFunction")
		f.Name = name
		f.Parent = folder
	end
	folder.Parent = ReplicatedStorage
else
	folder = ReplicatedStorage:WaitForChild("Remotes") :: Folder
end

local Remotes = {}

function Remotes.Event(name: string): RemoteEvent
	return folder:WaitForChild(name) :: RemoteEvent
end

function Remotes.Function(name: string): RemoteFunction
	return folder:WaitForChild(name) :: RemoteFunction
end

return Remotes
