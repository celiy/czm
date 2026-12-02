--[[
    Gasoline Degradation - fuel stabilizer menus

    "Add Fuel Stabilizer" shows up when the player carries a stabilizer
    bottle and right-clicks:
      * an item holding gasoline (gas can, bottle...), in the inventory or a
        loot container;
      * a placed object holding gasoline (barrels, modded tanks...);
      * a vehicle: in the context menu and the vehicle radial menu, once per
        part that holds gasoline (vanilla and modded vehicles alike, extra
        tanks included).
    Treated gasoline shows a greyed "Fuel stabilized" line instead.
]]

require "GasolineDegradation/GD_StabilizerAction"

local GD = GasolineDegradation
GD.Menu = GD.Menu or {}
local Menu = GD.Menu

local function liters(x)
    return string.format("%.1f", x)
end

local function tooltip(option, title, text)
    local t = ISToolTip:new()
    t:initialise()
    t:setVisible(false)
    t:setName(title)
    t.description = text
    option.toolTip = t
end

-- Queues the walk (or transfer) and the action.
function Menu.onTreat(player, kind, obj)
    if kind == "item" then
        ISInventoryPaneContextMenu.transferIfNeeded(player, obj)
        ISTimedActionQueue.add(GDAddStabilizer:new(player, obj, nil, nil))
    elseif kind == "object" then
        if luautils.walkAdj(player, obj:getSquare(), true) then
            ISTimedActionQueue.add(GDAddStabilizer:new(player, nil, obj, nil))
        end
    elseif kind == "part" then
        local vehicle = obj:getVehicle()
        if player:getVehicle() then ISVehicleMenu.onExit(player) end
        if obj:getArea() then
            ISTimedActionQueue.add(ISPathFindAction:pathToVehicleArea(player, vehicle, obj:getArea()))
        else
            luautils.walkAdj(player, vehicle:getSquare(), true)
        end
        ISTimedActionQueue.add(GDAddStabilizer:new(player, nil, nil, obj))
    end
end

-- Adds the option (or the "stabilized" line) for one holder.
-- `label` is appended for vehicles with more than one gasoline part.
function Menu.addOption(context, player, kind, obj, label)
    if not GD.isEnabled() or not GD.stabilizerEnabled() then return false end
    local petrol = GD.holderPetrol(kind, obj)
    if GD.holderTreated(kind, obj) and petrol > 0 then
        local text = getText("ContextMenu_GD_Stabilized") .. (label and (" (" .. label .. ")") or "")
        local option = context:addOption(text, nil, nil)
        option.notAvailable = true
        tooltip(option, getText("ContextMenu_GD_Stabilized"),
            getText("Tooltip_GD_Stabilized", tostring(GD.stabilizerMultiplier())))
        return true
    end
    if petrol <= 0 then return false end
    if #GD.stabilizerBottles(player) == 0 then return false end
    local have = GD.stabilizerLiters(player)
    local text = getText("ContextMenu_GD_AddStabilizer") .. (label and (" (" .. label .. ")") or "")
    local option = context:addOption(text, player, Menu.onTreat, kind, obj)
    local desc = getText("Tooltip_GD_TreatNeeds", liters(petrol), liters(have))
    if have + 0.0001 < petrol then
        option.notAvailable = true
        desc = desc .. " <LINE> <RGB:1,0,0> " .. getText("Tooltip_GD_NotEnough")
    end
    tooltip(option, getText("ContextMenu_GD_AddStabilizer"), desc)
    return true
end

----------------------------------------------------------------------------
-- Inventory items
----------------------------------------------------------------------------

function Menu.onInventory(playerNum, context, items)
    if not GD.isEnabled() or not GD.stabilizerEnabled() then return end
    local player = getSpecificPlayer(playerNum)
    local first = items and items[1]
    if not first then return end
    local item = first
    if not instanceof(item, "InventoryItem") then item = first.items and first.items[1] end
    if not item or not instanceof(item, "InventoryItem") then return end
    if item:getFullType() == GD.STABILIZER_ITEM then return end
    Menu.addOption(context, player, "item", item)
