--!strict
-- Animates the My Avatar skin (Shared/AvatarSkin) on other players: idle standing still, running
-- while moving (faster the faster they go) and falling in the air, from their bean's movement, with
-- the right arm held out (Roblox's "toolnone" hold pose, over the rest), the blaster in its hand.
-- Played here, on each client, for everyone but the local player (in first
-- person you never see your own, and tracks played on your own character could replicate to the
-- others too). Roblox's default R15 animations. Your own avatar is hidden from you (the
-- first-person camera sits inside it).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local AvatarSkin = require(ReplicatedStorage.Shared.AvatarSkin)

local player = Players.LocalPlayer
local AvatarAnimator = {}

local IDS = {
	Idle = "rbxassetid://507766666",
	Run = "rbxassetid://507767714",
	Fall = "rbxassetid://507767968",
	Hold = "rbxassetid://507768375", -- toolnone: the right arm out in front
}
local RUN_SPEED = 16 -- studs a second the run animation is made for

local animations: { [string]: Animation } = {}
for name, id in IDS do
	local a = Instance.new("Animation")
	a.AnimationId = id
	animations[name] = a
end

type State = {
	Tracks: { [string]: AnimationTrack },
	Playing: string?,
}
local states: { [Model]: State } = {}

local function stateFor(worn: Model): State?
	local state = states[worn]
	if state then
		return state
	end
	local holder = worn:FindFirstChildOfClass("Humanoid") or worn:FindFirstChildOfClass("AnimationController")
	local animator = holder and holder:FindFirstChildOfClass("Animator")
	if not animator then
		return nil
	end
	local tracks = {}
	for name, a in animations do
		local track = animator:LoadAnimation(a)
		track.Looped = true
		-- The hold pose goes over idle, run and fall (it moves only the right arm).
		track.Priority = if name == "Hold" then Enum.AnimationPriority.Action else Enum.AnimationPriority.Core
		tracks[name] = track
	end
	tracks.Hold:Play(0)
	state = { Tracks = tracks, Playing = nil }
	states[worn] = state
	return state
end

function AvatarAnimator.Start()
	RunService.RenderStepped:Connect(function()
		for worn in states do
			if not worn.Parent then
				states[worn] = nil
			end
		end
		local mine = player.Character and player.Character:FindFirstChild(AvatarSkin.Worn)
		if mine then
			for _, d in mine:GetDescendants() do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = 1
				end
			end
		end
		for _, other in Players:GetPlayers() do
			local char = other.Character
			local worn = if other ~= player and char then char:FindFirstChild(AvatarSkin.Worn) else nil
			local root = char and char.PrimaryPart
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if worn and worn:IsA("Model") and root and hum then
				local state = stateFor(worn)
				if state then
					local v = root.AssemblyLinearVelocity
					local speed = Vector3.new(v.X, 0, v.Z).Magnitude
					local want = if hum.FloorMaterial == Enum.Material.Air then "Fall" elseif speed > 0.5 then "Run" else "Idle"
					if state.Playing ~= want then
						if state.Playing then
							state.Tracks[state.Playing]:Stop(0.2)
						end
						state.Tracks[want]:Play(0.2)
						state.Playing = want
					end
					if want == "Run" then
						state.Tracks.Run:AdjustSpeed(math.clamp(speed / RUN_SPEED, 0.5, 3))
					end
				end
			end
		end
	end)
end

return AvatarAnimator
