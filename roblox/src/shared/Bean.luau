--!strict
-- The bean every player is (the Unity Player prefab's capsule): its size, the parts it is made of
-- and how a skin dresses it. Used by the server's character (Server/Services/BeanCharacter) and the
-- shop's preview, so both look the same.
--
-- The capsule is the MeshPart ReplicatedStorage.Assets.Bean resized to fit (a "Bean" Model or
-- Folder holding one works too), else a cylinder and two half-buried balls (Body, Top, Bottom).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Assets = require(script.Parent.Assets)
local AvatarSkin = require(script.Parent.AvatarSkin)
local Config = require(script.Parent.Config)
local Cosmetics = require(script.Parent.Cosmetics)

local Bean = {}

local S = Config.WORLD_SCALE
Bean.WIDTH = 1 * S -- 1.5 studs
Bean.HEIGHT = 3.4 * S -- 5.1 studs
Bean.EYE = 0.52 * S -- Unity's camera, above the centre

-- Where the blaster's grip sits, from the bean's centre (Unity: Blasters under the camera at
-- 0.34, -0.5, 1.4). Forward is -Z here.
Bean.Grip = CFrame.new(0.34 * S, Bean.EYE - 0.5 * S, -1.4 * S)

-- The parts the skin goes on.
Bean.SkinParts = { Body = true, Top = true, Bottom = true, Bean = true }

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
Bean.Part = part

-- The capsule's visible parts around `centre`, unparented, unanchored and not colliding.
function Bean.Body(centre: CFrame): { BasePart }
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local mesh = assets and assets:FindFirstChild("Bean")
	if mesh and not mesh:IsA("MeshPart") then
		mesh = mesh:FindFirstChildWhichIsA("MeshPart", true)
	end
	if mesh and mesh:IsA("MeshPart") then
		local bean = mesh:Clone()
		bean.Name = "Bean"
		bean:ClearAllChildren()
		bean.Size = Vector3.new(Bean.WIDTH, Bean.HEIGHT, Bean.WIDTH)
		bean.CFrame = centre
		bean.Anchored = false
		bean.Massless = true
		bean.CanCollide = false
		return { bean }
	end
	-- A cylinder lies along X: stand it up.
	local length = Bean.HEIGHT - Bean.WIDTH
	local body = part("Body", Vector3.new(length, Bean.WIDTH, Bean.WIDTH), centre * CFrame.Angles(0, 0, math.pi / 2))
	body.Shape = Enum.PartType.Cylinder
	local top = part("Top", Vector3.one * Bean.WIDTH, centre * CFrame.new(0, length / 2, 0))
	top.Shape = Enum.PartType.Ball
	local bottom = part("Bottom", Vector3.one * Bean.WIDTH, centre * CFrame.new(0, -length / 2, 0))
	bottom.Shape = Enum.PartType.Ball
	return { body, top, bottom }
end

-- Puts a skin on a bean: its colour, pattern, finish and sparkle (nil: plain white). The Avatar
-- skin hides the bean and puts `avatar` on it (the player's, Shared/AvatarSkin; a plain bean while
-- there's none). A character's bean is centred on its PrimaryPart; one without (the shop's
-- preview) at `centre`.
function Bean.Dress(model: Model, skin: Cosmetics.Cosmetic?, avatar: Model?, centre: CFrame?)
	local wearing = skin ~= nil and skin.Avatar == true and avatar ~= nil
	local color = if skin then skin.Color else Color3.new(1, 1, 1)
	local pattern = skin and skin.Texture
	for _, p in model:GetChildren() do
		if p:IsA("BasePart") and Bean.SkinParts[p.Name] then
			p.Color = color
			p.Transparency = if wearing then 1 else 0
			Assets.Pattern(p, pattern, 1)
			Assets.Finish(p, skin)
		end
	end
	local body = model:FindFirstChild("Body") or model:FindFirstChild("Bean")
	if body and body:IsA("BasePart") then
		Assets.Sparkle(body, not wearing and skin ~= nil and skin.Sparkle == true, skin and skin.Color)
		Assets.Glow(body, not wearing and skin ~= nil and skin.Glow == true, color)
	end
	if wearing and avatar then
		local root = model.PrimaryPart
		AvatarSkin.Wear(model, avatar, if root then root.CFrame else centre or CFrame.new(), root)
	else
		AvatarSkin.Remove(model)
	end
end

return Bean
