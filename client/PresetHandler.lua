local BaseDestructionHandler = require(script.Parent.BaseDestructionHandler)

local PresetHandler = setmetatable({}, {__index = BaseDestructionHandler})
PresetHandler.__index = PresetHandler

function PresetHandler.new(controller)
	local self = BaseDestructionHandler.new(controller)
	setmetatable(self, PresetHandler)
	self.TypeName = "PresetHandler"
	self.DestroyDebrisOnCleanup = false
	self.SupportsIdleAnchor = false
	return self
end

local function collectParts(target)
	local parts = {}
	if target:IsA("BasePart") then
		table.insert(parts, target)
	end
	for _, desc in ipairs(target:GetDescendants()) do
		if desc:IsA("BasePart") then
			table.insert(parts, desc)
		end
	end
	return parts
end

function PresetHandler:_getSessionKey(data, target)
	return target
end

function PresetHandler:_onHandleDestroy(data, target, entry, sessionKey)
	if not self:_isWithinRange(target) then return end
	for _, part in ipairs(collectParts(target)) do
		self:_registerDebris(sessionKey, part)
	end
end

return PresetHandler
