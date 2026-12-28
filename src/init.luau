--!strict
-- InView: only spend time on what the player can see.
--
-- Roblox already skips *drawing* things that are off screen. It does not skip *your code*: the loop that spins a coin, sways a tree or
-- animates a crowd runs just the same when nobody is looking. InView runs that code only while its object is on screen, and less often
-- when it is far away.
--
-- Client only. MIT licence.
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Frustum = require(script.Frustum)

export type Target = BasePart | Model | Attachment | Vector3 | (() -> Vector3)

export type Options = {
	update: ((dt: number) -> ())?, -- runs while in view. dt is the time since its own last run
	shown: (() -> ())?, -- came into view
	hidden: (() -> ())?, -- went out of view
	radius: number?, -- size of the object. Worked out by itself for parts and models
	maxDistance: number?, -- further away than this counts as out of view
	fullRateDistance: number?, -- up to here update runs every frame
	minRate: number?, -- runs per second at maxDistance
}

type Item = {
	where: () -> Vector3,
	radius: number,
	update: ((dt: number) -> ())?,
	shown: (() -> ())?,
	hidden: (() -> ())?,
	maxDistance: number,
	fullRateDistance: number,
	minRate: number,
	visible: boolean,
	lastSeen: number,
	waited: number,
	dead: boolean,
	connection: RBXScriptConnection?,
}

local MARGIN = math.rad(7) -- a bit wider than the picture
local LOOK_AHEAD = 0.3 -- seconds: turning quickly widens it further, so nothing pops in at the edge
local MOST_AHEAD = 0.9 -- radians
local LINGER = 0.2 -- seconds something stays on after it left, so it doesn't flicker at the edge
local HIDDEN_EVERY = 3 -- hidden things are looked at once every this many frames

local InView = {}

local frustum = Frustum.new()
local fresh = false
local turning = 0
local lastLook: Vector3? = nil
local lastTime = 0

local items: { Item } = {}
local frame = 0
local loop: RBXScriptConnection? = nil

-- The camera is read once a frame, however many things ask
local function refresh()
	if fresh then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	fresh = true

	local cframe = camera.CFrame
	local look = cframe.LookVector
	local now = os.clock()
	local dt = now - lastTime
	if lastLook and dt > 0 then
		local speed = math.acos(math.clamp(look:Dot(lastLook), -1, 1)) / math.max(dt, 1 / 240)
		-- up at once, down slowly
		turning = if speed > turning then speed else turning + (speed - turning) * math.min(dt * 4, 1)
	end
	lastLook, lastTime = look, now

	local size = camera.ViewportSize
	Frustum.set(
		frustum,
		cframe.Position,
		look,
		cframe.RightVector,
		cframe.UpVector,
		camera.FieldOfView,
		size.X / math.max(size.Y, 1),
		MARGIN + math.min(turning * LOOK_AHEAD, MOST_AHEAD)
	)
end

RunService.PreRender:Connect(function()
	fresh = false
end)

-- Is this ball on screen right now?
function InView.point(position: Vector3, radius: number?): boolean
	refresh()
	return Frustum.sphere(frustum, position, radius or 0)
end

-- Is this box on screen right now? (Tests the ball around it)
function InView.box(cframe: CFrame, size: Vector3): boolean
	return InView.point(cframe.Position, size.Magnitude / 2)
end

local function locate(target: Target): (() -> Vector3, number, Instance?)
	if typeof(target) == "Vector3" then
		local position = target :: Vector3
		return function()
			return position
		end, 0, nil
	elseif type(target) == "function" then
		return target :: () -> Vector3, 0, nil
	elseif typeof(target) == "Instance" then
		local instance = target :: Instance
		if instance:IsA("BasePart") then
			return function()
				return instance.Position
			end, instance.Size.Magnitude / 2, instance
		elseif instance:IsA("Model") then
			-- a model's pivot is often not its middle (feet, a hinge), so remember where the middle is from there
			local box, size = instance:GetBoundingBox()
			local offset = instance:GetPivot():PointToObjectSpace(box.Position)
			return function()
				return instance:GetPivot():PointToWorldSpace(offset)
			end, size.Magnitude / 2, instance
		elseif instance:IsA("Attachment") then
			return function()
				return instance.WorldPosition
			end, 0, instance
		end
	end
	error("InView.bind needs a BasePart, Model, Attachment, Vector3 or a function that returns a Vector3", 3)
