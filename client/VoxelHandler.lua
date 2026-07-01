local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShapeUtils = require(Shared.ShapeUtils)
local BaseDestructionHandler = require(script.Parent.BaseDestructionHandler)

local DESTRUCTABLES = workspace:WaitForChild("World"):WaitForChild("Destructables")
local VOXEL_FOLDER = DESTRUCTABLES:WaitForChild("Voxel")
local CLEANUP = VOXEL_FOLDER:WaitForChild("Cleanup")

local MIN_VOXEL_SIZE = 1.5
local DEBRIS_SPEED = 25
local SKIP_CHANCE = 0.3

local VoxelHandler = setmetatable({}, {__index = BaseDestructionHandler})
VoxelHandler.__index = VoxelHandler

function VoxelHandler.new(controller)
	local self = BaseDestructionHandler.new(controller)
	setmetatable(self, VoxelHandler)
	self.TypeName = "VoxelHandler"
	self.DestroyDebrisOnCleanup = true
	return self
end

local function collectRemovedCells(wallHalfSize, localShape, cellSize)
	local removed = {}

	local nx = math.max(1, math.ceil(wallHalfSize.X * 2 / cellSize))
	local ny = math.max(1, math.ceil(wallHalfSize.Y * 2 / cellSize))
	local nz = math.max(1, math.ceil(wallHalfSize.Z * 2 / cellSize))

	local cellX = wallHalfSize.X * 2 / nx
	local cellY = wallHalfSize.Y * 2 / ny
	local cellZ = wallHalfSize.Z * 2 / nz

	for ix = 0, nx - 1 do
		for iy = 0, ny - 1 do
			for iz = 0, nz - 1 do
				local center = Vector3.new(
					-wallHalfSize.X + cellX * (ix + 0.5),
					-wallHalfSize.Y + cellY * (iy + 0.5),
					-wallHalfSize.Z + cellZ * (iz + 0.5)
				)
				if ShapeUtils.IsPointInside(localShape, center) then
					table.insert(removed, {center = center, size = Vector3.new(cellX, cellY, cellZ)})
				end
			end
		end
	end

	return removed
end

function VoxelHandler:_getSessionKey(data, target)
	return data.SessionId
end

function VoxelHandler:_captureOriginal(target)
	local origCC = target:GetAttribute("OrigCanCollide")
	local origT = target:GetAttribute("OrigTransparency")
	return {
		Transparency = origT ~= nil and origT or target.Transparency,
		CanCollide = origCC ~= nil and origCC or target.CanCollide,
	}
end

function VoxelHandler:_restoreOriginal(target, original)
	if not target or not target.Parent then return end
	target.Transparency = original.Transparency
	target.CanCollide = original.CanCollide
end

function VoxelHandler:_onHandleDestroy(data, target, entry, sessionKey)
	if not target:IsA("BasePart") then return end

	local shape = ShapeUtils.FromPacket(data)
	local throwDir
	if data.ShapeLook and data.ShapeLook.Magnitude > 0.01 then
		throwDir = data.ShapeLook.Unit
	end

	target.Transparency = 1
	target.CanCollide = false

	if not self:_isWithinRange(target) then return end

	local controller = self.Controller
	if controller then
		controller:ReactivateNearbyIdle(shape, self, throwDir)
	end

	local cf = target.CFrame
	local color = target.Color
	local material = target.Material
	local localShape = ShapeUtils.ToLocalSpace(shape, cf)
	local removed = collectRemovedCells(target.Size * 0.5, localShape, MIN_VOXEL_SIZE)

	local dir = throwDir or Vector3.new(0, 0, -1)

	for _, block in ipairs(removed) do
		if not controller:CanSpawnDebris() then
			self:FireCallback("OnHardCapSkip", shape, sessionKey)
			break
		end
		if Random.new():NextNumber() < SKIP_CHANCE then
			continue
		end
		local part = Instance.new("Part")
		part.Size = block.size * 0.95
		part.CFrame = cf * CFrame.new(block.center)
		part.Color = color
		part.Material = material
		part.Anchored = false
		part.CanCollide = true
		part.CanTouch = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part:SetAttribute("VoxDebris", true)
		part:SetAttribute("VoxSession", sessionKey)
		part.Parent = CLEANUP

		local randomAxis = Vector3.new(0, 1, 0)
		if math.abs(dir:Dot(randomAxis)) > 0.99 then
			randomAxis = Vector3.new(1, 0, 0)
		end

		local perp = dir:Cross(randomAxis).Unit
		local randomStrength = math.random() * DEBRIS_SPEED
		part.AssemblyLinearVelocity = dir * DEBRIS_SPEED + perp * randomStrength

		self:_registerDebris(sessionKey, part)
	end
end

return VoxelHandler
