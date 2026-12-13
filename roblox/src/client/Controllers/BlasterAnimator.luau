--!strict
-- Plays a blaster's Unity Animator on the first-person viewmodel: the same states, triggers
-- (IsFiring, IsReloading, IsOut, GotAmmo), exit times and cross-fades as its Animator controller,
-- with the clips baked into Shared/BlasterAnims by the extractor.
--
-- Each clip moves animated nodes (Barrel, Trigger, Magazine, the whole blaster for recoil, ...)
-- relative to their rest pose in the import's space. A part follows the node it sits under, so its
-- pose is the movement applied to where it was in the import (the ImportCFrame attribute that
-- Assets.Blaster records), then the same grip / turn / scale / pivot Assets.Blaster gave the model.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BlasterAnims = require(ReplicatedStorage.Shared.BlasterAnims) :: any

local TRIGGER_LIFE = 0.5 -- s: an unused trigger is dropped after this (Unity keeps it until used)

type Clip = { Length: number, Loop: boolean, Fps: number, Tracks: { [number]: { CFrame } }, Hidden: { [number]: string } }
type Weapon = {
	Nodes: { string },
	Parts: { any },
	States: { any },
	Default: number,
	Transitions: { any },
	Clips: { [string]: Clip },
}
type Bound = { part: BasePart, node: number?, import: CFrame, transparency: number }

local BlasterAnimator = {}
BlasterAnimator.__index = BlasterAnimator

export type BlasterAnimator = typeof(setmetatable(
	{} :: {
		weapon: Weapon,
		model: Model,
		bound: { Bound },
		grip: Vector3,
		turnInv: CFrame,
		scale: number,
		state: number,
		time: number,
		nextState: number?,
		nextTime: number,
		fade: number,
		fadeTime: number,
		triggers: { [string]: number },
	},
	BlasterAnimator
))

-- Clips with their tracks as CFrames, built once per weapon.
local cache: { [string]: Weapon } = {}

local function weaponData(weaponId: string): Weapon?
	if cache[weaponId] then
		return cache[weaponId]
	end
	local raw = BlasterAnims[weaponId]
	if not raw then
		return nil
	end
	local clips: { [string]: Clip } = {}
	for name, clip in raw.Clips do
		local tracks: { [number]: { CFrame } } = {}
		for node, flat in clip.Tracks do
			local frames = {}
			for i = 1, #flat, 7 do
				table.insert(frames, CFrame.new(flat[i], flat[i + 1], flat[i + 2], flat[i + 3], flat[i + 4], flat[i + 5], flat[i + 6]))
			end
			tracks[node] = frames
		end
		clips[name] = { Length = clip.Length, Loop = clip.Loop, Fps = clip.Fps, Tracks = tracks, Hidden = clip.Hidden }
	end
	local data: Weapon = {
		Nodes = raw.Nodes,
		Parts = raw.Parts,
		States = raw.States,
		Default = raw.Default,
		Transitions = raw.Transitions,
		Clips = clips,
	}
	cache[weaponId] = data
	return data
end

-- An animator for a viewmodel built by Assets.Blaster, or nil if the weapon has no animations or
-- the model isn't an import.
function BlasterAnimator.new(model: Model, weaponId: string): BlasterAnimator?
	local data = weaponData(weaponId)
	local grip = model:GetAttribute("ImportGrip")
	local turn = model:GetAttribute("ImportTurn")
	local scale = model:GetAttribute("ImportScale")
	if not data or typeof(grip) ~= "Vector3" or typeof(turn) ~= "CFrame" or type(scale) ~= "number" then
		return nil
	end
	local rootNode = table.find(data.Nodes, "")
	local bound: { Bound } = {}
	for _, d in model:GetDescendants() do
		local import = d:GetAttribute("ImportCFrame")
		if not d:IsA("BasePart") or typeof(import) ~= "CFrame" then
			continue
		end
		-- The import adds "_1", "_2", ... to repeated names; of the parts with this name, the nearest.
		local base = string.gsub(d.Name, "_%d+$", "")
		local node, best = rootNode, math.huge
		for _, entry in data.Parts do
			if entry[1] == base or entry[1] == d.Name then
				local c = entry[2]
				local dist = (import.Position - Vector3.new(c[1], c[2], c[3])).Magnitude
				if dist < best then
					node, best = entry[3], dist
				end
			end
		end
		table.insert(bound, { part = d, node = node, import = import, transparency = d.Transparency })
	end
	local self = setmetatable({
		weapon = data,
		model = model,
		bound = bound,
		grip = grip,
		turnInv = turn:Inverse(),
		scale = scale,
		state = data.Default,
		time = 0,
		nextState = nil :: number?,
		nextTime = 0,
		fade = 0,
		fadeTime = 0,
		triggers = {},
	}, BlasterAnimator)
	return self
