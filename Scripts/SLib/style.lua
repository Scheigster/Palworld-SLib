local widgets = require("SLib.widgets")
local rgb = require("SLib.color").srgb_to_linear
local valid, add = widgets.valid, widgets.add
local line, cap = rgb(166, 189, 195, 0.38), rgb(204, 221, 226, 0.72)
local white = rgb(240, 246, 247)

local function label(ui, value, x, y, width, height, size, color, left, fit)
    local text = widgets.text(ui.tree, value, size, color, true)
    if valid(text) then
        if valid(ui.font_source) then
            pcall(function()
                text:SetFont(ui.font_source.Font)
                local font = text.Font
                font.Size = size
                text:SetFont(font)
            end)
        end
        pcall(function()
            text:SetJustification(left and 0 or 1)
        end)
        pcall(function()
            text:SetClipping(1)
        end)
        pcall(function()
            text:SetTextOverflowPolicy(1)
        end)
        if fit then
            local scale = widgets.construct(ui.tree, "/Script/UMG.ScaleBox")
            if
                scale
                and valid(scale)
                and pcall(function()
                    scale:SetVisibility(3)
                    scale:SetStretch(2) -- ScaleToFit
                    scale:SetStretchDirection(1) -- DownOnly
                    local slot = scale:AddChild(text)
                    slot:SetHorizontalAlignment(left and 0 or 2)
                    slot:SetVerticalAlignment(2)
                end)
            then
                text = scale
            end
        end
        local slot = add(ui.panel, text, x, y, width, height, 4)
        if width == 0 and valid(slot) then
            pcall(function()
                slot:SetAlignment({ X = 0.5, Y = 0.5 })
            end)
            pcall(function()
                slot:SetAutoSize(true)
            end)
        end
    end
end

local function round(widget, property)
    if not valid(widget) then
        return
    end
    pcall(function()
        local brush = widget[property]
        brush.DrawAs = 4 -- RoundedBox
        brush.OutlineSettings.RoundingType = 1 -- HalfHeightRadius
        widget:SetBrush(brush)
    end)
end

local function rect(ui, color, x, y, w, h, z, circular)
    local border = widgets.border(ui.tree, color, true)
    if circular then
        round(border, "Background")
    end
    add(ui.panel, border, x, y, w, h, z)
    return border
end

local function header(ui, title, width, height, title_width)
    rect(ui, rgb(56, 68, 70), 0, 0, width, 28, 0)
    rect(ui, line, 0, 0, width, 1, 1)
    rect(ui, line, 0, 27, width, 1, 1)
    for _, x in ipairs({ 0, width - 2 }) do
        rect(ui, cap, x, 0, 2, 2, 2)
        rect(ui, cap, x, 26, 2, 2, 2)
        rect(ui, line, x == 0 and 0 or width - 6, 34, 6, 3, 1)
        rect(ui, line, x == 0 and 0 or width - 6, height - 3, 6, 3, 1)
    end
    label(ui, title, 14, 2, title_width or width - 24, 26, 14, white, true)
end

local function window(ui, width, height)
    local bg = widgets.blueprint(ui.pc, "/Game/Pal/Blueprint/UI/UserInterface/Common/WBP_PalCommonWindow")
    if valid(bg) then
        pcall(function()
            bg:SetVisibility(3)
        end)
        if valid(add(ui.panel, bg, -8, -6, width + 16, height + 14, -2)) then
            return bg
        end
    end
    return rect(ui, rgb(7, 17, 25, 0.96), -8, -6, width + 16, height + 14, -2)
end

return { label = label, rect = rect, round = round, header = header, window = window }
