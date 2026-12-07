--!strict
-- Sounds, played on each client (Unity AudioSources on Player.prefab, the projectiles,
-- GrenadeExplosion.prefab, ZombieNoiseManager and UIAudioManager). The server only says what
-- happened; sound ids are in Shared/AssetIds.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local AssetIds = require(ReplicatedStorage.Shared.AssetIds)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local player = Players.LocalPlayer
local SoundController = {}

local ROLLOFF_MAX = 250 -- studs: far sounds fade out

-- A one-shot sound: 2D when position is nil, else from a point in the world.
local function play(soundId: string, position: Vector3?, pitch: number?, volume: number?)
	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.PlaybackSpeed = pitch or 1
	sound.Volume = volume or 0.5
	if position then
		local holder = Instance.new("Attachment")
		holder.WorldPosition = position
		holder.Parent = workspace.Terrain
		sound.RollOffMaxDistance = ROLLOFF_MAX
		sound.Parent = holder
		sound.Ended:Once(function()
			holder:Destroy()
		end)
		task.delay(10, function()
			holder:Destroy()
		end)
		sound:Play()
	else
		sound.Parent = SoundService
		sound.Ended:Once(function()
			sound:Destroy()
		end)
		sound:Play()
	end
end

local function headOf(p: Player): Vector3?
	local char = p.Character
	local head = char and char:FindFirstChild("Head") :: BasePart?
	return head and head.Position
end

-- ZombieNoiseManager: each cube groans after 3-30 s, then every 3.5-20.5 s.
local function addZombieNoise(enemy: Instance)
	local root = enemy:WaitForChild("HumanoidRootPart", 5) :: BasePart?
	if not root then
		return
	end
	local clips = AssetIds.Sounds.Zombie
	local sound = Instance.new("Sound")
	sound.RollOffMaxDistance = ROLLOFF_MAX
	sound.Volume = 0.5
	sound.Parent = root
	task.spawn(function()
		task.wait(3 + math.random() * 27)
		while enemy.Parent and root.Parent do
			sound.SoundId = clips[math.random(1, #clips)]
			sound:Play()
			task.wait(3.5 + math.random() * 17)
		end
	end)
end

-- UIAudioManager: click on every button press.
local function hookButton(b: Instance)
	if b:IsA("GuiButton") then
		b.Activated:Connect(function()
			play(AssetIds.Sounds.Click, nil, 1, 0.4)
		end)
	end
end

function SoundController.Start()
	Remotes.Event("WeaponFired").OnClientEvent:Connect(function(shooter: Player, weaponId: string)
		local fire = AssetIds.FireSounds[weaponId]
		if fire then
			play(fire.Sound, if shooter == player then nil else headOf(shooter), fire.Pitch)
		end
	end)

	Remotes.Event("Explosion").OnClientEvent:Connect(function(position: Vector3, _radius: number, kind: string?)
		if kind == "Boss" then
			play(AssetIds.Sounds.HitHurt, position) -- BossProjectile's AudioSource
		else
			play(AssetIds.Sounds.Explosion, position, 1, 0.8)
		end
	end)

	Remotes.Event("Sound").OnClientEvent:Connect(function(name: string, position: Vector3?)
		if name == "HitHurt" then
			play(AssetIds.Sounds.HitHurt, position, 1, 0.4)
		elseif name == "Click" then
			play(AssetIds.Sounds.Click, position)
		elseif name == "FriendlyFire" then
			local clips = AssetIds.Sounds.FriendlyFire
			play(clips[math.random(1, #clips)], nil, 1, 0.8) -- the Unity OVAudio source: 2D, shooter only
		end
	end)

	local enemies = workspace:WaitForChild("Enemies")
	enemies.ChildAdded:Connect(addZombieNoise)
	for _, e in enemies:GetChildren() do
		task.spawn(addZombieNoise, e)
	end

	local gui = player:WaitForChild("PlayerGui")
	gui.DescendantAdded:Connect(hookButton)
	for _, d in gui:GetDescendants() do
		hookButton(d)
	end
end

return SoundController