end

function BlasterAnimator.Trigger(self: BlasterAnimator, name: string)
	self.triggers[name] = os.clock()
end

local function clipOf(self: BlasterAnimator, state: number): Clip?
	local s = self.weapon.States[state]
	return s and s[2] and self.weapon.Clips[s[2]] or nil
end

local function lengthOf(self: BlasterAnimator, state: number): number
	local clip = clipOf(self, state)
	return if clip and clip.Length > 0 then clip.Length else 1
end

-- The node's movement and whether it's hidden, in a state at a time.
local function sample(self: BlasterAnimator, state: number, time: number, node: number): (CFrame, boolean)
	local clip = clipOf(self, state)
	if not clip then
		return CFrame.identity, false
	end
	local t = if clip.Loop and clip.Length > 0 then time % clip.Length else math.min(time, clip.Length)
	local f = t * clip.Fps
	local i = math.floor(f)
	local hidden = false
	local flags = clip.Hidden[node]
	if flags then
		local k = math.clamp(math.floor(f + 0.5) + 1, 1, #flags)
		hidden = string.sub(flags, k, k) == "1"
	end
	local frames = clip.Tracks[node]
	if not frames then
		return CFrame.identity, hidden
	end
	if #frames == 1 then
		return frames[1], hidden
	end
	local a = frames[math.clamp(i + 1, 1, #frames)]
	local b = frames[math.clamp(i + 2, 1, #frames)]
	return a:Lerp(b, f - i), hidden
end

local function startTransition(self: BlasterAnimator, transition: any)
	local duration = transition[5]
	if not transition[6] then
		duration *= lengthOf(self, self.state) -- normalised to the state it leaves
	end
	if duration <= 0 then
		self.state, self.time, self.nextState = transition[2], 0, nil
	else
		self.nextState, self.nextTime, self.fade, self.fadeTime = transition[2], 0, 0, duration
	end
end

-- Unity's order: Any State transitions first, then the current state's, first match wins; none
-- are checked during a cross-fade.
local function evaluate(self: BlasterAnimator)
	local now = os.clock()
	for name, at in self.triggers do
		if now - at > TRIGGER_LIFE then
			self.triggers[name] = nil
		end
	end
	local normalised = self.time / lengthOf(self, self.state)
	for pass = 1, 2 do
		local from = if pass == 1 then 0 else self.state
		for _, t in self.weapon.Transitions do
			if t[1] ~= from then
				continue
			end
			local trigger, exitTime = t[3], t[4]
			if trigger and not self.triggers[trigger] then
				continue
			end
			if exitTime and normalised < exitTime then
				continue
			end
			if trigger then
				self.triggers[trigger] = nil
			end
			startTransition(self, t)
			return
		end
	end
end

-- Advances the animation and poses every part, with the model's pivot at `pivot`.
function BlasterAnimator.Step(self: BlasterAnimator, dt: number, pivot: CFrame)
	self.time += dt
	if self.nextState then
		self.nextTime += dt
		self.fade += dt
		if self.fade >= self.fadeTime then
			self.state, self.time, self.nextState = self.nextState :: number, self.nextTime, nil
		end
	end
	if not self.nextState then
		evaluate(self)
	end

	local base = pivot * self.turnInv
	local weight = if self.nextState then math.clamp(self.fade / self.fadeTime, 0, 1) else 0
	local nodeMove: { [number]: CFrame } = {}
	local nodeHidden: { [number]: boolean } = {}
	local parts: { BasePart } = {}
	local cframes: { CFrame } = {}
	for _, b in self.bound do
		local node = b.node
		local move = CFrame.identity
		local hidden = false
		if node then
			if not nodeMove[node] then
				local m, h = sample(self, self.state, self.time, node)
				if self.nextState then
					local m2, h2 = sample(self, self.nextState, self.nextTime, node)
					m = m:Lerp(m2, weight)
					h = if weight >= 0.5 then h2 else h
				end
				nodeMove[node], nodeHidden[node] = m, h
			end
			move, hidden = nodeMove[node], nodeHidden[node]
		end
		local at = move * b.import
		table.insert(parts, b.part)
		table.insert(cframes, base * CFrame.new((at.Position - self.grip) * self.scale) * at.Rotation)
		local transparency = if hidden then 1 else b.transparency
		if b.part.Transparency ~= transparency then
			b.part.Transparency = transparency
		end
	end
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	self.model.WorldPivot = pivot
end

return BlasterAnimator
