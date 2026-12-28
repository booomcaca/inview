-- Runs outside Roblox with Lune: lune run tests/run
-- The few engine things InView touches are faked below, so camera, clock and frames are under the test's control.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

---------------------------------------------------------------- fakes
local vector = {}
vector.__index = function(self, key)
	if key == "Magnitude" then
		return math.sqrt(self.X * self.X + self.Y * self.Y + self.Z * self.Z)
	end
	return vector[key]
end
local function vec(x, y, z)
	return setmetatable({ X = x, Y = y, Z = z }, vector)
end
function vector.Dot(a, b)
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end
vector.__add = function(a, b)
	return vec(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
vector.__sub = function(a, b)
	return vec(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end

local function signal()
	local handlers = {}
	return {
		Connect = function(_, handler)
			table.insert(handlers, handler)
			return {
				Disconnect = function()
					local at = table.find(handlers, handler)
					if at then
						table.remove(handlers, at)
					end
				end,
			}
		end,
		fire = function(...)
			for _, handler in table.clone(handlers) do
				handler(...)
			end
		end,
		count = function()
			return #handlers
		end,
	}
end

local clock = 100
local warnings = {}

local function load(path, env)
	return luau.load(luau.compile(fs.readFile(path)), { environment = env, debugName = path })()
end

local function fresh()
	local preRender = signal()
	local camera = { FieldOfView = 70, ViewportSize = { X = 1920, Y = 1080 } }
	-- yaw 0 looks along -Z, like Roblox; positive turns left
	local function aim(yaw)
		camera.CFrame = {
			Position = vec(0, 0, 0),
			LookVector = vec(-math.sin(yaw), 0, -math.cos(yaw)),
			RightVector = vec(math.cos(yaw), 0, -math.sin(yaw)),
			UpVector = vec(0, 1, 0),
		}
	end
	aim(0)
	local workspace = { CurrentCamera = camera }
	local env = {
		Vector3 = { new = vec },
		os = {
			clock = function()
				return clock
			end,
		},
		warn = function(text)
			table.insert(warnings, text)
		end,
		typeof = function(value)
			if getmetatable(value) == vector then
				return "Vector3"
			end
			return if type(value) == "table" and value.IsA then "Instance" else type(value)
		end,
		game = {
			GetService = function(_, name)
				return if name == "RunService" then { PreRender = preRender } else workspace
			end,
		},
		script = { Frustum = "Frustum" },
	}
	env.require = function()
		return load("src/Frustum.luau", env)
	end
	local InView = load("src/init.luau", env)
	return {
		InView = InView,
		aim = aim,
		frames = function(count, dt)
			for _ = 1, count do
				clock += dt or 1 / 60
				preRender.fire(dt or 1 / 60)
			end
		end,
		loops = preRender.count,
		workspace = workspace,
	}
end

local function part(position, size)
	local destroying = signal()
	return {
		IsA = function(_, class)
			return class == "BasePart"
		end,
		Position = position,
		Size = size or vec(2, 2, 2),
		Destroying = destroying,
	}
end

---------------------------------------------------------------- tests
local passed, failed = 0, 0
local function test(name, body)
	local ok, problem = pcall(body)
	if ok then
		passed += 1
		print("ok    " .. name)
	else
		failed += 1
		print("FAIL  " .. name .. "\n      " .. tostring(problem))
	end
end

test("sees what is ahead, not what is behind or beside", function()
	local world = fresh()
	assert(world.InView.point(vec(0, 0, -50)))
	assert(not world.InView.point(vec(0, 0, 50)))
	assert(not world.InView.point(vec(200, 0, -10)))
	assert(not world.InView.point(vec(0, 200, -10)))
end)

test("a big ball reaches into view, and the camera can be inside one", function()
	local world = fresh()
	assert(not world.InView.point(vec(0, 0, 20), 5))
	assert(world.InView.point(vec(0, 0, 20), 25))
	assert(world.InView.point(vec(200, 0, -10), 195))
end)

test("never misses a point that is in the picture", function()
	local world = fresh()
	local v = math.tan(math.rad(35))
	local h = v * 1920 / 1080
	local random = math.random
	for _ = 1, 20000 do
		local depth = random() * 1000 + 0.1
		local spot = vec((random() * 2 - 1) * h * depth, (random() * 2 - 1) * v * depth, -depth)
		assert(world.InView.point(spot), `missed {spot.X}, {spot.Y}, {spot.Z}`)
	end
end)

test("the camera is read again every frame", function()
	local world = fresh()
	assert(world.InView.point(vec(0, 0, -50)))
	world.aim(math.pi)
	world.frames(1)
	assert(not world.InView.point(vec(0, 0, -50)))
	assert(world.InView.point(vec(0, 0, 50)))
end)

test("update runs in view and stops out of view", function()
	local world = fresh()
	local ahead, behind = 0, 0
	world.InView.bind(part(vec(0, 0, -20)), {
		update = function()
			ahead += 1
		end,
	})
	world.InView.bind(part(vec(0, 0, 20)), {
		update = function()
			behind += 1
		end,
	})
	world.frames(60)
	assert(ahead >= 57, "ahead ran " .. ahead)
	assert(behind == 0, "behind ran " .. behind)
end)

test("shown and hidden fire once each, hidden only after lingering", function()
	local world = fresh()
	local log = {}
	world.InView.bind(part(vec(0, 0, -20)), {
		shown = function()
			table.insert(log, "shown")
		end,
		hidden = function()
			table.insert(log, "hidden")
		end,
	})
	world.frames(10)
	world.aim(math.pi)
	world.frames(3)
	assert(table.concat(log, ",") == "shown", table.concat(log, ","))
	world.frames(60)
	assert(table.concat(log, ",") == "shown,hidden", table.concat(log, ","))
end)

test("far things update less often, with a dt that adds up", function()
	local world = fresh()
	local near, far, farTime = 0, 0, 0
	local options = { maxDistance = 400, fullRateDistance = 100, minRate = 10 }
	local function with(update)
		local copy = table.clone(options)
		copy.update = update
		return copy
	end
	world.InView.bind(
		part(vec(0, 0, -50)),
		with(function()
			near += 1
		end)
	)
	world.InView.bind(
		part(vec(0, 0, -399)),
		with(function(dt)
			far += 1
			farTime += dt
		end)
	)
	world.frames(120)
	assert(near >= 117, "near ran " .. near)
	assert(far >= 15 and far <= 21, "far ran " .. far)
	assert(farTime > 1.8 and farTime <= 2.01, "far time " .. farTime)
end)

test("past maxDistance nothing runs", function()
	local world = fresh()
	local ran = 0
	world.InView.bind(part(vec(0, 0, -500)), {
		maxDistance = 400,
		update = function()
			ran += 1
		end,
	})
	world.frames(30)
	assert(ran == 0)
end)

test("coming back into view doesn't hand over one huge dt", function()
	local world = fresh()
	local biggest = 0
	world.InView.bind(part(vec(0, 0, -20)), {
		update = function(dt)
			biggest = math.max(biggest, dt)
		end,
	})
	world.frames(10)
	world.aim(math.pi)
	world.frames(600)
	world.aim(0)
	world.frames(10)
	assert(biggest < 0.05, "dt was " .. biggest)
end)

test("a callback that errors doesn't stop the others", function()
	local world = fresh()
	local ran = 0
	world.InView.bind(part(vec(0, 0, -20)), {
		update = function()
			error("oops")
		end,
	})
	world.InView.bind(part(vec(0, 0, -20)), {
		update = function()
			ran += 1
		end,
	})
	table.clear(warnings)
	world.frames(30)
	assert(ran >= 27)
	assert(#warnings == 1, #warnings .. " warnings")
	assert(world.InView.stats().bound == 1)
end)

test("unbinding from inside a callback, and destroying, both clean up", function()
	local world = fresh()
	local unbind
	local ran = 0
	unbind = world.InView.bind(part(vec(0, 0, -20)), {
		update = function()
			ran += 1
			unbind()
		end,
	})
	local doomed = part(vec(0, 0, -20))
	world.InView.bind(doomed, {})
	local idle = world.loops()
	world.frames(5)
	assert(ran == 1)
	assert(world.InView.stats().bound == 1)
	doomed.Destroying.fire()
	world.frames(1)
	assert(world.InView.stats().bound == 0)
	assert(doomed.Destroying.count() == 0, "still connected")
	assert(world.loops() == idle - 1, "the loop still runs")
end)

test("no camera yet is fine", function()
	local world = fresh()
	local camera = world.workspace.CurrentCamera
	local ran = 0
	world.InView.bind(vec(0, 0, -20), {
		update = function()
			ran += 1
		end,
	})
	world.workspace.CurrentCamera = nil
	world.frames(5)
	assert(ran == 0)
	world.workspace.CurrentCamera = camera
	world.frames(6)
	assert(ran > 0)
end)

print(`\n{passed} passed, {failed} failed`)
if failed > 0 then
	require("@lune/process").exit(1)
end
