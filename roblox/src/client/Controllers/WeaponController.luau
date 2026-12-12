--!strict
-- Input and the first-person blaster. Mirrors the Unity controls:
--   Fire: hold left mouse / gamepad R2 / the touch button (every weapon fires while held)
--   Reload: R / B     Swap: 1-5, scroll wheel, Q or gamepad Y     Grenade: hold G / L2, release to throw
-- Only intents go to the server; it decides what actually happens.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Assets = require(ReplicatedStorage.Shared.Assets)
local Config = require(ReplicatedStorage.Shared.Config)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local player = Players.LocalPlayer
local WeaponController = {}

local firing = false
local nextFire = 0
local grenadeHeldSince: number? = nil
local viewmodel: PVInstance? = nil
local muzzleLight: PointLight? = nil
local viewmodelHidden: boolean? = nil

local fireEvent = Remotes.Event("Fire")
local reloadEvent = Remotes.Event("Reload")
local swapEvent = Remotes.Event("Swap")
local grenadeEvent = Remotes.Event("ThrowGrenade")

local function canAct(): boolean
	local phase = game:GetService("ReplicatedStorage"):GetAttribute("Phase")
	return (phase == "Playing" or phase == "Countdown") and not player:GetAttribute("Down") and not WeaponController.MenuOpen
end

local function owned(): { string }
	local list = string.split(player:GetAttribute("OwnedWeapons") or "Pistol", ",")
	return list
end

local function swapBy(step: number)
	local list = owned()
	local i = table.find(list, player:GetAttribute("Weapon") or "Pistol") or 1
	local nextId = list[((i - 1 + step) % #list) + 1]
	swapEvent:FireServer(nextId)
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

local function handleSwap(_, state: Enum.UserInputState)
	if state == Enum.UserInputState.Begin and canAct() then
		swapBy(1)
	end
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
	ContextActionService:BindAction("ZC_Fire", handleFire, true, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)
	ContextActionService:SetTitle("ZC_Fire", "Fire")
	ContextActionService:SetPosition("ZC_Fire", UDim2.new(1, -150, 1, -170))
	ContextActionService:BindAction("ZC_Reload", handleReload, true, Enum.KeyCode.R, Enum.KeyCode.ButtonB) -- X is the buy prompt
	ContextActionService:SetTitle("ZC_Reload", "Reload")
	ContextActionService:BindAction("ZC_Swap", handleSwap, true, Enum.KeyCode.Q, Enum.KeyCode.ButtonY)
	ContextActionService:SetTitle("ZC_Swap", "Swap")
	ContextActionService:BindAction("ZC_Grenade", handleGrenade, true, Enum.KeyCode.G, Enum.KeyCode.ButtonL2)
	ContextActionService:SetTitle("ZC_Grenade", "Nade")

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or not canAct() then
			return
		end
		local index = ({
			[Enum.KeyCode.One] = 1,
			[Enum.KeyCode.Two] = 2,
			[Enum.KeyCode.Three] = 3,
			[Enum.KeyCode.Four] = 4,
			[Enum.KeyCode.Five] = 5,
		})[input.KeyCode]
		if index then
			local id = Config.WeaponOrder[index]
			if id and table.find(owned(), id) then
				swapEvent:FireServer(id)
			end
		end
	end)
	UserInputService.InputChanged:Connect(function(input, processed)
		if not processed and input.UserInputType == Enum.UserInputType.MouseWheel and canAct() then
			swapBy(if input.Position.Z > 0 then 1 else -1)
		end
	end)

	buildViewmodel()
	player:GetAttributeChangedSignal("Blaster"):Connect(buildViewmodel)
	player:GetAttributeChangedSignal("Weapon"):Connect(buildViewmodel)

	RunService.RenderStepped:Connect(function()
		if firing and canAct() then
			tryFire()
		elseif firing then
			firing = false
		end
		local vm = viewmodel
		if vm then
			local cam = workspace.CurrentCamera
			vm.Parent = cam
			local hidden = not canAct() or player.Character == nil
			if hidden ~= viewmodelHidden then
				viewmodelHidden = hidden
				setHidden(vm, hidden)
			end
			-- Kick back a little right after a shot.
			local kick = math.clamp((nextFire - os.clock()) * 0.6, 0, 0.25)
			vm:PivotTo(cam.CFrame * CFrame.new(0.9, -0.8, -1.8 + kick))
		end
	end)
end

WeaponController.MenuOpen = false

return WeaponController
