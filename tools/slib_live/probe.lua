local probe = {}
local zero = string.rep("0", 32)
local inventories = { "Common", "DropSlot", "Essential", "WeaponLoadOut", "PlayerEquipArmor", "FoodEquip" }

local function guid(id)
    return string.format("%08X%08X%08X%08X", id.A & 0xffffffff, id.B & 0xffffffff,
        id.C & 0xffffffff, id.D & 0xffffffff)
end

local function dynamic_item(obj)
    local id = obj:GetId()
    return { static = obj:GetStaticId():ToString(), created = guid(id.CreatedWorldId),
        ["local"] = guid(id.LocalIdInCreatedWorld) }
end

function probe.read_slot(slot, index, container)
    assert(slot:IsValid(), "Invalid slot")
    local id = slot:GetSlotId()
    assert(id.SlotIndex == index and guid(id.ContainerId.ID) == container, "Wrong inventory slot")
    local empty, count = slot:IsEmpty(), math.tointeger(slot:GetStackCount())
    if empty == true and count == 0 then return end
    assert(empty == false and count and count > 0, "Unreadable slot")
    local item = slot:GetItemId()
    local name = item.StaticId:ToString()
    local created, key = guid(item.DynamicId.CreatedWorldId), guid(item.DynamicId.LocalIdInCreatedWorld)
    local out = {}
    local resolved = slot:TryGetDynamicItemData(out)
    if key == zero then
        assert(created == zero and resolved == false, "Incomplete identity")
    else
        assert(resolved == true and count == 1, "Unresolved dynamic item")
        local obj = dynamic_item(out.OutDynamicItemData)
        assert(obj.static == name and obj.created == created and obj["local"] == key, "Dynamic item mismatch")
    end
    return { slot = index, static = name, count = count, created = created, ["local"] = key }
end

local function read_container(manager, c, child, minimum)
    assert(c:IsValid() and guid(c:GetId().ID) == child and child ~= zero, "Wrong container")
    local resolved = manager:GetContainer(c:GetId())
    assert(resolved:IsValid() and resolved:GetAddress() == c:GetAddress(), "Unresolved container")
    local size, items = math.tointeger(c:Num()), {}
    assert(size and size >= minimum and size <= 1024, "Invalid container size")
    for i = 0, size - 1 do
        local item = probe.read_slot(c:Get(i), i, child)
        if item then items[#items + 1] = item end
    end
    return size, items
end

local function reflected(name)
    local class = StaticFindObject("/Script/Pal." .. name)
    assert(class:IsValid(), "Missing class " .. name)
    local fields, functions = {}, {}
    class:ForEachProperty(function(p) fields[#fields + 1] = p:GetFName():ToString() end)
    class:ForEachFunction(function(f) functions[#functions + 1] = f:GetFName():ToString() end)
    return { fields = fields, functions = functions }
end

function probe.observe(request, ctx)
    assert(ctx and ctx.world == request.world and ctx.player == request.player, "Unexpected world or player")
    local manager = StaticFindObject("/Script/Pal.Default__PalUtility"):GetItemContainerManager(ctx.pc)
    assert(ctx.inv_data:IsValid() and manager:IsValid(), "Inventory unavailable")
    local inventory, addresses = {}, {}
    for kind, name in ipairs(inventories) do
        local out = {}
        local result = ctx.inv_data:TryGetContainerFromInventoryType(kind - 1, out)
        local c = result == true and out.OutContainer or result
        assert(c and c:IsValid(), "Missing " .. name)
        local id = guid(c:GetId().ID)
        local size, items = read_container(manager, c, id, 0)
        addresses[name] = tostring(c:GetAddress())
        inventory[name] = { id = id, capacity = size, items = items }
    end
    local eggs, classes = {}, {}
    for _, obj in ipairs(FindAllOf("PalDynamicPalEggItemDataBase") or {}) do
        assert(obj:IsValid(), "Unreadable dynamic egg")
        eggs[#eggs + 1] = dynamic_item(obj)
    end
    for _, name in ipairs({ "PalItemContainerManager", "PalDynamicItemWorldSubsystem",
        "PalDynamicItemDataBase", "PalDynamicPalEggItemDataBase" }) do
        classes[name] = reflected(name)
    end
    local result = { inventory = inventory, eggs = eggs, classes = classes, time = os.time(),
        session = { world = ctx.world, player = ctx.player, pawn = tostring(assert(ctx.pawn_id)),
            controller = tostring(assert(ctx.controller_id)), containers = addresses } }
    if probe.extend then probe.extend(result, request, ctx, manager) end
    return result
end

probe.guid, probe.read_container = guid, read_container
return probe
