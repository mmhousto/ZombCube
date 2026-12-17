--!strict
-- From Assets/Resources/CosmeticDatabase.asset (same ids), plus Roblox-only finishes (Diamond,
-- Rose Gold, Galaxy, ...). Silver is sold for coins here. The shop lists them in price order (points
-- first, then coins; see the sort below), and owned items are saved by id, so the order written here
-- doesn't matter. Each entry can be bought as a blaster colour or a skin;
-- "Points" items cost banked points, "Coins" items cost coins (bought with Robux).
-- Patterned items (stripes, camo, ...) take their uploaded texture from AssetIds.CosmeticTextures.
-- CaseOnly items (the Mythic tier, Shared/Crates) can't be bought: they only drop from cases
-- (rarely in points cases). Their prices are what they're worth, for duplicates and tools/case_report.py.
-- "Robux" items are sold as a Game Pass (GamePass) and are never in cases.

local AssetIds = require(script.Parent.AssetIds)

export type Cosmetic = {
	Id: string,
	Name: string,
	Currency: "Points" | "Coins" | "Robux", -- Robux: a Game Pass (GamePass), never in cases
	BlasterPrice: number,
	SkinPrice: number,
	Color: Color3,
	Texture: string?,
	-- A special finish: the Roblox material and reflectance used on the skin and on the blaster's
	-- coloured parts in place of the plain one. Metals (Unity materials with Metallic 1) use Foil or
	-- Metal. Energy items (Unity's ForceField shader) are handled by Assets.Finish.
	Material: Enum.Material?,
	Reflectance: number?,
	Sparkle: boolean?, -- the skin glints with sparkles
	Energy: boolean?, -- glowing, with moving noise (Unity's ForceField shader); see Assets.Finish
	Animate: ("Rainbow" | "Pulse" | "Shift")?, -- colour that cycles through the rainbow, a glow that pulses, or Colors in turn
	Colors: { Color3 }?, -- Shift: the colours it flows through, in order (at most 19)
	IconColors: { Color3 }?, -- the store swatch's gradient, when it should differ from Colors
	CaseOnly: boolean?, -- only from cases (Mythic); the shop won't sell it
	GamePass: number?, -- Robux items: the Game Pass that sells it (owning the pass is owning the item)
	ProductId: number?, -- Robux items sold before as a Developer Product: still granted if bought, no longer sold
	SkinOnly: boolean?, -- a skin with no blaster version
	Avatar: boolean?, -- the player's own Roblox avatar in place of the bean (Shared/AvatarSkin)
	Glow: boolean?, -- the skin gives off light in its colour (a PointLight that follows it)
}

local Cosmetics: { Cosmetic } = {
	{ Id = "default", Name = "Default", Currency = "Points", BlasterPrice = 0, SkinPrice = 0, Color = Color3.new(1, 1, 1) },
	{ Id = "green", Name = "Green", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(0.129, 1, 0) },
	{ Id = "blue", Name = "Blue", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(0, 0.427, 1) },
	{ Id = "yellow", Name = "Yellow", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(0.994, 1, 0) },
	{ Id = "pink", Name = "Pink", Currency = "Points", BlasterPrice = 500, SkinPrice = 5000, Color = Color3.new(1, 0, 0.833) },
	{ Id = "legend", Name = "Legend", Currency = "Coins", BlasterPrice = 10, SkinPrice = 50, Color = Color3.new(0.502, 0, 1), Energy = true }, -- ForceField shader in Unity
	{ Id = "osu", Name = "OSU", Currency = "Coins", BlasterPrice = 10, SkinPrice = 50, Color = Color3.new(1, 0.451, 0), Energy = true }, -- ForceField shader in Unity
	{ Id = "ou", Name = "OU", Currency = "Coins", BlasterPrice = 10, SkinPrice = 50, Color = Color3.new(0.518, 0.0863, 0.0902), Energy = true }, -- ForceField shader in Unity
	{ Id = "silver", Name = "Silver", Currency = "Coins", BlasterPrice = 2, SkinPrice = 20, Color = Color3.new(0.78, 0.79, 0.82), Material = Enum.Material.Metal, Reflectance = 0.05 },
	{ Id = "gold", Name = "Gold", Currency = "Coins", BlasterPrice = 20, SkinPrice = 100, Color = Color3.new(0.972, 0.708, 0.243), Material = Enum.Material.Foil, Reflectance = 0.15 }, -- Gold.mat: metallic 1, smoothness 1
	-- Roblox-only finishes, priced from Gold up to Prismatic (the dearest).
	{ Id = "rose_gold", Name = "Rose Gold", Currency = "Coins", BlasterPrice = 22, SkinPrice = 110, Color = Color3.fromRGB(240, 170, 155), Material = Enum.Material.Foil, Reflectance = 0.15 },
	{ Id = "chrome", Name = "Chrome", Currency = "Coins", BlasterPrice = 25, SkinPrice = 125, Color = Color3.fromRGB(150, 155, 165), Material = Enum.Material.SmoothPlastic, Reflectance = 0.6 }, -- a smooth mirror: reflects the sky and room, untinted
	{ Id = "obsidian", Name = "Obsidian", Currency = "Coins", BlasterPrice = 28, SkinPrice = 140, Color = Color3.fromRGB(28, 22, 36), Material = Enum.Material.Basalt, Reflectance = 0.05 }, -- rough volcanic rock
	{ Id = "frost", Name = "Frost", Currency = "Coins", BlasterPrice = 30, SkinPrice = 150, Color = Color3.fromRGB(175, 225, 255), Material = Enum.Material.Glacier, Sparkle = true },
	{ Id = "magma", Name = "Magma", Currency = "Coins", BlasterPrice = 42, SkinPrice = 210, Color = Color3.fromRGB(255, 90, 15), Energy = true },
	{ Id = "plasma", Name = "Plasma", Currency = "Coins", BlasterPrice = 44, SkinPrice = 220, Color = Color3.fromRGB(30, 220, 255), Energy = true, Animate = "Pulse" },
	{ Id = "toxic", Name = "Toxic", Currency = "Coins", BlasterPrice = 46, SkinPrice = 230, Color = Color3.fromRGB(120, 255, 30), Energy = true, Animate = "Pulse" },
	{ Id = "prismatic", Name = "Prismatic", Currency = "Coins", BlasterPrice = 100, SkinPrice = 500, Color = Color3.fromRGB(255, 80, 200), Material = Enum.Material.Foil, Reflectance = 0.1, Animate = "Rainbow", CaseOnly = true },
	-- Legendary energy in more colours, at the low end of the tier (the cooler the name, the dearer).
	{ Id = "sakura", Name = "Cosmos", Currency = "Coins", BlasterPrice = 41, SkinPrice = 205, Color = Color3.fromRGB(255, 110, 200), Energy = true }, -- pink
	{ Id = "abyss", Name = "Tidal", Currency = "Coins", BlasterPrice = 42, SkinPrice = 210, Color = Color3.fromRGB(20, 60, 255), Energy = true }, -- deep blue
	{ Id = "voltage", Name = "Voltage", Currency = "Coins", BlasterPrice = 43, SkinPrice = 215, Color = Color3.fromRGB(255, 230, 30), Energy = true, Animate = "Pulse" }, -- yellow
	{ Id = "phantom", Name = "Phantom", Currency = "Coins", BlasterPrice = 44, SkinPrice = 220, Color = Color3.fromRGB(235, 240, 255), Energy = true, Animate = "Pulse" }, -- ghostly white
	{ Id = "inferno", Name = "Inferno", Currency = "Coins", BlasterPrice = 45, SkinPrice = 225, Color = Color3.fromRGB(255, 25, 20), Energy = true, Animate = "Pulse" }, -- red
	{ Id = "galaxy", Name = "Galaxy", Currency = "Coins", BlasterPrice = 50, SkinPrice = 250, Color = Color3.fromRGB(90, 30, 230), Energy = true, Sparkle = true, Animate = "Shift", Colors = { Color3.fromRGB(90, 30, 230), Color3.fromRGB(90, 30, 230), Color3.fromRGB(90, 30, 230), Color3.fromRGB(90, 30, 230), Color3.fromRGB(40, 140, 255) } }, -- purple most of the time, a brief flow to bright blue and back (Legend stays purple)
	{ Id = "nebula", Name = "Nebula", Currency = "Coins", BlasterPrice = 100, SkinPrice = 500, Color = Color3.fromRGB(90, 30, 230), Energy = true, Sparkle = true, Animate = "Rainbow", CaseOnly = true }, -- Galaxy that cycles through the rainbow, like Prismatic
	{ Id = "diamond", Name = "Diamond", Currency = "Coins", BlasterPrice = 30, SkinPrice = 150, Color = Color3.fromRGB(205, 240, 255), Material = Enum.Material.Foil, Reflectance = 0.25, Sparkle = true }, -- Roblox only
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
	-- Robux only (a Game Pass), never in cases: the player's own Roblox avatar as their skin. Its
	-- price is set on the pass in the Creator Dashboard. ProductId: the Developer Product it was
	-- sold as first, kept so any such purchase is still granted (take that product off sale).
	{ Id = "avatar", Name = "My Avatar", Currency = "Robux", BlasterPrice = 0, SkinPrice = 0, Color = Color3.new(1, 1, 1), GamePass = 2126821218, ProductId = 3747026051, SkinOnly = true, Avatar = true },
	-- Mythic: case only.
	{ Id = "eclipse", Name = "Eclipse", Currency = "Coins", BlasterPrice = 100, SkinPrice = 500, Color = Color3.fromRGB(190, 110, 255), Material = Enum.Material.CrackedLava, Reflectance = 0, Animate = "Shift", Colors = { Color3.fromRGB(190, 110, 255), Color3.fromRGB(255, 90, 210), Color3.fromRGB(255, 225, 90), Color3.fromRGB(255, 140, 50) }, IconColors = { Color3.fromRGB(190, 110, 255), Color3.fromRGB(255, 90, 210), Color3.fromRGB(25, 15, 30), Color3.fromRGB(255, 140, 50) }, CaseOnly = true }, -- cracked lava rock (no other item uses it) in bright colours that swing violet, pink, gold, orange (the rock darkens any colour; the swatch shows its gold as near-black, as the rock makes it look)
	{ Id = "radiant", Name = "Radiant", Currency = "Coins", BlasterPrice = 100, SkinPrice = 500, Color = Color3.fromRGB(0, 230, 255), Material = Enum.Material.Neon, Reflectance = 0, Animate = "Shift", Colors = { Color3.fromRGB(0, 230, 255), Color3.fromRGB(255, 40, 220), Color3.fromRGB(255, 235, 40), Color3.fromRGB(80, 255, 80) }, Glow = true, CaseOnly = true }, -- the plain look, glowing (Neon) and lighting up what's around it, flowing cyan, magenta, yellow, lime
	{ Id = "aurora", Name = "Aurora", Currency = "Coins", BlasterPrice = 100, SkinPrice = 500, Color = Color3.fromRGB(140, 255, 210), Material = Enum.Material.ForceField, Reflectance = 0, Animate = "Shift", Colors = { Color3.fromRGB(140, 255, 210), Color3.fromRGB(130, 210, 255), Color3.fromRGB(205, 160, 255), Color3.fromRGB(255, 165, 215) }, CaseOnly = true }, -- shimmering force field (no other item uses it) in light aurora colours: the brighter the colour, the less see-through it is
}

-- Shop order: points items, then coins items, then Robux items, each cheapest first
-- (skin price, then blaster price); equal prices keep the order above.
local written: { [Cosmetic]: number } = {}
for i, c in Cosmetics do
	written[c] = i
end
table.sort(Cosmetics, function(a, b)
	if a.Currency ~= b.Currency then
		local rank = { Points = 1, Coins = 2, Robux = 3 }
		return rank[a.Currency] < rank[b.Currency]
	end
	if a.SkinPrice ~= b.SkinPrice then
		return a.SkinPrice < b.SkinPrice
	end
	if a.BlasterPrice ~= b.BlasterPrice then
		return a.BlasterPrice < b.BlasterPrice
	end
	return written[a] < written[b]
end)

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

-- The Robux item a Developer Product unlocks (sold that way before its Game Pass), or nil.
function M.ForProduct(productId: number): Cosmetic?
	for _, c in Cosmetics do
		if c.Currency == "Robux" and c.ProductId == productId and productId ~= 0 then
			return c
		end
	end
	return nil
end

return M
