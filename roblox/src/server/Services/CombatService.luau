--!strict
-- Weapons and grenades (ShootProjectile.cs, FullyAuto.cs, AssaultBlaster.cs, Shotblaster.cs,
-- SniperBlaster.cs, TripleShot.cs, LaunchGrenade.cs, Grenade.cs, Projectile.cs).
-- The client only says "I pulled the trigger, aiming here"; the server checks fire rate, ammo
-- and that the shot starts at the player's head, then simulates the projectiles.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local GameState = require(script.Parent.GameState)
local Projectiles = require(script.Parent.Projectiles)
local EnemyService = require(script.Parent.EnemyService)
local StatsService = require(script.Parent.StatsService)
local PickupService = require(script.Parent.PickupService)

local U = Config.U
local HIT_RADIUS = 0.6 -- studs: a player projectile's radius against the cubes
local CombatService = {}

local MAX_ORIGIN_OFFSET = 8 -- studs between the claimed muzzle and the character's head
local FIRE_JITTER = 0.1 -- seconds of network jitter tolerated on fire rate
local SWAP_GAP = 0.05 -- seconds: quicker swaps than fast scrolling are ignored

local function validVector(v: any): boolean
	return typeof(v) == "Vector3" and v.X == v.X and v.Y == v.Y and v.Z == v.Z and v.Magnitude < 1e6
end

-- Checks the request and returns the player's run, head position and a unit aim direction.
local function validate(player: Player, origin: any, direction: any): (GameState.Run?, Vector3?, Vector3?)
	if GameState.Phase ~= "Playing" and GameState.Phase ~= "Countdown" then
		return nil
	end
	if not validVector(origin) or not validVector(direction) or direction.Magnitude < 0.5 then
		return nil
	end
	local run = GameState.Runs[player]
	local char = player.Character
	local head = char and char:FindFirstChild("Head") :: BasePart?
	if not run or run.Down or not head or not GameState.Humanoid(player) then
		return nil
	end
	if (origin - head.Position).Magnitude > MAX_ORIGIN_OFFSET then
		origin = head.Position
	end
	return run, origin, direction.Unit
end

-- Fully Auto (HandlePowerups.FullAutoActive) and Triple Shot: no ammo used while they last.
local function infiniteAmmo(run: GameState.Run): boolean
	return #run.FullAutoEnds > 0 or run.TripleShotUntil > os.clock()
end

local soundEvent = Remotes.Event("Sound")
local lastHitSound: { [Player]: number } = {}
local lastFriendlyFire: { [Player]: number } = {}
local HIT_SOUND_GAP = 0.06 -- seconds between one player's hit sounds (shotgun pellets land together)
local FRIENDLY_FIRE_GAP = 2

-- What one player projectile does when it hits something.
local function makeOnHit(shooter: Player, pierce: boolean, maxHits: number)
	local hits = 0
	local kills = 0
	local hitPlayer = false
	local function onHit(result: RaycastResult, position: Vector3): Projectiles.HitResponse
		local hitPart = result.Instance :: BasePart
		-- Projectile.CheckHitPlayer: hitting another player plays a "don't shoot me" line to the
		-- shooter. Shots do no damage to players and fly on through them.
		local model = hitPart:FindFirstAncestorOfClass("Model")
		local victim = model and Players:GetPlayerFromCharacter(model)
		if victim then
			local now = os.clock()
			if victim ~= shooter and not hitPlayer and now - (lastFriendlyFire[shooter] or 0) >= FRIENDLY_FIRE_GAP then
				lastFriendlyFire[shooter] = now
				soundEvent:FireClient(shooter, "FriendlyFire")
			end
			hitPlayer = true
			return "Pierce"
		end
		local outcome, enemy = EnemyService.HitByProjectile(hitPart, shooter)
		if outcome == "None" then
			return "Bounce"
		end
		local now = os.clock()
		if now - (lastHitSound[shooter] or 0) >= HIT_SOUND_GAP then
			lastHitSound[shooter] = now
			soundEvent:FireAllClients("HitHurt", position)
		end
		hits += 1
		if outcome == "Killed" and enemy then -- shields and armor don't drop power-ups
			PickupService.MaybeDrop(enemy.Root.Position)
			kills += 1
			if kills >= 5 then
				StatsService.Unlock(shooter, "ricochet_king") -- Projectile.cs: 5 cubes with one shot
			end
		end
		if pierce then
			if hits >= maxHits then
				return "Stop"
			end
			return "Pierce"
		end
		return "Bounce"
	end
	return onHit
