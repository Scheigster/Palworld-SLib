local logic = require("SLib.color")
local srgb = logic.srgb_to_linear

local ue = require("SLib.ue4ss_read")
local valid = ue.valid
local hud_toast = {}

local active_lines = {}
local timer_frames = 0
local accent_color = srgb(62, 198, 214, 1.0)
local bg_color = srgb(8, 30, 40, 0.88)
local shadow_color = srgb(0, 0, 0, 0.72)
local title_color = srgb(245, 250, 255, 1.0)
local body_color = srgb(218, 232, 240, 0.96)

local cached_font = nil
local is_hooked = false

local function unwrap_number(v, fallback)
    if type(v) == "number" then
        return v
    end
    local inner = ue.unwrap(v)
    return type(inner) == "number" and inner or fallback
end

local function get_font()
    if valid(cached_font) then
        return cached_font
    end
    local font = ue.safe(function()
        return StaticFindObject("/Engine/EngineFonts/Roboto.Roboto")
    end)
    if valid(font) then
        cached_font = font
        return font
    end
    return nil
end

function hud_toast.show(text, duration_frames, color)
    if not is_hooked then
        hud_toast.register_hook()
    end
    active_lines = {}
    for line in tostring(text or ""):gmatch("[^\r\n]+") do
        active_lines[#active_lines + 1] = line
    end
    if #active_lines == 0 then
        active_lines[1] = tostring(text or "")
    end
    timer_frames = duration_frames or 240
    if color then
        accent_color.R = color.R or 0.25
        accent_color.G = color.G or 0.85
        accent_color.B = color.B or 0.85
    else
        accent_color.R = 0.25
        accent_color.G = 0.85
        accent_color.B = 0.85
    end
end

local function draw_toast(hud, screen_w, screen_h)
    if timer_frames <= 0 or #active_lines == 0 then
        return
    end
    timer_frames = timer_frames - 1

    local alpha = 1.0
    if timer_frames < 45 then
        alpha = timer_frames / 45.0
    end

    local font = get_font()
    local scale = 1.1
    local line_h = 24.0
    local pad_x = 24.0
    local pad_y = 14.0

    local max_chars = 16
    for _, line in ipairs(active_lines) do
        if #line > max_chars then
            max_chars = #line
        end
    end

    local box_w = math.min(screen_w * 0.78, math.max(360.0, max_chars * 8.4 + pad_x * 2))
    local box_h = (#active_lines * line_h) + pad_y * 2
    local box_x = (screen_w - box_w) * 0.5
    local box_y = screen_h * 0.14

    bg_color.A = 0.88 * alpha
    shadow_color.A = 0.80 * alpha
    accent_color.A = 0.95 * alpha
    title_color.R = accent_color.R
    title_color.G = accent_color.G
    title_color.B = accent_color.B
    title_color.A = alpha
    body_color.A = 0.95 * alpha

    pcall(function()
        hud:DrawRect(shadow_color, box_x - 2, box_y - 2, box_w + 4, box_h + 4)
        hud:DrawRect(bg_color, box_x, box_y, box_w, box_h)
        hud:DrawRect(accent_color, box_x, box_y, box_w, 3.0)

        local cur_y = box_y + pad_y
        for idx, line in ipairs(active_lines) do
            local col = (idx == 1) and title_color or body_color
            hud:DrawText(line, col, box_x + pad_x, cur_y, font, scale, false)
            cur_y = cur_y + line_h
        end
    end)
end

function hud_toast.register_hook()
    if is_hooked then
        return true
    end
    local ok = pcall(function()
        RegisterHook(
            "/Game/Pal/Blueprint/UI/BP_PalHUD_InGame.BP_PalHUD_InGame_C:ReceiveDrawHUD",
            function(self_param, size_x, size_y)
                if timer_frames <= 0 then
                    return
                end
                local hud = ue.unwrap(self_param)
                if not valid(hud) then
                    return
                end
                local w = unwrap_number(size_x, 1920)
                local h = unwrap_number(size_y, 1080)
                draw_toast(hud, w, h)
            end
        )
    end)
    if ok then
        is_hooked = true
    end
    return ok
end

function hud_toast.connect(root, log, name)
    local chunk = loadfile(root .. "/../DarnToasts/Scripts/ToastLib.lua")
    local channel
    if chunk then
        local ok, result = pcall(function()
            return chunk().new(name)
        end)
        if ok then
            channel = result
        else
            log("DarnToasts unavailable: %s", tostring(result))
        end
    end
    return function(message, duration, critical)
        if channel then
            local ok, delivered = pcall(function()
                if channel.muted() then
                    return not critical
                end
                channel.notify((message:gsub("[\r\n]+", " · ")))
                return true
            end)
            if ok and delivered then
                return
            end
            if not ok then
                log("DarnToasts failed: %s", tostring(delivered))
                channel = nil
            end
        end
        hud_toast.show(name:gsub("(%l)(%u)", "%1 %2") .. "\n" .. message, duration)
    end
end

return hud_toast
