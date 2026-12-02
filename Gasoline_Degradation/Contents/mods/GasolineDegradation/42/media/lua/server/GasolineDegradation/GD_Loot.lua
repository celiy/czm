--[[
    Gasoline Degradation - fuel stabilizer loot

    The stabilizer spawns only in auto repair shops: rooms the map names
    "mechanic". The vanilla loot tables could not be used: the game points
    the "garage" room at the same table, and most "garage" rooms are home
    garages, and the shop tool list only reaches a few shelves, so a sane
    chance there gave almost nothing.

    Instead, when the game fills a shelf, counter, crate or tool cabinet in
    a mechanic room, it rolls for bottles. The chance is the sandbox
    StabilizerPerShop (average bottles per shop, default 1.5) divided by how
    many of those containers the shop has, so a small shop and a big one get
    about the same on average. Nothing is guaranteed: some shops get none,
    some get 3. Loot respawn refills roll again like any other loot.
]]

require "GasolineDegradation/GD_Stabilizer"

if isClient() then return end

local GD = GasolineDegradation

GD.STAB_ROOM = "mechanic"
GD.STAB_CONTAINERS = {
    counter = true, metal_shelves = true, shelves = true, toolcabinet = true,
    crate = true, smallcrate = true, smallbox = true, cardboardbox = true,
}

function GD.stabilizerPerShop()
    local o = GD.options()
    if o.FuelStabilizer == false then return 0 end
    local n = o.StabilizerPerShop or 1.5
    if n < 0 then return 0 end
    return n
end

local shopCounts = {} -- "x,y" of a building -> eligible containers (fully loaded shops only)

local function buildingOf(container)
    local sq = container and container:getSourceGrid()
    local b = sq and sq:getBuilding()
    return b and b:getDef() or nil
end

-- Containers in the building's mechanic rooms that can get a bottle.
function GD.stabilizerShopContainers(def)
    if not def then return 0 end
    local key = def:getX() .. "," .. def:getY()
    if shopCounts[key] then return shopCounts[key] end
    local cell = getCell()
    local count, loaded = 0, true
    local rooms = def:getRooms()
    for r = 0, rooms:size() - 1 do
        local rd = rooms:get(r)
        if rd:getName() == GD.STAB_ROOM then
            local rects = rd:getRects()
            for i = 0, rects:size() - 1 do
                local rc = rects:get(i)
                for x = rc:getX(), rc:getX() + rc:getW() - 1 do
                    for y = rc:getY(), rc:getY() + rc:getH() - 1 do
                        local sq = cell:getGridSquare(x, y, rd:getZ())
                        if not sq then
                            loaded = false
                        else
                            local objs = sq:getObjects()
                            for k = 0, objs:size() - 1 do
                                local obj = objs:get(k)
                                for c = 0, obj:getContainerCount() - 1 do
                                    if GD.STAB_CONTAINERS[obj:getContainerByIndex(c):getType()] then
                                        count = count + 1
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if loaded then shopCounts[key] = count end
    return count
end

-- Bottles to add to one container being filled (0 when it is not a shop
-- shelf). Fractional chances are rolled.
function GD.stabilizerRoll(roomName, containerType, container)
    if roomName ~= GD.STAB_ROOM or not GD.STAB_CONTAINERS[containerType] then return 0 end
    if not GD.isEnabled() then return 0 end
    local perShop = GD.stabilizerPerShop()
    if perShop <= 0 then return 0 end
    local n = math.max(1, GD.stabilizerShopContainers(buildingOf(container)))
    local p = perShop / n
    local whole = math.floor(p)
    if ZombRandFloat(0, 1) < p - whole then whole = whole + 1 end
    return whole
end

local function onFillContainer(roomName, containerType, container)
    if not container or not instanceof(container, "ItemContainer") then return end
    local ok, n = pcall(GD.stabilizerRoll, roomName, containerType, container)
    if not ok then
        print("[GasolineDegradation] stabilizer loot failed: " .. tostring(n))
        return
    end
    for _ = 1, n do container:AddItem(GD.STABILIZER_ITEM) end
end

Events.OnFillContainer.Add(onFillContainer)
