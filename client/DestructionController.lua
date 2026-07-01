local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FrameworkFolder = Shared:WaitForChild("Framework")
local PoolManager = require(FrameworkFolder:WaitForChild("PoolManager"))
local DestructionPackets = require(Shared.Packets.DestructionPackets)
local ShapeUtils = require(Shared.ShapeUtils)

local VoxelHandler = require(script.VoxelHandler)
local PresetHandler = require(script.PresetHandler)

local SOFT_CAP = 200
local HARD_CAP = 350
local IDLE_VELOCITY = 0.5
local IDLE_DURATION = 0.25
local FADE_TIME = 0.12

local DestructionController = {}
DestructionController.__index = DestructionController

function DestructionController.StartClass()
	local self = PoolManager:GetPool("Player"):CreateClass(DestructionController, "DestructionController")

	self.VoxelHandler = VoxelHandler.new(self)
	self.PresetHandler = PresetHandler.new(self)

	self.DestructionCounter = 0
	self.ActiveParts = {}
	self.ActiveOrder = {}
	self.FadingParts = {}

	self._trove:Add("VoxelDestroy", DestructionPackets.VoxelDestroy.listen(function(data)
		self.VoxelHandler:HandleDestroy(data)
	end))

	self._trove:Add("VoxelRegen", DestructionPackets.VoxelRegenerate.listen(function(data)
		self.VoxelHandler:HandleRegenerate(data)
	end))

	self._trove:Add("PresetDestroy", DestructionPackets.PresetDestroy.listen(function(data)
		self.PresetHandler:HandleDestroy(data)
	end))

	self._trove:Add("PresetRegen", DestructionPackets.PresetRegenerate.listen(function(target)
		self.PresetHandler:HandleRegenerate(target)
	end))

	self._trove:Add("HitShape", DestructionPackets.HitShape.listen(function(data)
		local shape = ShapeUtils.FromPacket(data)
		local throwDir = data.ShapeLook
		if throwDir and throwDir.Magnitude > 0.01 then throwDir = throwDir.Unit else throwDir = nil end
		self:ReactivateNearbyIdle(shape, self.VoxelHandler, throwDir)
		self:ReactivateNearbyIdle(shape, self.PresetHandler, throwDir)
	end))

	self._trove:Add("Heartbeat", RunService.Heartbeat:Connect(function(dt)
		self:_stepHeartbeat(dt)
	end))

	return self
end

function DestructionController:CanSpawnDebris()
	return self.DestructionCounter < HARD_CAP
end

function DestructionController:GetDebrisCount()
	return self.DestructionCounter
end

function DestructionController:AddDestroyedPart(part, destructionType)
	if self.DestructionCounter >= HARD_CAP then
		if part and part.Parent then part:Destroy() end
		return false
	end

	self.DestructionCounter += 1
	self.ActiveParts[part] = {
		Type = destructionType,
		SpawnedAt = os.clock(),
		IdleStart = nil,
		Anchored = false,
	}
	table.insert(self.ActiveOrder, part)

	if self.DestructionCounter > SOFT_CAP then
		self:_evictOldest(self.DestructionCounter - SOFT_CAP)
	end

	return true
end

function DestructionController:RemoveDestroyedPart(part, destructionType)
	if not self.ActiveParts[part] then return end
	self.ActiveParts[part] = nil
	self.DestructionCounter -= 1
	for i = #self.ActiveOrder, 1, -1 do
		if self.ActiveOrder[i] == part then
			table.remove(self.ActiveOrder, i)
			break
		end
	end
end

