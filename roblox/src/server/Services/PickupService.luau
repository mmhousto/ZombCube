--!strict
-- Health packs and weapon pickups (HealthPack.cs, WeaponPickup.cs, PlayerManager.OnTriggerStay)
-- and power-up drops (Projectile.SpawnPowerup, HandlePowerups.cs, FlashingDestroy.cs).
-- Buying uses a ProximityPrompt held for 0.15 s, like the Unity "hold to interact".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Assets = require(ReplicatedStorage.Shared.Assets)
local AssetIds = require(ReplicatedStorage.Shared.AssetIds)
local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local GameState = require(script.Parent.GameState)

local U = Config.U

local PickupService = {}

local folder: Folder
local resetters: { () -> () } = {}

local POWERUP_STYLE: { [string]: { Color: Color3, Label: string } } = {
	TripleShot = { Color = Color3.fromRGB(255, 200, 40), Label = "TRIPLE SHOT" },
	FullyAuto = { Color = Color3.fromRGB(255, 80, 80), Label = "FULLY AUTO" },
	SpeedBoost = { Color = Color3.fromRGB(80, 220, 255), Label = "SPEED" },
	x2 = { Color = Color3.fromRGB(120, 255, 120), Label = "x2" },
	x3 = { Color = Color3.fromRGB(60, 200, 60), Label = "x3" },
	MaxNades = { Color = Color3.fromRGB(150, 150, 150), Label = "MAX NADES" },
}

local function label(parent: BasePart, text: string, color: Color3): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromScale(6, 1.5)
	gui.StudsOffset = Vector3.new(0, parent.Size.Y / 2 + 1.2, 0)
	gui.AlwaysOnTop = false
	gui.MaxDistance = 120
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.fromScale(1, 1)
	t.Text = text
	t.TextColor3 = color
	t.TextStrokeTransparency = 0.3
	t.TextScaled = true
	t.Font = Config.Font
	t.Parent = gui
	gui.Parent = parent
	return gui
end

