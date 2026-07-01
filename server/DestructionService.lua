local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StandData = require(Shared.Modules:WaitForChild("StandData"))
local StandlessConfig = require(Shared.Config:WaitForChild("StandlessConfig"))
local FrameworkFolder = Shared:WaitForChild("Framework")
local PoolManager = require(FrameworkFolder:WaitForChild("PoolManager"))
local CombatPackets = require(Shared.Packets.CombatPackets)
local DestructionPackets = require(Shared.Packets.DestructionPackets)
local ShapeUtils = require(Shared.ShapeUtils)

local VoxelHandler = require(script.VoxelService)
local PresetHandler = require(script.PresetService)

local REGEN_TIME = 30

local voxelHandler = VoxelHandler.new(REGEN_TIME)
local presetHandler = PresetHandler.new(REGEN_TIME)

task.spawn(function()
	while true do
		task.wait(1)
		voxelHandler:RunRegen()
		presetHandler:RunRegen()
	end
end)

local DestructionService = {}
DestructionService.__index = DestructionService

function DestructionService:StartClass(Player)
	local self = PoolManager:GetPool(Player.Name .. "_Character"):CreateClass(DestructionService, "DestructionService")

	self.Player = Player
	self.Character = Player.Character or Player.CharacterAdded:Wait()
	self.Destroyed = false

	self._trove:Add("Listeners", CombatPackets.M1Hit.listen(function(data, player)
		if self.Destroyed or player ~= self.Player then return end
		self:OnM1Hit(data)
	end))

	return self
end

function DestructionService.GetVoxelHandler()
	return voxelHandler
end

function DestructionService.GetPresetHandler()
	return presetHandler
end

local function normalizeLook(lookDirection)
	if typeof(lookDirection) == "Vector3" and lookDirection.Magnitude > 0.01 then
		return lookDirection.Unit
	end
	return Vector3.new(0, 0, -1)
end

local function maxComponent(size)
	return math.max(size.X, math.max(size.Y, size.Z))
end

local function isDestructionEnabled(config)
	if config == nil or config == false then return false end
	if type(config) == "table" and config.Enabled == false then return false end
	return true
end

function DestructionService.BuildShape(config, cframe, defaultSize)
	config = type(config) == "table" and config or {}
	local shapeType = string.lower(tostring(config.Shape or config.ShapeType or config.Type or "Box"))
	local offset = config.Offset or Vector3.zero
	local center = cframe.Position
	if typeof(offset) == "number" then
		center += cframe.LookVector * offset
	elseif typeof(offset) == "Vector3" then
		center = cframe:PointToWorldSpace(offset)
	end

	if shapeType == "sphere" or shapeType == "ball" then
		local radius = config.Radius
		if not radius then
			local configuredSize = config.Size
			if typeof(configuredSize) == "Vector3" then
				radius = maxComponent(configuredSize) * 0.5
			elseif typeof(configuredSize) == "number" then
				radius = configuredSize * 0.5
			end
		end
		radius = radius or maxComponent(defaultSize) * 0.5
		return ShapeUtils.Sphere(center, radius)
	end

	local size = config.Size
	if typeof(size) == "number" then
		size = Vector3.new(size, size, size)
	elseif typeof(size) ~= "Vector3" then
		size = defaultSize
	end
	return ShapeUtils.Box(CFrame.lookAt(center, center + cframe.LookVector), size)
end

function DestructionService.ProcessShape(shape, rootPosition, lookDirection, options)
	if not shape then return end
	options = type(options) == "table" and options or {}
	local dir = normalizeLook(lookDirection)
	local packetData = ShapeUtils.ToPacket(shape)
	packetData.ShapeLook = dir
	if options.HitShape ~= false then
		DestructionPackets.HitShape.sendToAll(packetData)
	end
	if options.Voxel ~= false then
		voxelHandler:ProcessHits(shape, rootPosition, dir)
	end
	if options.Preset ~= false then
		presetHandler:ProcessHits(shape, rootPosition)
	end
end

function DestructionService.ProcessImpact(config, hitPosition, lookDirection, defaultSize)
	if not isDestructionEnabled(config) then return end
	local dir = normalizeLook(lookDirection)
	local cf = CFrame.lookAt(hitPosition, hitPosition + dir)
	local shape = DestructionService.BuildShape(config, cf, defaultSize or Vector3.new(4, 4, 4))
	DestructionService.ProcessShape(shape, hitPosition, dir, config)
end

function DestructionService.ProcessProjectileImpact(projectile, hitResult)
	if not projectile or not hitResult then return end
	local extra = projectile.ExtraData or {}
	local config = extra.Destruction or extra.VoxelDestruction
	if not isDestructionEnabled(config) then return end
	config = type(config) == "table" and config or {}
	if hitResult.Projectile then return end
	if hitResult.Entity and config.OnEntityHit ~= true then return end

	local travel = projectile.EndPosition - projectile.Origin
	local dir = travel.Magnitude > 0.01 and travel.Unit or normalizeLook(hitResult.Normal and -hitResult.Normal or nil)
	local radius = config.Radius or ((projectile.HitboxRadius or 2) * (config.RadiusMultiplier or 1.5))
	local defaultSize = Vector3.new(radius * 2, radius * 2, radius * 2)
	DestructionService.ProcessImpact(config, hitResult.Position or projectile.Position, dir, defaultSize)
end

function DestructionService:GetCombatConfig()
	local char = self.Player.Character
	if not char then return nil end
	local standName = char:GetAttribute("StandName") or ""
	local standState = char:GetAttribute("StandState") or "Hidden"
	if standName ~= "" and (standState == "Idle" or standState == "Combat") then
		local standData = StandData.Get(standName)
		if standData then
			return standData.CombatConfig
		end
	end
	return StandlessConfig.CombatConfig
end

function DestructionService:OnM1Hit(data)
	local config = self:GetCombatConfig()
	if not config then return end
	if data.Combo ~= config.MaxCombo then return end

	local character = self.Player.Character
	if not character then return end
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not rootPart then return end

	local destructionConfig = config.M1Destruction
	if destructionConfig == false or (type(destructionConfig) == "table" and destructionConfig.Enabled == false) then return end

	local hitboxOffset = config.HitboxOffset or 3
	local boxCFrame = rootPart.CFrame * CFrame.new(0, 0, -hitboxOffset)
	local boxSize = config.HitboxSize * 1.1
	local shape
	if destructionConfig then
		shape = DestructionService.BuildShape(destructionConfig, boxCFrame, boxSize)
	else
		shape = ShapeUtils.Box(boxCFrame, boxSize)
	end

	DestructionService.ProcessShape(shape, rootPart.Position, rootPart.CFrame.LookVector, destructionConfig)
end

function DestructionService:Init()
end

function DestructionService:Destroy()
	self.Destroyed = true
	self._trove:Destroy()
end

return DestructionService