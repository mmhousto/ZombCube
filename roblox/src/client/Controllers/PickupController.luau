--!strict
-- Spins the power-up drops (PowerUp.cs rotated them), here on each client so the server doesn't
-- replicate a new position for every part of every drop each frame. The server tags each drop
-- "SpinningDrop" with the time it appeared (SpinStart), so every player sees the same angle.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local PickupController = {}

local SPIN = 2 -- radians per second, as the server's spin was

function PickupController.Start()
	local drops: { [BasePart]: CFrame } = {} -- each drop and where it stands, unturned
	local function add(inst: Instance)
		if inst:IsA("BasePart") then
			drops[inst] = CFrame.new(inst.Position)
		end
	end
	for _, inst in CollectionService:GetTagged("SpinningDrop") do
		add(inst)
	end
	CollectionService:GetInstanceAddedSignal("SpinningDrop"):Connect(add)
	CollectionService:GetInstanceRemovedSignal("SpinningDrop"):Connect(function(inst)
		drops[inst :: BasePart] = nil
	end)

	RunService.RenderStepped:Connect(function()
		local now = workspace:GetServerTimeNow()
		for part, base in drops do
			local start = part:GetAttribute("SpinStart")
			local cf = base * CFrame.Angles(0, (now - (if type(start) == "number" then start else now)) * SPIN, 0)
			part.CFrame = cf
			local model = part:FindFirstChildOfClass("Model")
			if model then
				model:PivotTo(cf)
			end
		end
	end)
end

return PickupController
