--[[
    Gasoline Degradation - fuel stabilizer

    A bottle of stabilizer treats StabilizerLitersPerBottle liters of
    gasoline. Treating a gas can, a placed barrel (any placed object with a
    fluid container) or a vehicle tank (any vehicle part holding "Gasoline",
    modded vehicles too) uses up stabilizer for the liters it holds right
    now, then marks it (GD_stab). Treated gasoline degrades
    StabilizerMultiplier times slower (GD.rateDivisor in GD_Core.lua).

    Gasoline moving between holders: the vanilla actions that move gasoline
    are wrapped. When one starts, both sides are brought up to date and the
    receiver's state is noted; when it ends (finished or cancelled halfway),
    the receiver is treated only when at least half of the gasoline it holds
    now was treated before. So pouring treated gasoline into an empty can
    keeps it treated, a small top-up does not undo a treated barrel, and the
    last half liter of a treated can does not treat a full refill.
    A holder that runs dry loses its mark.

    Everything here only runs where the gasoline really changes: singleplayer
    or the server, never on a multiplayer client.
]]

require "GasolineDegradation/GD_Core"

local GD = GasolineDegradation

GD.STABILIZER_ITEM = "GasolineDegradation.FuelStabilizer"

function GD.litersPerBottle()
    local l = GD.options().StabilizerLitersPerBottle or 200
    if l < 1 then return 1 end
    return l
end

----------------------------------------------------------------------------
-- Holders: kind "item", "object" (placed barrel...), "part" (vehicle tank)
-- or "pump" (never treated).
----------------------------------------------------------------------------

function GD.holderPetrol(kind, obj)
    if not obj then return 0 end
    if kind == "item" then
        local fc = obj:getFluidContainerFromSelfOrWorldItem()
        if not fc or fc:isEmpty() then return 0 end
        return fc:getSpecificFluidAmount(Fluid.Petrol)
    elseif kind == "object" then
        local fc = obj:getFluidContainer()
        if not fc or fc:isEmpty() then return 0 end
        return fc:getSpecificFluidAmount(Fluid.Petrol)
    elseif kind == "part" then
        if not obj:isContainer() or obj:getContainerContentType() ~= "Gasoline" then return 0 end
        return obj:getContainerContentAmount()
    end
    return 0
end

function GD.holderMd(kind, obj)
    if not obj or kind == "pump" then return nil end
    return obj:getModData()
end

function GD.holderTreated(kind, obj)
    if not obj or kind == "pump" then return false end
    if (kind == "item" or kind == "object") and not obj:hasModData() then return false end
    return GD.isTreated(obj:getModData())
end

-- Send a changed mark to multiplayer clients.
local function syncHolder(kind, obj)
    if not isServer() or not obj then return end
    if kind == "item" then
        pcall(function() obj:syncItemFields() end)
    elseif kind == "object" then
        pcall(function() obj:transmitModData() end)
    elseif kind == "part" then
        local v = obj:getVehicle()
        if v then v:transmitPartModData(obj) end
    end
end

-- Bring a holder's gasoline up to date at the current rate, before its
-- amount or its rate changes.
function GD.settleHolder(kind, obj, now)
    if not obj or not GD.isEnabled() then return end
    now = now or GD.elapsedDays()
    if kind == "item" then
        local c = obj:getContainer()
        GD.processItem(obj, now, true, c and GD.holderModData(c), c ~= nil and GD.isCarried(c))
    elseif kind == "object" then
        GD.processWorldFluid(obj, now)
    elseif kind == "part" then
        local v = obj:getVehicle()
        if v then GD.processVehicle(v, now) end
    end
end

----------------------------------------------------------------------------
-- Stabilizer bottles
----------------------------------------------------------------------------

