--!strict
-- Every gameplay number here is taken from the Unity project (file names in comments).
-- Distances and speeds are written in Unity units and converted with U() so the
-- whole game can be rescaled in one place.

local Config = {}

-- Studs per Unity unit. The Unity player is 3.4 units tall; a Roblox avatar is ~5 studs.
Config.WORLD_SCALE = 1.5
local function U(units: number): number
	return units * Config.WORLD_SCALE
end
Config.U = U

-- Unity's +Z is forward and Roblox's is -Z, so level coordinates flip Z.
function Config.ToWorld(x: number, y: number, z: number): Vector3
	return Vector3.new(U(x), U(y), -U(z))
end

-- The game's font, on every HUD, menu and pickup label. Unity used Orbitron, which Roblox doesn't
-- have (and fonts can't be uploaded); Michroma is the closest built-in match.
Config.FieldOfView = 90 -- the player camera's vertical field of view, as in Unity
Config.Font = Enum.Font.Michroma
-- The game's orange (Unity's menu buttons): buttons, HUD highlights and pickup labels.
Config.Orange = Color3.new(1, 0.64705884, 0)

-- Player (PlayerMovement.cs, PlayerManager.cs)
Config.Player = {
	MaxHealth = 100,
	WalkSpeed = U(20), -- playerSpeed = 20
	MaxWalkSpeed = U(40), -- Unity clamped at 80 (4 speed boosts); here one boost is the most (double speed)
	JumpHeight = U(2), -- jumpHeight = 2
	Gravity = U(20), -- gravityValue = -20 (player gravity; used as Workspace.Gravity)
	InteractHoldSeconds = 0.15, -- ChargeHoldTime
}

