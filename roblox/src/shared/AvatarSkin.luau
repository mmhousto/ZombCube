--!strict
-- The "My Avatar" skin (Cosmetics: Avatar): the player's own Roblox avatar worn in place of the bean.
-- It is looks only: the bean stays underneath, invisible, and still collides and takes the hits, so
-- the skin changes nothing in play.
--
-- The server (AvatarSkinService) builds each player's avatar once, when they join, into
-- ReplicatedStorage.AvatarSkins.<UserId>, ready to wear: an inert Humanoid (it wears the clothes;
-- the clients' AvatarAnimator plays idle, run and fall on its Animator), nothing colliding, queried
-- or touched,
-- scaled to the bean's height, its pivot where the bean's centre goes (feet at the bean's bottom).
-- Bean.Dress puts a copy on a character or the shop's preview, named AvatarSkin.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AvatarSkin = {}

AvatarSkin.Folder = "AvatarSkins" -- in ReplicatedStorage
AvatarSkin.Worn = "AvatarSkin" -- the copy's name in a character

-- The player's avatar, ready to wear, or nil (not built yet, or it couldn't be).
function AvatarSkin.Template(userId: number): Model?
	local folder = ReplicatedStorage:FindFirstChild(AvatarSkin.Folder)
	local template = folder and folder:FindFirstChild(tostring(userId))
	return if template and template:IsA("Model") then template else nil
end

-- Takes a worn avatar off a model.
function AvatarSkin.Remove(model: Model)
	local worn = model:FindFirstChild(AvatarSkin.Worn)
	if worn then
		worn:Destroy()
	end
end

-- Puts a copy of `template` on `model`, its feet at the bottom of a bean centred at `centre`.
-- With `root` (a character's), welded to it; without (the shop's preview), anchored in place.
function AvatarSkin.Wear(model: Model, template: Model, centre: CFrame, root: BasePart?)
	AvatarSkin.Remove(model)
	local copy = template:Clone()
	copy.Name = AvatarSkin.Worn
	copy:PivotTo(centre)
	local avatarRoot = copy:FindFirstChild("HumanoidRootPart")
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = root == nil
		end
	end
	if root and avatarRoot and avatarRoot:IsA("BasePart") then
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = avatarRoot
		weld.Parent = avatarRoot
	end
	copy.Parent = model
	return copy
end

-- The right hand of the avatar a model wears (the blaster goes in it), or nil.
function AvatarSkin.RightHand(model: Model): BasePart?
	local worn = model:FindFirstChild(AvatarSkin.Worn)
	local hand = worn and (worn:FindFirstChild("RightHand") or worn:FindFirstChild("Right Arm"))
	return if hand and hand:IsA("BasePart") then hand else nil
end

-- Where a blaster's grip goes in that hand, as the hand is held in the hold pose (AvatarAnimator:
-- the arm straight out in front, the hand's -Y along it): in the palm, pointing along the arm.
function AvatarSkin.Grip(hand: BasePart): CFrame
	return hand.CFrame * CFrame.new(0, -hand.Size.Y * 0.35, 0) * CFrame.Angles(-math.pi / 2, 0, 0)
end

-- How far along the grip's X (the hand's right, outward) to slide `model`, placed at `grip`, so
-- it sits beside the hand on its outer side instead of through it.
function AvatarSkin.BesideHand(hand: BasePart, grip: CFrame, model: Instance): number
	local inner = math.huge
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local half = d.Size / 2
			for _, x in { -1, 1 } do
				for _, y in { -1, 1 } do
					for _, z in { -1, 1 } do
						local corner = d.CFrame * Vector3.new(half.X * x, half.Y * y, half.Z * z)
						inner = math.min(inner, grip:PointToObjectSpace(corner).X)
					end
				end
			end
		end
	end
	if inner == math.huge then
		return 0
	end
	return hand.Size.X / 2 + 0.05 - inner
end

-- The most a player's arm tilts up or down (degrees, AimPitch).
AvatarSkin.MaxPitch = 80

return AvatarSkin
