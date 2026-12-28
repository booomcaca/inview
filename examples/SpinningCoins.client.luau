-- Put InView in ReplicatedStorage and tag some anchored parts "Coin". Only the coins on screen spin.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local InView = require(ReplicatedStorage:WaitForChild("InView"))

local function spin(coin: Instance)
	if not coin:IsA("BasePart") then
		return
	end
	InView.bind(coin, {
		maxDistance = 300,
		update = function(dt)
			coin.CFrame *= CFrame.Angles(0, dt * 2, 0)
		end,
	})
end

CollectionService:GetInstanceAddedSignal("Coin"):Connect(spin)
for _, coin in CollectionService:GetTagged("Coin") do
	spin(coin)
end
