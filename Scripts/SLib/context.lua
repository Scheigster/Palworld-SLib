local ue = require("SLib.ue4ss_read")
local safe, is_valid, unwrap = ue.safe, ue.valid, ue.unwrap
local adapter = {}

local function to_text(value)
    if value == nil then
        return ""
    end
    if type(value) == "string" then
        return value
    end
    local ok, s = pcall(function()
        return value:ToString()
    end)
    if ok and type(s) == "string" then
        return s
    end
    return tostring(value)
end

local function guid_to_string(guid)
    if not guid then
        return nil
    end
    local target = guid
    local nested = safe(function() return guid.ID end)
    if nested ~= nil then
        target = nested
    end
    local a = safe(function() return target.A end)
    local b = safe(function() return target.B end)
    local c = safe(function() return target.C end)
    local d = safe(function() return target.D end)
    if not math.tointeger(a) or not math.tointeger(b) or not math.tointeger(c) or not math.tointeger(d) then
        return nil
    end
    return string.format("%s-%s-%s-%s", tostring(a), tostring(b), tostring(c), tostring(d))
end

local function class_name_of(obj)
    if not is_valid(obj) then
        return "<invalid>"
    end
    local cls = safe(function() return obj:GetClass() end)
    if is_valid(cls) then
        return to_text(safe(function() return cls:GetFName() end))
    end
    return "<unknown>"
end
adapter.class_name = class_name_of


local function component(actor, name)
    local cls = safe(function() return StaticFindObject("/Script/Pal." .. name) end)
    if is_valid(actor) and is_valid(cls) then return safe(function() return actor:GetComponentByClass(cls) end) end
end

local function party_container(holder)
    if not is_valid(holder) then return end
    return safe(function() return holder:GetCharacterContainer() end)
        or safe(function() return holder.CharacterContainer end)
        or safe(function() return holder.TargetContainer end)
end

function adapter.local_controller(param)
    local controller = unwrap(param)
    if not is_valid(controller) then return false end
    local local_player = safe(function() return controller:IsLocalPlayerController() end)
    if local_player == nil then local_player = safe(function() return controller:IsLocalController() end) end
    return local_player == true and safe(function() return controller:HasAuthority() end) == true
end

---UE4SS userdata exposes reflected fields at runtime.
---@class SLib.Object
---@field [string] any

---@class SLib.Context
---@field world string
---@field player string
---@field role? 'server'|'host'|'client'
---@field remote? boolean
---@field party_guid? string
---@field box_guid? string
---@field controller_id integer
---@field pawn_id integer
---@field token integer Party container address
---@field box_id integer
---@field holder_id integer
---@field pc SLib.Object
---@field pawn SLib.Object
---@field player_state SLib.Object
---@field holder SLib.Object
---@field otomo_container SLib.Object
---@field palbox_container SLib.Object
---@field net_container SLib.Object
---@field inv_data? SLib.Object
---@field glider_comp? SLib.Object
---@field rider_comp? SLib.Object

local function resolve(pc, peer)
    local player_state = safe(function() return pc.PlayerState end)
    if not is_valid(player_state) then
        return nil, "Missing PlayerState"
    end

    local pawn = safe(function() return pc.Pawn end)
        or safe(function() return pc:K2_GetPawn() end)

    local holder = safe(function() return pc.BP_OtomoPalHolderComponent end)
        or safe(function() return player_state:GetOtomoHolderComponent() end)
        or safe(function() return pc:GetOtomoHolderComponent() end)
        or safe(function() return player_state.OtomoHolderComponent end)
    if not is_valid(holder) and is_valid(pawn) then
        local hcls = safe(function() return StaticFindObject("/Script/Pal.PalOtomoHolderComponentBase") end)
        if is_valid(hcls) then
            holder = safe(function() return pawn:GetComponentByClass(hcls) end)
        end
    end

    local otomo_container = party_container(holder)

    local storage = safe(function() return player_state:GetPalStorage() end)
        or safe(function() return player_state.PalStorage end)
    local palbox_container = is_valid(storage) and (
        safe(function() return storage.TargetContainer end)
        or safe(function() return storage:GetCharacterContainer() end)
    ) or nil

    local inv_data = safe(function() return player_state:GetInventoryData() end)

    local transmitter = safe(function() return pc:GetTransmitter() end) or safe(function() return pc.Transmitter end)
    local net = is_valid(transmitter) and safe(function() return transmitter:GetCharacterContainer() end)
    if not is_valid(net) then
        local candidates = safe(function() return FindAllOf("PalNetworkCharacterContainerComponent") end) or {}
        if #candidates == 1 and is_valid(candidates[1]) then
            local owner = ue.address(safe(function() return candidates[1]:GetOwner() end))
            if owner and owner == ue.address(pc) then net = candidates[1] end
        end
    end
    if not is_valid(pawn) or not is_valid(otomo_container) or not is_valid(palbox_container)
        or not is_valid(holder) or not is_valid(net) then return nil end

    local instance = not peer and safe(function() return FindFirstOf("PalGameInstance") end)
    local world = is_valid(instance) and to_text(safe(function() return instance:GetSelectedWorldSaveDirectoryName() end)) or ""
    if peer then
        world = peer.world
        if type(world) ~= "string" or #world ~= 32 then return nil end
    end
    world = world:match("([^/\\]+)[/\\]?$")
    if not world or #world ~= 32 or not world:match("^%x+$") then return nil end
    local player = guid_to_string(safe(function() return player_state:GetPlayerUId() end)
        or safe(function() return player_state.PlayerUId end))
    if not player or player == "0-0-0-0" then return nil end
    return {
        pc = pc, pawn = pawn, player_state = player_state, holder = holder,
        otomo_container = otomo_container, palbox_container = palbox_container,
        inv_data = inv_data, net_container = net, world = world, player = player,
        glider_comp = component(pawn, "PalGliderComponent"),
        rider_comp = component(pawn, "PalRiderComponent"),
        token = ue.address(otomo_container),
        controller_id = ue.address(pc),
        holder_id = ue.address(holder),
        box_id = ue.address(palbox_container),
        pawn_id = ue.address(pawn),
    }
