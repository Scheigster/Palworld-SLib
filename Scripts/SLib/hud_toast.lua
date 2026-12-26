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

local widgets = require("SLib.widgets")
local layout
local is_hooked = false

local function unwrap_number(v, fallback)
    if type(v) == "number" then
        return v
    end
    local inner = ue.unwrap(v)
    return type(inner) == "number" and inner or fallback
end

local function measure(hud, font, text, scale)
    local w, h = {}, {}
    local ok = pcall(function()
        hud:GetTextSize(text, w, h, font, scale)
    end)
    if ok and type(w.OutWidth) == "number" and w.OutWidth > 0 and type(h.OutHeight) == "number" then
        return w.OutWidth, h.OutHeight
    end
    return (utf8.len(text) or 1) * 12 * scale, 32 * scale
end

local function arrange(hud, font, screen)
    local result = { screen = screen, font = font, width = 0, height = 0, lines = {} }
    local limit = math.max(1, screen * 0.5 - 48)
    local scale = 0.8
    local function add(text, width, height, first)
        -- Keep unbroken words and combining marks intact.
        local fit = math.min(1, limit / math.max(1, width))
        table.insert(result.lines, { text = text, y = result.height, scale = scale * fit, first = first })
        result.height = result.height + math.max(24, height * fit + 2)
        result.width = math.max(result.width, width * fit)
    end
    for i, line in ipairs(active_lines) do
        local w, h = measure(hud, font, line, scale)
        if w <= limit or not line:find("%s") then
            add(line, w, h, i == 1)
        else
            local part
            for word in line:gmatch("%S+") do
                local next_part = part and (part .. " " .. word) or word
                local x, y = measure(hud, font, next_part, scale)
                if part and x > limit then
                    add(part, w, h, i == 1)
                    next_part = word
                    x, y = measure(hud, font, word, scale)
                end
                part, w, h = next_part, x, y
            end
            if part then
                add(part, w, h, i == 1)
            end
        end
    end
    return result
end

function hud_toast.show(text, duration_frames, color)
    if not is_hooked then
        hud_toast.register_hook()
    end
    layout = nil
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

    local font = widgets.game_font()
    if not layout or layout.screen ~= screen_w or layout.font ~= font then
        layout = arrange(hud, font, screen_w)
    end
    local pad_x, pad_y = 24, 14
    local box_w = math.min(screen_w * 0.5, math.max(360, layout.width + pad_x * 2))
    local box_h = layout.height + pad_y * 2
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

        for _, line in ipairs(layout.lines) do
            local col = line.first and title_color or body_color
            hud:DrawText(line.text, col, box_x + pad_x, box_y + pad_y + line.y, font, line.scale, false)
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
