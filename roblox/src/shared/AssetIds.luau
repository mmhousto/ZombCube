--!strict
-- Roblox asset IDs of the uploaded Unity assets (read from roblox/assets/Assets.rbxm, which is a
-- copy of ReplicatedStorage.Assets). Unity file names in the comments.

local function id(n: number): string
	return `rbxassetid://{n}`
end

local AssetIds = {}

-- Assets/Audio. Pitches are the Unity AudioSource pitches (Player.prefab).
AssetIds.Sounds = {
	LaserShoot = id(98134817417491), -- laserShoot.wav: Pistol, SMB (FullyAuto), AB
	Blast = id(95412860450085), -- blast.wav: Shotblaster, Sniper
	Click = id(74926112665024), -- click.wav: grenade throw (LaunchGrenade) and UI buttons
	Explosion = id(107487197935629), -- explosion.wav: GrenadeExplosion.prefab
	HitHurt = id(130098842352869), -- hitHurt.wav: a projectile hitting a cube, armor or shield
	-- ZombieNoiseManager clips on every cube
	Zombie = {
		id(131500699641200), -- ZombCubeVOs - Zombie 1.mp3
		id(91659818930972), -- ZombCubeVOs - Zombie2.mp3
		id(101631217476232), -- ZombCubeVOs - Zombie3.mp3
	},
	-- Projectile.clips: played to the shooter when their shot hits another player
	FriendlyFire = {
		id(87978117444610), -- DontShootBeans_Morgan1.mp3
		id(128398850970782), -- FriendlyFire_Asher_1.wav
		id(107723952861262), -- FriendlyFire_Lydia_1.wav
		id(117187035893116), -- FriendlyFire_jdc_1.wav
	},
}

-- Which sound and pitch each weapon fires with.
AssetIds.FireSounds = {
	Pistol = { Sound = AssetIds.Sounds.LaserShoot, Pitch = 1 }, -- ShootProjectile
	SMB = { Sound = AssetIds.Sounds.LaserShoot, Pitch = 0.8 }, -- FullyAuto
	AB = { Sound = AssetIds.Sounds.LaserShoot, Pitch = 0.5 }, -- AssaultBlaster
	Shotblaster = { Sound = AssetIds.Sounds.Blast, Pitch = 1 }, -- Shotblaster
	Sniper = { Sound = AssetIds.Sounds.Blast, Pitch = 0.5 }, -- SniperBlaster
}

-- Power-up HUD icons (Assets/Sprites/*-transparent.png). x2 and x3 have no icon in Unity.
AssetIds.PowerupIcons = {
	FullyAuto = id(139279654996777),
	TripleShot = id(80673447277133),
	SpeedBoost = id(115904742566144),
	MaxNades = id(132875784056179), -- Grenades-transparent.png
}

-- The HUD's grenade count, one icon per grenade (grenade.png).
AssetIds.GrenadeIcon = id(109999979103272)

-- Level pictures for the level vote (LevelDatabase.asset; the Arena uses sciFiLevel.png, as the
-- main menu does).
AssetIds.LevelImages = {
	arena = id(133891158289576),
	spaceship = id(134568692838478),
	theatre = id(73998765158753),
}

-- Patterned cosmetics (CosmeticDatabase.asset textures), by cosmetic Id.
-- The noise for the animated energy finish (Legend, OSU, OU; Unity's ForceField shader): upload
-- roblox/assets/textures/ForceFieldNoise.png and put its ID here. 0: they use Roblox's ForceField
-- material instead.
local FORCE_FIELD_NOISE = 100212605671062
AssetIds.ForceFieldNoise = if FORCE_FIELD_NOISE ~= 0 then id(FORCE_FIELD_NOISE) else nil

AssetIds.CosmeticTextures = {
	stripes_candy = id(92424641682426),
	stripes_hazard = id(110445421998208),
	stripes_ocean = id(77979982014989),
	stripes_tiger = id(71979401271402),
	checker = id(111665559593037),
	polka = id(77163075425122),
	neon_grid = id(107948815724591),
	camo_woodland = id(101961019699957),
	camo_desert = id(121311634944222),
	camo_urban = id(85487869713618),
	camo_arctic = id(129179642675414),
	camo_neon = id(120824208387175),
}

-- Sci-Fi Texture Pack 1 diffuse maps (Assets/Sci-Fi Texture Pack 1/Textures), by file name.
AssetIds.SciFiTextures = {
	Texture_1_Diffuse = id(96305351067332),
	Texture_2_Diffuse = id(127466245774529),
	Texture_3_Diffuse = id(138754615648567),
	Texture_4_Diffuse = id(74641860483577),
	Texture_5_Diffuse = id(93493323203544),
}

AssetIds.EnemyFace = id(70965311875531) -- ZombCube.png

-- Particle textures. firesheet2.png (Assets/MATTS) is the projectile trail (Assets/Items/Trail.prefab);
-- its first four flames sit roughly in the sheet's quarters, so it plays as a 2x2 flipbook.
-- BulletTrail.png (roblox/assets/textures, made from firesheet2's blue-white and pink flames) is
-- the trail's speed-driven flipbook baked over time. Upload it and put its ID here; 0 falls back to
-- firesheet2's first frame.
local BULLET_TRAIL = 134350841261316
AssetIds.Particles = {
	Fire = id(135641182525345),
	Trail = if BULLET_TRAIL ~= 0 then id(BULLET_TRAIL) else nil,
}

-- Background music (Unity Assets/Audio/BackgroundMusic/airtone.mp3: "blackSnow" by airtone,
-- CC BY 3.0, credited in the Settings menu). Upload the mp3 as audio and put its ID here; 0: no music.
local MUSIC = 83560474521800
AssetIds.Music = if MUSIC ~= 0 then id(MUSIC) else nil
AssetIds.MusicCredit = "Music: \"blackSnow\" by airtone (ccMixter), CC BY 3.0"

return AssetIds
