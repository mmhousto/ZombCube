--!strict
-- Animates the My Avatar skin (Shared/AvatarSkin) on other players: idle standing still, running
-- while moving (faster the faster they go) and falling in the air, from their bean's movement, with
-- the right arm held out (Roblox's "toolnone" hold pose, over the rest) and tilted up or down to
-- where that player looks (their AimPitch attribute, from the server), so the blaster in the hand
-- points where they aim. Played here, on each client, for everyone but the local player (in first
-- person you never see your own, and tracks played on your own character could replicate to the
-- others too). Roblox's default R15 animations. Your own avatar is hidden from you (the
-- first-person camera sits inside it); while you wear it, this sends where you look (AimPitch).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local AvatarSkin = require(ReplicatedStorage.Shared.AvatarSkin)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local player = Players.LocalPlayer
local AvatarAnimator = {}

local IDS = {
	Idle = "rbxassetid://507766666",
	Run = "rbxassetid://507767714",
	Fall = "rbxassetid://507767968",
	Hold = "rbxassetid://507768375", -- toolnone: the right arm out in front
}
local RUN_SPEED = 16 -- studs a second the run animation is made for
local PITCH_RATE = 12 -- how quickly a shown tilt catches up with the player's (per second)
local SEND_INTERVAL = 0.1 -- seconds between sends of your own pitch
local SEND_STEP = 2 -- degrees it must change by to be sent again

local animations: { [string]: Animation } = {}
for name, id in IDS do
	local a = Instance.new("Animation")
	a.AnimationId = id
	animations[name] = a
end

type State = {
	Tracks: { [string]: AnimationTrack },
	Playing: string?,
	Shoulder: Motor6D?,
	Pitch: number, -- degrees, as shown
	Owner: Player,
	Base: CFrame?, -- the shoulder's pose from the animations, before the tilt
	Written: CFrame?, -- what the tilt last set it to
}
local states: { [Model]: State } = {}

local function stateFor(worn: Model, owner: Player): State?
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
	local arm = worn:FindFirstChild("RightUpperArm")
	local shoulder = arm and arm:FindFirstChild("RightShoulder")
	state = {
		Tracks = tracks,
		Playing = nil,
		Shoulder = if shoulder and shoulder:IsA("Motor6D") then shoulder else nil,
		Pitch = 0,
		Owner = owner,
	}
	states[worn] = state
	return state
end

-- Whether the local player wears My Avatar (their pitch is worth sending).
local function wearingAvatar(): boolean
	local id = player:GetAttribute("Skin")
	local skin = if type(id) == "string" then Cosmetics.Get(id) else nil
	return skin ~= nil and skin.Avatar == true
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
				local state = stateFor(worn, other)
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

	-- After the animations each frame (and before physics places the welded blaster): tilt each
	-- held-out arm up or down about the shoulder, toward where its player looks.
	RunService.PreSimulation:Connect(function(dt)
		for _, state in states do
			local shoulder = state.Shoulder
			if shoulder and shoulder.Parent then
				local target = state.Owner:GetAttribute("AimPitch")
				local want = if type(target) == "number" then math.clamp(target, -AvatarSkin.MaxPitch, AvatarSkin.MaxPitch) else 0
				state.Pitch += (want - state.Pitch) * math.min(1, dt * PITCH_RATE)
				-- Tilt the animations' pose; if they didn't set it this frame (still loading), the
				-- last one, so the tilt never adds up.
				local base = shoulder.Transform
				if state.Written and state.Base and base == state.Written then
					base = state.Base
				end
				state.Base = base
				local out = CFrame.Angles(math.rad(state.Pitch), 0, 0) * base
				shoulder.Transform = out
				state.Written = out
			end
		end
	end)

	-- Your own pitch, for the others to see, while you wear My Avatar: only when it has changed.
	task.spawn(function()
		local sent: number? = nil
		while true do
			task.wait(SEND_INTERVAL)
			local camera = workspace.CurrentCamera
			if camera and wearingAvatar() and player.Character then
				local look = camera.CFrame.LookVector
				local pitch = math.deg(math.asin(math.clamp(look.Y, -1, 1)))
				if not sent or math.abs(pitch - sent) >= SEND_STEP then
					sent = pitch
					Remotes.Event("AimPitch"):FireServer(pitch)
				end
			end
		end
	end)
end

return AvatarAnimator