end

----------------------------------------------------------------------------
-- Placed objects (barrels...)
----------------------------------------------------------------------------

-- Placed objects with gasoline on the squares that were clicked.
function Menu.fluidObjects(worldobjects)
    local found, seen, squares = {}, {}, {}
    for _, wo in ipairs(worldobjects or {}) do
        local sq = wo.getSquare and wo:getSquare()
        if sq and not squares[sq] then
            squares[sq] = true
            local objs = sq:getObjects()
            for i = 0, objs:size() - 1 do
                local o = objs:get(i)
                if not seen[o] and not instanceof(o, "IsoWorldInventoryObject") and o:getFluidContainer()
                        and (GD.holderPetrol("object", o) > 0) then
                    seen[o] = true
                    found[#found + 1] = o
                end
            end
        end
    end
    return found
end

function Menu.onWorld(playerNum, context, worldobjects, test)
    if not GD.isEnabled() or not GD.stabilizerEnabled() then return end
    local player = getSpecificPlayer(playerNum)
    local objs = Menu.fluidObjects(worldobjects)
    if #objs == 0 then return end
    if test then return ISWorldObjectContextMenu.setTest() end
    for _, o in ipairs(objs) do
        Menu.addOption(context, player, "object", o, #objs > 1 and o:getFluidContainer():getTranslatedContainerName() or nil)
    end
end

----------------------------------------------------------------------------
-- Vehicles (context menu and radial menu)
----------------------------------------------------------------------------

function Menu.gasParts(vehicle)
    local parts = {}
    for i = 0, vehicle:getPartCount() - 1 do
        local part = vehicle:getPartByIndex(i)
        if part and part:isContainer() and part:getContainerContentType() == "Gasoline" then
            parts[#parts + 1] = part
        end
    end
    return parts
end

local function partLabel(part)
    local key = "IGUI_VehiclePart" .. part:getId()
    local text = getTextOrNull(key)
    return text or part:getId()
end

function Menu.fillVehicle(playerIndex, context, slice, vehicle)
    if not GD.isEnabled() or not GD.stabilizerEnabled() or not vehicle then return end
    local player = getSpecificPlayer(playerIndex)
    if not player or player:DistToProper(vehicle) >= 4 then return end
    local parts = Menu.gasParts(vehicle)
    local many = #parts > 1
    for _, part in ipairs(parts) do
        local label = many and partLabel(part) or nil
        if slice then
            if GD.treatProblem("part", part, player) == nil then
                local text = getText("ContextMenu_GD_AddStabilizer") .. (label and (" (" .. label .. ")") or "")
                slice:addSlice(text, getTexture("media/ui/vehicles/gas_refuel.png"), Menu.onTreat, player, "part", part)
            end
        elseif context then
            Menu.addOption(context, player, "part", part, label)
        end
    end
end

local function hookVehicleMenu()
    if not ISVehicleMenu or not ISVehicleMenu.FillPartMenu or ISVehicleMenu.gdStabHooked then return end
    ISVehicleMenu.gdStabHooked = true
    local original = ISVehicleMenu.FillPartMenu
    ISVehicleMenu.FillPartMenu = function(playerIndex, context, slice, vehicle, ...)
        local r = original(playerIndex, context, slice, vehicle, ...)
        local ok, err = pcall(Menu.fillVehicle, playerIndex, context, slice, vehicle)
        if not ok then print("[GasolineDegradation] stabilizer menu failed: " .. tostring(err)) end
        return r
    end
end

pcall(require, "Vehicles/ISUI/ISVehicleMenu")
hookVehicleMenu()
Events.OnFillInventoryObjectContextMenu.Add(Menu.onInventory)
Events.OnFillWorldObjectContextMenu.Add(Menu.onWorld)
