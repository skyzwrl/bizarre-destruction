local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShapeUtils = require(Shared.ShapeUtils)

local MAX_EFFECT_DISTANCE = 200

local BaseDestructionHandler = {}
BaseDestructionHandler.__index = BaseDestructionHandler

function BaseDestructionHandler.new(controller)
	local self = setmetatable({}, BaseDestructionHandler)
	self.Controller = controller
	self.Callbacks = {}
	self.Sessions = {}
	self.TargetState = {}
	self.TypeName = "BaseDestructionHandler"
	self.DestroyDebrisOnCleanup = true
	self.SupportsIdleAnchor = true
	return self
end

function BaseDestructionHandler:RegisterCallback(name, fn)
	local list = self.Callbacks[name]
	if not list then list = {}; self.Callbacks[name] = list end
	table.insert(list, fn)
end

function BaseDestructionHandler:UnregisterCallback(name, fn)
	local list = self.Callbacks[name]
	if not list then return end
	for i = #list, 1, -1 do
		if list[i] == fn then table.remove(list, i) end
	end
end

function BaseDestructionHandler:FireCallback(name, ...)
	local list = self.Callbacks[name]
	if not list then return end
	for _, fn in ipairs(list) do
		task.spawn(fn, ...)
	end
end

function BaseDestructionHandler:_resolveTarget(data)
	if typeof(data) == "Instance" then return data end
	if type(data) == "table" then return data.Target end
	return nil
end

function BaseDestructionHandler:_ensureSession(sessionKey, target)
	local entry = self.Sessions[sessionKey]
	if entry then return entry end
	entry = { Target = target, Debris = {} }
	self.Sessions[sessionKey] = entry
	return entry
end

function BaseDestructionHandler:_ensureTargetState(target)
	local ts = self.TargetState[target]
	if ts then return ts end
	ts = {
		SessionKeys = {},
		Original = self:_captureOriginal(target),
	}
	ts.AncestryConn = target.AncestryChanged:Connect(function()
		if not target.Parent then
			self:_purgeTarget(target)
		end
	end)
	self.TargetState[target] = ts
	return ts
end

function BaseDestructionHandler:_registerDebris(sessionKey, part)
	local entry = self.Sessions[sessionKey]
	if not entry then return false end
	if not self.Controller:AddDestroyedPart(part, self.TypeName) then
		return false
	end
	table.insert(entry.Debris, part)
	self:FireCallback("OnSpawn", part, sessionKey)
	return true
end

function BaseDestructionHandler:_cleanupSession(sessionKey)
	local entry = self.Sessions[sessionKey]
	if not entry then return end
	for _, part in ipairs(entry.Debris) do
		if part and part.Parent then
			self.Controller:RemoveDestroyedPart(part, self.TypeName)
			if self.DestroyDebrisOnCleanup then
				part:Destroy()
			end
		end
	end
	local ts = self.TargetState[entry.Target]
	if ts then ts.SessionKeys[sessionKey] = nil end
	self.Sessions[sessionKey] = nil
end

function BaseDestructionHandler:_releaseTargetIfUnused(target)
	local ts = self.TargetState[target]
	if not ts then return end
	for _ in pairs(ts.SessionKeys) do return end
	if ts.AncestryConn then ts.AncestryConn:Disconnect() end
	if ts.Original and self._restoreOriginal then self:_restoreOriginal(target, ts.Original) end
	self.TargetState[target] = nil
end

function BaseDestructionHandler:_purgeTarget(target)
	local ts = self.TargetState[target]
	if not ts then return end
	local keys = {}
	for sk in pairs(ts.SessionKeys) do table.insert(keys, sk) end
	for _, sk in ipairs(keys) do
		self:_cleanupSession(sk)
	end
	if ts.AncestryConn then ts.AncestryConn:Disconnect() end
	self.TargetState[target] = nil
end

function BaseDestructionHandler:_getLocalCharacterPosition()
	local lp = Players.LocalPlayer
	if not lp then return nil end
	local char = lp.Character
	if not char then return nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	return hrp and hrp.Position or nil
end

function BaseDestructionHandler:_getTargetPosition(target)
	if target:IsA("BasePart") then return target.Position end
	if target:IsA("Model") then
		local ok, pos = pcall(function() return target:GetPivot().Position end)
		if ok then return pos end
	end
	for _, desc in ipairs(target:GetDescendants()) do
		if desc:IsA("BasePart") then return desc.Position end
	end
	return nil
end

function BaseDestructionHandler:_isWithinRange(target)
	local here = self:_getLocalCharacterPosition()
	if not here then return true end
	local there = self:_getTargetPosition(target)
	if not there then return true end
	return (here - there).Magnitude <= MAX_EFFECT_DISTANCE
end

function BaseDestructionHandler:HandleOptimisationDelete(part)
	self.Controller:_startFade(part, self.TypeName)
end

function BaseDestructionHandler:HandleInactiveState(part, stateTF)
	if not part or not part.Parent then return end
	part.Anchored = stateTF
end

function BaseDestructionHandler:HandleDestroy(data)
	local target = self:_resolveTarget(data)
	if not target or not target.Parent then return end
	local sessionKey = self:_getSessionKey(data, target)
	if sessionKey == nil then return end

	self:FireCallback("OnDestroyStart", data, target, sessionKey)

	local entry = self:_ensureSession(sessionKey, target)
	local ts = self:_ensureTargetState(target)
	ts.SessionKeys[sessionKey] = true

	self:_onHandleDestroy(data, target, entry, sessionKey)
	self:FireCallback("OnDestroy", data, target, sessionKey)
end

function BaseDestructionHandler:HandleRegenerate(data)
	local target = self:_resolveTarget(data)
	if not target then return end
	local sessionKey = self:_getSessionKey(data, target)
	if sessionKey == nil then return end

	self:FireCallback("OnRegenStart", data, target, sessionKey)

	self:_cleanupSession(sessionKey)
	self:_releaseTargetIfUnused(target)

	self:FireCallback("OnRegen", data, target, sessionKey)
end

function BaseDestructionHandler:_getSessionKey(data, target)
	error("BaseDestructionHandler:_getSessionKey must be implemented by subclass", 2)
end

function BaseDestructionHandler:_captureOriginal(target)
	return nil
end

function BaseDestructionHandler:_onHandleDestroy(data, target, entry, sessionKey)
	error("BaseDestructionHandler:_onHandleDestroy must be implemented by subclass", 2)
end

return BaseDestructionHandler