end

---Resolve again after deferral. Never persist a context.
---@return SLib.Context?
---@return string? reason
function adapter.get_context()
    local pc
    for _, controller in ipairs(safe(function() return FindAllOf("PalPlayerController") end) or {}) do
        if adapter.local_controller(controller) then
            pc = controller
            break
        end
    end
    if not pc then return nil end
    return resolve(pc)
end

local function owned_by(obj, owner)
    local address = ue.address(owner)
    return address and is_valid(obj) and ue.address(safe(function() return obj:GetOwner() end)) == address
end

local function container_guid(container)
    local id = guid_to_string(safe(function() return container:GetId() end))
    if id ~= "0-0-0-0" then return id end
end

---Resolve one controller without changing the local-only contract of get_context.
---The caller must authenticate the server identity before supplying it to a client.
function adapter.network_context(pc, role, peer)
    if not is_valid(pc) then return end
    local authority = safe(function() return pc:HasAuthority() end)
    local local_player = safe(function() return pc:IsLocalPlayerController() end)
    if role == "client" then
        if authority ~= false or local_player ~= true or type(peer) ~= "table" then return end
    elseif role == "server" or role == "host" then
        if authority ~= true or local_player ~= (role == "host") or peer ~= nil then return end
    else
        return
    end
    local ctx = resolve(pc, peer)
    if not ctx or ctx.world == string.rep("0", 32) or not ctx.token or not ctx.box_id
        or not ctx.pawn_id or not ctx.holder_id or not owned_by(ctx.player_state, pc)
        or not owned_by(ctx.holder, pc) then return end
    local transmitter = safe(function() return pc.Transmitter end)
    if not owned_by(ctx.net_container, transmitter) then return end
    ctx.party_guid = container_guid(ctx.otomo_container)
    ctx.box_guid = container_guid(ctx.palbox_container)
    if not ctx.party_guid or not ctx.box_guid or ctx.party_guid == ctx.box_guid then return end
    if peer and (ctx.player ~= peer.player or ctx.party_guid ~= peer.party_guid
        or ctx.box_guid ~= peer.box_guid) then return end
    ctx.remote, ctx.role = role == "client", role
    return ctx
end

---@return string
function adapter.culture()
    local lib = safe(function() return StaticFindObject("/Script/Engine.Default__KismetInternationalizationLibrary") end)
    return is_valid(lib) and to_text(safe(function() return lib:GetCurrentCulture() end)) or "en"
end

adapter.to_text, adapter.guid = to_text, guid_to_string
adapter.component, adapter.party_container = component, party_container
function adapter.cursor_menu_open(ctx)
    return not is_valid(ctx.pc) or safe(function() return ctx.pc.bShowMouseCursor end)
        or safe(function() return ctx.pc.isOpenConstructionMenu end)
end

function adapter.menu_open(ctx)
    if adapter.cursor_menu_open(ctx) then return true end
    local service = safe(function() return FindFirstOf("PalHUDService") end)
    if is_valid(service) and (safe(function() return service:IsAnyOverlayUIActive() end)
        or safe(function() return service:IsAnyFadeWidgetActive() end)) then return true end
    local hud = safe(function() return ctx.pc.MyHUD end)
    if is_valid(hud) and safe(function() return hud:IsAnyOverlayUIActive() end) then return true end
    for _, name in ipairs({ "EditableTextBox", "EditableText", "MultiLineEditableTextBox" }) do
        for _, widget in ipairs(safe(function() return FindAllOf(name) end) or {}) do
            if is_valid(widget) and (safe(function() return widget:HasKeyboardFocus() end)
                or safe(function() return widget:HasFocusedDescendants() end)) then return true end
        end
    end
    return false
end

return adapter
