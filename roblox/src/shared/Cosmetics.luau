--!strict
-- From Assets/Resources/CosmeticDatabase.asset (same order and ids), plus Diamond (Roblox only).
-- Silver is sold for coins here. Owned items are saved by id, so the order is only the shop's.
-- Index 1 here is index 0 in Unity. Each entry can be bought as a blaster colour or a skin;
-- "Points" items cost banked points, "Coins" items cost coins (bought with Robux).
-- Patterned items (stripes, camo, ...) take their uploaded texture from AssetIds.CosmeticTextures.

local AssetIds = require(script.Parent.AssetIds)

export type Cosmetic = {
	Id: string,
	Name: string,
	Currency: "Points" | "Coins",
	BlasterPrice: number,
	SkinPrice: number,
	Color: Color3,
	Texture: string?,
	-- A special finish: the Roblox material and reflectance used on the skin and on the blaster's
	-- coloured parts in place of the plain one. Metals (Unity materials with Metallic 1) use Foil or
	-- Metal; Unity's animated ForceField shader (scrolling glow, bright rim) uses Roblox's ForceField
	-- material, which shimmers in the part's colour on its own.
	Material: Enum.Material?,
	Reflectance: number?,
	Sparkle: boolean?, -- the skin glints with sparkles
}

local Cosmetics: { Cosmetic } = {
	{ Id = "default", Name = "Default", Currency = "Points", BlasterPrice = 0, SkinPrice = 0, Color = Color3.new(1, 1, 1) },
	{ Id = "green", Name = "Green", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(0.129, 1, 0) },
	{ Id = "blue", Name = "Blue", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(0, 0.427, 1) },
	{ Id = "yellow", Name = "Yellow", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(0.994, 1, 0) },
	{ Id = "pink", Name = "Pink", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(1, 0, 0.833) },
	{ Id = "legend", Name = "Legend", Currency = "Coins", BlasterPrice = 10, SkinPrice = 50, Color = Color3.new(0.502, 0, 1), Material = Enum.Material.ForceField }, -- ForceField shader in Unity
	{ Id = "osu", Name = "OSU", Currency = "Coins", BlasterPrice = 10, SkinPrice = 50, Color = Color3.new(1, 0.451, 0), Material = Enum.Material.ForceField }, -- ForceField shader in Unity
	{ Id = "ou", Name = "OU", Currency = "Coins", BlasterPrice = 10, SkinPrice = 50, Color = Color3.new(0.518, 0.0863, 0.0902), Material = Enum.Material.ForceField }, -- ForceField shader in Unity
	{ Id = "silver", Name = "Silver", Currency = "Coins", BlasterPrice = 2, SkinPrice = 20, Color = Color3.new(0.78, 0.79, 0.82), Material = Enum.Material.Metal, Reflectance = 0.05 },
	{ Id = "gold", Name = "Gold", Currency = "Coins", BlasterPrice = 20, SkinPrice = 100, Color = Color3.new(0.972, 0.708, 0.243), Material = Enum.Material.Foil, Reflectance = 0.15 }, -- Gold.mat: metallic 1, smoothness 1
	{ Id = "diamond", Name = "Diamond", Currency = "Coins", BlasterPrice = 50, SkinPrice = 250, Color = Color3.fromRGB(205, 240, 255), Material = Enum.Material.Foil, Reflectance = 0.25, Sparkle = true }, -- Roblox only
	{ Id = "red", Name = "Red", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(1, 0.08, 0.08) },
	{ Id = "orange", Name = "Orange", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(1, 0.45, 0) },
	{ Id = "lime", Name = "Lime", Currency = "Points", BlasterPrice = 750, SkinPrice = 7500, Color = Color3.new(0.55, 1, 0) },
	{ Id = "cyan", Name = "Cyan", Currency = "Points", BlasterPrice = 750, SkinPrice = 7500, Color = Color3.new(0, 0.9, 1) },
	{ Id = "purple", Name = "Purple", Currency = "Points", BlasterPrice = 750, SkinPrice = 7500, Color = Color3.new(0.55, 0.1, 1) },
	{ Id = "teal", Name = "Teal", Currency = "Points", BlasterPrice = 750, SkinPrice = 7500, Color = Color3.new(0, 0.6, 0.55) },
	{ Id = "black", Name = "Black", Currency = "Points", BlasterPrice = 750, SkinPrice = 7500, Color = Color3.new(0.04, 0.04, 0.05) },
	{ Id = "stripes_candy", Name = "Candy Stripe", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "stripes_hazard", Name = "Hazard", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "stripes_ocean", Name = "Ocean Stripe", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "stripes_tiger", Name = "Tiger", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "checker", Name = "Checker", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "polka", Name = "Polka Dot", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "neon_grid", Name = "Neon Grid", Currency = "Coins", BlasterPrice = 7, SkinPrice = 35, Color = Color3.new(1, 1, 1) },
	{ Id = "camo_woodland", Name = "Woodland Camo", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "camo_desert", Name = "Desert Camo", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "camo_urban", Name = "Urban Camo", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "camo_arctic", Name = "Arctic Camo", Currency = "Coins", BlasterPrice = 5, SkinPrice = 25, Color = Color3.new(1, 1, 1) },
	{ Id = "camo_neon", Name = "Neon Camo", Currency = "Coins", BlasterPrice = 7, SkinPrice = 35, Color = Color3.new(1, 1, 1) },
}

local byId: { [string]: Cosmetic } = {}
for _, c in Cosmetics do
	c.Texture = AssetIds.CosmeticTextures[c.Id]
	byId[c.Id] = c
end

local M = {}
M.List = Cosmetics
M.Default = "default"

function M.Get(id: string): Cosmetic?
	return byId[id]
end

return M
