local ue = require("SLib.ue4ss_read")
local input = {}
local common, options

function input.gamepad(pc)
    if not ue.valid(pc) then
        return
    end
    return ue.safe(function()
        local player = ue.address(pc.Player)
        if not player then
            return
        end
        if not ue.valid(common) or ue.address(common:GetOuter()) ~= player then
            common = FindFirstOf("CommonInputSubsystem")
            if not ue.valid(common) or ue.address(common:GetOuter()) ~= player then
                return
            end
        end
        return common:GetCurrentInputType() == 1
    end)
end

function input.dash_hold()
    return ue.safe(function()
        if not ue.valid(options) then
            options = FindFirstOf("PalOptionSubsystem")
            if not ue.valid(options) then
                return
            end
        end
        return options:GetPadSettings().bIsDashHold
    end)
end

function input.frame_ms(pc)
    if ue.valid(pc) then
        return ue.safe(function()
            return math.floor(pc:GetGameTimeSinceCreation() * 1000 + 0.5)
        end)
    end
end

function input.both_edges(pc, key)
    if ue.valid(pc) then
        return ue.safe(function()
            return pc:WasInputKeyJustPressed(key) and pc:WasInputKeyJustReleased(key)
        end)
    end
end

local function guide_texture(icon)
    local image = icon.Image_32
    if ue.valid(image) then
        return image.Brush.ResourceObject
    end
end

-- Palworld's key widget subscribes to device, key mapping and UI setting changes.
function input.bind(icon, action)
    if not ue.valid(icon) then
        return false
    end
    return ue.safe(function()
        icon:ChangeBindActionName(FName(action))
        icon:Reflesh()
        return ue.valid(guide_texture(icon))
    end)
end

local function icon_for(pc, panel, x, y, size)
    local widgets = require("SLib.widgets")
    local icon = widgets.blueprint(pc, "/Game/Pal/Blueprint/UI/CommonWidget/ActionWidget/WBP_PlayerInputKeyGuideIcon")
    if not ue.valid(icon) then
        return
    end
    if ue.valid(widgets.add(panel, icon, x, y, size, size, 6)) then
        return icon
    end
end

-- Keep the existing keycap as a fallback when a Blueprint or mapping is missing.
function input.keycap(pc, panel, key, plate, icon, action, x, y, size)
    if action and not ue.valid(icon) then
        icon = icon_for(pc, panel, x, y, size)
    end
    local show = action and input.bind(icon, action)
    if ue.valid(icon) then
        icon:SetVisibility(show and 3 or 1)
    end
    key:SetVisibility(show and 1 or 3)
    plate:SetVisibility(show and 1 or 3)
    return icon
end

local gauge, source, stick
function input.stick_texture(pc)
    gauge = require("SLib.hud").find(pc, "WBP_Ingame_PlayerGauge_Separated_C", nil, gauge)
    if not gauge then
        return
    end
    return ue.safe(function()
        local key = gauge.WBP_PlayerInputKeyGuideIcon_ChangeWeapon_ForGamepad
        if not ue.valid(key) then
            return
        end
        local texture = guide_texture(key)
        local id = ue.address(texture)
        if not id then
            return
        end
        if id ~= source or not ue.valid(stick) then
            local dual_sense = texture:GetFullName():find("/DualSense/")
            local folder = dual_sense and "DualSense/" or ""
            local name = dual_sense and "T_KeyGuide_DualSense_L3" or "T_KeyGuide_L3"
            stick = StaticFindObject("/Game/Pal/Texture/UI/KeyGuide/" .. folder .. name .. "." .. name)
            source = id
        end
        return stick
    end)
end

return input
