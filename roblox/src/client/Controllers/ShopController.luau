--!strict
-- The store (InventoryManager / store screens): blaster colours and skins bought with banked
-- points or coins, cases (Shared/Crates) with their odds, coin packs bought with Robux and the
-- 10,000 points -> 1 coin conversion. Open with the Shop button or B.
-- The server decides every purchase; this only shows the catalogue and sends requests.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Assets = require(ReplicatedStorage.Shared.Assets)
local AvatarSkin = require(ReplicatedStorage.Shared.AvatarSkin)
local Bean = require(ReplicatedStorage.Shared.Bean)
local CoinProducts = require(ReplicatedStorage.Shared.CoinProducts)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Crates = require(ReplicatedStorage.Shared.Crates)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UI = require(script.Parent.UI)
local WeaponController = require(script.Parent.WeaponController)

local player = Players.LocalPlayer
local ShopController = {}
-- Set by Start (for GamepadMenu).
ShopController.SetOpen = function(_open: boolean) end
ShopController.IsOpen = function(): boolean
	return false
end
ShopController.Back = function() end
ShopController.CycleTab = function(_dir: number) end

local function ownedSet(attr: string): { [string]: boolean }
	local raw = player:GetAttribute(attr)
	if type(raw) ~= "string" then
		return {}
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok and type(decoded) == "table" then decoded else {}
end

-- This player's bad-luck counts for a case (DataService replicates them).
local function pityOf(crate: Crates.Crate): Crates.Pity?
	if not Crates.HasPity(crate) then
		return nil
	end
	local all = ownedSet("CratePity") :: any
	local p = all[crate.Id]
	if type(p) == "table" and type(p.SinceEpic) == "number" and type(p.SinceLegendary) == "number" then
		return { SinceEpic = p.SinceEpic, SinceLegendary = p.SinceLegendary }
	end
	return Crates.NewPity()
end

