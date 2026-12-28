--!strict
-- The maths: is a ball inside what the camera shows? Knows nothing about services or instances, so it can be tested outside Roblox.

export type Frustum = {
	position: Vector3,
	look: Vector3,
	right: Vector3,
	up: Vector3,
	-- tangents of the half angles, and the length of each side plane's normal
	h: number,
	v: number,
	hLength: number,
	vLength: number,
}

-- Just under 90 degrees: tan() has to stay finite
local WIDEST = 1.45

local Frustum = {}

function Frustum.new(): Frustum
	return {
		position = Vector3.new(0, 0, 0),
		look = Vector3.new(0, 0, -1),
		right = Vector3.new(1, 0, 0),
		up = Vector3.new(0, 1, 0),
		h = 1,
		v = 1,
		hLength = math.sqrt(2),
		vLength = math.sqrt(2),
	}
end

-- fov: vertical field of view in degrees, like Camera.FieldOfView. margin: extra radians on every side.
function Frustum.set(
	self: Frustum,
	position: Vector3,
	look: Vector3,
	right: Vector3,
	up: Vector3,
	fov: number,
	aspect: number,
	margin: number
)
	local halfV = math.rad(fov / 2)
	local halfH = math.atan(math.tan(halfV) * aspect)
	local h = math.tan(math.min(halfH + margin, WIDEST))
	local v = math.tan(math.min(halfV + margin, WIDEST))

	self.position, self.look, self.right, self.up = position, look, right, up
	self.h, self.v = h, v
	self.hLength, self.vLength = math.sqrt(1 + h * h), math.sqrt(1 + v * v)
end

-- May say yes to a ball just outside a corner. Never says no to one that is in the picture.
function Frustum.sphere(self: Frustum, center: Vector3, radius: number): boolean
	local offset = center - self.position
	if offset:Dot(offset) <= radius * radius then
		return true -- the camera is inside it
	end
	local depth = offset:Dot(self.look)
	if depth < -radius then
		return false
	end
	local side = math.abs(offset:Dot(self.right))
	if (side - depth * self.h) / self.hLength > radius then
		return false
	end
	local height = math.abs(offset:Dot(self.up))
	return (height - depth * self.v) / self.vLength <= radius
end

return Frustum
