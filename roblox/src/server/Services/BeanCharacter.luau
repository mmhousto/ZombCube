--!strict
-- Every player is a bean, like the Unity Player prefab: a plain capsule 1 x 3.4 units (1.5 x 5.1
-- studs), no arms, legs or face. Built here and put in StarterPlayer as StarterCharacter, which
-- Roblox then uses in place of each player's avatar.
--
-- Parts (all welded to the HumanoidRootPart):
--   Body, Top, Bottom   the capsule (Shared/Bean), or Bean, the Assets mesh. The skin goes on these.
--   Head                invisible, at the Unity camera (0.52 units above centre). The camera,
--                       CombatService's aim check and the sound listener use it.
-- The held blaster floats where Unity's did (GameService.holdBlaster, Shared/Bean Grip).
--
-- To use a smoother capsule mesh, put a MeshPart named "Bean" in ReplicatedStorage.Assets (e.g.
-- Unity's capsule imported with the 3D Importer); it replaces Body, Top and Bottom, resized to fit.
-- A StarterCharacter already placed in StarterPlayer in Studio is left as it is.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")

local Bean = require(ReplicatedStorage.Shared.Bean)

local BeanCharacter = {}

local WIDTH, HEIGHT, EYE = Bean.WIDTH, Bean.HEIGHT, Bean.EYE
local ROOT_SIZE = Vector3.new(WIDTH, 2, WIDTH) -- 2 tall: the Roblox camera expects it
local part = Bean.Part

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

	for _, p in Bean.Body(centre) do
		-- The body collides, so the whole bean (not only the root) stops at walls and low ceilings.
		p.CanCollide = p.Name == "Body" or p.Name == "Bean"
		weld(root, p, model)
	end

	-- Tall enough that its top is the bean's top: Roblox puts the name and health bar just above
	-- the Head, so they sit above the bean rather than inside it. Its centre stays at eye height.
	local head = part("Head", Vector3.new(1, 2 * (HEIGHT / 2 - EYE), 1), centre * CFrame.new(0, EYE, 0))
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
	-- Roblox's own name and health bar over other players, the health bar always shown.
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.Viewer
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
	-- The Head is inside the bean's own parts: with occlusion on, the bean hides its own name.
	hum.NameOcclusion = Enum.NameOcclusion.NoOcclusion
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