function ShopController.Start()
	local gui = Instance.new("ScreenGui")
	UI.AutoScale(gui) -- shrink to fit small screens (UI.AutoScale)
	gui.Name = "ZombCubeShop"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- y = 0 is just below Roblox's UI
	gui.DisplayOrder = 5
	gui.Parent = player:WaitForChild("PlayerGui")

	local panel = UI.Frame(gui, { Visible = false, SelectionGroup = true })
	UI.FitPanel(panel, Vector2.new(900, 620)) -- shrinks evenly to fit phones
	UI.Corner(panel, 12)

	UI.Label(panel, { Position = UDim2.new(0, 20, 0, 12), Size = UDim2.new(0.4, 0, 0, 40), Text = "STORE", TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Orange })
	local wallet = UI.Label(panel, { Position = UDim2.new(0.4, 0, 0, 16), Size = UDim2.new(0.6, -70, 0, 30), TextXAlignment = Enum.TextXAlignment.Right })
	local status = UI.Label(panel, { Position = UDim2.new(0, 20, 1, -40), Size = UDim2.new(1, -40, 0, 26), Text = "", TextColor3 = Color3.fromRGB(255, 230, 120) })

	local list = Instance.new("ScrollingFrame")
	list.Position = UDim2.new(0, 20, 0, 110)
	list.Size = UDim2.new(1, -40, 1, -160)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 8
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.new()
	list.Parent = panel
	-- A case's own screen (Cases > View), over the list: its price, bad-luck counts and the buttons
	-- to open it.
	local caseScreen = UI.Frame(panel, { Position = list.Position, Size = list.Size, BackgroundColor3 = Color3.fromRGB(35, 38, 46), Visible = false })
	UI.Corner(caseScreen, 10)
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.new(0, 190, 0, 120)
	grid.CellPadding = UDim2.new(0, 10, 0, 10)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = list
	-- Room round the cards (not on the right, by the scroll bar) so a highlighted card's outline
	-- isn't cut off at the list's edges.
	local listPad = Instance.new("UIPadding")
	listPad.PaddingTop = UDim.new(0, 6)
	listPad.PaddingLeft = UDim.new(0, 6)
	listPad.PaddingBottom = UDim.new(0, 6)
	listPad.Parent = list

	local tab = "Blaster"
	local viewing: Crates.Crate? = nil -- Cases tab: this case's screen is open
	local oddsFor: Crates.Crate? = nil -- Cases tab: showing this case's odds (from its screen)
	local convertArmed = false -- Get Coins: the convert button asks once to confirm
	local refresh: () -> ()
	local paintTabs: () -> ()
	local CARD = UDim2.new(0, 190, 0, 120)

	-- Blasters and Skins: a turning bean beside the list, in the skin and with the blaster being
	-- looked at (click an item to try it on), since in first person you never see yourself.
	-- Drag it to turn it.
	local PREVIEW_W = 230
	local preview = Instance.new("ViewportFrame")
	preview.Position = UDim2.new(1, -20 - PREVIEW_W, 0, 110)
	preview.Size = UDim2.new(0, PREVIEW_W, 1, -200)
	preview.BackgroundColor3 = Color3.fromRGB(35, 38, 46)
	preview.BorderSizePixel = 0
	preview.Ambient = Color3.fromRGB(170, 170, 170)
	preview.LightColor = Color3.new(1, 1, 1)
	preview.LightDirection = Vector3.new(-1, -1, -1)
	preview.Visible = false
	preview.Parent = panel
	UI.Corner(preview, 10)
	local previewName = UI.Label(panel, {
		Position = UDim2.new(1, -20 - PREVIEW_W, 1, -86),
		Size = UDim2.new(0, PREVIEW_W, 0, 30),
		Text = "",
		Visible = false,
	})
	local previewCamera = Instance.new("Camera")
	previewCamera.FieldOfView = 40
	previewCamera.Parent = preview
	-- A WorldModel, so an avatar (My Avatar) shows its clothes and its joints hold together.
	local previewWorld = Instance.new("WorldModel")
	previewWorld.Parent = preview
	preview.CurrentCamera = previewCamera
	local previewSkin: string? = nil -- nil: the equipped one
	local previewBlaster: string? = nil
	local previewModel: Model? = nil
	local spin = math.rad(-30)
	local dragging = false

	local function equippedIn(slot: string): Cosmetics.Cosmetic?
		local id = player:GetAttribute(slot)
		return Cosmetics.Get(if type(id) == "string" then id else Cosmetics.Default)
	end

	local function buildPreview()
		if previewModel then
			previewModel:Destroy()
		end
		local model = Instance.new("Model")
		for _, p in Bean.Body(CFrame.new()) do
			p.Anchored = true
			p.Parent = model
		end
		local skin = if previewSkin then Cosmetics.Get(previewSkin) else equippedIn("Skin")
		Bean.Dress(model, skin, AvatarSkin.Template(player.UserId), CFrame.new())
		local blaster = if previewBlaster then Cosmetics.Get(previewBlaster) else equippedIn("Blaster")
		local weapon = player:GetAttribute("Weapon")
		local gun = Assets.Blaster(if type(weapon) == "string" then weapon else "Pistol", blaster and blaster.Color, blaster and blaster.Texture, blaster)
		if gun then
			gun:PivotTo(Bean.Grip)
			gun.Parent = model
		end
		model.WorldPivot = CFrame.new()
		-- Back the camera off until the bean and the blaster's whole swing fit the frame.
		local box, size = model:GetBoundingBox()
		local rx = math.abs(box.X) + size.X / 2
		local rz = math.abs(box.Z) + size.Z / 2
		local reach = math.sqrt(rx * rx + rz * rz)
		local frame = preview.AbsoluteSize
		local aspect = if frame.X > 0 and frame.Y > 0 then frame.X / frame.Y else 230 / 420
		local tanV = math.tan(math.rad(previewCamera.FieldOfView / 2))
		local distance = math.max((Bean.HEIGHT / 2 + 0.4) / tanV, reach / (tanV * aspect)) + reach * 0.5
		previewCamera.CFrame = CFrame.lookAt(Vector3.new(0, distance * 0.07, distance), Vector3.zero)
		model:PivotTo(CFrame.Angles(0, spin, 0))
		model.Parent = previewWorld
		previewModel = model
		local trying = if tab == "Skin" then previewSkin else previewBlaster
		local item = trying and Cosmetics.Get(trying)
		previewName.Text = if item then `Trying on: {item.Name}` else "Click an item to try it on"
		if skin and skin.Avatar and not AvatarSkin.Template(player.UserId) then
			previewName.Text = "Loading your avatar..."
		end
	end

	RunService.RenderStepped:Connect(function(dt)
		local model = previewModel
		if model and preview.Visible and panel.Visible then
			if not dragging then
				spin += dt * 0.6
			end
			model:PivotTo(CFrame.Angles(0, spin, 0))
		end
	end)
	preview.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			spin += input.Delta.X * 0.015
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	local function setStatus(text: string)
		status.Text = text
	end

	-- A cosmetic's colour square (with its pattern), outlined in a tier colour if given.
	local function swatchOf(parent: Instance, item: Cosmetics.Cosmetic, props: { [string]: any }, outline: Color3?): Frame
		props.BackgroundColor3 = item.Color
		local swatch = UI.Frame(parent, props)
		UI.Corner(swatch, 6)
		if item.Texture then
			local pattern = Instance.new("ImageLabel")
			pattern.BackgroundTransparency = 1
			pattern.Size = UDim2.fromScale(1, 1)
			pattern.Image = item.Texture
			pattern.Parent = swatch
			UI.Corner(pattern, 6)
		end
		-- Items that change colour show their colours across the swatch: Shift items their own,
		-- Rainbow items the rainbow (Nebula's deeper, like its galaxy glow).
		local colors = item.IconColors or item.Colors
		if item.Animate == "Rainbow" then
			colors = {}
			local value = if item.Energy then 0.8 else 1
			for i = 0, 6 do
				table.insert(colors, Color3.fromHSV(i / 7, 0.75, value))
			end
		end
		if colors and #colors > 1 then
			local keys = {}
			for i, c in colors do
				table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (#colors - 1), c))
			end
			swatch.BackgroundColor3 = Color3.new(1, 1, 1)
			local gradient = Instance.new("UIGradient")
			gradient.Color = ColorSequence.new(keys)
			gradient.Rotation = 45
			gradient.Parent = swatch
		end
		if outline then
			local stroke = Instance.new("UIStroke")
			stroke.Color = outline
			stroke.Thickness = 3
			stroke.Parent = swatch
		end
		return swatch
	end

	local productPrices: { [number]: number } = {}
	local passPrices: { [number]: number } = {}
	local function fetchPrice(productId: number, pass: boolean?)
		task.spawn(function()
			local kind = if pass then Enum.InfoType.GamePass else Enum.InfoType.Product
			local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, productId, kind)
			if ok and info and info.PriceInRobux then
				if pass then
					passPrices[productId] = info.PriceInRobux
				else
					productPrices[productId] = info.PriceInRobux
				end
				if tab == "Coins" or tab == "Cases" or tab == "Skin" then
					refresh()
				end
			end
		end)
	end

	local function cosmeticCard(item: Cosmetics.Cosmetic, order: number)
		local owned = ownedSet(if tab == "Blaster" then "OwnedBlasters" else "OwnedSkins")[item.Id] == true
		local equipped = player:GetAttribute(tab) == item.Id
		local price = if tab == "Blaster" then item.BlasterPrice else item.SkinPrice
		local card = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(35, 38, 46), LayoutOrder = order })
		UI.Corner(card, 8)
		local swatch = swatchOf(card, item, { Position = UDim2.new(0, 10, 0, 10), Size = UDim2.new(0, 40, 0, 40) })
		if item.Avatar then
			-- My Avatar: the player's own headshot.
			local face = Instance.new("ImageLabel")
			face.BackgroundTransparency = 1
			face.Size = UDim2.fromScale(1, 1)
			face.Image = `rbxthumb://type=AvatarHeadShot&id={player.UserId}&w=150&h=150`
			face.Parent = swatch
			UI.Corner(face, 6)
		end
		local robuxPrice = if item.Currency == "Robux" and item.GamePass then passPrices[item.GamePass] else nil
		if item.Currency == "Robux" and item.GamePass and not robuxPrice then
			fetchPrice(item.GamePass, true)
		end
		UI.Label(card, { Position = UDim2.new(0, 58, 0, 10), Size = UDim2.new(1, -66, 0, 24), Text = item.Name, TextXAlignment = Enum.TextXAlignment.Left })
		UI.Label(card, {
			Position = UDim2.new(0, 58, 0, 34),
			Size = UDim2.new(1, -66, 0, 18),
			Text = if item.CaseOnly then "Mythic: cases only" elseif item.Currency == "Robux" then (if robuxPrice then `R$ {robuxPrice}` else "Robux") elseif price == 0 then "Free" else `{price} {item.Currency}`,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = if item.CaseOnly then Crates.TierColor.Mythic elseif item.Currency == "Robux" then UI.Orange elseif item.Currency == "Coins" then Color3.fromRGB(255, 210, 60) else Color3.fromRGB(200, 200, 200),
		})
		-- Clicking the item (not its button) tries it on the preview bean; again, takes it off.
		local trying = (if tab == "Skin" then previewSkin else previewBlaster) == item.Id
		if trying then
			local stroke = Instance.new("UIStroke")
			stroke.Color = UI.Orange
			stroke.Thickness = 3
			stroke.Parent = card
		end
		local tryOn = Instance.new("TextButton")
		tryOn.BackgroundTransparency = 1
		tryOn.Text = ""
		tryOn.Size = UDim2.new(1, 0, 1, -50)
		tryOn.Name = "TryOn"
		tryOn.Parent = card
		tryOn.Activated:Connect(function()
			local id = if trying then nil else item.Id
			if tab == "Skin" then
				previewSkin = id
			else
				previewBlaster = id
			end
			refresh()
		end)
		local label = if equipped then "Equipped" elseif owned then "Equip" elseif item.CaseOnly then "See cases" else "Buy"
		UI.Button(card, {
			Position = UDim2.new(0, 10, 1, -46),
			Size = UDim2.new(1, -20, 0, 36),
			Text = label,
			-- Buy: green; Equip: orange; Equipped: cyan
			BackgroundColor3 = if equipped then UI.Cyan elseif owned then UI.Orange else UI.Accent,
			Name = "Action",
		}, function()
			if equipped then
				return
			end
			if item.CaseOnly and not owned then
				tab = "Cases"
				viewing = nil
				oddsFor = nil
				paintTabs()
				setStatus("Mythic items drop from cases (rarest in Points cases).")
				refresh()
				return
			end
			local ok, message = Remotes.Function("Store"):InvokeServer(if owned then "Equip" else "Buy", tab, item.Id)
			setStatus(message or (if ok then "Done." else "Couldn't do that."))
			task.wait(0.2)
			refresh()
		end)
	end

	-- Get Coins: InventoryManager's "convert 10,000 points into 1 coin", with its confirm step.
	local function convertCard(order: number)
		local card = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(35, 38, 46), LayoutOrder = order })
		UI.Corner(card, 8)
		UI.Label(card, { Position = UDim2.new(0, 10, 0, 8), Size = UDim2.new(1, -20, 0, 28), Text = "1 Coin", TextColor3 = Color3.fromRGB(255, 210, 60) })
		UI.Label(card, { Position = UDim2.new(0, 10, 0, 38), Size = UDim2.new(1, -20, 0, 18), Text = "for 10,000 Points", TextColor3 = Color3.fromRGB(200, 200, 200) })
		UI.Button(card, {
			Position = UDim2.new(0, 10, 1, -50),
			Size = UDim2.new(1, -20, 0, 40),
			Text = if convertArmed then "Confirm?" else "Convert",
			BackgroundColor3 = if convertArmed then UI.Cyan else UI.Orange,
		}, function()
			if (player:GetAttribute("BankPoints") or 0) < Crates.PointsPerCoin then
				convertArmed = false
				setStatus("Not enough points.")
				refresh()
				return
			end
			if not convertArmed then
				convertArmed = true
				setStatus("Convert 10,000 Points into 1 Coin?")
				refresh()
				return
			end
			convertArmed = false
			local ok, message = Remotes.Function("Store"):InvokeServer("Convert")
			setStatus(message or (if ok then "Done." else "Couldn't do that."))
			refresh()
		end)
	end

	-- The free daily case: ready if it wasn't opened on today's date (UTC, by the server's clock).
	local function freeReady(): boolean
		local last = player:GetAttribute("LastFreeCase")
		return type(last) == "number" and last < Crates.Day(workspace:GetServerTimeNow())
	end

	local function paidAllowed(): boolean
		return player:GetAttribute("PaidCratesAllowed") == true
	end

	local function caseCard(crate: Crates.Crate, order: number)
		local card = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(35, 38, 46), LayoutOrder = order })
		UI.Corner(card, 8)
		UI.Label(card, { Position = UDim2.new(0, 10, 0, 8), Size = UDim2.new(1, -20, 0, 26), Text = crate.Name, TextColor3 = UI.Orange })
		local priceText
		if crate.Currency == "Points" then
			priceText = `{crate.Price} Points`
		else
			local price = productPrices[crate.ProductId]
			if not price then
				fetchPrice(crate.ProductId)
			end
			priceText = `R$ {price or crate.SuggestedRobux or "?"}`
		end
		UI.Label(card, { Position = UDim2.new(0, 10, 0, 36), Size = UDim2.new(1, -20, 0, 18), Text = priceText, TextColor3 = if crate.Currency == "Robux" then UI.Orange else Color3.fromRGB(200, 200, 200) })
		UI.Button(card, {
			Position = UDim2.new(0, 10, 1, -46),
			Size = UDim2.new(1, -20, 0, 36),
			Text = "View",
			BackgroundColor3 = UI.Orange,
		}, function()
			viewing = crate
			oddsFor = nil
			setStatus("")
			refresh()
		end)
		if crate.Id == Crates.DailyFree and freeReady() then
			UI.Label(card, { Position = UDim2.new(0, 10, 0, 56), Size = UDim2.new(1, -20, 0, 18), Text = "FREE today!", TextColor3 = UI.Cyan })
		end
	end

	-- Every drop of this player's next open of a case and its exact chance, shown before buying
	-- (paid random items policy): items they own can't drop until they own the whole tier, and
	-- bad-luck protection can lift the next open to Epic or better.
	local function oddsView(crate: Crates.Crate)
		local header = UI.Frame(list, { BackgroundTransparency = 1, LayoutOrder = 0 })
		UI.Button(header, { Position = UDim2.new(0, 0, 0, 8), Size = UDim2.new(0, 90, 0, 36), Text = "Back" }, function()
			oddsFor = nil -- back to the case's screen
			refresh()
		end)
		UI.Label(header, { Position = UDim2.new(0, 100, 0, 8), Size = UDim2.new(1, -100, 0, 36), Text = `{crate.Name} odds`, TextXAlignment = Enum.TextXAlignment.Left })
		local owned = ownedSet(if crate.Slot == "Blaster" then "OwnedBlasters" else "OwnedSkins")
		local pity = pityOf(crate)
		-- The rules, in cells after the header, before the drops.
		local function info(order: number, text: string, color: Color3?)
			local cell = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(28, 30, 36), LayoutOrder = order })
			UI.Corner(cell, 8)
			UI.Label(cell, { Position = UDim2.new(0, 8, 0, 4), Size = UDim2.new(1, -16, 1, -8), Text = text, TextWrapped = true, TextColor3 = color or Color3.fromRGB(220, 220, 220) })
		end
		info(1, "No repeats until you own a whole tier")
		if pity then
			local epicIn = math.max(1, Crates.Pity.EpicAt - pity.SinceEpic)
			local legendIn = math.max(1, Crates.Pity.LegendaryAt - pity.SinceLegendary)
			info(2, `Epic or better guaranteed within {epicIn} open{if epicIn == 1 then "" else "s"}`, Crates.TierColor.Epic)
			info(3, `Legendary or better guaranteed within {legendIn} open{if legendIn == 1 then "" else "s"}`, Crates.TierColor.Legendary)
		end
		for i, drop in Crates.Odds(crate, owned, pity) do
			local row = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(35, 38, 46), LayoutOrder = 10 + i })
			UI.Corner(row, 8)
			swatchOf(row, drop.Item, { Position = UDim2.new(0, 8, 0.5, -16), Size = UDim2.new(0, 32, 0, 32) }, Crates.TierColor[drop.Tier])
			UI.Label(row, { Position = UDim2.new(0, 48, 0, 6), Size = UDim2.new(1, -54, 0, 20), Text = drop.Item.Name, TextXAlignment = Enum.TextXAlignment.Left })
			UI.Label(row, {
				Position = UDim2.new(0, 48, 0, 28),
				Size = UDim2.new(1, -54, 0, 16),
				Text = if drop.Owned then `{drop.Tier}  Owned` else `{drop.Tier}  {Crates.FormatChance(drop.Chance)}`,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Crates.TierColor[drop.Tier],
			})
		end
		local dupe = if crate.Currency == "Robux" then `{crate.MaxRefundCoins or "?"} coins` else `{Crates.MaxPointsRefund(crate)} points`
		setStatus(`Your odds for the next open. Duplicates give up to {dupe}.`)
	end

	-- "30000" -> "30,000".
	local function commas(n: number): string
		local str = tostring(math.floor(n))
		local out = string.reverse((string.gsub(string.reverse(str), "(%d%d%d)", "%1,")))
		return (string.gsub(out, "^,", ""))
	end

	local function robuxPrice(productId: number, suggested: number?): string
		local price = productPrices[productId]
		if not price then
			fetchPrice(productId)
		end
		return `R$ {commas(price or suggested or 0)}`
	end

	-- A case's screen: what it costs, this player's bad-luck counts and tier odds for the next open,
	-- and Open (one, a bundle, or the free daily one), Odds and Close.
	local function caseView(crate: Crates.Crate)
		local pity = pityOf(crate)
		local grey = Color3.fromRGB(200, 200, 200)
		UI.Label(caseScreen, { Position = UDim2.new(0, 20, 0, 14), Size = UDim2.new(1, -40, 0, 44), Text = crate.Name, TextColor3 = UI.Orange })
		local priceText = if crate.Currency == "Points" then `{commas(crate.Price)} Points` else robuxPrice(crate.ProductId, crate.SuggestedRobux)
		UI.Label(caseScreen, { Position = UDim2.new(0, 20, 0, 60), Size = UDim2.new(1, -40, 0, 24), Text = `{crate.Slot}s  |  {priceText} each`, TextColor3 = grey })

		-- Tier chances of the next open (bad-luck protection included).
		local weights, total = Crates.TierWeights(crate, pity)
		local parts = {}
		for _, t in Crates.Tiers do
			if Crates.BaseWeights(crate)[t] > 0 then
				table.insert(parts, `{t} {Crates.FormatChance(weights[t] / total)}`)
			end
		end
		UI.Label(caseScreen, { Position = UDim2.new(0, 20, 0, 96), Size = UDim2.new(1, -40, 0, 22), Text = "Next open: " .. table.concat(parts, "   "), TextColor3 = Color3.fromRGB(230, 230, 230) })

		-- Bad-luck protection, or what a points case has instead.
		local y = 136
		local function line(text: string, color: Color3)
			UI.Label(caseScreen, { Position = UDim2.new(0, 20, 0, y), Size = UDim2.new(1, -40, 0, 30), Text = text, TextColor3 = color })
			y += 38
		end
		if pity then
			local epicIn = math.max(1, Crates.Pity.EpicAt - pity.SinceEpic)
			local legendIn = math.max(1, Crates.Pity.LegendaryAt - pity.SinceLegendary)
			line(`Epic or better guaranteed within {epicIn} open{if epicIn == 1 then "" else "s"}`, Crates.TierColor.Epic)
			line(`Legendary or better guaranteed within {legendIn} open{if legendIn == 1 then "" else "s"}`, Crates.TierColor.Legendary)
		else
			line("Points cases have no bad-luck protection", grey)
		end
		line("No repeats until you own a whole tier", grey)

		-- The buttons, along the bottom.
		local buttons: { { text: string, color: Color3, action: () -> () } } = {}
		local function invoke(action: string)
			local ok, message = Remotes.Function("Crate"):InvokeServer(action, crate.Id)
			if not ok then
				setStatus(message or "Couldn't do that.")
			end
		end
		if crate.Id == Crates.DailyFree then
			if freeReady() then
				table.insert(buttons, { text = "Open FREE", color = UI.Cyan, action = function()
					invoke("Free")
				end })
			else
				local now = workspace:GetServerTimeNow()
				local left = (Crates.Day(now) + 1) * 86400 - now
				line(`Next free case in {math.floor(left / 3600)}h {math.floor(left % 3600 / 60)}m`, UI.Cyan)
			end
		end
		table.insert(buttons, { text = `Open  {priceText}`, color = UI.Orange, action = function()
			invoke(if crate.Currency == "Points" then "Open" else "Buy")
		end })
		local bundle = crate.Bundle
		if bundle and bundle.ProductId ~= 0 then
			table.insert(buttons, { text = `Open {bundle.Count}  {robuxPrice(bundle.ProductId, bundle.SuggestedRobux)}`, color = UI.Orange, action = function()
				invoke("BuyBundle")
			end })
			line(`{bundle.Count} for the price of {bundle.PaysFor}, with at least one Epic or better`, Crates.TierColor.Epic)
		end
		table.insert(buttons, { text = "Odds", color = UI.Accent, action = function()
			oddsFor = crate
			refresh()
		end })
		table.insert(buttons, { text = "Close", color = Color3.fromRGB(90, 90, 100), action = function()
			viewing = nil
			setStatus("")
			refresh()
		end })
		local n = #buttons
		for i, b in buttons do
			UI.Button(caseScreen, {
				Position = UDim2.new((i - 1) / n, if i == 1 then 20 else 8, 1, -70),
				Size = UDim2.new(1 / n, if i == 1 or i == n then -28 else -16, 0, 52),
				Text = b.text,
				BackgroundColor3 = b.color,
			}, b.action)
		end
	end

	local function coinCard(pack: CoinProducts.CoinPack, order: number)
		local card = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(35, 38, 46), LayoutOrder = order })
		UI.Corner(card, 8)
		UI.Label(card, { Position = UDim2.new(0, 10, 0, 12), Size = UDim2.new(1, -20, 0, 34), Text = pack.Name, TextColor3 = Color3.fromRGB(255, 210, 60) })
		local price = productPrices[pack.ProductId]
		UI.Button(card, {
			Position = UDim2.new(0, 10, 1, -50),
			Size = UDim2.new(1, -20, 0, 40),
			Text = if price then `R$ {price}` else "Buy",
			BackgroundColor3 = UI.Orange,
		}, function()
			MarketplaceService:PromptProductPurchase(player, pack.ProductId)
		end)
		if not price then
			fetchPrice(pack.ProductId)
		end
	end

	refresh = function()
		for _, child in list:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		for _, child in caseScreen:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		caseScreen.Visible = tab == "Cases" and viewing ~= nil and oddsFor == nil
		local showPreview = tab == "Blaster" or tab == "Skin"
		preview.Visible = showPreview
		previewName.Visible = showPreview
		list.Size = if showPreview then UDim2.new(1, -60 - PREVIEW_W, 1, -160) else UDim2.new(1, -40, 1, -160)
		if showPreview then
			buildPreview()
		end
		list.Visible = not caseScreen.Visible
		wallet.Text = `Points: {player:GetAttribute("BankPoints") or 0}    Coins: {player:GetAttribute("Coins") or 0}`
		grid.CellSize = if tab == "Cases" and oddsFor then UDim2.new(0, 190, 0, 52) else CARD
		if tab == "Coins" then
			convertCard(0)
			for i, pack in CoinProducts.Packs do
				if pack.ProductId ~= 0 then
					coinCard(pack, i)
				end
			end
		elseif tab == "Cases" then
			local crate = oddsFor
			if crate then
				oddsView(crate)
			elseif viewing then
				caseView(viewing)
			else
				local hidden = false
				for i, c in Crates.List do
					local shown = c.Currency == "Points" or (c.ProductId ~= 0 and paidAllowed())
					if shown then
						caseCard(c, i)
					elseif c.ProductId ~= 0 then
						hidden = true -- paid random items restricted for this player
					end
				end
				if hidden then
					setStatus("Robux cases aren't available for your account. Points cases are!")
				end
			end
		else
			local owned = ownedSet(if tab == "Blaster" then "OwnedBlasters" else "OwnedSkins")
			for i, item in Cosmetics.List do
				-- Skin-only items aren't blasters; a Robux item not set up yet stays hidden.
				local hidden = (tab == "Blaster" and item.SkinOnly == true)
					or (item.Currency == "Robux" and (item.GamePass or 0) == 0 and not owned[item.Id])
				if not hidden then
					cosmeticCard(item, i)
				end
			end
		end
	end

	-- After a rebuild (see the start of refresh): the same card's button, else the first one.
	local baseRefresh = refresh
	refresh = function()
		local selected = GuiService.SelectedObject
		local keepOrder: number? = nil
		local keepName: string? = nil
		if selected and selected.Parent and selected.Parent.Parent == list then
			keepOrder = (selected.Parent :: GuiObject).LayoutOrder
			keepName = selected.Name
		end
		baseRefresh()
		if not panel.Visible then
			return
		end
		local preferred: GuiObject? = nil
		if keepOrder and keepName then
			for _, card in list:GetChildren() do
				if card:IsA("GuiObject") and card.LayoutOrder == keepOrder then
					preferred = card:FindFirstChild(keepName) :: GuiObject?
				end
			end
		end
		-- Lost (its button was rebuilt): into the list or the case's screen, not back up to the tabs.
		if GuiService.SelectedObject == nil or preferred then
			UI.Focus(if caseScreen.Visible then caseScreen else list, preferred)
		end
		UI.Focus(panel)
	end

	local tabs = { { "Blaster", "Blasters" }, { "Skin", "Skins" }, { "Cases", "Cases" }, { "Coins", "Get Coins" } }
	local tabButtons: { [string]: TextButton } = {}
	paintTabs = function()
		for id, b in tabButtons do
			UI.Select(b, id == tab)
		end
	end
	local function selectTab(id: string)
		tab = id
		viewing = nil
		oddsFor = nil
		convertArmed = false
		paintTabs()
		setStatus("")
		refresh()
	end
	for i, info in tabs do
		tabButtons[info[1]] = UI.Button(panel, {
			Position = UDim2.new((i - 1) / #tabs, 20, 0, 60),
			Size = UDim2.new(1 / #tabs, -30, 0, 38),
			Text = info[2],
		}, function()
			selectTab(info[1])
		end)
	end
	-- LB / RB on a gamepad: the previous / next tab (wrapping round). A highlighted tab button
	-- moves along with it.
	ShopController.CycleTab = function(dir: number)
		local index = 1
		for i, info in tabs do
			if info[1] == tab then
				index = i
			end
		end
		local nextId = tabs[(index - 1 + dir) % #tabs + 1][1]
		local onTab = false
		for _, b in tabButtons do
			if GuiService.SelectedObject == b then
				onTab = true
			end
		end
		selectTab(nextId)
		if onTab then
			GuiService.SelectedObject = tabButtons[nextId]
		end
	end

	local function setOpen(open: boolean)
		panel.Visible = open
		WeaponController.MenuOpen = open
		if open then
			refresh()
		else
			previewSkin = nil -- tried-on items go back to the equipped ones
			previewBlaster = nil
			UI.Unfocus(panel)
		end
	end

	-- Modal: while the store is open the mouse is free even in first person.
	UI.Button(panel, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 12), Size = UDim2.new(0, 40, 0, 40), Text = "X", Modal = true, Name = "Close" }, function()
		setOpen(false)
	end)
	paintTabs()

	ShopController.SetOpen = setOpen
	UI.RegisterMenu(panel)
	ShopController.IsOpen = function(): boolean
		return panel.Visible
	end
	-- B on a gamepad: odds -> the case's screen -> the cases -> closed.
	ShopController.Back = function()
		if oddsFor then
			oddsFor = nil
		elseif viewing then
			viewing = nil
		else
			setOpen(false)
			return
		end
		refresh()
	end

	UI.MenuButton(gui, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -20, 0, 4), Size = UDim2.new(0, 110, 0, 40), Text = "Shop (B)" }, function()
		setOpen(not panel.Visible)
	end)
	ContextActionService:BindAction("ZC_Shop", function(_, state)
		if state == Enum.UserInputState.Begin then
			setOpen(not panel.Visible)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.B) -- gamepad: the View button's menu (GamepadMenu)

	-- The reveal: a strip of drops spins past and stops on what the server rolled.
	local revealing = false
	local function reveal(result: any)
		if type(result) ~= "table" then
			return
		end
		local item = Cosmetics.Get(result.Id)
		if not item or revealing then
			if item then
				setStatus(`Got {item.Name}!`)
			end
			return
		end
		revealing = true
		local tier = result.Tier
		local overlay = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 620, 0, 300), ZIndex = 10 })
		UI.Corner(overlay, 12)
		local title = UI.Label(overlay, { Position = UDim2.new(0, 20, 0, 12), Size = UDim2.new(1, -40, 0, 36), Text = "Opening...", ZIndex = 11 })
		local window = UI.Frame(overlay, { Position = UDim2.new(0, 20, 0, 60), Size = UDim2.new(1, -40, 0, 120), BackgroundColor3 = Color3.fromRGB(35, 38, 46), ClipsDescendants = true, ZIndex = 11 })
		UI.Corner(window, 8)
		local STEP, COUNT, WIN = 110, 40, 30 -- cell width, cells, the result's index
		local strip = UI.Frame(window, { BackgroundTransparency = 1, Size = UDim2.new(0, STEP * COUNT, 1, 0), ZIndex = 11 })
		local opened = Crates.Get(result.Crate)
		local odds = if opened then Crates.Odds(opened) else {}
		local rng = Random.new()
		for i = 1, COUNT do
			local drop: Cosmetics.Cosmetic = item
			local dropTier = tier
			if i ~= WIN then
				local r, pick = rng:NextNumber(), odds[#odds] or { Item = item, Tier = tier, Chance = 1, Owned = false }
				for _, d in odds do
					r -= d.Chance
					if r <= 0 then
						pick = d
						break
					end
				end
				drop, dropTier = pick.Item, pick.Tier
			end
			local s = swatchOf(strip, drop, { Position = UDim2.new(0, (i - 1) * STEP + 15, 0.5, -40), Size = UDim2.new(0, 80, 0, 80), ZIndex = 12 }, Crates.TierColor[dropTier])
			for _, d in s:GetDescendants() do
				if d:IsA("GuiObject") then
					d.ZIndex = 13
				end
			end
		end
		local marker = UI.Frame(window, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 0), Size = UDim2.new(0, 4, 1, 0), BackgroundColor3 = Color3.new(1, 1, 1), ZIndex = 14 })
		marker.BorderSizePixel = 0
		-- Lands the result's cell under the marker, a little off-centre so it doesn't look staged.
		local jitter = rng:NextNumber(-35, 35)
		local target = UDim2.new(0.5, -((WIN - 1) * STEP + STEP / 2 + jitter), 0, 0)
		local tween = TweenService:Create(strip, TweenInfo.new(4.5, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = target })
		tween:Play()
		tween.Completed:Wait()
		local slotName = if result.Slot == "Blaster" then "Blaster" else "Skin"
		title.Text = `{tier}: {item.Name} {slotName}!`
		title.TextColor3 = Crates.TierColor[tier] or Color3.new(1, 1, 1)
		if result.Duplicate then
			UI.Label(overlay, { Position = UDim2.new(0, 20, 0, 190), Size = UDim2.new(1, -40, 0, 28), Text = `Duplicate: +{result.Refund} {result.RefundCurrency}`, ZIndex = 11 })
		else
			UI.Label(overlay, { Position = UDim2.new(0, 20, 0, 190), Size = UDim2.new(1, -40, 0, 28), Text = "New! Equip it from the store.", ZIndex = 11 })
		end
		local nice = UI.Button(overlay, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -14), Size = UDim2.new(0, 160, 0, 44), Text = "Nice!", ZIndex = 11 }, function()
			overlay:Destroy()
			revealing = false
			UI.Focus(panel)
		end)
		UI.Focus(overlay, nice)
	end
	-- A bundle's results at once: every drop in a grid, the best first, and what duplicates gave.
	local TIER_RANK: { [string]: number } = {}
	for i, t in Crates.Tiers do
		TIER_RANK[t] = i
	end
	local function revealMany(results: { any })
		if revealing then
			setStatus(`Opened {#results} cases!`)
			return
		end
		revealing = true
		local shown = table.clone(results)
		table.sort(shown, function(a, b)
			return (TIER_RANK[a.Tier] or 0) > (TIER_RANK[b.Tier] or 0)
		end)
		local overlay = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 640, 0, 400), ZIndex = 10 })
		UI.Corner(overlay, 12)
		UI.FitPanel(overlay, Vector2.new(640, 400))
		local best = shown[1]
		UI.Label(overlay, { Position = UDim2.new(0, 20, 0, 12), Size = UDim2.new(1, -40, 0, 36), Text = `{#results} cases opened! Best: {best and best.Tier or "?"}`, TextColor3 = best and Crates.TierColor[best.Tier] or Color3.new(1, 1, 1), ZIndex = 11 })
		local refunds: { [string]: number } = {}
		for i, r in shown do
			local item = Cosmetics.Get(r.Id)
			local col, row = (i - 1) % 5, (i - 1) // 5
			local cell = UI.Frame(overlay, { Position = UDim2.new(0, 20 + col * 122, 0, 60 + row * 130), Size = UDim2.new(0, 112, 0, 120), BackgroundColor3 = Color3.fromRGB(35, 38, 46), ZIndex = 11 })
			UI.Corner(cell, 8)
			if item then
				local sw = swatchOf(cell, item, { Position = UDim2.new(0.5, -30, 0, 8), Size = UDim2.new(0, 60, 0, 60), ZIndex = 12 }, Crates.TierColor[r.Tier])
				for _, d in sw:GetDescendants() do
					if d:IsA("GuiObject") then
						d.ZIndex = 13
					end
				end
			end
			UI.Label(cell, { Position = UDim2.new(0, 4, 0, 72), Size = UDim2.new(1, -8, 0, 20), Text = if item then item.Name else r.Id, ZIndex = 12 })
			UI.Label(cell, { Position = UDim2.new(0, 4, 0, 94), Size = UDim2.new(1, -8, 0, 18), Text = if r.Duplicate then `+{r.Refund} {r.RefundCurrency}` else r.Tier, TextColor3 = Crates.TierColor[r.Tier], ZIndex = 12 })
			if r.Duplicate then
				refunds[r.RefundCurrency] = (refunds[r.RefundCurrency] or 0) + r.Refund
			end
		end
		local notes = {}
		for currency, amount in refunds do
			table.insert(notes, `+{amount} {currency}`)
		end
		UI.Label(overlay, { Position = UDim2.new(0, 20, 1, -86), Size = UDim2.new(1, -40, 0, 22), Text = if #notes > 0 then "Duplicates: " .. table.concat(notes, ", ") else "All new! Equip them from the store.", ZIndex = 11 })
		local nice = UI.Button(overlay, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -12), Size = UDim2.new(0, 160, 0, 44), Text = "Nice!", ZIndex = 11 }, function()
			overlay:Destroy()
			revealing = false
			UI.Focus(panel)
		end)
		UI.Focus(overlay, nice)
	end

	Remotes.Event("CrateOpened").OnClientEvent:Connect(function(results)
		if type(results) ~= "table" then
			return
		end
		if #results == 1 then
			task.spawn(reveal, results[1])
		elseif #results > 1 then
			task.spawn(revealMany, results)
		end
	end)

	-- The player's avatar (for My Avatar) arrives a little after they join: show it once it's there.
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild(AvatarSkin.Folder)
		folder.ChildAdded:Connect(function(child)
			if child.Name == tostring(player.UserId) and panel.Visible then
				refresh()
			end
		end)
	end)

	for _, attr in { "Coins", "BankPoints", "Blaster", "Skin", "OwnedBlasters", "OwnedSkins", "PaidCratesAllowed", "CratePity", "LastFreeCase" } do
		player:GetAttributeChangedSignal(attr):Connect(function()
			if panel.Visible then
				refresh()
			end
		end)
	end
end

return ShopController
