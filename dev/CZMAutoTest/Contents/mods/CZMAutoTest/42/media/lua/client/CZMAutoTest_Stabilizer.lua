--[[
    CZM Auto Test - fuel stabilizer (Gasoline Degradation)

    Suites (CZM_TEST_MODE):
      gd_stab       item, loot table, treating cans / barrels / vehicle tanks,
                    the decay rate, every way gasoline moves between holders,
                    menus and sandbox options (vanilla game only)
      gd_stab_ki5   the same on KI5 vehicles: M923 (one tank), M49A2C with the
                    tanker add-on (two gasoline parts) and the ISO tanker trailer
      gd_stab_loot  measures how many bottles auto repair shops really get
]]

CZM_TEST_SUITES = CZM_TEST_SUITES or {}

local ITEM = "GasolineDegradation.FuelStabilizer"
local DAY7_PLAIN = 0.05 ^ (7 / 14)       -- lifetime 14 in tests
local DAY7_TREATED = 0.05 ^ (7 / 14 / 3) -- default multiplier 3

local function GD() return GasolineDegradation end

local function newCan(liters)
    local item = instanceItem("Base.PetrolCan")
    local fc = item:getFluidContainer()
    fc:Empty()
    if liters > 0 then fc:addFluid(Fluid.Petrol, liters) end
    return item
end

local function petrol(item)
    local fc = item and item:getFluidContainerFromSelfOrWorldItem()
    if not fc or fc:isEmpty() then return 0 end
    return fc:getSpecificFluidAmount(Fluid.Petrol)
end

local function fcOf(x)
    if instanceof(x, "InventoryItem") then return x:getFluidContainerFromSelfOrWorldItem() end
    return x:getFluidContainer()
end

local function treated(md) return md ~= nil and md.GD_stab == true end
local function itemTreated(item) return item:hasModData() and treated(item:getModData()) end

local function clearBottles(player)
    local inv = player:getInventory()
    local list = inv:getAllTypeRecurse(ITEM)
    for i = list:size() - 1, 0, -1 do
        local b = list:get(i)
        if b:getContainer() then b:getContainer():Remove(b) end
    end
end

-- Test cans weigh 10 kg each: an overloaded player moves almost no
-- gasoline (vanilla limits transfers by free carry weight) and walks slowly.
local function clearCans(player)
    local inv = player:getInventory()
    local items = inv:getItems()
    for i = items:size() - 1, 0, -1 do
        local it = items:get(i)
        if it:getFluidContainer() then inv:Remove(it) end
    end
end

local function drop(player, ...)
    for _, it in ipairs({ ... }) do
        if it and it:getContainer() then it:getContainer():Remove(it) end
    end
end

-- A zombie biting the test player cancels timed actions, as in a real game.
local function clearZombies(player, radius)
    local zs = getCell():getZombieList()
    for i = zs:size() - 1, 0, -1 do
        local z = zs:get(i)
        if z and z:DistTo(player) < (radius or 40) then
            z:removeFromWorld()
            z:removeFromSquare()
        end
    end
end

local function giveBottle(player, uses)
    local b = instanceItem(ITEM)
    if uses then b:setCurrentUses(uses) end
    player:getInventory():AddItem(b)
    return b
end

local function bottleUses(player)
    local total, n = 0, 0
    local list = player:getInventory():getAllTypeRecurse(ITEM)
    for i = 0, list:size() - 1 do total = total + list:get(i):getCurrentUses(); n = n + 1 end
    return total, n
end

