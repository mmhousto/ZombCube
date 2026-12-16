--!strict
-- Name tags: each other player's name and a health bar above their bean, seen through walls
-- (co-op: where your teammates are and who needs a health pack). Downed players say DOWN.
-- Roblox's own name and health display is off (Server/Services/BeanCharacter).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local UI = require(script.Parent.UI)

local player = Players.LocalPlayer
local NameplateController = {}

local ABOVE_HEAD = 2.4 -- studs above the bean's Head part (which is at eye height)
local MAX_DISTANCE = 200

local GREEN = Color3.fromRGB(110, 220, 90)
local YELLOW = Color3.fromRGB(240, 200, 60)
local RED = Color3.fromRGB(230, 60, 50)

type Plate = { Gui: BillboardGui, Name: TextLabel, Fill: Frame, Humanoid: Humanoid, Owner: Player }

function NameplateController.Start()
	local plates: { [Model]: Plate } = {}

	local function attach(owner: Player, char: Model)
		local head = char:WaitForChild("Head", 10) :: BasePart?
		local hum = char:WaitForChild("Humanoid", 10) :: Humanoid?
		if not head or not hum or char.Parent == nil then
			return
		end
		local gui = Instance.new("BillboardGui")
		gui.Name = "ZombCubeNameplate"
		gui.Adornee = head
		gui.Size = UDim2.fromOffset(160, 40)
		gui.StudsOffset = Vector3.new(0, ABOVE_HEAD, 0)
		gui.AlwaysOnTop = true
		gui.MaxDistance = MAX_DISTANCE
		gui.ResetOnSpawn = false
		local name = UI.Label(gui, { Size = UDim2.new(1, 0, 0, 24), Text = owner.DisplayName })
		local bar = UI.Frame(gui, { Position = UDim2.new(0.1, 0, 0, 28), Size = UDim2.new(0.8, 0, 0, 8), BackgroundColor3 = Color3.fromRGB(30, 30, 30) })
		UI.Corner(bar, 4)
		local fill = UI.Frame(bar, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = GREEN })
		UI.Corner(fill, 4)
		gui.Parent = player:WaitForChild("PlayerGui")
		plates[char] = { Gui = gui, Name = name, Fill = fill, Humanoid = hum, Owner = owner }
		char.AncestryChanged:Connect(function()
			if char.Parent == nil then
				gui:Destroy()
				plates[char] = nil
			end
		end)
	end

	local function watch(owner: Player)
		if owner == player then
			return
		end
		owner.CharacterAdded:Connect(function(char)
			attach(owner, char)
		end)
		if owner.Character then
			task.spawn(attach, owner, owner.Character)
		end
	end
	Players.PlayerAdded:Connect(watch)
	for _, p in Players:GetPlayers() do
		task.spawn(watch, p)
	end
	Players.PlayerRemoving:Connect(function(owner)
		for char, plate in plates do
			if plate.Owner == owner then
				plate.Gui:Destroy()
				plates[char] = nil
			end
		end
	end)

	-- A few times a second is plenty for a health bar.
	local nextUpdate = 0
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		if now < nextUpdate then
			return
		end
		nextUpdate = now + 0.1
		for _, plate in plates do
			local hum = plate.Humanoid
			local down = plate.Owner:GetAttribute("Down") == true or hum.Health <= 0
			local frac = if hum.MaxHealth > 0 then math.clamp(hum.Health / hum.MaxHealth, 0, 1) else 0
			plate.Fill.Size = UDim2.fromScale(if down then 0 else frac, 1)
			plate.Fill.BackgroundColor3 = if frac > 0.5 then GREEN elseif frac > 0.25 then YELLOW else RED
			plate.Name.Text = if down then `{plate.Owner.DisplayName} (DOWN)` else plate.Owner.DisplayName
			plate.Name.TextColor3 = if down then Color3.fromRGB(170, 170, 170) else Color3.new(1, 1, 1)
		end
	end)
end

return NameplateController