local function marker(name: string, size: Vector3, color: Color3, position: Vector3, yaw: number?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.Neon
	p.CFrame = CFrame.new(position) * CFrame.Angles(0, math.rad(yaw or 0), 0)
	p.Parent = folder
	return p
end

-- A pickup's turn in Roblox from its Unity yaw (degrees), so it lies flat against its wall. The
-- level's Z is flipped (Config.ToWorld), which turns the angle the other way. `offset`: the quarter
-- turn between the Unity prefab's flat side and the marker's here (weapon pickups: their Unity
-- prefabs' flat side faces local X; health packs': local Z, like the markers).
local function itemYaw(unityYaw: any, offset: number): number
	return offset - (if type(unityYaw) == "number" then unityYaw else offset)
end

-- Unity marker positions are on the floor; place the item a little above it.
local function itemPosition(unityPos: { number }): Vector3
	return Config.ToWorld(unityPos[1], unityPos[2], unityPos[3]) + Vector3.new(0, U(1.2), 0)
end

local function runOf(player: Player): GameState.Run?
	local run = GameState.Runs[player]
	if not run or run.Down or GameState.Phase == "GameOver" then
		return nil
	end
	return run
end

local function addHealthPack(unityPos: { number })
	local part = marker("HealthPack", Vector3.new(U(1.2), U(1.2), U(0.4)), Color3.fromRGB(255, 60, 60), itemPosition(unityPos), itemYaw(unityPos[4], 0))
	label(part, "+", Color3.new(1, 1, 1))
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = `HP [Cost: {Config.HealthPack.Cost}]`
	prompt.ObjectText = "Health Pack"
	prompt.HoldDuration = Config.Player.InteractHoldSeconds
	prompt.MaxActivationDistance = U(4)
	prompt.RequiresLineOfSight = false
	prompt.Parent = part

	local usable = true
	local function setUsable(v: boolean)
		usable = v
		part.Transparency = if v then 0 else 1
		prompt.Enabled = v
		local gui = part:FindFirstChildOfClass("BillboardGui")
		if gui then
			gui.Enabled = v
		end
	end
	table.insert(resetters, function()
		setUsable(true)
	end)

	prompt.Triggered:Connect(function(player)
		local run = runOf(player)
		local hum = GameState.Humanoid(player)
		if not usable or not run or not hum then
			return
		end
		if hum.Health > hum.MaxHealth - 1 then
			Remotes.Event("Notify"):FireClient(player, "Health is full.")
			return
		end
		if not GameState.SpendPoints(player, Config.HealthPack.Cost) then
			Remotes.Event("Notify"):FireClient(player, `Need {Config.HealthPack.Cost} points.`)
			return
		end
		hum.Health = math.min(hum.MaxHealth, hum.Health + Config.HealthPack.Heal)
		setUsable(false)
		task.delay(Config.HealthPack.Cooldown, function()
			if part.Parent then
				setUsable(true)
			end
		end)
	end)
end

-- Buying a weapon: gives it (with the first-purchase ammo) or refills it (FullyAuto.GetAmmo).
-- A new weapon takes a free slot; with every slot full it replaces the weapon in hand, or the
-- first slot when the Pistol is in hand (SwapManager.GetWeapon). The Pistol is never replaced.
function PickupService.GiveWeapon(player: Player, run: GameState.Run, weaponId: string)
	local def = Config.Weapons[weaponId]
	local w = run.Weapons[weaponId]
	if not def or not w or weaponId == "Pistol" then
		return
	end
	local amount = if w.Owned then def.RefillReserve or 0 else def.PickupReserve or 0
	if not w.Owned then
		if #run.Slots < Config.WeaponSlots then
			table.insert(run.Slots, weaponId)
		else
			local slot = table.find(run.Slots, run.Current) or 1
			local dropped = run.Weapons[run.Slots[slot]]
			if dropped then
				dropped.Owned = false -- keeps its ammo, as the Unity weapon object does
			end
			run.Slots[slot] = weaponId
		end
	end
	w.Owned = true
	w.Clip = def.ClipSize or -1
	w.Reserve += amount
	w.ReloadUntil = nil -- a fresh clip
	run.Current = weaponId
	run.Reloading = false
	GameState.Sync(player)
end

local function addWeaponPickup(weaponId: string, unityPos: { number }, unityYaw: number?)
	local def = Config.Weapons[weaponId]
	local part = marker("WeaponPickup " .. weaponId, Vector3.new(U(1.6), U(0.8), U(0.4)), Color3.fromRGB(255, 170, 0), itemPosition(unityPos), itemYaw(unityYaw, 90))
	label(part, def.Name, Config.Orange)
	-- Show the imported blaster model (Shared/Assets) in place of the orange block, if there is one.
	local model = Assets.Blaster(weaponId)
	if model then
		part.Transparency = 1
		model:PivotTo(part.CFrame)
		model.Parent = part
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = `{def.Name} [Cost: {Config.WeaponPickupCost}]`
	prompt.ObjectText = "Weapon"
	prompt.HoldDuration = Config.Player.InteractHoldSeconds
	prompt.MaxActivationDistance = U(4)
	prompt.RequiresLineOfSight = false
	prompt.Parent = part

	local usable = true
	local function setUsable(v: boolean)
		usable = v
		part.Transparency = if v and not model then 0 else 1
		if model then
			model.Parent = if v then part else nil
		end
		prompt.Enabled = v
		local gui = part:FindFirstChildOfClass("BillboardGui")
		if gui then
			gui.Enabled = v
		end
	end
	table.insert(resetters, function()
		setUsable(true)
	end)

	prompt.Triggered:Connect(function(player)
		local run = runOf(player)
		if not usable or not run then
			return
		end
		if not GameState.SpendPoints(player, Config.WeaponPickupCost) then
			Remotes.Event("Notify"):FireClient(player, `Need {Config.WeaponPickupCost} points.`)
			return
		end
		PickupService.GiveWeapon(player, run, weaponId)
		setUsable(false)
		task.delay(Config.WeaponPickupCooldown, function()
			if part.Parent then
				setUsable(true)
			end
		end)
	end)
end

-- Power-ups ------------------------------------------------------------------------------

type Drop = { Part: BasePart, Kind: string, Born: number, Model: Model?, Shown: { [BasePart]: number }?, Alpha: number }

-- Shows a drop at a transparency (FlashingDestroy blinks it); a model keeps its own transparencies.
local function setDropAlpha(d: Drop, alpha: number)
	if d.Model and d.Shown then
		for part, base in d.Shown do
			part.Transparency = base + (1 - base) * alpha
		end
	elseif not d.Model and d.Part:GetAttribute("Icon") == nil then
		d.Part.Transparency = alpha
	end
	local icon = d.Part:FindFirstChild("Icon")
	if icon and icon:IsA("BillboardGui") then
		(icon:FindFirstChildOfClass("ImageLabel") :: ImageLabel).ImageTransparency = alpha
	end
	local text = d.Part:FindFirstChild("Label")
	if text and text:IsA("BillboardGui") then
		local t = text:FindFirstChildOfClass("TextLabel") :: TextLabel
		t.TextTransparency = alpha
		t.TextStrokeTransparency = math.max(alpha, 0.3)
	end
end
local drops: { Drop } = {}

local function applySpeed(player: Player, run: GameState.Run)
	local hum = GameState.Humanoid(player)
	if hum then
		local now = os.clock()
		local active = 0
		for _, t in run.SpeedEnds do
			if t > now then
				active += 1
			end
		end
		hum.WalkSpeed = math.clamp(Config.Player.WalkSpeed + active * Config.Powerups.SpeedBoost, Config.Player.WalkSpeed, Config.Player.MaxWalkSpeed)
	end
end
PickupService.ApplySpeed = applySpeed

local function applyMultiplier(factor: number)
	-- HandlePowerups.ApplyMultiplier: team-wide, capped at 120, undone after 25 s.
	local current = GameState.PointsPerHit
	local new = math.min(Config.Powerups.MultiplierCap, current * factor)
	local added = new - current
	GameState.PointsPerHit = new
	GameState.SetGlobal("Multiplier", new // Config.Powerups.BasePoints)
	task.delay(Config.Powerups.Duration, function()
		GameState.PointsPerHit = math.max(Config.Powerups.BasePoints, GameState.PointsPerHit - added)
		GameState.SetGlobal("Multiplier", GameState.PointsPerHit // Config.Powerups.BasePoints)
	end)
end

local function collect(player: Player, run: GameState.Run, kind: string)
	local now = os.clock()
	local duration = Config.Powerups.Duration
	if kind == "TripleShot" then
		run.TripleShotUntil = now + duration
	elseif kind == "FullyAuto" then
		run.FireRateDivisor *= 2
		local ends = now + duration
		table.insert(run.FullAutoEnds, ends)
		task.delay(duration, function()
			-- Not if going down already took it (GameState.ResetLoadout): that would halve a later one.
			local i = table.find(run.FullAutoEnds, ends)
			if i then
				table.remove(run.FullAutoEnds, i)
				run.FireRateDivisor = math.max(1, run.FireRateDivisor / 2)
			end
			GameState.Sync(player)
		end)
	elseif kind == "SpeedBoost" then
		local ends = now + duration
		table.insert(run.SpeedEnds, ends)
		applySpeed(player, run)
		task.delay(duration, function()
			local i = table.find(run.SpeedEnds, ends)
			if i then
				table.remove(run.SpeedEnds, i)
			end
			applySpeed(player, run)
			GameState.Sync(player)
		end)
	elseif kind == "x2" then
		applyMultiplier(2)
	elseif kind == "x3" then
		applyMultiplier(3)
	elseif kind == "MaxNades" then
		run.Grenades = Config.Grenade.MaxCount
	end
	GameState.Sync(player)
	Remotes.Event("Notify"):FireClient(player, POWERUP_STYLE[kind].Label .. "!")
end

-- Projectile.SpawnPowerup: called when a player's projectile destroys a cube.
function PickupService.MaybeDrop(position: Vector3)
	if math.random() > Config.Projectile.PowerupDropChance or #drops >= Config.Powerups.MaxOnMap then
		return
	end
	local kinds = Config.Powerups.Kinds
	local kind = kinds[math.random(1, #kinds)]
	local style = POWERUP_STYLE[kind]
	-- Unity spawns at y = 2 above the floor plane; here 2 units above whatever floor is below.
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { GameState.MapRoot :: Instance }
	local down = workspace:Raycast(position, Vector3.new(0, -U(30), 0), params)
	local y = if down then down.Position.Y else position.Y
	local p = marker("Powerup " .. kind, Vector3.one * U(1), style.Color, Vector3.new(position.X, y + U(Config.Powerups.PickupHeight), position.Z))
	p.Shape = Enum.PartType.Ball
	-- The Unity look: the power-up's model, else its icon (SpeedBoost is a sprite), else a labelled ball.
	local model = Assets.Powerup(kind, U(1.5))
	local shown: { [BasePart]: number }? = nil
	if model then
		p.Transparency = 1
		model:PivotTo(p.CFrame)
		model.Parent = p
		shown = {}
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				(shown :: { [BasePart]: number })[d] = d.Transparency
			end
		end
	elseif AssetIds.PowerupIcons[kind] then
		p.Transparency = 1
		p:SetAttribute("Icon", true)
		local gui = Instance.new("BillboardGui")
		gui.Name = "Icon"
		gui.Size = UDim2.fromScale(U(1.5), U(1.5))
		gui.LightInfluence = 0
		local image = Instance.new("ImageLabel")
		image.BackgroundTransparency = 1
		image.Size = UDim2.fromScale(1, 1)
		image.Image = AssetIds.PowerupIcons[kind]
		image.Parent = gui
		gui.Parent = p
	else
		-- x2 / x3: just the text, as in Unity.
		p.Transparency = 1
		p:SetAttribute("Icon", true)
		label(p, style.Label, Config.Orange).Name = "Label" -- the game's orange; the light keeps the power-up's colour
	end
	local light = Instance.new("PointLight")
	light.Color = style.Color
	light.Range = 10
	light.Parent = p
	-- Each client spins it (PickupController): spinning it here would send its every part's position
	-- to every player every frame.
	p:SetAttribute("SpinStart", workspace:GetServerTimeNow())
	p:AddTag("SpinningDrop")
	table.insert(drops, { Part = p, Kind = kind, Born = os.clock(), Model = model, Shown = shown, Alpha = 0 })
end

function PickupService.Reset()
	for _, d in drops do
		d.Part:Destroy()
	end
	table.clear(drops)
	for _, r in resetters do
		r()
	end
end

-- Builds the level's health packs and weapon pickups.
function PickupService.Load(level: any)
	folder:ClearAllChildren()
	table.clear(resetters)
	table.clear(drops)
	for _, pos in level.HealthPacks do
		addHealthPack(pos)
	end
	for _, spot in level.Weapons do
		addWeaponPickup(spot.Weapon, spot.Position, spot.Yaw)
	end
end

function PickupService.Folder(): Folder
	return folder
end

function PickupService.Start()
	folder = Instance.new("Folder")
	folder.Name = "Pickups"
	folder.Parent = workspace

	local radius = U(1.5)
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		for i = #drops, 1, -1 do
			local d = drops[i]
			local age = now - d.Born
			if age >= Config.Powerups.Lifetime then
				d.Part:Destroy()
				table.remove(drops, i)
				continue
			end
			-- FlashingDestroy: blink every 0.25 s for the last 5 s.
			if age >= Config.Powerups.FlashAfter then
				local alpha = if math.floor(age / 0.25) % 2 == 0 then 0 else 0.8
				if alpha ~= d.Alpha then -- only on each blink, not every frame
					d.Alpha = alpha
					setDropAlpha(d, alpha)
				end
			end
			for _, player in Players:GetPlayers() do
				local run = runOf(player)
				local root = GameState.RootPart(player)
				if run and root and (root.Position - d.Part.Position).Magnitude <= radius + 2.5 then
					collect(player, run, d.Kind)
					d.Part:Destroy()
					table.remove(drops, i)
					break
				end
			end
		end
	end)
end

return PickupService