function GD.stabilizerBottles(character)
    local found = {}
    if not character then return found end
    local list = character:getInventory():getAllTypeRecurse(GD.STABILIZER_ITEM)
    for i = 0, list:size() - 1 do
        local b = list:get(i)
        if b:getCurrentUses() > 0 then found[#found + 1] = b end
    end
    -- Use the emptiest bottles first.
    table.sort(found, function(a, b) return a:getCurrentUses() < b:getCurrentUses() end)
    return found
end

-- Liters of gasoline one use of a bottle treats.
function GD.litersPerUse(bottle)
    local max = bottle and bottle:getMaxUses() or 100
    if max < 1 then max = 1 end
    return GD.litersPerBottle() / max
end

-- Liters the stabilizer a character carries can still treat.
function GD.stabilizerLiters(character)
    local total = 0
    for _, b in ipairs(GD.stabilizerBottles(character)) do
        total = total + b:getCurrentUses() * GD.litersPerUse(b)
    end
    return total
end

-- Uses up stabilizer for `liters`. Returns false (and uses nothing) when
-- the character does not carry enough.
function GD.consumeStabilizer(character, liters)
    local bottles = GD.stabilizerBottles(character)
    local have = 0
    for _, b in ipairs(bottles) do have = have + b:getCurrentUses() * GD.litersPerUse(b) end
    if have + 0.0001 < liters then return false end
    local left = liters
    for _, b in ipairs(bottles) do
        if left <= 0.0001 then break end
        local per = GD.litersPerUse(b)
        local cur = b:getCurrentUses()
        local need = math.ceil(left / per - 0.0001)
        local take = math.min(cur, need)
        b:setCurrentUses(cur - take)
        left = left - take * per
        if cur - take <= 0 then
            local c = b:getContainer()
            if c then
                c:Remove(b)
                if isServer() then sendRemoveItemFromContainer(c, b) end
            end
        elseif isServer() then
            b:syncItemFields()
        end
    end
    return true
end

----------------------------------------------------------------------------
-- Treating
----------------------------------------------------------------------------

-- Why a holder cannot be treated right now, or nil when it can.
-- "disabled", "nothing" (no gasoline), "treated", "short" (not enough stabilizer).
function GD.treatProblem(kind, obj, character)
    if not GD.stabilizerEnabled() then return "disabled" end
    if GD.holderPetrol(kind, obj) <= 0 then return "nothing" end
    if GD.holderTreated(kind, obj) then return "treated" end
    if GD.stabilizerLiters(character) + 0.0001 < GD.holderPetrol(kind, obj) then return "short" end
    return nil
end

-- Treats a holder with stabilizer the character carries. True on success.
function GD.treat(kind, obj, character)
    if not obj or kind == "pump" or not GD.stabilizerEnabled() then return false end
    local now = GD.elapsedDays()
    -- Everything before now degrades at the untreated rate.
    GD.settleHolder(kind, obj, now)
    if GD.treatProblem(kind, obj, character) then return false end
    if not GD.consumeStabilizer(character, GD.holderPetrol(kind, obj)) then return false end
    local md = obj:getModData()
    md[GD.STAB_KEY] = true
    if md[GD.KEY] == nil then md[GD.KEY] = now end
    syncHolder(kind, obj)
    GD.log("treated", kind, string.format("%.2f L", GD.holderPetrol(kind, obj)))
    return true
end

----------------------------------------------------------------------------
-- Gasoline moving between holders
----------------------------------------------------------------------------

function GD.mixBegin(srcKind, src, dstKind, dst)
    local now = GD.elapsedDays()
    GD.settleHolder(srcKind, src, now)
    GD.settleHolder(dstKind, dst, now)
    return {
        srcTreated = GD.holderTreated(srcKind, src),
        dstTreated = GD.holderTreated(dstKind, dst),
        dstBefore = GD.holderPetrol(dstKind, dst),
    }
end

function GD.mixEnd(st, srcKind, src, dstKind, dst)
    local after = GD.holderPetrol(dstKind, dst)
    local moved = after - st.dstBefore
    if moved > 0.0001 then
        local treated = (st.dstTreated and st.dstBefore or 0) + (st.srcTreated and moved or 0)
        local md = dst:getModData()
        if treated * 2 >= after then md[GD.STAB_KEY] = true else md[GD.STAB_KEY] = nil end
        -- Gasoline poured into an empty holder starts its clock now.
        if st.dstBefore <= 0 then md[GD.KEY] = GD.elapsedDays() end
        syncHolder(dstKind, dst)
    end
    if src and srcKind ~= "pump" and GD.holderPetrol(srcKind, src) <= 0 and GD.holderTreated(srcKind, src) then
        src:getModData()[GD.STAB_KEY] = nil
        syncHolder(srcKind, src)
    end
end

-- The kind of a fluid container's owner (ISFluidContainer:getOwner()).
local function ownerKind(owner)
    if not owner then return nil end
    if instanceof(owner, "InventoryItem") then return "item" end
    if instanceof(owner, "IsoObject") then return "object" end
    return nil
end

local function fluidOwner(c)
    if not c or not c.getOwner then return nil end
    local ok, owner = pcall(function() return c:getOwner() end)
    if ok then return owner end
    return nil
end

-- Each entry: action class name, file, function(self) -> srcKind, src, dstKind, dst
GD.MIX_ACTIONS = {
    { "ISFluidTransferAction", "Fluids/ISFluidTransferAction", function(a)
        local s, d = fluidOwner(a.source), fluidOwner(a.target)
        return ownerKind(s), s, ownerKind(d), d
    end },
    { "ISAddFluidFromItemAction", "TimedActions/ISAddFluidFromItemAction", function(a)
        return "item", a.itemFrom, "object", a.objectTo
    end },
    { "ISAddGasolineToVehicle", "Vehicles/TimedActions/ISAddGasolineToVehicle", function(a)
        return "item", a.item, "part", a.part
    end },
    { "ISTakeGasolineFromVehicle", "Vehicles/TimedActions/ISTakeGasolineFromVehicle", function(a)
        return "part", a.part, "item", a.item
    end },
    { "ISRefuelFromGasPump", "Vehicles/TimedActions/ISRefuelFromGasPump", function(a)
        return "pump", a.fuelStation, "part", a.part
    end },
    { "ISTakeFuel", "TimedActions/ISTakeFuel", function(a)
        return "pump", a.fuelStation, "item", a.petrolCan
    end },
}

local function wrapBegin(class, method, sides)
    local original = class[method]
    if not original then return end
    class[method] = function(self, ...)
        if not isClient() and GD.isEnabled() and not self.gdMix then
            local ok, err = pcall(function()
                local sk, s, dk, d = sides(self)
                if dk and d and sk then
                    self.gdMix = { sk = sk, s = s, dk = dk, d = d, st = GD.mixBegin(sk, s, dk, d) }
                end
            end)
            if not ok then print("[GasolineDegradation] stabilizer hook failed: " .. tostring(err)) end
        end
        return original(self, ...)
    end
end

local function wrapEnd(class, method)
    local original = class[method]
    if not original then return end
    class[method] = function(self, ...)
        local r = original(self, ...)
        local m = self.gdMix
        if m and not m.done then
            m.done = true
            local ok, err = pcall(GD.mixEnd, m.st, m.sk, m.s, m.dk, m.d)
            if not ok then print("[GasolineDegradation] stabilizer hook failed: " .. tostring(err)) end
        end
        return r
    end
end

function GD.hookMixActions()
    for _, entry in ipairs(GD.MIX_ACTIONS) do
        pcall(require, entry[2])
        local class = _G[entry[1]]
        if class and not class.gdMixHooked then
            class.gdMixHooked = true
            wrapBegin(class, "start", entry[3])
            wrapBegin(class, "serverStart", entry[3])
            wrapEnd(class, "complete")
            wrapEnd(class, "stop")
            wrapEnd(class, "serverStop")
        end
    end
end

GD.hookMixActions()
