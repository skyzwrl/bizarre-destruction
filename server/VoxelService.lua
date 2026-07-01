local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local DestructionPackets = require(Shared.Packets.DestructionPackets)
local ShapeUtils = require(Shared.ShapeUtils)
local BaseDestructionService = require(script.Parent.BaseDestructionService)

local MIN_VOXEL_SIZE = 1.5

local VoxelHandler = setmetatable({}, {__index = BaseDestructionService})
VoxelHandler.__index = VoxelHandler

function VoxelHandler.new(regenTime)
	local self = BaseDestructionService.new("Voxel", regenTime)
	setmetatable(self, VoxelHandler)
	self.Cleanup = self.Folder:WaitForChild("Cleanup")
	self.SessionCounter = 0
	self.WallState = {}
	return self
end

local function gridDims(wallHalfSize, cellSize)
	local nx = math.max(1, math.ceil(wallHalfSize.X * 2 / cellSize))
	local ny = math.max(1, math.ceil(wallHalfSize.Y * 2 / cellSize))
	local nz = math.max(1, math.ceil(wallHalfSize.Z * 2 / cellSize))
	local cellX = wallHalfSize.X * 2 / nx
	local cellY = wallHalfSize.Y * 2 / ny
	local cellZ = wallHalfSize.Z * 2 / nz
	return nx, ny, nz, cellX, cellY, cellZ
end

local function cellKey(ix, iy, iz)
	return ix * 1000000 + iy * 1000 + iz
end

local function cellCenter(ix, iy, iz, wallHalfSize, cellX, cellY, cellZ)
	return Vector3.new(
		-wallHalfSize.X + cellX * (ix + 0.5),
		-wallHalfSize.Y + cellY * (iy + 0.5),
		-wallHalfSize.Z + cellZ * (iz + 0.5)
	)
end

local function tryMerge(a, b)
	local tol = 0.001
	local aMin = a.center - a.size * 0.5
	local aMax = a.center + a.size * 0.5
	local bMin = b.center - b.size * 0.5
	local bMax = b.center + b.size * 0.5
	local function eq(x, y) return math.abs(x - y) < tol end
	if eq(aMin.Y,bMin.Y) and eq(aMax.Y,bMax.Y) and eq(aMin.Z,bMin.Z) and eq(aMax.Z,bMax.Z) then
		if math.abs(aMax.X-bMin.X) < tol or math.abs(bMax.X-aMin.X) < tol then
			local nMin = Vector3.new(math.min(aMin.X,bMin.X), aMin.Y, aMin.Z)
			local nMax = Vector3.new(math.max(aMax.X,bMax.X), aMax.Y, aMax.Z)
			return {center = (nMin+nMax)*0.5, size = nMax-nMin}
		end
	end
	if eq(aMin.X,bMin.X) and eq(aMax.X,bMax.X) and eq(aMin.Z,bMin.Z) and eq(aMax.Z,bMax.Z) then
		if math.abs(aMax.Y-bMin.Y) < tol or math.abs(bMax.Y-aMin.Y) < tol then
			local nMin = Vector3.new(aMin.X, math.min(aMin.Y,bMin.Y), aMin.Z)
			local nMax = Vector3.new(aMax.X, math.max(aMax.Y,bMax.Y), aMax.Z)
			return {center = (nMin+nMax)*0.5, size = nMax-nMin}
		end
	end
	if eq(aMin.X,bMin.X) and eq(aMax.X,bMax.X) and eq(aMin.Y,bMin.Y) and eq(aMax.Y,bMax.Y) then
		if math.abs(aMax.Z-bMin.Z) < tol or math.abs(bMax.Z-aMin.Z) < tol then
			local nMin = Vector3.new(aMin.X, aMin.Y, math.min(aMin.Z,bMin.Z))
			local nMax = Vector3.new(aMax.X, aMax.Y, math.max(aMax.Z,bMax.Z))
			return {center = (nMin+nMax)*0.5, size = nMax-nMin}
		end
	end
	return nil
end

local function greedyMerge(blocks)
	local merged = blocks
	local changed = true
	while changed do
		changed = false
		local newMerged = {}
		local used = {}
		for i = 1, #merged do
			if used[i] then continue end
			local cur = merged[i]
			for j = i+1, #merged do
				if used[j] then continue end
				local m = tryMerge(cur, merged[j])
				if m then cur = m; used[j] = true; changed = true end
			end
			table.insert(newMerged, cur)
		end
		merged = newMerged
	end
	return merged
end

function VoxelHandler:_getOrInitWallState(wall)
	local state = self.WallState[wall]
	if state then return state end

	local halfSize = wall.Size * 0.5
	local nx, ny, nz, cellX, cellY, cellZ = gridDims(halfSize, MIN_VOXEL_SIZE)
	state = {
		Wall = wall,
		HalfSize = halfSize,
		Nx = nx, Ny = ny, Nz = nz,
		CellX = cellX, CellY = cellY, CellZ = cellZ,
		DestroyedKeys = {},
		Sessions = {},
		SubParts = {},
		OriginalCanCollide = wall.CanCollide,
	}
	self.WallState[wall] = state
	return state
end