end

-- A hit the shooter's client saw (its view of the cubes lags the server's). It counts if the cube
-- was close to where this player's projectile actually flew: within the cube's size, plus how far
-- a cube moves in the player's round trip, plus a little.
local function claimHit(player: Player, id: any, part: any)
	if type(id) ~= "number" or typeof(part) ~= "Instance" or not part:IsA("BasePart") then
		return
	end
	if Projectiles.Owner(id) ~= player then
		return
	end
	local enemy = EnemyService.EnemyOf(part)
	if not enemy then
		return
	end
	local ping = math.clamp(player:GetNetworkPing(), 0, 0.3)
	local tolerance = part.Size.Magnitude / 2 + HIT_RADIUS + U(1) + enemy.Humanoid.WalkSpeed * (0.15 + 2 * ping)
	local distance = Projectiles.PathDistance(id, part.Position, part)
	if distance and distance <= tolerance then
		Projectiles.ApplyHit(id, part)
	end
end

local function launch(player: Player, weapon: Config.WeaponDef, origin: Vector3, direction: Vector3)
	local speed = U(weapon.LaunchVelocity * Config.Projectile.ForceToSpeed)
	local kind = if weapon.Pierce then "Sniper" elseif weapon.Pellets then "Pellet" else "Bullet"
	local function one(dir: Vector3)
		local onHit = makeOnHit(player, weapon.Pierce == true, Config.Projectile.SniperMaxHits)
		Projectiles.Spawn({
			Origin = origin,
			Velocity = dir * speed,
			Gravity = Config.Projectile.Gravity,
			Lifetime = Config.Projectile.Lifetime,
			Kind = kind,
			Ignore = { PickupService.Folder(), player.Character :: Instance },
			HitCharacters = true, -- to notice teammates (friendly-fire line); onHit lets them through
			OnHit = onHit,
			Owner = player,
			Targets = EnemyService.Folder(),
			TargetRadius = HIT_RADIUS,
		})
	end
	local function spread(dir: Vector3, degrees: number): Vector3
		-- Quaternion.Euler(x, y, 0) with x, y in [-degrees, degrees].
		local cf = CFrame.lookAt(Vector3.zero, dir)
		local rx = math.rad((math.random() * 2 - 1) * degrees)
		local ry = math.rad((math.random() * 2 - 1) * degrees)
		return (cf * CFrame.Angles(rx, ry, 0)).LookVector
	end

	if weapon.Pellets then
		for _ = 1, weapon.Pellets do
			one(spread(direction, weapon.SpreadDegrees or 0))
		end
	else
		one(direction)
	end
end

local function fire(player: Player, origin: any, direction: any)
	local run, from, dir = validate(player, origin, direction)
	if not run or not from or not dir then
		return
	end
	local weapon = Config.Weapons[run.Current]
	local w = run.Weapons[run.Current]
	if not weapon or not w or not w.Owned or run.Reloading then
		return
	end

	local now = os.clock()
	local interval = weapon.FireRate / run.FireRateDivisor
	if now < run.NextFire - FIRE_JITTER then
		return
	end
	run.NextFire = math.max(now, run.NextFire) + interval

	if w.Clip >= 0 and not infiniteAmmo(run) then
		if w.Clip <= 0 then
			CombatService.Reload(player)
			return
		end
		w.Clip -= 1
	end

	if run.TripleShotUntil > now then
		-- TripleShot: the centre shot plus one 15 degrees either side (about the up axis).
		local angle = math.rad(Config.Powerups.TripleShotAngle)
		launch(player, weapon, from, dir)
		launch(player, weapon, from, CFrame.fromAxisAngle(Vector3.yAxis, angle):VectorToWorldSpace(dir))
		launch(player, weapon, from, CFrame.fromAxisAngle(Vector3.yAxis, -angle):VectorToWorldSpace(dir))
	else
		launch(player, weapon, from, dir)
	end

	run.ShotsFired += 1
	Remotes.Event("WeaponFired"):FireAllClients(player, weapon.Id)
	GameState.Sync(player)
end

