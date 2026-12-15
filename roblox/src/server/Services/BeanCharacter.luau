--!strict
-- Every player is a bean, like the Unity Player prefab: a plain capsule 1 x 3.4 units (1.5 x 5.1
-- studs), no arms, legs or face. Built here and put in StarterPlayer as StarterCharacter, which
-- Roblox then uses in place of each player's avatar.
--
-- Parts (all welded to the HumanoidRootPart):
--   Body, Top, Bottom   the capsule: a cylinder and two half-buried balls. The skin goes on these.
--   Head                invisible, at the Unity camera (0.52 units above centre). The camera,
--                       CombatService's aim check and the sound listener use it.
-- The held blaster floats where Unity's did (GameService.holdBlaster, BeanCharacter.Grip).
--
-- To use a smoother capsule mesh, put a MeshPart named "Bean" in ReplicatedStorage.Assets (e.g.
-- Unity's capsule imported with the 3D Importer); it replaces Body, Top and Bottom, resized to fit.
-- A StarterCharacter already placed in StarterPlayer in Studio is left as it is.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local Config = require(ReplicatedStorage.Shared.Config)

local BeanCharacter = {}

local S = Config.WORLD_SCALE
local WIDTH = 1 * S -- 1.5 studs
local HEIGHT = 3.4 * S -- 5.1 studs
local EYE = 0.52 * S -- camera height above the centre
local ROOT_SIZE = Vector3.new(WIDTH, 2, WIDTH) -- 2 tall: the Roblox camera expects it

-- Where the blaster's grip sits, from the HumanoidRootPart (Unity: Blasters under the camera at
-- 0.34, -0.5, 1.4). Forward is -Z here.
BeanCharacter.Grip = CFrame.new(0.34 * S, EYE - 0.5 * S, -1.4 * S)

-- The parts the skin goes on.
BeanCharacter.SkinParts = { Body = true, Top = true, Bottom = true, Bean = true }

local function part(name: string, size: Vector3, at: CFrame): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = at
	p.Anchored = false
	p.Massless = true
	p.CanCollide = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	p.Color = Color3.new(1, 1, 1)
	return p
end

local function weld(root: BasePart, p: BasePart, model: Model)
	local w = Instance.new("WeldConstraint")
	w.Part0 = root
	w.Part1 = p
	w.Parent = p
	p.Parent = model
end

local function build(): Model
	local model = Instance.new("Model")
	model.Name = "StarterCharacter"
	model:SetAttribute("Bean", true)

	local centre = CFrame.new(0, HEIGHT / 2, 0)
	local root = part("HumanoidRootPart", ROOT_SIZE, centre)
	root.Transparency = 1
	root.Massless = false
	root.CanCollide = true
	root.Parent = model
	model.PrimaryPart = root

	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local mesh = assets and assets:FindFirstChild("Bean")
	if mesh and not mesh:IsA("MeshPart") then
		mesh = mesh:FindFirstChildWhichIsA("MeshPart", true) -- a Model or Folder holding the mesh
	end
	if mesh and mesh:IsA("MeshPart") then
		local bean = mesh:Clone()
		bean.Name = "Bean"
		bean:ClearAllChildren()
		bean.Size = Vector3.new(WIDTH, HEIGHT, WIDTH)
		bean.CFrame = centre
		bean.Anchored = false
		bean.Massless = true
		bean.CanCollide = false
		weld(root, bean, model)
	else
		-- A cylinder lies along X: stand it up.
		local length = HEIGHT - WIDTH
		local body = part("Body", Vector3.new(length, WIDTH, WIDTH), centre * CFrame.Angles(0, 0, math.pi / 2))
		body.Shape = Enum.PartType.Cylinder
		-- The body collides, so the whole bean (not only the root) stops at walls and low ceilings.
		body.CanCollide = true
		weld(root, body, model)
		local top = part("Top", Vector3.one * WIDTH, centre * CFrame.new(0, length / 2, 0))
		top.Shape = Enum.PartType.Ball
		weld(root, top, model)
		local bottom = part("Bottom", Vector3.one * WIDTH, centre * CFrame.new(0, -length / 2, 0))
		bottom.Shape = Enum.PartType.Ball
		weld(root, bottom, model)
	end

	local head = part("Head", Vector3.one, centre * CFrame.new(0, EYE, 0))
	head.Transparency = 1
	head.CanQuery = false
	head.CanTouch = false
	weld(root, head, model)

	local hum = Instance.new("Humanoid")
	hum.RigType = Enum.HumanoidRigType.R15
	-- From the root's bottom to the floor: the bean's bottom is HEIGHT / 2 below the centre.
	hum.HipHeight = HEIGHT / 2 - ROOT_SIZE.Y / 2
	-- No neck joint on a bean: don't let its absence kill the player.
	hum.RequiresNeck = false
	hum.BreakJointsOnDeath = false
	-- The Roblox camera sits 1.5 studs above a 2-stud root; Unity's was EYE above the centre.
	hum.CameraOffset = Vector3.new(0, EYE - 1.5, 0)
	hum.Parent = model
	return model
end

local template: Model? = nil

-- Call before anyone's character loads.
function BeanCharacter.Install()
	-- Never dress the bean in the player's avatar (hats, hair, clothes, body colours).
	StarterPlayer.LoadCharacterAppearance = false
	local placed = StarterPlayer:FindFirstChild("StarterCharacter")
	if placed and placed:IsA("Model") then
		template = placed
		return
	end
	local bean = build()
	template = bean
	bean.Parent = StarterPlayer
end

-- Swaps the bean in for a character Roblox loaded as the avatar anyway (LoadCharacter doesn't
-- always pick up a StarterCharacter added while the server runs). Returns the character to use.
function BeanCharacter.Ensure(player: Player, char: Model): Model
	if not template or not template:GetAttribute("Bean") or char:GetAttribute("Bean") then
		return char
	end
	local bean = template:Clone()
	bean.Name = player.Name
	-- Scripts Roblox would have copied in (StarterCharacterScripts: the no-regen Health script).
	local scripts = StarterPlayer:FindFirstChildOfClass("StarterCharacterScripts")
	if scripts then
		for _, s in scripts:GetChildren() do
			local old = char:FindFirstChild(s.Name)
			if old then
				old:Destroy()
			end
			s:Clone().Parent = bean
		end
	end
	bean:PivotTo(char:GetPivot())
	player.Character = bean
	bean.Parent = workspace
	char:Destroy()
	local root = bean.PrimaryPart
	if root then
		pcall(function()
			root:SetNetworkOwner(player)
		end)
	end
	return bean
end

return BeanCharacter
