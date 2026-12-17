--!strict
-- The "My Avatar" skin (Cosmetics: Avatar): the player's own Roblox avatar worn in place of the bean.
-- It is looks only: the bean stays underneath, invisible, and still collides and takes the hits, so
-- the skin changes nothing in play.
--
-- The server (AvatarSkinService) builds each player's avatar once, when they join, into
-- ReplicatedStorage.AvatarSkins.<UserId>, ready to wear: no Humanoid (an AnimationController that
-- the clients' AvatarAnimator plays the walk and idle on), nothing colliding, queried or touched,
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

return AvatarSkin
