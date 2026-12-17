--!strict
-- Builds each player's Roblox avatar, ready to wear as the "My Avatar" skin (Shared/AvatarSkin), into
-- ReplicatedStorage.AvatarSkins.<UserId> when they join (put together for a moment far above the
-- map, where its joints and clothes get applied), and removes it when they leave. Built for
-- everyone (not only owners) so the shop can show it on the preview before they buy it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AvatarSkin = require(ReplicatedStorage.Shared.AvatarSkin)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Bean = require(ReplicatedStorage.Shared.Bean)

local AvatarSkinService = {}

local built = Instance.new("BindableEvent")
AvatarSkinService.Built = built.Event -- (player) their avatar is ready to wear

local folder = Instance.new("Folder")
folder.Name = AvatarSkin.Folder

-- The lowest point of the feet and the top of the head (an avatar is built standing upright).
local function bodyHeight(model: Model): (number?, number?)
	local bottom, top = math.huge, -math.huge
	for _, d in model:GetChildren() do
		if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then
			bottom = math.min(bottom, d.Position.Y - d.Size.Y / 2)
			top = math.max(top, d.Position.Y + d.Size.Y / 2)
		end
	end
	if bottom == math.huge then
		return nil, nil
	end
	return bottom, top
end

local function build(player: Player): Model?
	-- Studio's test players have no avatar (their UserIds aren't real): a default one.
	local description: HumanoidDescription
	if player.UserId > 0 then
		local ok, result = pcall(Players.GetHumanoidDescriptionFromUserId, Players, player.UserId)
		if not ok or not result then
			warn(`[AvatarSkinService] Couldn't get {player.Name}'s avatar: {result}`)
			return nil
		end
		description = result
	else
		description = Instance.new("HumanoidDescription")
	end
	local ok, model = pcall(Players.CreateHumanoidModelFromDescription, Players, description, Enum.HumanoidRigType.R15)
	if not ok or not model then
		warn(`[AvatarSkinService] Couldn't build {player.Name}'s avatar: {model}`)
		return nil
	end
	-- Looks only: no scripts, sounds or anything that collides, is hit or is touched. The Humanoid
	-- stays (shirts, pants, body colours and layered clothing need one) but does nothing: no state
	-- machine, so it never pushes the character it's welded to, and no name or health bar.
	for _, d in model:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ForceField") then
			d:Destroy()
		end
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not root or not root:IsA("BasePart") or not hum then
		model:Destroy()
		return nil
	end
	hum.EvaluateStateMachine = false
	hum.RequiresNeck = false
	hum.BreakJointsOnDeath = false
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	if not hum:FindFirstChildOfClass("Animator") then
		Instance.new("Animator").Parent = hum
	end
	model.PrimaryPart = root
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
		end
	end
	root.Transparency = 1
	-- Put together in the workspace, far out of sight, held by its root: only there do its joints
	-- place the limbs and accessories (and the clothes go on), before and after scaling.
	root.Anchored = true
	model:PivotTo(CFrame.new(0, 10000, 0))
	model.Parent = workspace
	task.wait()
	task.wait()
	-- The bean's height, from the feet to the top of the head (hats may stand above it).
	local bottom, top = bodyHeight(model)
	if not bottom or not top or top - bottom <= 0.1 then
		model:Destroy()
		return nil
	end
	model:ScaleTo(model:GetScale() * Bean.HEIGHT / (top - bottom))
	task.wait()
	task.wait()
	bottom = bodyHeight(model)
	local feet = bottom or (root.Position.Y - Bean.HEIGHT / 2)
	-- Pivot where the bean's centre goes: above the feet by half the bean, under the avatar's root.
	model.WorldPivot = CFrame.new(root.Position.X, feet + Bean.HEIGHT / 2, root.Position.Z) * root.CFrame.Rotation
	root.Anchored = false
	model.Parent = nil
	model.Name = tostring(player.UserId)
	return model
end

function AvatarSkinService.Start()
	folder.Parent = ReplicatedStorage
	local function added(player: Player)
		local model = build(player)
		if not model then
			return
		end
		if not player:IsDescendantOf(Players) then
			model:Destroy()
			return
		end
		local old = folder:FindFirstChild(model.Name)
		if old then
			old:Destroy()
		end
		model.Parent = folder
		built:Fire(player)
	end
	Players.PlayerAdded:Connect(added)
	for _, player in Players:GetPlayers() do
		task.spawn(added, player)
	end
	-- Where each player looks, up or down, for everyone's clients to tilt their avatar's arm: whole
	-- degrees, clamped, at most 20 times a second.
	local lastPitch: { [Player]: number } = {}
	Remotes.Event("AimPitch").OnServerEvent:Connect(function(player, degrees)
		if type(degrees) ~= "number" or degrees ~= degrees then
			return
		end
		local now = os.clock()
		if now - (lastPitch[player] or -math.huge) < 0.05 then
			return
		end
		lastPitch[player] = now
		player:SetAttribute("AimPitch", math.round(math.clamp(degrees, -AvatarSkin.MaxPitch, AvatarSkin.MaxPitch)))
	end)
	Players.PlayerRemoving:Connect(function(player)
		lastPitch[player] = nil
		local model = folder:FindFirstChild(tostring(player.UserId))
		if model then
			model:Destroy()
		end
	end)
end

return AvatarSkinService