-- Projectile physics (Bullet Prefab/*.prefab: mass 1, gravity on, "bouncy" material, 3 s life).
-- Unity AddForce(launchVelocity) on a mass-1 body over one 0.02 s step = launchVelocity * 0.02 units/s.
Config.Projectile = {
	Lifetime = 3,
	Gravity = U(9.81), -- DynamicsManager gravity
	Radius = U(0.1),
	ForceToSpeed = 0.02,
	SniperMaxHits = 6, -- ProjectileSniper: destroyed after objectsHit > 5
	PowerupDropChance = 0.05, -- Projectile.prefab dropChance
}

-- Weapons (Player.prefab serialized values + each weapon script's Start()).
-- Index order matches SwapManager: 0 pistol, 1 grenade, 2 SMB, 3 AB, 4 Shotblaster, 5 Sniper.
-- Every weapon keeps firing at FireRate while the trigger is held (ShootProjectile.CheckForFiring).
export type WeaponDef = {
	Id: string,
	Name: string,
	FireRate: number,
	LaunchVelocity: number,
	ClipSize: number?,
	StartReserve: number?,
	PickupReserve: number?, -- first purchase
	RefillReserve: number?, -- purchase while already owned
	Pellets: number?,
	SpreadDegrees: number?,
	Pierce: boolean?,
	AudioPitch: number,
}

Config.Weapons = {
	Pistol = { Id = "Pistol", Name = "Blaster", FireRate = 0.8, LaunchVelocity = 5000, AudioPitch = 1 },
	SMB = {
		Id = "SMB", Name = "Submachine Blaster", FireRate = 0.2, LaunchVelocity = 5000,
		ClipSize = 30, StartReserve = 30, PickupReserve = 300, RefillReserve = 360, AudioPitch = 0.8,
	},
	AB = {
		Id = "AB", Name = "Assault Blaster", FireRate = 0.3, LaunchVelocity = 10000,
		ClipSize = 30, StartReserve = 60, PickupReserve = 300, RefillReserve = 360, AudioPitch = 0.5,
	},
	Shotblaster = {
		Id = "Shotblaster", Name = "Shotblaster", FireRate = 0.4, LaunchVelocity = 5000,
		ClipSize = 5, StartReserve = 35, PickupReserve = 50, RefillReserve = 60,
		Pellets = 9, SpreadDegrees = 6, AudioPitch = 1,
	},
	Sniper = {
		Id = "Sniper", Name = "Sniper Blaster", FireRate = 1.0, LaunchVelocity = 15000,
		ClipSize = 5, StartReserve = 20, PickupReserve = 50, RefillReserve = 60, Pierce = true, AudioPitch = 0.5,
	},
} :: { [string]: WeaponDef }

Config.WeaponOrder = { "Pistol", "SMB", "AB", "Shotblaster", "Sniper" }
-- The loadout: the Pistol (never replaced) and this many bought weapons (grenades don't count).
-- Buying another replaces the one in hand, or the first if the Pistol is in hand.
Config.WeaponSlots = 3
Config.ReloadSeconds = 1 -- FullyAuto.Reload()
Config.WeaponPickupCost = 1500 -- PlayerManager.OnTriggerStay charges 1500
Config.WeaponPickupCooldown = 5 -- WeaponPickup.ResetWeapon()

-- Grenades (LaunchGrenade.cs, Grenade.cs)
Config.Grenade = {
	StartCount = 2,
	MaxCount = 4,
	FireRate = 1,
	LaunchVelocity = 15, -- Impulse on mass 1 => units/s
	ChargePerSecond = 5, -- launchVelocity + launchPower * 5
	MaxCharge = 4, -- maxLaunchPower; also shortens the 4 s fuse
	Fuse = 4,
	BlastRadius = 5,
	PlayerDamageFar = 15, -- within BlastRadius
	PlayerDamageMid = 35, -- within BlastRadius / 2
	PlayerDamageNear = 50, -- within BlastRadius / 4
}

-- Pickups (HealthPack.cs, PlayerManager.cs)
Config.HealthPack = { Cost = 500, Heal = 50, Cooldown = 30 }

-- Power-ups (HandlePowerups.cs)
Config.Powerups = {
	Duration = 25,
	SpeedBoost = U(20),
	MultiplierCap = 120,
	BasePoints = 10, -- Projectile.pointsToAdd
	Kinds = { "TripleShot", "FullyAuto", "SpeedBoost", "x2", "x3", "MaxNades" },
	TripleShotAngle = 15, -- TripleShot.offset
	PickupHeight = 2, -- spawned at y = 2
	Lifetime = 30, -- FlashingDestroy.destroyTime
	FlashAfter = 25, -- FlashingDestroy.flashStartTime
	MaxOnMap = 5, -- a Roblox limit: no new drops while this many are waiting to be picked up
}

-- Players per server. Roblox sets this from the place's settings (Studio: Game Settings > Places >
-- Max Players, or the Creator Dashboard's place configuration), not from code: the server warns
-- at start if they differ. Waves and the boss scale with the player count.
Config.MaxPlayers = 8

-- Waves (Spawner.cs)
Config.Waves = {
	CountdownSeconds = 5,
	StartCubesPerPlayer = 5,
	MaxEnemies = 500,
	ArmorChanceStart = 0.05,
	ArmorChancePerWave = 0.01, -- after wave 5
	-- A boss on wave 50 (Unity's first), then every 10 waves up to 100, then every 5 (105, 110, ...).
	FirstBossWave = 50,
	BossEvery = 10,
	BossEveryAfter = 100, -- from this wave on, a boss every BossEveryLate waves
	BossEveryLate = 5,
	SafeSpawnDistance = 18, -- SpawnPointPicker.SafeDistance
}

function Config.IsBossWave(round: number): boolean
	local w = Config.Waves
	if round < w.FirstBossWave then
		return false
	end
	if round <= w.BossEveryAfter then
		return (round - w.FirstBossWave) % w.BossEvery == 0
	end
	return (round - w.BossEveryAfter) % w.BossEveryLate == 0
end

-- Enemies (Prefabs/Enemies/*.prefab NavMeshAgent speed, scale; contact damage from each script)
export type EnemyDef = {
	Id: string,
	Size: number, -- Unity units
	Speed: number, -- Unity units/s
	ContactDamage: number,
	Color: Color3,
	Glow: boolean?, -- a glowing (Neon) body
}

-- The enemy face sprite, uploaded to Roblox (an Image asset ID). A type can override it with Face.
Config.EnemyFace = require(script.Parent.AssetIds).EnemyFace

-- Sizes are 80% of Unity's (3 and 1), so the cubes fit between objects and through doorways.
Config.Enemies = {
	ZombCube = { Id = "ZombCube", Size = 2.4, Speed = 10, ContactDamage = 20, Color = Color3.fromRGB(230, 60, 50) },
	FastCube = { Id = "FastCube", Size = 2.4, Speed = 16, ContactDamage = 20, Color = Color3.fromRGB(90, 200, 70) },
	DupeCube = { Id = "DupeCube", Size = 2.4, Speed = 10, ContactDamage = 20, Color = Color3.fromRGB(255, 25, 25), Glow = true },
	DupedCube = { Id = "DupedCube", Size = 0.8, Speed = 14, ContactDamage = 5, Color = Color3.fromRGB(255, 25, 25), Glow = true },
	ShieldedCube = { Id = "ShieldedCube", Size = 2.4, Speed = 10, ContactDamage = 25, Color = Color3.fromRGB(230, 60, 50) }, -- a ZombCube with a ShieldCube on its head
	BossCube = { Id = "BossCube", Size = 13 * (3.4 / 1.8), Speed = 5, ContactDamage = 0, Color = Color3.fromRGB(230, 60, 50) }, -- ZombCube red
} :: { [string]: EnemyDef }

Config.ArmorDamage = 20 -- touching a cube's armor: PlayerManager.OnTriggerEnter("Armor")

Config.Boss = {
	BaseHealth = 500, -- 500 + players * 500
	HealthPerPlayer = 500,
	FirstAttackDelay = 2,
	-- It hovers: NavMeshAgent.baseOffset 2.5 on a cube scaled 25 puts its centre this many units
	-- above the floor (BossCube.prefab), moving along the floor's route below it.
	HoverHeight = 62.5,
	HoverClimbRate = 4, -- how quickly it follows the floor's height (stairs, ramps): share per second
	AttackInterval = 3,
	ProjectileForce = 50, -- AddForce(direction * 50, Acceleration) => direction * 50 * 0.02 units/s
	BlastRadius = 8,
	BlastDamage = 20,
	KillPoints = 5000,
}

-- Co-op rules (GameManager.chillCoop). Chill: downed players respawn next wave, game ends
-- when everyone is down. Hard: the first player down ends the game. Chill is the first game's
-- mode; after that, players vote for each next game on the game-over screen.
Config.Coop = {
	Chill = true,
	GameOverScreenSeconds = 12,
}

return Config