local function fakeContext()
    local c = { opts = {} }
    function c:addOption(name, target, fn, a1, a2, a3)
        local o = { name = name, target = target, fn = fn, args = { a1, a2, a3 } }
        self.opts[#self.opts + 1] = o
        return o
    end
    function c:find(prefix)
        local found = {}
        for _, o in ipairs(self.opts) do
            if o.name:sub(1, #prefix) == prefix then found[#found + 1] = o end
        end
        return found
    end
    return c
end

local function fakeSlice()
    local s = { slices = {} }
    function s:addSlice(text, tex, fn, a1, a2, a3)
        self.slices[#self.slices + 1] = { text = text, fn = fn, args = { a1, a2, a3 } }
    end
    return s
end

local function gasParts(vehicle)
    local parts = {}
    for i = 0, vehicle:getPartCount() - 1 do
        local p = vehicle:getPartByIndex(i)
        if p and p:isContainer() and p:getContainerContentType() == "Gasoline" then parts[#parts + 1] = p end
    end
    return parts
end

local function inVehicleSet(v)
    local it = getCell():getVehicles():iterator()
    while it:hasNext() do if it:next() == v then return true end end
    return false
end

-- Run a vanilla timed action's start and complete directly (singleplayer
-- order), without the queue or animations.
local function diag(tag, player)
    local q = ISTimedActionQueue.getTimedActionQueue(player)
    local first = q and q.queue and q.queue[1]
    local inst = "?"
    pcall(function() inst = tostring(player:isTimedActionInstant()) end)
    print(string.format("[CZM-TEST] diag %s: queue=%d first=%s javaActions=%d instant=%s paused=%s speed=%s", tag,
        q and q.queue and #q.queue or -1, first and tostring(first.Type) or "-",
        player:getCharacterActions():size(), inst, tostring(isGamePaused()), tostring(getGameSpeed())))
end

local function run(a)
    a:create()
    a:start()
    local r = a:complete()
    print(string.format("[CZM-TEST] diag free carry weight %.1f", a.character:getFreeInventoryCapacity()))
    print(string.format("[CZM-TEST] diag run %s: complete=%s itemTarget=%s tankTarget=%s", tostring(a.Type), tostring(r),
        tostring(a.itemTarget), tostring(a.tankTarget)))
    return r
end

-- Run every queued timed action now (the instant-action cheat), so tests do
-- not depend on animations.
local function setInstant(player, on)
    pcall(function() player:setTimedActionInstantCheat(on) end)
end

----------------------------------------------------------------------------
-- gd_stab
----------------------------------------------------------------------------

-- Log what happens to the stabilizer action (diagnostics).
local function traceAction()
    if not GDAddStabilizer or GDAddStabilizer.czmTraced then return end
    GDAddStabilizer.czmTraced = true
    for _, m in ipairs({ "isValid", "start", "stop", "perform", "complete", "waitToStart" }) do
        local orig = GDAddStabilizer[m]
        GDAddStabilizer[m] = function(self, ...)
            local r = orig(self, ...)
            if m == "stop" then
                local ch = self.character
                local zs, near = getCell():getZombieList(), 0
                for i = 0, zs:size() - 1 do
                    local z = zs:get(i)
                    if z and not z:isDead() and z:DistTo(ch) < 12 then near = near + 1 end
                end
                local info = ""
                pcall(function()
                    info = string.format("zombies<12=%d health=%.2f hitReaction=%s onFloor=%s sitting=%s asleep=%s aiming=%s",
                        near, ch:getHealth(), tostring(ch:getHitReaction()), tostring(ch:isOnFloor()),
                        tostring(ch:isSitOnGround()), tostring(ch:isAsleep()), tostring(ch:isAiming()))
                end)
                print("[CZM-TEST] diag stop context: " .. info)
                print("[CZM-TEST] diag stop traceback: " .. tostring(debug and debug.traceback and debug.traceback() or "n/a"))
            end
            if m ~= "isValid" or r == false then
                local kind, obj = self:target()
                print(string.format("[CZM-TEST] diag GDAddStabilizer:%s -> %s (problem=%s, moving=%s)", m, tostring(r),
                    tostring(kind and GasolineDegradation.treatProblem(kind, obj, self.character)),
                    tostring(self.character:isPlayerMoving())))
            end
            return r
        end
    end
end

CZM_TEST_SUITES.gd_stab = function(t)
    local ctx = {}
    traceAction()
    local check, queue, near, jumpDays = t.check, t.queue, t.near, t.jumpDays
    local function o() return SandboxVars.GasolineDegradation end

    queue(1, function()
        local g = GD()
        ctx.player = getSpecificPlayer(0)
        ctx.px, ctx.py, ctx.pz = math.floor(ctx.player:getX()), math.floor(ctx.player:getY()), math.floor(ctx.player:getZ())
        -- Plain curve: no recent-access delay in this suite.
        o().AccessDelay = false
        check("stabilizer code loaded", g and g.treat and g.mixBegin and GDAddStabilizer and g.Menu and true or false)
        check("default options", o().FuelStabilizer == true and o().StabilizerMultiplier == 3
            and o().StabilizerLitersPerBottle == 200 and o().StabilizerPerShop == 1.5,
            string.format("on=%s x%s %sL perShop=%s", tostring(o().FuelStabilizer), tostring(o().StabilizerMultiplier),
                tostring(o().StabilizerLitersPerBottle), tostring(o().StabilizerPerShop)))

        -- The item
        local b = instanceItem(ITEM)
        check("item exists", b ~= nil)
        if b then
            check("item is drainable with 100 uses", instanceof(b, "DrainableComboItem") and b:getMaxUses() == 100,
                tostring(b:getMaxUses()))
            check("item has its name", b:getDisplayName() == getText("ItemName_" .. ITEM) or b:getDisplayName() == "Fuel Stabilizer",
                b:getDisplayName())
            check("item has a world model", b:getWorldStaticModel() ~= nil and b:getWorldStaticModel() ~= "",
                tostring(b:getWorldStaticModel()))
        end

        -- Loot: not in any vanilla table, rolled only for mechanic room shelves
        local lists = {}
        for name, list in pairs(ProceduralDistributions.list) do
            local items = list.items or {}
            for i = 1, #items, 2 do
                if items[i] == ITEM then lists[#lists + 1] = name end
            end
        end
        check("stabilizer is in no vanilla loot table", #lists == 0, table.concat(lists, ","))
        local c = nil -- no building: the shop counts as one container
        local function rolls(room, ctype)
            local total = 0
            for _ = 1, 200 do total = total + g.stabilizerRoll(room, ctype, c) end
            return total
        end
        check("home garage shelves never roll", rolls("garage", "counter") == 0 and rolls("garage", "metal_shelves") == 0)
        check("other rooms never roll", rolls("bedroom", "counter") == 0 and rolls("toolstore", "metal_shelves") == 0)
        check("mechanic lockers and bins never roll", rolls("mechanic", "locker") == 0 and rolls("mechanic", "bin") == 0)
        local n = rolls("mechanic", "metal_shelves")
        check("a lone mechanic shelf rolls 1.5 on average", n >= 260 and n <= 340, tostring(n / 200))
        o().StabilizerPerShop = 0
        check("0 per shop: nothing", rolls("mechanic", "counter") == 0)
        o().StabilizerPerShop = 1.5
        o().FuelStabilizer = false
        check("stabilizer off: nothing spawns", rolls("mechanic", "counter") == 0)
        o().FuelStabilizer = true
    end)

    -- ---- treating a can with the action, uses consumed by liters
    queue(1, function()
        local g = GD()
        clearBottles(ctx.player)
        ctx.b1 = giveBottle(ctx.player)
        ctx.can = ctx.player:getInventory():AddItem(newCan(10))
        local act = GDAddStabilizer:new(ctx.player, ctx.can, nil, nil)
        print("[CZM-TEST] diag can action isValid=" .. tostring(act:isValid()) .. " problem=" .. tostring(g.treatProblem("item", ctx.can, ctx.player)))
        clearZombies(ctx.player)
        diag("before can action", ctx.player)
        setInstant(ctx.player, true)
        ISTimedActionQueue.add(act)
        diag("after add", ctx.player)
    end)
    queue(200, function()
        diag("200 frames later", ctx.player)
        setInstant(ctx.player, false)
        local uses = bottleUses(ctx.player)
        check("action treats a can", itemTreated(ctx.can))
        check("10 L uses 5 of 100 uses (200 L per bottle)", uses == 95, tostring(uses))
        check("treated can keeps its gasoline", near(petrol(ctx.can), 10, 0.01), string.format("%.2f", petrol(ctx.can)))
    end)

    -- ---- decay rate: treated vs plain, side by side
    queue(1, function()
        local g = GD()
        ctx.plain = ctx.player:getInventory():AddItem(newCan(10))
        local now = g.elapsedDays()
        g.settleHolder("item", ctx.plain, now)
        g.settleHolder("item", ctx.can, now)
        ctx.day0 = now
        jumpDays(7)
        now = g.elapsedDays()
        g.settleHolder("item", ctx.plain, now)
        g.settleHolder("item", ctx.can, now)
        local dt = now - ctx.day0
        local ePlain, eTreated = 10 * g.decayFactor(dt), 10 * g.decayFactor(dt / 3)
        check("plain can follows the normal curve", near(petrol(ctx.plain), ePlain, 0.03),
            string.format("%.2f L, expected %.2f", petrol(ctx.plain), ePlain))
        check("treated can degrades 3 times slower", near(petrol(ctx.can), eTreated, 0.03),
            string.format("%.2f L, expected %.2f", petrol(ctx.can), eTreated))
        check("treated keeps more than plain", petrol(ctx.can) > petrol(ctx.plain) * 2,
            string.format("%.2f vs %.2f", petrol(ctx.can), petrol(ctx.plain)))
    end)

    -- ---- treating settles the untreated time first
    queue(1, function()
        local g = GD()
        ctx.late = ctx.player:getInventory():AddItem(newCan(10))
        g.settleHolder("item", ctx.late)
        ctx.lateDay = g.elapsedDays()
        jumpDays(7)
        check("treat succeeds", g.treat("item", ctx.late, ctx.player))
        local dt = g.elapsedDays() - ctx.lateDay
        ctx.lateAt = 10 * g.decayFactor(dt)
        check("time before treating used the normal rate", near(petrol(ctx.late), ctx.lateAt, 0.03),
            string.format("%.2f L, expected %.2f", petrol(ctx.late), ctx.lateAt))
        ctx.lateDay2 = g.elapsedDays()
        -- a 2.2 L can: uses ceil(2.2 / 2) = 2 uses
    end)
    queue(1, function()
        local g = GD()
        jumpDays(7)
        g.settleHolder("item", ctx.late)
        local e = ctx.lateAt * g.decayFactor((g.elapsedDays() - ctx.lateDay2) / 3)
        check("time after treating used the slow rate", near(petrol(ctx.late), e, 0.03),
            string.format("%.2f L, expected %.2f", petrol(ctx.late), e))
    end)

    -- ---- problems: not enough, already treated, empty, combining bottles
    queue(1, function()
        local g = GD()
        clearBottles(ctx.player)
        giveBottle(ctx.player, 1) -- 2 L worth
        local c10 = ctx.player:getInventory():AddItem(newCan(10))
        check("not enough stabilizer is refused", g.treatProblem("item", c10, ctx.player) == "short"
            and not g.treat("item", c10, ctx.player) and not itemTreated(c10))
        check("a refused treat uses nothing", bottleUses(ctx.player) == 1, tostring(bottleUses(ctx.player)))
        local empty = ctx.player:getInventory():AddItem(newCan(0))
        check("an empty can cannot be treated", g.treatProblem("item", empty, ctx.player) == "nothing")
        check("a treated can cannot be treated again", g.treatProblem("item", ctx.can, ctx.player) == "treated")
        clearBottles(ctx.player)
        giveBottle(ctx.player, 3)
        giveBottle(ctx.player, 3) -- 6 + 6 L
        check("two partial bottles together treat 10 L", g.treat("item", c10, ctx.player) and itemTreated(c10))
        local uses, n = bottleUses(ctx.player)
        check("emptiest bottle used first and removed when empty", uses == 1 and n == 1,
            string.format("uses=%d bottles=%d", uses, n))
        ctx.c10 = c10
        -- water is not gasoline
        local water = instanceItem("Base.Canteen")
        water:getFluidContainer():Empty()
        water:getFluidContainer():addFluid(Fluid.Water, 0.5)
        ctx.player:getInventory():AddItem(water)
        check("water cannot be treated", g.treatProblem("item", water, ctx.player) == "nothing")
    end)

    -- ---- the mark goes away when the can runs dry
    queue(1, function()
        local g = GD()
        local fc = ctx.c10:getFluidContainer()
        fc:Empty()
        g.settleHolder("item", ctx.c10)
        check("emptied can loses the mark", not itemTreated(ctx.c10))
    end)

    -- ---- gasoline moving between cans (vanilla fluid transfer action)
    local function transfer(src, dst, amount)
        local sf, df = fcOf(src), fcOf(dst)
        local a = ISFluidTransferAction:new(ctx.player, ISFluidContainer:new(sf), sf, ISFluidContainer:new(df), df, amount)
        run(a)
    end
    queue(1, function()
        local g = GD()
        clearCans(ctx.player)
        clearBottles(ctx.player)
        giveBottle(ctx.player)
        local inv = ctx.player:getInventory()
        local function treatedCan(l)
            local c = inv:AddItem(newCan(l))
            g.treat("item", c, ctx.player)
            return c
        end
        -- a) treated into an empty can
        local src, dst = treatedCan(10), inv:AddItem(newCan(0))
        dst:getModData().GD_stab = nil
        transfer(src, dst, 4)
        check("treated poured into an empty can stays treated", itemTreated(dst) and near(petrol(dst), 4, 0.02),
            string.format("%.2f L treated=%s", petrol(dst), tostring(itemTreated(dst))))
        drop(ctx.player, dst)
        -- b) a little treated into a lot of plain: plain wins
        local plain = inv:AddItem(newCan(6))
        transfer(src, plain, 2)
        check("2 L treated into 6 L plain: not treated", near(petrol(plain), 8, 0.02) and not itemTreated(plain),
            string.format("%.2f L", petrol(plain)))
        drop(ctx.player, src, plain)
        -- c) a little plain into treated: still treated
        local tr = treatedCan(6)
        local plain2 = inv:AddItem(newCan(10))
        transfer(plain2, tr, 2)
        check("2 L plain into 6 L treated: still treated", near(petrol(tr), 8, 0.02) and itemTreated(tr),
            string.format("%.2f L", petrol(tr)))
        drop(ctx.player, tr, plain2)
        -- d) 4 L treated into 6 L plain: 40 percent, not treated
        local tr4 = treatedCan(4)
        local p6 = inv:AddItem(newCan(6))
        transfer(tr4, p6, 4)
        check("4 L treated into 6 L plain: not treated", not itemTreated(p6))
        check("the emptied source loses its mark", petrol(tr4) < 0.001 and not itemTreated(tr4),
            string.format("%.2f L treated=%s", petrol(tr4), tostring(itemTreated(tr4))))
        drop(ctx.player, tr4, p6)
        -- e) 6 L treated into 4 L plain: 60 percent, treated
        local tr6 = treatedCan(6)
        local p4 = inv:AddItem(newCan(4))
        transfer(tr6, p4, 6)
        check("6 L treated into 4 L plain: treated", near(petrol(p4), 10, 0.02) and itemTreated(p4),
            string.format("%.2f L", petrol(p4)))
        drop(ctx.player, tr6, p4)
        -- f) a stale mark on an empty can is replaced by the source's state
        local stale = inv:AddItem(newCan(0))
        stale:getModData().GD_stab = true
        local p5 = inv:AddItem(newCan(5))
        transfer(p5, stale, 5)
        check("plain into an empty can with an old mark: not treated", near(petrol(stale), 5, 0.02) and not itemTreated(stale),
            string.format("%.2f L", petrol(stale)))
        drop(ctx.player, stale, p5)
        -- g) cancelled halfway: what moved still counts
        local tr8 = treatedCan(8)
        local e2 = inv:AddItem(newCan(0))
        local sf, df = fcOf(tr8), fcOf(e2)
        local a = ISFluidTransferAction:new(ctx.player, ISFluidContainer:new(sf), sf, ISFluidContainer:new(df), df, 8)
        a:create()
        a:start()
        tr8:getFluidContainer():adjustAmount(5) -- 3 L moved before the cancel
        e2:getFluidContainer():addFluid(Fluid.Petrol, 3)
        a:stop()
        check("cancelled transfer still marks what moved", itemTreated(e2), string.format("%.2f L", petrol(e2)))
    end)

    -- ---- a placed barrel (rain collector barrel)
    queue(1, function()
        local g = GD()
        local sq = getCell():getGridSquare(ctx.px + 2, ctx.py + 2, ctx.pz)
        ctx.barrelSq = sq
        if sq then
            for i = sq:getObjects():size(), 2, -1 do sq:transmitRemoveItemFromSquare(sq:getObjects():get(i - 1)) end
            local obj = IsoObject.new(sq, "carpentry_02_54", "", false)
            sq:AddTileObject(obj)
            pcall(function() MapObjects.debugLoadChunk(math.floor(sq:getX() / 10), math.floor(sq:getY() / 10)) end)
            if not obj:getFluidContainer() then pcall(function() GameEntityFactory.CreateIsoEntityFromCellLoading(obj) end) end
            if not obj:getFluidContainer() then
                pcall(function()
                    GameEntityFactory.CreateIsoObjectEntity(obj, getScriptManager():getGameEntityScript("Base.RainCollector"), true)
                end)
            end
            print(string.format("%sdiag barrel object fluid container: %s", t.TAG, tostring(obj:getFluidContainer())))
        end
    end)
    queue(10, function()
        local g = GD()
        local sq = ctx.barrelSq
        ctx.barrel = nil
        if sq then
            for i = 0, sq:getObjects():size() - 1 do
                local obj = sq:getObjects():get(i)
                if obj:getFluidContainer() then ctx.barrel = obj end
            end
        end
        check("a rain barrel is placed", ctx.barrel ~= nil)
        if not ctx.barrel then return end
        local fc = ctx.barrel:getFluidContainer()
        fc:Empty()
        clearCans(ctx.player)
        -- pour a treated can into the empty barrel (vanilla action)
        local tcan = ctx.player:getInventory():AddItem(newCan(10))
        g.treat("item", tcan, ctx.player)
        local a = ISAddFluidFromItemAction:new(ctx.player, tcan, ctx.barrel)
        run(a)
        local got = g.holderPetrol("object", ctx.barrel)
        check("treated can poured into an empty barrel", got > 1 and g.holderTreated("object", ctx.barrel),
            string.format("%.2f L treated=%s", got, tostring(g.holderTreated("object", ctx.barrel))))
        -- a plain barrel treated with the action (instant)
        fc:Empty()
        g.settleHolder("object", ctx.barrel)
        check("an emptied barrel loses its mark", not g.holderTreated("object", ctx.barrel))
        fc:addFluid(Fluid.Petrol, 100)
        g.settleHolder("object", ctx.barrel)
        clearBottles(ctx.player)
        giveBottle(ctx.player)
        ctx.barrelUsesBefore = bottleUses(ctx.player)
        clearZombies(ctx.player)
        setInstant(ctx.player, true)
        ISTimedActionQueue.add(GDAddStabilizer:new(ctx.player, nil, ctx.barrel, nil))
    end)
    queue(200, function()
        local g = GD()
        setInstant(ctx.player, false)
        if not ctx.barrel then return end
        check("action treats a barrel", g.holderTreated("object", ctx.barrel))
        check("100 L uses half a bottle", bottleUses(ctx.player) == 50, tostring(bottleUses(ctx.player)))
        ctx.barrelDay = g.elapsedDays()
        ctx.barrelAt = g.holderPetrol("object", ctx.barrel)
        jumpDays(7)
        g.processWorldFluid(ctx.barrel, g.elapsedDays())
        local e = ctx.barrelAt * g.decayFactor((g.elapsedDays() - ctx.barrelDay) / 3)
        check("treated barrel degrades 3 times slower", near(g.holderPetrol("object", ctx.barrel), e, 0.03),
            string.format("%.2f L, expected %.2f", g.holderPetrol("object", ctx.barrel), e))
        -- barrel -> can with the fluid transfer action
        clearCans(ctx.player)
        local e3 = ctx.player:getInventory():AddItem(newCan(0))
        transfer(ctx.barrel, e3, 5)
        check("barrel to empty can keeps the mark", itemTreated(e3), string.format("%.2f L", petrol(e3)))
        -- menu on the barrel
        local cm = fakeContext()
        GD().Menu.onWorld(0, cm, { ctx.barrel }, false)
        check("world menu shows 'stabilized' on a treated barrel", #cm:find(getText("ContextMenu_GD_Stabilized")) == 1
            and cm:find(getText("ContextMenu_GD_Stabilized"))[1].notAvailable == true)
        ctx.barrel:getModData().GD_stab = nil
        local cm2 = fakeContext()
        GD().Menu.onWorld(0, cm2, { ctx.barrel }, false)
        check("world menu offers the stabilizer on a plain barrel", #cm2:find(getText("ContextMenu_GD_AddStabilizer")) == 1)
    end)

    -- ---- vehicle tank (vanilla car)
    queue(1, function()
        clearCans(ctx.player)
        local sq = getCell():getGridSquare(ctx.px, ctx.py - 4, ctx.pz)
        ctx.car = sq and addVehicleDebug("Base.CarNormal", IsoDirections.N, nil, sq)
        check("test car spawned", ctx.car ~= nil)
    end)
    queue(120, function()
        local g = GD()
        if not ctx.car then return end
        ctx.tank = ctx.car:getPartById("GasTank")
        local parts = gasParts(ctx.car)
        check("vanilla car has one gasoline part", #parts == 1 and parts[1] == ctx.tank, tostring(#parts))
        ctx.tank:setContainerContentAmount(40)
        g.processVehicle(ctx.car, g.elapsedDays())
        ctx.tank:setContainerContentAmount(40)
        clearBottles(ctx.player)
        giveBottle(ctx.player)
        -- context menu and radial menu
        ctx.player:teleportTo(ctx.car:getX() + 1.5, ctx.car:getY() + 0.5, ctx.pz)
    end)
    queue(5, function()
        local g = GD()
        if not ctx.car then return end
        local cm = fakeContext()
        g.Menu.fillVehicle(0, cm, nil, ctx.car)
        check("vehicle context menu offers the stabilizer", #cm:find(getText("ContextMenu_GD_AddStabilizer")) == 1,
            string.format("%d options, dist %.1f", #cm.opts, ctx.player:DistToProper(ctx.car)))
        local sl = fakeSlice()
        g.Menu.fillVehicle(0, nil, sl, ctx.car)
        check("vehicle radial menu offers the stabilizer", #sl.slices == 1)
        -- the full flow from the menu: walk to the tank, then treat
        local opt = cm:find(getText("ContextMenu_GD_AddStabilizer"))[1]
        clearZombies(ctx.player)
        if opt then opt.fn(opt.target, opt.args[1], opt.args[2], opt.args[3]) end
        ctx.waitedTank = 0
    end)
    for _ = 1, 10 do
        queue(60, function()
            if ctx.tank and not treated(ctx.tank:getModData()) then ctx.waitedTank = ctx.waitedTank + 60 end
        end)
    end
    queue(1, function()
        local g = GD()
        if not ctx.tank then return end
        check("menu option walks to the tank and treats it", treated(ctx.tank:getModData()),
            string.format("waited %d frames", ctx.waitedTank))
        check("40 L uses 20 uses", bottleUses(ctx.player) == 80, tostring(bottleUses(ctx.player)))
        ctx.tankDay = g.elapsedDays()
        ctx.tankAt = ctx.tank:getContainerContentAmount()
        jumpDays(7)
        g.processVehicle(ctx.car, g.elapsedDays())
        local e = ctx.tankAt * g.decayFactor((g.elapsedDays() - ctx.tankDay) / 3)
        check("treated tank degrades 3 times slower", near(ctx.tank:getContainerContentAmount(), e, 0.04),
            string.format("%.2f L, expected %.2f", ctx.tank:getContainerContentAmount(), e))
        local cm = fakeContext()
        g.Menu.fillVehicle(0, cm, nil, ctx.car)
        check("treated tank shows 'stabilized'", #cm:find(getText("ContextMenu_GD_Stabilized")) == 1)
    end)

    -- ---- tank <-> can, pump -> tank, pump -> can
    queue(1, function()
        local g = GD()
        if not ctx.tank then return end
        clearCans(ctx.player)
        -- siphon the treated tank into an empty can
        local can = ctx.player:getInventory():AddItem(newCan(0))
        local a = ISTakeGasolineFromVehicle:new(ctx.player, ctx.tank, can)
        run(a)
        check("siphoning a treated tank gives treated gasoline", petrol(can) > 1 and itemTreated(can),
            string.format("%.2f L", petrol(can)))
        -- empty the tank, refill it from a treated can
        ctx.tank:setContainerContentAmount(0)
        g.processVehicle(ctx.car, g.elapsedDays())
        check("an empty tank loses its mark", not treated(ctx.tank:getModData()))
        local a2 = ISAddGasolineToVehicle:new(ctx.player, ctx.tank, can)
        run(a2)
        check("treated can into an empty tank: treated", ctx.tank:getContainerContentAmount() > 1 and treated(ctx.tank:getModData()),
            string.format("%.2f L", ctx.tank:getContainerContentAmount()))
        -- plain can into the treated tank, more plain than treated
        ctx.tank:setContainerContentAmount(4)
        local plain = ctx.player:getInventory():AddItem(newCan(10))
        local before = ctx.tank:getContainerContentAmount()
        local a3 = ISAddGasolineToVehicle:new(ctx.player, ctx.tank, plain)
        run(a3)
        check("more plain than treated in the tank: not treated", not treated(ctx.tank:getModData()),
            string.format("%.2f -> %.2f L", before, ctx.tank:getContainerContentAmount()))
    end)
    queue(1, function()
        local g = GD()
        local cell = getCell()
        ctx.pump = nil
        for dx = -40, 40 do
            for dy = -40, 40 do
                local sq = not ctx.pump and cell:getGridSquare(ctx.px + dx, ctx.py + dy, ctx.pz)
                if sq then
                    local objs = sq:getObjects()
                    for i = 0, objs:size() - 1 do
                        if not ctx.pump and g.isGasPump(objs:get(i)) then ctx.pump = objs:get(i) end
                    end
                end
            end
        end
        check("a gas pump is near the spawn", ctx.pump ~= nil)
        if not ctx.pump then return end
        ctx.pump:setPipedFuelAmount(200)
        clearCans(ctx.player)
        -- pump -> empty can with an old mark
        local stale = ctx.player:getInventory():AddItem(newCan(0))
        stale:getModData().GD_stab = true
        local a = ISTakeFuel:new(ctx.player, ctx.pump, stale)
        run(a)
        check("pump gasoline is never treated", petrol(stale) > 1 and not itemTreated(stale),
            string.format("%.2f L", petrol(stale)))
        -- pump -> tank with a little treated gasoline
        if ctx.tank then
            ctx.tank:setContainerContentAmount(5)
            ctx.tank:getModData().GD_stab = true
            local a2 = ISRefuelFromGasPump:new(ctx.player, ctx.tank, ctx.pump)
            run(a2)
            check("filling a nearly empty treated tank at a pump: not treated", not treated(ctx.tank:getModData()),
                string.format("%.2f L", ctx.tank:getContainerContentAmount()))
        end
    end)

    -- ---- inventory menu
    queue(1, function()
        local g = GD()
        clearCans(ctx.player)
        clearBottles(ctx.player)
        local can = ctx.player:getInventory():AddItem(newCan(10))
        local cm = fakeContext()
        g.Menu.onInventory(0, cm, { can })
        check("no bottle: no option", #cm.opts == 0)
        giveBottle(ctx.player, 2) -- 4 L
        cm = fakeContext()
        g.Menu.onInventory(0, cm, { { items = { can } } })
        local opt = cm:find(getText("ContextMenu_GD_AddStabilizer"))[1]
        check("not enough: option shown but greyed", opt ~= nil and opt.notAvailable == true)
        giveBottle(ctx.player)
        cm = fakeContext()
        g.Menu.onInventory(0, cm, { can })
        opt = cm:find(getText("ContextMenu_GD_AddStabilizer"))[1]
        check("enough: option available", opt ~= nil and not opt.notAvailable)
        g.treat("item", can, ctx.player)
        cm = fakeContext()
        g.Menu.onInventory(0, cm, { can })
        check("treated can shows 'stabilized'", #cm:find(getText("ContextMenu_GD_Stabilized")) == 1)
        cm = fakeContext()
        g.Menu.onInventory(0, cm, { ctx.player:getInventory():getFirstTypeRecurse(ITEM) })
        check("no option on the bottle itself", #cm.opts == 0)
    end)

    -- ---- sandbox options
    queue(1, function()
        local g = GD()
        local o = SandboxVars.GasolineDegradation
        clearCans(ctx.player)
        clearBottles(ctx.player)
        giveBottle(ctx.player)
        o.StabilizerLitersPerBottle = 20
        local can = ctx.player:getInventory():AddItem(newCan(10))
        g.treat("item", can, ctx.player)
        check("20 L per bottle: 10 L uses half a bottle", bottleUses(ctx.player) == 50, tostring(bottleUses(ctx.player)))
        o.StabilizerLitersPerBottle = 200
        o.StabilizerMultiplier = 1
        check("multiplier 1: treated decays like plain", g.rateDivisor(can:getModData()) == 1)
        o.StabilizerMultiplier = 6
        check("multiplier 6 is read", g.rateDivisor(can:getModData()) == 6)
        o.StabilizerMultiplier = 3
        o.FuelStabilizer = false
        local can2 = ctx.player:getInventory():AddItem(newCan(10))
        local cm = fakeContext()
        g.Menu.onInventory(0, cm, { can2 })
        check("stabilizer off: no option", #cm.opts == 0)
        check("stabilizer off: cannot treat", not g.treat("item", can2, ctx.player))
        check("stabilizer off: treated gasoline stays slow", g.rateDivisor(can:getModData()) == 3)
        o.FuelStabilizer = true
        check("untreated gasoline uses the normal rate", g.rateDivisor(can2:getModData()) == 1)
        o.AccessDelay = true
    end)

    queue(1, function() t.finish() end)
end

----------------------------------------------------------------------------
-- gd_stab_ki5: modded vehicles
----------------------------------------------------------------------------

CZM_TEST_SUITES.gd_stab_ki5 = function(t)
    local ctx = { cars = {} }
    local check, queue, near, jumpDays = t.check, t.queue, t.near, t.jumpDays
    local VEHICLES = {
        { "Base.83amgeneralM923", 1 },
        { "Base.78amgeneralM49A2C", 2 },
        { "Base.isoContainer3tanker", 1 },
    }

    queue(1, function()
        SandboxVars.GasolineDegradation.AccessDelay = false
        ctx.player = getSpecificPlayer(0)
        ctx.px, ctx.py, ctx.pz = math.floor(ctx.player:getX()), math.floor(ctx.player:getY()), math.floor(ctx.player:getZ())
        for i, v in ipairs(VEHICLES) do
            local sq = getCell():getGridSquare(ctx.px - 12 + i * 8, ctx.py - 8, ctx.pz)
            local car = sq and addVehicleDebug(v[1], IsoDirections.N, nil, sq)
            check(v[1] .. " spawned", car ~= nil and car:getScript() ~= nil)
            ctx.cars[i] = { car = car, name = v[1], parts = v[2] }
        end
    end)
    queue(150, function()
        local g = GD()
        clearBottles(ctx.player)
        giveBottle(ctx.player)
        giveBottle(ctx.player)
        giveBottle(ctx.player)
        giveBottle(ctx.player)
        giveBottle(ctx.player) -- 1000 L of stabilizer
        for _, c in ipairs(ctx.cars) do
            if c.car then
                local parts = gasParts(c.car)
                local ids = {}
                for _, p in ipairs(parts) do ids[#ids + 1] = p:getId() .. "/" .. p:getContainerCapacity() end
                check(c.name .. " has " .. c.parts .. " gasoline part(s)", #parts == c.parts, table.concat(ids, ","))
                c.list = parts
                for _, p in ipairs(parts) do
                    p:setContainerContentAmount(math.min(40, p:getContainerCapacity()))
                end
                g.processVehicle(c.car, g.elapsedDays())
                for _, p in ipairs(parts) do p:setContainerContentAmount(math.min(40, p:getContainerCapacity())) end
            end
        end
    end)
    queue(1, function()
        local g = GD()
        for _, c in ipairs(ctx.cars) do
            if c.car and c.list then
                ctx.player:teleportTo(c.car:getX() + 1.5, c.car:getY() + 0.5, ctx.pz)
                local cm = fakeContext()
                g.Menu.fillVehicle(0, cm, nil, c.car)
                local opts = cm:find(getText("ContextMenu_GD_AddStabilizer"))
                check(c.name .. ": one menu option per gasoline part", #opts == #c.list,
                    string.format("%d options, dist %.1f", #opts, ctx.player:DistToProper(c.car)))
                if #c.list > 1 and #opts > 1 then
                    check(c.name .. ": options name the tanks", opts[1].name ~= opts[2].name, opts[1].name .. " | " .. opts[2].name)
                end
                for _, p in ipairs(c.list) do
                    check(c.name .. " " .. p:getId() .. " treated", g.treat("part", p, ctx.player) and treated(p:getModData()))
                end
            end
        end
        ctx.day0 = g.elapsedDays()
        jumpDays(7)
    end)
    queue(1, function()
        local g = GD()
        for _, c in ipairs(ctx.cars) do
            if c.car and c.list then
                g.processVehicle(c.car, g.elapsedDays())
                for _, p in ipairs(c.list) do
                    local start = math.min(40, p:getContainerCapacity())
                    local e = start * g.decayFactor((g.elapsedDays() - ctx.day0) / 3)
                    check(c.name .. " " .. p:getId() .. " degrades 3 times slower", near(p:getContainerContentAmount(), e, 0.04),
                        string.format("%.2f L, expected %.2f", p:getContainerContentAmount(), e))
                end
                -- siphon then refill on the first tank: the mark moves with the gasoline
                local p = c.list[1]
                local can = ctx.player:getInventory():AddItem(newCan(0))
                local a = ISTakeGasolineFromVehicle:new(ctx.player, p, can)
                run(a)
                check(c.name .. ": siphoned gasoline is treated", petrol(can) > 1 and itemTreated(can), string.format("%.2f L", petrol(can)))
            end
        end
    end)
    queue(1, function() t.finish() end)
end

----------------------------------------------------------------------------
-- gd_stab_loot: bottles per auto repair shop, none in home garages
----------------------------------------------------------------------------

CZM_TEST_SUITES.gd_stab_loot = function(t)
    local ctx = { shops = {}, results = {} }
    local check, queue = t.check, t.queue
    local REFILLS = 40
    local MAX_SHOPS = 8
    local HOME = { bedroom = true, kitchen = true, livingroom = true, bathroom = true }

    local function roomSquares(rd)
        local list = {}
        local rects = rd:getRects()
        for r = 0, rects:size() - 1 do
            local rc = rects:get(r)
            for x = rc:getX(), rc:getX() + rc:getW() - 1 do
                for y = rc:getY(), rc:getY() + rc:getH() - 1 do list[#list + 1] = { x, y, rd:getZ() } end
            end
        end
        return list
    end

    local function containersIn(rooms)
        local list = {}
        for _, rd in ipairs(rooms) do
            for _, s in ipairs(roomSquares(rd)) do
                local sq = getCell():getGridSquare(s[1], s[2], s[3])
                if sq then
                    local objs = sq:getObjects()
                    for k = 0, objs:size() - 1 do
                        local ob = objs:get(k)
                        for c = 0, ob:getContainerCount() - 1 do list[#list + 1] = ob:getContainerByIndex(c) end
                    end
                end
            end
        end
        return list
    end

    -- Average bottles a set of containers gets per fill (each refilled REFILLS times).
    local function measure(containers)
        local total, first = 0, 0
        for _, c in ipairs(containers) do
            local items = c:getItems()
            for k = 0, items:size() - 1 do if items:get(k):getFullType() == ITEM then first = first + 1 end end
            local n = 0
            for _ = 1, REFILLS do
                c:removeAllItems()
                ItemPicker.fillContainer(c, ctx.player)
                local list = c:getItems()
                for k = 0, list:size() - 1 do if list:get(k):getFullType() == ITEM then n = n + 1 end end
            end
            total = total + n / REFILLS
        end
        return total, first
    end

    queue(1, function()
        ctx.player = getSpecificPlayer(0)
        local px, py = ctx.player:getX(), ctx.player:getY()
        local all = getWorld():getMetaGrid():getBuildings()
        local shops, homes = {}, {}
        for i = 0, all:size() - 1 do
            local def = all:get(i)
            local rooms = def:getRooms()
            local mech, garage, home = {}, {}, false
            for r = 0, rooms:size() - 1 do
                local rd = rooms:get(r)
                local name = rd:getName()
                if name == "mechanic" then mech[#mech + 1] = rd
                elseif name == "garage" then garage[#garage + 1] = rd
                elseif HOME[name] then home = true end
            end
            local d = math.abs(def:getX() - px) + math.abs(def:getY() - py)
            if #mech > 0 then shops[#shops + 1] = { def = def, rooms = mech, d = d } end
            if #garage > 0 and home and #mech == 0 then homes[#homes + 1] = { def = def, rooms = garage, d = d } end
        end
        table.sort(shops, function(a, b) return a.d < b.d end)
        table.sort(homes, function(a, b) return a.d < b.d end)
        print(string.format("%sbuildings with a mechanic room: %d, homes with a garage: %d", t.TAG, #shops, #homes))
        check("the map has auto repair shops", #shops > 0)
        for i = 1, math.min(MAX_SHOPS, #shops) do ctx.shops[i] = shops[i] end
        ctx.homes = { homes[1], homes[2], homes[3] }
    end)

    local function visit(i)
        queue(1, function()
            local shop = ctx.shops[i]
            if not shop then return end
            local sqs = roomSquares(shop.rooms[1])
            local mid = sqs[math.floor(#sqs / 2) + 1]
            ctx.player:teleportTo(mid[1] + 0.5, mid[2] + 0.5, mid[3])
        end)
        queue(400, function()
            local shop = ctx.shops[i]
            if not shop then return end
            local g = GasolineDegradation
            local containers = containersIn(shop.rooms)
            local eligible = g.stabilizerShopContainers(shop.def)
            local avg, first = measure(containers)
            print(string.format("%sshop %d at %d,%d: %d containers, %d can roll, bottles per fill %.2f, first fill %d", t.TAG, i,
                shop.def:getX(), shop.def:getY(), #containers, eligible, avg, first))
            if eligible > 0 then
                ctx.results[#ctx.results + 1] = avg
                check(string.format("shop %d gets about 1.5 bottles", i), avg >= 1.0 and avg <= 2.0, string.format("%.2f", avg))
            end
        end)
    end
    for i = 1, MAX_SHOPS do visit(i) end

    local function visitHome(i)
        queue(1, function()
            local h = ctx.homes[i]
            if not h then return end
            local sqs = roomSquares(h.rooms[1])
            local mid = sqs[math.floor(#sqs / 2) + 1]
            ctx.player:teleportTo(mid[1] + 0.5, mid[2] + 0.5, mid[3])
        end)
        queue(400, function()
            local h = ctx.homes[i]
            if not h then return end
            local containers = containersIn(h.rooms)
            local avg = measure(containers)
            print(string.format("%shome garage %d at %d,%d: %d containers, bottles per fill %.2f", t.TAG, i,
                h.def:getX(), h.def:getY(), #containers, avg))
            ctx.homeContainers = (ctx.homeContainers or 0) + #containers
            check(string.format("home garage %d gets no stabilizer", i), avg == 0, string.format("%.2f", avg))
        end)
    end
    for i = 1, 3 do visitHome(i) end

    queue(1, function()
        local sum = 0
        for _, v in ipairs(ctx.results) do sum = sum + v end
        local avg = #ctx.results > 0 and sum / #ctx.results or 0
        print(string.format("%saverage bottles per shop: %.2f over %d shops", t.TAG, avg, #ctx.results))
        check("measured at least 4 shops", #ctx.results >= 4, tostring(#ctx.results))
        check("about 1.5 bottles per shop on average", avg >= 1.2 and avg <= 1.8, string.format("%.2f", avg))
        check("home garages had containers to test", (ctx.homeContainers or 0) > 0, tostring(ctx.homeContainers))
        t.finish()
    end)
end

----------------------------------------------------------------------------
-- gd_stab_model: shows the bottle (floor and hand) next to the vanilla BBQ
-- starter fluid bottle and holds the view for a screenshot
----------------------------------------------------------------------------

CZM_TEST_SUITES.gd_stab_model = function(t)
    local ctx = {}
    t.queue(1, function()
        ctx.player = getSpecificPlayer(0)
        clearZombies(ctx.player, 60)
        local ms = getScriptManager():getModelScript("GasolineDegradation.GD_FuelStabilizer")
        t.check("model script loaded", ms ~= nil)
        if ms then
            t.check("model points at the new mesh and texture", ms:getMeshName() == "WorldItems/GD_FuelStabilizer"
                and ms:getTextureName() == "WorldItems/GD_FuelStabilizer", tostring(ms:getMeshName()) .. " / " .. tostring(ms:getTextureName()))
        end
        local sq = ctx.player:getCurrentSquare()
        local x, y, z = sq:getX(), sq:getY(), sq:getZ()
        local s1 = getCell():getGridSquare(x + 1, y, z)
        local item = instanceItem(ITEM)
        t.check("bottle has its world model", item:getWorldStaticModel() == "GasolineDegradation.GD_FuelStabilizer", tostring(item:getWorldStaticModel()))
        local tex = item:getTex()
        -- Mod textures are named by their file path.
        t.check("bottle has its own icon", tex ~= nil and tostring(tex:getName()):find("Item_GD_FuelStabilizer", 1, true) ~= nil,
            tex and tostring(tex:getName()) or "no texture")
        s1:AddWorldInventoryItem(item, 0.3, 0.5, 0)
        s1:AddWorldInventoryItem(instanceItem("Base.BBQStarterFluid"), 0.7, 0.5, 0)
        local hand = ctx.player:getInventory():AddItem(ITEM)
        ctx.player:setPrimaryHandItem(hand)
        ctx.player:setDir(IsoDirections.S)
        pcall(function() for _ = 1, 6 do getCore():doZoomScroll(0, -1) end end)
        print(t.TAG .. "model view ready")
    end)
    -- Hold the view about 40 seconds so someone can look at the window.
    for _ = 1, 4 do t.queue(600, function() clearZombies(ctx.player, 60) end) end
    t.queue(1, function() t.finish() end)
end
