--!strict
-- Input and the first-person blaster. Mirrors the Unity controls:
--   Fire: hold left mouse / gamepad R2 / the touch button (every weapon fires while held)
--   Reload: R / B     Grenade: hold G / L2, release to throw
--   Swap: 1-4, scroll wheel, tap Q / gamepad Y; hold Q / Y for 0.75 s for the weapon wheel
--   Sniper aim (toggle): right mouse / right stick click / the Aim touch button (AimController)
--   (the Pistol and up to Config.WeaponSlots bought weapons, in slot order: OwnedWeapons)
-- Only intents go to the server; it decides what actually happens.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Assets = require(ReplicatedStorage.Shared.Assets)
local BlasterAnimator = require(script.Parent.BlasterAnimator)
local Config = require(ReplicatedStorage.Shared.Config)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local TouchControls = require(script.Parent.TouchControls)
local WeaponWheel = require(script.Parent.WeaponWheel)

local player = Players.LocalPlayer
local WeaponController = {}

local firing = false
local nextFire = 0
local grenadeHeldSince: number? = nil
local viewmodel: PVInstance? = nil
local muzzleLight: PointLight? = nil
local viewmodelHidden: boolean? = nil
local animator: BlasterAnimator.BlasterAnimator? = nil -- the Unity gun animations, when the import has them
local wasOut = false
local swapHeldSince: number? = nil -- Q / Y down, wheel not open yet
local pendingWeapon: string? = nil -- asked the server for this; the attribute may not show it yet
local pendingUntil = 0

local WHEEL_HOLD = 0.75 -- Unity SwapManager: hold this long for the weapon wheel
local PENDING_TIME = 0.6

local fireEvent = Remotes.Event("Fire")
local reloadEvent = Remotes.Event("Reload")
local swapEvent = Remotes.Event("Swap")
local grenadeEvent = Remotes.Event("ThrowGrenade")

-- In a game, alive and no menu open (the wheel aside).
local function inPlay(): boolean
	local phase = game:GetService("ReplicatedStorage"):GetAttribute("Phase")
	return (phase == "Playing" or phase == "Countdown") and not player:GetAttribute("Down") and not WeaponController.MenuOpen
end

local function canAct(): boolean
	return inPlay() and not WeaponWheel.IsOpen()
end

local function owned(): { string }
	local list = string.split(player:GetAttribute("OwnedWeapons") or "Pistol", ",")
	return list
end

local function swapTo(id: string)
	pendingWeapon = id
	pendingUntil = os.clock() + PENDING_TIME
	swapEvent:FireServer(id)
end