function DestructionController:ReactivateNearbyIdle(shape, handler, throwDir)
	for part, entry in pairs(self.ActiveParts) do
		if not entry.Anchored then continue end
		if not part or not part.Parent then continue end
		if not ShapeUtils.IsPointInside(shape, part.Position) then continue end
		entry.Anchored = false
		entry.IdleStart = nil
		part.Anchored = false
		local dir = throwDir
		if not dir or dir.Magnitude < 0.01 then
			local origin = shape.Center or (shape.CFrame and shape.CFrame.Position) or part.Position
			dir = (part.Position - origin)
			if dir.Magnitude < 0.01 then dir = Vector3.new(0,1,0) end
			dir = dir.Unit
		end
		local speed = 15 + math.random() * 15
		part.AssemblyLinearVelocity = dir * speed + Vector3.new(0, math.random() * 5, 0)
		handler:FireCallback("OnReactivate", part)
	end
end

function DestructionController:_evictOldest(count)
	local evicted = 0
	local i = 1
	while evicted < count and i <= #self.ActiveOrder do
		local part = self.ActiveOrder[i]
		local entry = self.ActiveParts[part]
		if entry and not self.FadingParts[part] then
			self:_startFade(part, entry.Type)
			evicted += 1
		end
		i += 1
	end
end

function DestructionController:_startFade(part, destructionType)
	if not part or not part.Parent then
		self:RemoveDestroyedPart(part, destructionType)
		return
	end
	local handler = self[destructionType]
	if handler and handler.DestroyDebrisOnCleanup == false then
		self:RemoveDestroyedPart(part, destructionType)
		handler:FireCallback("OnEvict", part, "untrack")
		return
	end
	self.FadingParts[part] = {
		StartTransparency = part.Transparency,
		StartedAt = os.clock(),
		Type = destructionType,
	}
	if handler then handler:FireCallback("OnEvict", part, "fade") end
end

function DestructionController:_stepHeartbeat(dt)
	local now = os.clock()

	for part, entry in pairs(self.ActiveParts) do
		if not part or not part.Parent then
			self.ActiveParts[part] = nil
			self.DestructionCounter -= 1
			for i = #self.ActiveOrder, 1, -1 do
				if self.ActiveOrder[i] == part then table.remove(self.ActiveOrder, i); break end
			end
			continue
		end
		if entry.Anchored then continue end
		if self.FadingParts[part] then continue end
		local handler = self[entry.Type]
		if handler and handler.SupportsIdleAnchor == false then continue end
		local v = part.AssemblyLinearVelocity.Magnitude
		if v < IDLE_VELOCITY then
			if not entry.IdleStart then
				entry.IdleStart = now
			elseif now - entry.IdleStart >= IDLE_DURATION then
				entry.Anchored = true
				part.Anchored = true
				local handler = self[entry.Type]
				if handler then handler:FireCallback("OnAnchor", part) end
			end
		else
			entry.IdleStart = nil
		end
	end

	for part, fade in pairs(self.FadingParts) do
		if not part or not part.Parent then
			self.FadingParts[part] = nil
			self:RemoveDestroyedPart(part, fade.Type)
			continue
		end
		local t = (now - fade.StartedAt) / FADE_TIME
		if t >= 1 then
			self.FadingParts[part] = nil
			self:RemoveDestroyedPart(part, fade.Type)
			part:Destroy()
		else
			part.Transparency = fade.StartTransparency + (1 - fade.StartTransparency) * t
		end
	end
end

function DestructionController:Init()
end

function DestructionController:Destroy()
	for part, fade in pairs(self.FadingParts) do
		if part and part.Parent then
			local handler = self[fade.Type]
			if not handler or handler.DestroyDebrisOnCleanup ~= false then
				part:Destroy()
			end
		end
	end
	self.FadingParts = {}
	for part, entry in pairs(self.ActiveParts) do
		if part and part.Parent then
			local handler = self[entry.Type]
			if not handler or handler.DestroyDebrisOnCleanup ~= false then
				part:Destroy()
			end
		end
	end
	self.ActiveParts = {}
	self.ActiveOrder = {}
	self.DestructionCounter = 0
	self._trove:Destroy()
end

return DestructionController
