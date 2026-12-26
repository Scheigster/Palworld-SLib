local ue = require("SLib.ue4ss_read")
local context = require("SLib.context")
local safe, is_valid, unwrap = ue.safe, ue.valid, ue.unwrap
local guid_to_string, to_text = context.guid, context.to_text
local pals = {}

local function on_expedition(param, save)
    local assigned = safe(function()
        return param:IsAssignedToExpedition()
    end)
    if type(assigned) == "boolean" then
        return assigned
    end
    local id = guid_to_string(safe(function()
        return save.MapObjectConcreteInstanceIdAssignedToExpedition
    end))
    return id ~= nil and id ~= "0-0-0-0"
end

local function passive_ids(param, save)
    local list = safe(function()
        return save.PassiveSkillList
    end) or safe(function()
        return param:GetPassiveSkillList()
    end)
    if not list then
        return
    end
    local ids, seen = {}, {}
    local ok = pcall(function()
        list:ForEach(function(_, value)
            local id = to_text(unwrap(value))
            local key = id:lower()
            if key ~= "" and key ~= "none" and not seen[key] then
                ids[#ids + 1], seen[key] = id, true
            end
        end)
    end)
    if ok then
        return ids
    end
end

local function identity(handle, param)
    local id = safe(function()
        return handle:GetIndividualID()
    end) or safe(function()
        return param.IndividualId
    end)
    local key = guid_to_string(safe(function()
        return id.InstanceId
    end) or id)
    if key and key ~= "0-0-0-0" then
        return key
    end
end

local function character(handle)
    local param = safe(function()
        return handle:TryGetIndividualParameter()
    end)
    if not is_valid(param) then
        return nil
    end
    local save = safe(function()
        return param.SaveParameter
    end)
    local species = save and to_text(safe(function()
        return save.CharacterID
    end)) or ""
    return param, save, species
end

---@class SLib.PalSpecies
---@field handle SLib.Object
---@field species_id string

---@class SLib.Pal : SLib.PalSpecies
---@field slot_index integer Zero based
---@field stable_id string InstanceId
---@field display_name string
---@field level number
---@field rank? number
---@field expedition boolean
---@field dead boolean
---@field passives? string[]

---@param handle SLib.Object?
---@param idx integer
---@param with_passives? boolean
---@return SLib.Pal?
function pals.read(handle, idx, with_passives)
    if not is_valid(handle) then
        return
    end
    ---@cast handle SLib.Object
    local param, save_param, species_id = character(handle)
    if not param then
        return nil
    end
    local nickname = save_param and to_text(safe(function()
        return save_param.NickName
    end)) or ""
    local level = (save_param and tonumber(safe(function()
        return save_param.Level
    end))) or tonumber(safe(function()
        return param:GetLevel()
    end)) or 0
    local stable_id = identity(handle, param)
    local display_name = (nickname ~= "" and nickname) or species_id

    if not stable_id then
        return nil
    end
    local hp = safe(function()
        return param:GetHP()
    end) or safe(function()
        return save_param.HP
    end)
    if hp and type(hp) ~= "number" then
        hp = safe(function()
            return hp.Value
        end)
    end
    return {
        slot_index = idx,
        handle = handle,
        species_id = species_id,
        display_name = display_name,
        stable_id = stable_id,
        level = level,
        rank = tonumber(safe(function()
            return save_param.Rank
        end)),
        expedition = on_expedition(param, save_param),
        passives = with_passives and passive_ids(param, save_param) or nil,
        dead = safe(function()
            return param:IsDead()
        end) == true or (hp ~= nil and hp <= 0),
    }
end

local function fraction(value, maximum)
    if value and maximum and maximum > 0 and value >= 0 then
        return math.min(value / maximum, 1)
    end
end

---@generic T
---@param pal SLib.Pal?
---@param extract fun(parameter: SLib.Object, handle: SLib.Object): T
---@return T?
function pals.details(pal, extract)
    if not pal or not pal.stable_id or not is_valid(pal.handle) then
        return
    end
    local param = safe(function()
        return pal.handle:TryGetIndividualParameter()
    end)
    if not is_valid(param) or identity(pal.handle, param) ~= pal.stable_id then
        return
    end
    ---@cast param SLib.Object
    return safe(function()
        return extract(param, pal.handle)
    end)
end

function pals.passives(param)
    return passive_ids(
        param,
        safe(function()
            return param.SaveParameter
        end)
    )
end

function pals.vitals(pal)
    local param = is_valid(pal.handle)
        and safe(function()
            return pal.handle:TryGetIndividualParameter()
        end)
    local result = { hp = pal.dead and 0 or nil }
    if not is_valid(param) or (pal.stable_id and identity(pal.handle, param) ~= pal.stable_id) then
        return {}
    end
    if not pal.dead then
        -- Both buffed HP values use the same FixedPoint64 scale.
        local hp = safe(function()
            return param:GetHP().Value
        end)
        local maximum = safe(function()
            return param:GetMaxHP_withBuff().Value
        end)
        result.hp = fraction(hp, maximum)
    end
    result.food = fraction(
        safe(function()
            return param:GetFullStomach()
        end),
        safe(function()
            return param:GetMaxFullStomach()
        end)
    )
    return result
end

local function at(container, idx)
    if
        not is_valid(container)
        or math.type(idx) ~= "integer"
        or idx < 0
        or idx >= (safe(function()
            return container:Num()
        end) or 0)
    then
        return
    end
    local slot = safe(function()
        return container:Get(idx)
    end)
    if not is_valid(slot) or safe(function()
        return slot:GetSlotIndex()
    end) ~= idx then
        return
    end
    local empty = safe(function()
        return slot:IsEmpty()
    end)
    if empty == true then
        return slot, nil
    end
    if empty ~= false then
        return
    end
    local handle = safe(function()
        return slot:GetHandle()
    end)
    if is_valid(handle) then
        return slot, handle
    end
end

---@param container SLib.Object? Missing containers are unavailable
---@param idx integer? Missing indices are unavailable
---@param with_passives? boolean
---@return SLib.Object? slot Missing means unavailable
---@return SLib.Pal? pal Missing with a valid slot means empty
function pals.inspect(container, idx, with_passives)
    local slot, handle = at(container, idx)
    if not handle then
        return slot, nil
    end
    ---@cast idx integer
    local pal = pals.read(handle, idx, with_passives)
    if pal then
        return slot, pal
    end
end

---Use the handle synchronously. As with inspect, only a valid slot can indicate emptiness.
---@param container SLib.Object?
---@param idx integer?
---@return SLib.Object? slot
---@return SLib.PalSpecies? pal
function pals.inspect_species(container, idx)
    local slot, handle = at(container, idx)
    if not handle then
        return slot, nil
    end
    if not is_valid(handle) then
        return
    end
    local param, _, species = character(handle)
    if param and identity(handle, param) then
        return slot, { handle = handle, species_id = species }
    end
end

---@param container SLib.Object
---@param hint integer?
---@param id string
---@return SLib.Object? slot
---@return SLib.Object? handle
---@return integer? index
function pals.find(container, hint, id)
    if not id or not is_valid(container) then
        return
    end
    local function match(index)
        local slot, handle = at(container, index)
        if handle and identity(handle) == id then
            return slot, handle
        end
    end
    hint = math.tointeger(hint)
    if hint then
        local slot, handle = match(hint)
        if slot then
            return slot, handle, hint
        end
    end
    for i = 0, (safe(function()
        return container:Num()
    end) or 0) - 1 do
        if i ~= hint then
            local slot, handle = match(i)
            if slot then
                return slot, handle, i
            end
        end
    end
end

function pals.species(pal)
    local id = pal.species_id or ""
    for _, prefix in ipairs({ "BOSS_", "PREDATOR_", "GYM_", "RAID_" }) do
        id = id:gsub("^" .. prefix, "")
    end
    return id
end

return pals