-- FullyAuto.ReloadWeapon: 1 s, fills the clip from the reserve.
function CombatService.Reload(player: Player)
	local run = GameState.Runs[player]
	if not run or run.Reloading or run.Down then
		return
	end
	local def = Config.Weapons[run.Current]
	local w = run.Weapons[run.Current]
	local clipSize = def and def.ClipSize
	if not w or not clipSize or w.Clip == clipSize or w.Reserve <= 0 then
		return
	end
	run.Reloading = true
	w.ReloadUntil = os.clock() + Config.ReloadSeconds -- swapping away and back doesn't skip it
	local weaponId = run.Current
	local total = w.Clip + w.Reserve
	w.Clip = math.min(clipSize, total)
	w.Reserve = total - w.Clip
	GameState.Sync(player)
	task.delay(Config.ReloadSeconds, function()
		if GameState.Runs[player] == run and run.Current == weaponId then
			run.Reloading = false
			GameState.Sync(player)
		end
	end)
end

local function swap(player: Player, weaponId: any)
	local run = GameState.Runs[player]
	if type(weaponId) ~= "string" or not run or run.Down then
		return
	end
	local w = run.Weapons[weaponId]
	local now = os.clock()
	if not w or not w.Owned or run.Current == weaponId or now < run.NextSwap then
		return
	end
	run.NextSwap = now + SWAP_GAP
	run.Current = weaponId
	-- Still reloading if this weapon's reload hasn't run its time (the clip was filled at its start).
	local left = (w.ReloadUntil or 0) - os.clock()
	run.Reloading = left > 0
	if left > 0 then
		task.delay(left, function()
			if GameState.Runs[player] == run and run.Current == weaponId and os.clock() >= (w.ReloadUntil or 0) then
				run.Reloading = false
				GameState.Sync(player)
			end
		end)
	end
	GameState.Sync(player)
end

-- Grenade.Explode: kills regular cubes in the blast radius and hurts players in three rings.
local function explode(player: Player, position: Vector3)
	local g = Config.Grenade
	Remotes.Event("Explosion"):FireAllClients(position, U(g.BlastRadius), "Grenade")
	for _, enemy in EnemyService.InRadius(position, U(g.BlastRadius)) do
		EnemyService.Kill(enemy, player)
	end
	for _, p in Players:GetPlayers() do
		local root = GameState.RootPart(p)
		if root then
			local d = (root.Position - position).Magnitude
			local damage = 0
			if d <= U(g.BlastRadius) then
				damage += g.PlayerDamageFar
			end
			if d <= U(g.BlastRadius / 2) then
				damage += g.PlayerDamageMid
			end
			if d <= U(g.BlastRadius / 4) then
				damage += g.PlayerDamageNear
			end
			if damage > 0 then
				GameState.DamagePlayer(p, damage)
			end
		end
	end
end

local function throwGrenade(player: Player, origin: any, direction: any, charge: any)
	local run, from, dir = validate(player, origin, direction)
	if not run or not from or not dir or type(charge) ~= "number" or charge ~= charge then
		return
	end
	local g = Config.Grenade
	local now = os.clock()
	if run.Grenades <= 0 or now < run.NextGrenade then
		return
	end
	run.NextGrenade = now + g.FireRate
	run.Grenades -= 1
	GameState.Sync(player)
	soundEvent:FireAllClients("Click", from) -- LaunchGrenade.fireSound

	local power = math.clamp(charge, 0, g.MaxCharge)
	local speed = U(g.LaunchVelocity + power * g.ChargePerSecond)
	local fuse = g.Fuse - power
	local exploded = false
	local function boom(position: Vector3)
		if not exploded then
			exploded = true
			explode(player, position)
		end
	end
	Projectiles.Spawn({
		Origin = from,
		Velocity = dir * speed,
		Gravity = Config.Projectile.Gravity,
		Lifetime = fuse,
		Kind = "Grenade",
		Bounciness = 0.3,
		Ignore = { PickupService.Folder(), EnemyService.Folder() },
		OnExpire = boom,
	})
end

function CombatService.Start()
	Players.PlayerRemoving:Connect(function(player)
		lastHitSound[player] = nil
		lastFriendlyFire[player] = nil
	end)
	Remotes.Event("Fire").OnServerEvent:Connect(fire)
	Remotes.Event("Reload").OnServerEvent:Connect(CombatService.Reload)
	Remotes.Event("Swap").OnServerEvent:Connect(swap)
	Remotes.Event("ThrowGrenade").OnServerEvent:Connect(throwGrenade)
	Remotes.Event("ClaimHit").OnServerEvent:Connect(claimHit)
	table.insert(Projectiles.IgnoreFolders, PickupService.Folder())
end

return CombatService
