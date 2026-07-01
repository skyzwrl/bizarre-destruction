local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local DestructionPackets = require(Shared.Packets.DestructionPackets)
local ShapeUtils = require(Shared.ShapeUtils)
local BaseDestructionService = require(script.Parent.BaseDestructionService)

local PRESET_THROW_FORCE = 8
local PRESET_UPWARD_FORCE = 4

local PresetHandler = setmetatable({}, {__index = BaseDestructionService})
PresetHandler.__index = PresetHandler

function PresetHandler.new(regenTime)
	local self = BaseDestructionService.new("Preset", regenTime)
	setmetatable(self, PresetHandler)
	return self
end

local function getPartsInObject(obj)
	if obj:IsA("BasePart") then
		return {obj}
	end
	local parts = {}
	for _, desc in ipairs(obj:GetDescendants()) do
		if desc:IsA("BasePart") then
			table.insert(parts, desc)
		end
	end
	return parts
end

local function objectOverlapsShape(obj, shape)
	local parts = getPartsInObject(obj)
	for _, part in ipairs(parts) do
		if ShapeUtils.OverlapsPart(shape, part) then
			return true
		end
	end
	return false
end

function PresetHandler:_getCandidates()
	local list = {}
	for _, obj in ipairs(self.Folder:GetChildren()) do
		if obj:GetAttribute("Destroyed") then continue end
		table.insert(list, obj)
	end
	return list
end

function PresetHandler:_isCandidateHit(obj, shape)
	return objectOverlapsShape(obj, shape)
end

function PresetHandler:_destroyTarget(obj, shape, rootPosition)
	obj:SetAttribute("Destroyed", true)

	local parts = getPartsInObject(obj)
	local stored = {}

	for _, part in ipairs(parts) do
		table.insert(stored, {
			Part = part,
			CFrame = part.CFrame,
			CanCollide = part.CanCollide,
		})

		local rawDir = (part.Position - rootPosition)
		local dir = Vector3.new(rawDir.X, 0, rawDir.Z)
		if dir.Magnitude < 0.01 then
			dir = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5)
		end
		dir = dir.Unit

		part.Anchored = false
		part.CanCollide = true
		part:ApplyImpulse(dir * part:GetMass() * PRESET_THROW_FORCE + Vector3.new(0, part:GetMass() * PRESET_UPWARD_FORCE, 0))

		if part:IsA("MeshPart") then
			part.AssemblyLinearVelocity = dir * PRESET_THROW_FORCE * 5 + Vector3.new(0, PRESET_UPWARD_FORCE * 3, 0)
			part.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5).Unit * 10
		end
	end

	self:TrackRecord(obj, { Target = obj, Parts = stored })

	local packetData = ShapeUtils.ToPacket(shape)
	packetData.Target = obj
	DestructionPackets.PresetDestroy.sendToAll(packetData)
end

function PresetHandler:_regenerateRecord(obj, data)
	if not obj or not obj.Parent then
		return true
	end

	for _, entry in ipairs(data.Parts) do
		if entry.Part and entry.Part.Parent then
			entry.Part.CFrame = entry.CFrame
			entry.Part.Anchored = true
			entry.Part.CanCollide = entry.CanCollide
		end
	end

	obj:SetAttribute("Destroyed", false)
	DestructionPackets.PresetRegenerate.sendToAll(obj)
	return true
end

return PresetHandler