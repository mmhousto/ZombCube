--!strict
-- The store (InventoryManager / store screens): blaster colours and skins bought with banked
-- points or coins, and coin packs bought with Robux. Open with the Shop button or B.
-- The server decides every purchase; this only shows the catalogue and sends requests.

local ContextActionService = game:GetService("ContextActionService")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CoinProducts = require(ReplicatedStorage.Shared.CoinProducts)
local Cosmetics = require(ReplicatedStorage.Shared.Cosmetics)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UI = require(script.Parent.UI)
local WeaponController = require(script.Parent.WeaponController)

local player = Players.LocalPlayer
local ShopController = {}

local function ownedSet(attr: string): { [string]: boolean }
	local raw = player:GetAttribute(attr)
	if type(raw) ~= "string" then
		return {}
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok and type(decoded) == "table" then decoded else {}
end

function ShopController.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "ZombCubeShop"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5
	gui.Parent = player:WaitForChild("PlayerGui")

	local panel = UI.Frame(gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0.7, 0, 0.75, 0), Visible = false })
	UI.Corner(panel, 12)
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.MaxSize = Vector2.new(900, 620)
	sizeLimit.Parent = panel

	UI.Label(panel, { Position = UDim2.new(0, 20, 0, 12), Size = UDim2.new(0.4, 0, 0, 40), Text = "STORE", TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = UI.Accent })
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
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.new(0, 190, 0, 120)
	grid.CellPadding = UDim2.new(0, 10, 0, 10)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = list

	local tab = "Blaster"
	local refresh: () -> ()

	local function setStatus(text: string)
		status.Text = text
	end

	local function cosmeticCard(item: Cosmetics.Cosmetic, order: number)
		local owned = ownedSet(if tab == "Blaster" then "OwnedBlasters" else "OwnedSkins")[item.Id] == true
		local equipped = player:GetAttribute(tab) == item.Id
		local price = if tab == "Blaster" then item.BlasterPrice else item.SkinPrice
		local card = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(35, 38, 46), LayoutOrder = order })
		UI.Corner(card, 8)
		local swatch = UI.Frame(card, { Position = UDim2.new(0, 10, 0, 10), Size = UDim2.new(0, 40, 0, 40), BackgroundColor3 = item.Color })
		UI.Corner(swatch, 6)
		if item.Texture then
			local pattern = Instance.new("ImageLabel")
			pattern.BackgroundTransparency = 1
			pattern.Size = UDim2.fromScale(1, 1)
			pattern.Image = item.Texture
			pattern.Parent = swatch
			UI.Corner(pattern, 6)
		end
		UI.Label(card, { Position = UDim2.new(0, 58, 0, 10), Size = UDim2.new(1, -66, 0, 24), Text = item.Name, TextXAlignment = Enum.TextXAlignment.Left })
		UI.Label(card, {
			Position = UDim2.new(0, 58, 0, 34),
			Size = UDim2.new(1, -66, 0, 18),
			Text = if price == 0 then "Free" else `{price} {item.Currency}`,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = if item.Currency == "Coins" then Color3.fromRGB(255, 210, 60) else Color3.fromRGB(200, 200, 200),
		})
		local label = if equipped then "Equipped" elseif owned then "Equip" else "Buy"
		UI.Button(card, {
			Position = UDim2.new(0, 10, 1, -46),
			Size = UDim2.new(1, -20, 0, 36),
			Text = label,
			BackgroundColor3 = if equipped then Color3.fromRGB(90, 90, 90) else if owned then UI.Accent else Color3.fromRGB(255, 200, 60),
		}, function()
			if equipped then
				return
			end
			local ok, message = Remotes.Function("Store"):InvokeServer(if owned then "Equip" else "Buy", tab, item.Id)
			setStatus(message or (if ok then "Done." else "Couldn't do that."))
			task.wait(0.2)
			refresh()
		end)
	end

	local productPrices: { [number]: number } = {}
	local function coinCard(pack: CoinProducts.CoinPack, order: number)
		local card = UI.Frame(list, { BackgroundColor3 = Color3.fromRGB(35, 38, 46), LayoutOrder = order })
		UI.Corner(card, 8)
		UI.Label(card, { Position = UDim2.new(0, 10, 0, 12), Size = UDim2.new(1, -20, 0, 34), Text = pack.Name, TextColor3 = Color3.fromRGB(255, 210, 60) })
		local price = productPrices[pack.ProductId]
		UI.Button(card, {
			Position = UDim2.new(0, 10, 1, -50),
			Size = UDim2.new(1, -20, 0, 40),
			Text = if price then `R$ {price}` else "Buy",
		}, function()
			MarketplaceService:PromptProductPurchase(player, pack.ProductId)
		end)
		if not price then
			task.spawn(function()
				local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, pack.ProductId, Enum.InfoType.Product)
				if ok and info and info.PriceInRobux then
					productPrices[pack.ProductId] = info.PriceInRobux
					if tab == "Coins" then
						refresh()
					end
				end
			end)
		end
	end

	refresh = function()
		for _, child in list:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		wallet.Text = `Points: {player:GetAttribute("BankPoints") or 0}    Coins: {player:GetAttribute("Coins") or 0}`
		if tab == "Coins" then
			local any = false
			for i, pack in CoinProducts.Packs do
				if pack.ProductId ~= 0 then
					any = true
					coinCard(pack, i)
				end
			end
			if not any then
				setStatus("Coin packs aren't set up yet (see CoinProducts).")
			end
		else
			for i, item in Cosmetics.List do
				cosmeticCard(item, i)
			end
		end
	end

	local tabs = { { "Blaster", "Blasters" }, { "Skin", "Skins" }, { "Coins", "Get Coins" } }
	for i, info in tabs do
		UI.Button(panel, {
			Position = UDim2.new((i - 1) / #tabs, 20, 0, 60),
			Size = UDim2.new(1 / #tabs, -30, 0, 38),
			Text = info[2],
		}, function()
			tab = info[1]
			setStatus("")
			refresh()
		end)
	end

	local function setOpen(open: boolean)
		panel.Visible = open
		WeaponController.MenuOpen = open
		if open then
			refresh()
		end
	end

	-- Modal: while the store is open the mouse is free even in first person.
	UI.Button(panel, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 12), Size = UDim2.new(0, 40, 0, 40), Text = "X", Modal = true, BackgroundColor3 = Color3.fromRGB(220, 70, 60) }, function()
		setOpen(false)
	end)

	UI.Button(gui, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -20, 0, 50), Size = UDim2.new(0, 110, 0, 40), Text = "Shop (B)" }, function()
		setOpen(not panel.Visible)
	end)
	ContextActionService:BindAction("ZC_Shop", function(_, state)
		if state == Enum.UserInputState.Begin then
			setOpen(not panel.Visible)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.B, Enum.KeyCode.ButtonSelect)

	for _, attr in { "Coins", "BankPoints", "Blaster", "Skin", "OwnedBlasters", "OwnedSkins" } do
		player:GetAttributeChangedSignal(attr):Connect(function()
			if panel.Visible then
				refresh()
			end
		end)
	end
end

return ShopController