local function swapBy(step: number)
	local list = owned()
	-- Count from a swap still on its way, so fast scrolling steps through every weapon.
	local current = if pendingWeapon and os.clock() < pendingUntil then pendingWeapon else player:GetAttribute("Weapon") or "Pistol"
	local i = table.find(list, current) or 1
	local nextId = list[((i - 1 + step) % #list) + 1]
	if nextId ~= current then
		swapTo(nextId)
	end
end

local function aim(): (Vector3, Vector3)
	local cam = workspace.CurrentCamera
	return cam.CFrame.Position, cam.CFrame.LookVector
end

local function tryFire()
	local weapon = Config.Weapons[player:GetAttribute("Weapon") or "Pistol"]
	if not weapon or player:GetAttribute("Reloading") then
		return
	end
	local now = os.clock()
	if now < nextFire then
		return
	end
	local clip = player:GetAttribute("Clip") or -1
	local serverNow = workspace:GetServerTimeNow()
	local infinite = (player:GetAttribute("FullAutoUntil") or 0) > serverNow or (player:GetAttribute("TripleShotUntil") or 0) > serverNow
	if clip == 0 and not infinite then
		if (player:GetAttribute("Reserve") or 0) > 0 then
			reloadEvent:FireServer()
		end
		nextFire = now + 0.3
		return
	end
	nextFire = now + weapon.FireRate / (player:GetAttribute("FireRateDivisor") or 1)
	local origin, dir = aim()
	fireEvent:FireServer(origin, dir)
	if animator then
		animator:Trigger("IsFiring")
	end
	if muzzleLight then
		muzzleLight.Enabled = true
		task.delay(0.05, function()
			if muzzleLight then
				muzzleLight.Enabled = false
			end
		end)
	end
end

local function handleFire(_, state: Enum.UserInputState)
	firing = state == Enum.UserInputState.Begin and canAct()
	return Enum.ContextActionResult.Sink
end

local function handleReload(_, state: Enum.UserInputState)
	if state == Enum.UserInputState.Begin and canAct() then
		reloadEvent:FireServer()
	end
	return Enum.ContextActionResult.Sink
end

-- Tap: next weapon. Hold 0.75 s: the wheel opens (see RenderStepped). Press again: it closes.
local function handleSwap(_, state: Enum.UserInputState)
	if state == Enum.UserInputState.Begin then
		if WeaponWheel.IsOpen() then
			WeaponWheel.Close()
		elseif canAct() then
			swapHeldSince = os.clock()
		end
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		local since = swapHeldSince
		swapHeldSince = nil
		if since and state == Enum.UserInputState.End and os.clock() - since < WHEEL_HOLD and canAct() then
			swapBy(1)
		end
	end
	return Enum.ContextActionResult.Sink
end

-- Scroll up: next weapon; down: previous. Bound above the camera so zooming never eats it.
local function handleWheel(_, state: Enum.UserInputState, input: InputObject)
	if state ~= Enum.UserInputState.Change or not canAct() or input.Position.Z == 0 then
		return Enum.ContextActionResult.Pass
	end
	swapBy(if input.Position.Z > 0 then 1 else -1)
	return Enum.ContextActionResult.Sink
end

local function handleGrenade(_, state: Enum.UserInputState)
	if state == Enum.UserInputState.Begin and canAct() and (player:GetAttribute("Grenades") or 0) > 0 then
		grenadeHeldSince = os.clock() -- pull the pin; holding charges up to 4 s
	elseif state == Enum.UserInputState.End and grenadeHeldSince then
		local charge = math.min(Config.Grenade.MaxCharge, os.clock() - grenadeHeldSince)
		grenadeHeldSince = nil
		if canAct() then
			local origin, dir = aim()
			grenadeEvent:FireServer(origin, dir, charge)
		end
	end
	return Enum.ContextActionResult.Sink
end

function WeaponController.GrenadeCharge(): number?
	if grenadeHeldSince then
		return math.min(Config.Grenade.MaxCharge, os.clock() - grenadeHeldSince)
	end
	return nil
end

local function buildViewmodel()
	if viewmodel then
		viewmodel:Destroy()
		viewmodel = nil
	end
	viewmodelHidden = nil
	animator = nil
	local blaster = Cosmetics.Get(player:GetAttribute("Blaster") or Cosmetics.Default)
	local tint = if blaster then blaster.Color else Color3.new(1, 1, 1)
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 220, 120)
	light.Range = 8
	light.Brightness = 3
	light.Enabled = false
	muzzleLight = light

	-- The imported model for the current weapon if there is one (see Shared/Assets), else a block.
	local model = Assets.Blaster(player:GetAttribute("Weapon") or "Pistol", tint, blaster and blaster.Texture, blaster)
	if model then
		light.Parent = model:FindFirstChild("Inner Muzzle", true)
			or model:FindFirstChild("Muzzle", true)
			or model:FindFirstChildWhichIsA("BasePart", true)
		model.Name = "Viewmodel"
		model.Parent = workspace.CurrentCamera
		viewmodel = model
		animator = BlasterAnimator.new(model, player:GetAttribute("Weapon") or "Pistol")
		return
	end
	local p = Instance.new("Part")
	p.Name = "Viewmodel"
	p.Size = Vector3.new(0.35, 0.45, 1.6)
	p.Color = tint
	p.Material = Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	light.Parent = p
	Assets.Pattern(p, blaster and blaster.Texture, 0.8)
	Assets.Finish(p, blaster)
	p.Parent = workspace.CurrentCamera
	viewmodel = p
end

local function setHidden(vm: PVInstance, hidden: boolean)
	if vm:IsA("BasePart") then
		vm.LocalTransparencyModifier = if hidden then 1 else 0
	end
	for _, d in vm:GetDescendants() do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

function WeaponController.Start()
	ContextActionService:BindAction("ZC_Fire", handleFire, false, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)
	ContextActionService:BindAction("ZC_Reload", handleReload, false, Enum.KeyCode.R, Enum.KeyCode.ButtonB) -- X is the buy prompt
	ContextActionService:BindAction("ZC_Swap", handleSwap, false, Enum.KeyCode.Q, Enum.KeyCode.ButtonY)
	ContextActionService:BindActionAtPriority(
		"ZC_SwapWheel",
		handleWheel,
		false,
		Enum.ContextActionPriority.High.Value,
		Enum.UserInputType.MouseWheel
	)
	ContextActionService:BindAction("ZC_Grenade", handleGrenade, false, Enum.KeyCode.G, Enum.KeyCode.ButtonL2)
	-- Touch buttons round the Jump button (MovementController), all above the ammo and grenade
	-- counters in the bottom-right corner (TouchControls; the Dev panel can show them on a PC).
	TouchControls.Bind("Fire", "Fire", UDim2.new(1, -180, 1, -215), 100, handleFire)
	TouchControls.Bind("Reload", "Reload", UDim2.new(1, -70, 1, -275), 64, handleReload)
	TouchControls.Bind("Swap", "Swap", UDim2.new(1, -170, 1, -325), 64, handleSwap)
	TouchControls.Bind("Grenade", "Nade", UDim2.new(1, -290, 1, -185), 64, handleGrenade)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or not inPlay() then
			return
		end
		-- 1: the Pistol, 2-4: the bought weapons, in slot order.
		local index = ({
			[Enum.KeyCode.One] = 1,
			[Enum.KeyCode.Two] = 2,
			[Enum.KeyCode.Three] = 3,
			[Enum.KeyCode.Four] = 4,
		})[input.KeyCode]
		local id = index and owned()[index]
		if id then
			if WeaponWheel.IsOpen() then
				WeaponWheel.Close()
			end
			swapTo(id)
		end
	end)

	buildViewmodel()
	player:GetAttributeChangedSignal("Blaster"):Connect(buildViewmodel)
	player:GetAttributeChangedSignal("Weapon"):Connect(function()
		buildViewmodel()
		wasOut = (player:GetAttribute("Clip") or -1) == 0 and (player:GetAttribute("Reserve") or 0) == 0
		if wasOut and animator then
			animator:Trigger("IsOut")
		end
	end)
	-- The Animator's triggers, as Unity's weapon scripts set them.
	player:GetAttributeChangedSignal("Reloading"):Connect(function()
		if player:GetAttribute("Reloading") and animator then
			animator:Trigger("IsReloading")
		end
	end)
	local function ammoChanged()
		local out = (player:GetAttribute("Clip") or -1) == 0 and (player:GetAttribute("Reserve") or 0) == 0
		if out ~= wasOut and animator then
			animator:Trigger(if out then "IsOut" else "GotAmmo")
		end
		wasOut = out
	end
	player:GetAttributeChangedSignal("Clip"):Connect(ammoChanged)
	player:GetAttributeChangedSignal("Reserve"):Connect(ammoChanged)

	RunService.RenderStepped:Connect(function(dt)
		if swapHeldSince and os.clock() - swapHeldSince >= WHEEL_HOLD then
			swapHeldSince = nil
			if canAct() then
				firing = false
				WeaponWheel.Open(swapTo)
			end
		end
		if WeaponWheel.IsOpen() and not inPlay() then
			WeaponWheel.Close()
		end
		if firing and canAct() then
			tryFire()
		elseif firing then
			firing = false
		end
		local vm = viewmodel
		if vm then
			local cam = workspace.CurrentCamera
			vm.Parent = cam
			local hidden = not inPlay() or player.Character == nil or WeaponController.Aiming -- behind the scope
			if hidden ~= viewmodelHidden then
				viewmodelHidden = hidden
				setHidden(vm, hidden)
			end
			local hold = cam.CFrame * CFrame.new(0.9, -0.8, -1.8)
			if animator then
				animator:Step(dt, hold)
			else
				-- No animations: kick back a little right after a shot.
				local kick = math.clamp((nextFire - os.clock()) * 0.6, 0, 0.25)
				vm:PivotTo(hold * CFrame.new(0, 0, kick))
			end
		end
	end)
end

WeaponController.MenuOpen = false
WeaponController.Aiming = false -- looking through the Sniper's scope (set by AimController)

return WeaponController
