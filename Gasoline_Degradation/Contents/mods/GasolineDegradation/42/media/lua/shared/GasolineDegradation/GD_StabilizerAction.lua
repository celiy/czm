--[[
    Gasoline Degradation - "Add fuel stabilizer" timed action

    GDAddStabilizer:new(character, item, object, part): exactly one of item
    (a gas can or any item holding gasoline), object (a placed barrel or any
    placed fluid container) or part (a vehicle part holding gasoline) is set.
    The work happens in complete(), which runs in singleplayer and on the
    server (see GD.treat).
]]

require "TimedActions/ISBaseTimedAction"
require "GasolineDegradation/GD_Stabilizer"

local GD = GasolineDegradation

GDAddStabilizer = ISBaseTimedAction:derive("GDAddStabilizer")

function GDAddStabilizer:target()
    if self.item then return "item", self.item end
    if self.object then return "object", self.object end
    if self.part then return "part", self.part end
    return nil, nil
end

function GDAddStabilizer:isValid()
    local kind, obj = self:target()
    if not kind then return false end
    if kind == "item" and not self.character:getInventory():contains(obj, true) then return false end
    if kind == "object" and obj:getObjectIndex() == -1 then return false end
    if isClient() then return true end
    return GD.treatProblem(kind, obj, self.character) == nil
end

function GDAddStabilizer:waitToStart()
    if self.object then
        self.character:faceThisObject(self.object)
    elseif self.part and self.part:getVehicle() then
        self.character:faceThisObject(self.part:getVehicle())
    else
        return false
    end
    return self.character:shouldBeTurning()
end

function GDAddStabilizer:update()
    if self.bottle then self.bottle:setJobDelta(self:getJobDelta()) end
    self.character:setMetabolicTarget(Metabolics.LightDomestic)
end

function GDAddStabilizer:start()
    self.bottle = GD.stabilizerBottles(self.character)[1]
    if self.part then
        self:setActionAnim("refuelgascan")
    else
        self:setActionAnim("MixFluids")
    end
    if self.bottle then
        self:setOverrideHandModels(self.bottle:getStaticModel(), nil)
        self.bottle:setJobType(getText("ContextMenu_GD_AddStabilizer"))
    end
    self.sound = self.character:playSound("TransferLiquid")
end

function GDAddStabilizer:stopSound()
    if self.sound and self.character:getEmitter():isPlaying(self.sound) then
        self.character:stopOrTriggerSound(self.sound)
    end
    if self.bottle then self.bottle:setJobDelta(0) end
end

function GDAddStabilizer:stop()
    self:stopSound()
    ISBaseTimedAction.stop(self)
end

function GDAddStabilizer:perform()
    self:stopSound()
    ISBaseTimedAction.perform(self)
end

function GDAddStabilizer:complete()
    local kind, obj = self:target()
    if not kind then return false end
    return GD.treat(kind, obj, self.character)
end

function GDAddStabilizer:getDuration()
    if self.character:isTimedActionInstant() then return 1 end
    return 120
end

function GDAddStabilizer:new(character, item, object, part)
    local o = ISBaseTimedAction.new(self, character)
    o.item = item
    o.object = object
    o.part = part
    o.stopOnWalk = true
    o.stopOnRun = true
    o.maxTime = o:getDuration()
    return o
end