end

-- A callback that breaks must not stop everybody else's
local function run(item: Item, callback: (...any) -> (), ...: any)
	local ok, problem = pcall(callback, ...)
	if not ok then
		item.dead = true
		warn("[InView] a callback failed, so its object was unbound: " .. tostring(problem))
	end
end

-- Seconds between two updates: none up close, then slower until it is minRate a second at maxDistance
local function interval(item: Item, distance: number): number
	if distance <= item.fullRateDistance or item.maxDistance <= item.fullRateDistance then
		return 0
	end
	local far = math.min((distance - item.fullRateDistance) / (item.maxDistance - item.fullRateDistance), 1)
	return far / item.minRate
end

local function step(dt: number)
	-- Not refresh() alone: this may run before the connection that clears `fresh`
	fresh = false
	refresh()
	if not fresh then
		return -- no camera yet
	end
	frame += 1
	local now = os.clock()
	local eye = frustum.position

	local count = #items
	for index = 1, count do
		local item = items[index]
		if item.dead then
			continue
		end
		item.waited += dt
		if not item.visible and (index + frame) % HIDDEN_EVERY ~= 0 then
			continue
		end

		local position = item.where()
		local distance = (position - eye).Magnitude
		if distance - item.radius <= item.maxDistance and Frustum.sphere(frustum, position, item.radius) then
			item.lastSeen = now
			if not item.visible then
				item.visible = true
				item.waited = dt -- don't hand over all the time it was hidden as one big dt
				if item.shown then
					run(item, item.shown)
				end
			end
		elseif item.visible and now - item.lastSeen > LINGER then
			item.visible = false
			if item.hidden then
				run(item, item.hidden)
			end
		end

		if item.visible and item.update and not item.dead and item.waited >= interval(item, distance) then
			local waited = item.waited
			item.waited = 0
			run(item, item.update, waited)
		end
	end

	-- Unbinding only marks things, so callbacks can do it safely. They leave the list here
	for index = #items, 1, -1 do
		local item = items[index]
		if item.dead then
			if item.connection then
				item.connection:Disconnect()
			end
			items[index] = items[#items]
			items[#items] = nil
		end
	end
	if #items == 0 and loop then
		loop:Disconnect()
		loop = nil
	end
end

-- Ties code to an object: it only runs while the object is in view. Returns a function that unties it again.
-- Destroying the object unties it too.
function InView.bind(target: Target, options: Options): () -> ()
	local where, size, instance = locate(target)
	local maxDistance = options.maxDistance or math.huge
	local item: Item = {
		where = where,
		radius = options.radius or size,
		update = options.update,
		shown = options.shown,
		hidden = options.hidden,
		maxDistance = maxDistance,
		-- without a maxDistance there is nothing to slow down towards
		fullRateDistance = options.fullRateDistance or (if maxDistance == math.huge then math.huge else maxDistance / 4),
		minRate = math.max(options.minRate or 10, 0.1),
		visible = false,
		lastSeen = 0,
		waited = 0,
		dead = false,
		connection = nil,
	}
	local function unbind()
		item.dead = true
	end
	if instance then
		item.connection = instance.Destroying:Connect(unbind)
	end
	table.insert(items, item)
	if not loop then
		loop = RunService.PreRender:Connect(step)
	end
	return unbind
end

-- For a debug label: how many things are bound, and how many of those are in view
function InView.stats(): { bound: number, visible: number }
	local bound, visible = 0, 0
	for _, item in items do
		if not item.dead then
			bound += 1
			if item.visible then
				visible += 1
			end
		end
	end
	return { bound = bound, visible = visible }
end

return InView