function VoxelHandler:_rebuildSubParts(state)
	for _, sub in ipairs(state.SubParts) do
		if sub and sub.Parent then sub:Destroy() end
	end
	state.SubParts = {}

	local wall = state.Wall
	if not wall or not wall.Parent then return end

	local cells = {}
	for ix = 0, state.Nx - 1 do
		for iy = 0, state.Ny - 1 do
			for iz = 0, state.Nz - 1 do
				if not state.DestroyedKeys[cellKey(ix, iy, iz)] then
					local center = cellCenter(ix, iy, iz, state.HalfSize, state.CellX, state.CellY, state.CellZ)
					table.insert(cells, {center = center, size = Vector3.new(state.CellX, state.CellY, state.CellZ)})
				end
			end
		end
	end

	local merged = greedyMerge(cells)

	for _, block in ipairs(merged) do
		local newPart = Instance.new("Part")
		newPart.Size = block.size
		newPart.CFrame = wall.CFrame * CFrame.new(block.center)
		newPart.Color = wall.Color
		newPart.Material = wall.Material
		newPart.Transparency = wall.Transparency
		newPart.Reflectance = wall.Reflectance
		newPart.Anchored = true
		newPart.CanCollide = true
		newPart.TopSurface = Enum.SurfaceType.Smooth
		newPart.BottomSurface = Enum.SurfaceType.Smooth
		newPart.Name = wall.Name .. "_sub"
		newPart.Parent = self.Cleanup
		table.insert(state.SubParts, newPart)
	end
end

function VoxelHandler:_closeWallState(state)
	for _, sub in ipairs(state.SubParts) do
		if sub and sub.Parent then sub:Destroy() end
	end
	state.SubParts = {}
	local wall = state.Wall
	if wall and wall.Parent then
		wall:SetAttribute("FullyDestroyed", false)
		wall:SetAttribute("OrigCanCollide", nil)
		wall:SetAttribute("OrigTransparency", nil)
		wall.CanCollide = state.OriginalCanCollide ~= false
	end
	self.WallState[wall] = nil
end

function VoxelHandler:_onCleanupTarget(target)
	local state = self.WallState[target]
	if not state then return end
	for _, sub in ipairs(state.SubParts) do
		if sub and sub.Parent then sub:Destroy() end
	end
	self.WallState[target] = nil
end

function VoxelHandler:_getCandidates()
	local list = {}
	for _, obj in ipairs(self.Folder:GetDescendants()) do
		if not obj:IsA("BasePart") then continue end
		if obj:IsDescendantOf(self.Cleanup) then continue end
		table.insert(list, obj)
	end
	return list
end

function VoxelHandler:_isCandidateHit(obj, shape)
	return ShapeUtils.OverlapsPart(shape, obj)
end

function VoxelHandler:_destroyTarget(obj, shape, rootPosition, lookDirection)
	local state = self:_getOrInitWallState(obj)
	local localShape = ShapeUtils.ToLocalSpace(shape, obj.CFrame)

	self.SessionCounter += 1
	local sessionId = self.SessionCounter
	local sessionKeys = {}
	local hitAny = false

	for ix = 0, state.Nx - 1 do
		for iy = 0, state.Ny - 1 do
			for iz = 0, state.Nz - 1 do
				local k = cellKey(ix, iy, iz)
				if state.DestroyedKeys[k] then continue end
				local center = cellCenter(ix, iy, iz, state.HalfSize, state.CellX, state.CellY, state.CellZ)
				if ShapeUtils.IsPointInside(localShape, center) then
					state.DestroyedKeys[k] = sessionId
					sessionKeys[k] = true
					hitAny = true
				end
			end
		end
	end

	if not hitAny then
		self.SessionCounter -= 1
		return
	end

	if not obj:GetAttribute("FullyDestroyed") then
		obj:SetAttribute("OrigCanCollide", obj.CanCollide)
		obj:SetAttribute("OrigTransparency", obj.Transparency)
		obj:SetAttribute("FullyDestroyed", true)
		obj.CanCollide = false
	end

	state.Sessions[sessionId] = sessionKeys
	self:TrackRecord(sessionId, { Target = obj })

	self:_rebuildSubParts(state)

	local packetData = ShapeUtils.ToPacket(shape)
	packetData.Target = obj
	packetData.SessionId = sessionId
	if lookDirection then
		packetData.ShapeLook = lookDirection
	end
	DestructionPackets.VoxelDestroy.sendToAll(packetData)

	self:FireCallback("OnSessionStart", sessionId, obj)
end

function VoxelHandler:_regenerateRecord(sessionId, record)
	local wall = record.Target
	local state = self.WallState[wall]

	if state then
		local keys = state.Sessions[sessionId]
		if keys then
			for k in pairs(keys) do
				if state.DestroyedKeys[k] == sessionId then
					state.DestroyedKeys[k] = nil
				end
			end
			state.Sessions[sessionId] = nil
		end

		local anyLeft = false
		for _ in pairs(state.Sessions) do anyLeft = true; break end

		if anyLeft then
			self:_rebuildSubParts(state)
		else
			self:_closeWallState(state)
		end
	end

	if wall and wall.Parent then
		DestructionPackets.VoxelRegenerate.sendToAll({
			Target = wall,
			SessionId = sessionId,
		})
	end

	self:FireCallback("OnSessionEnd", sessionId, wall)
	return true
end

return VoxelHandler