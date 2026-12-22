local widgets = require("SLib.widgets")
local style = require("SLib.style")
local layout = require("SLib.inventory_layout")
local class_name = require("SLib.context").class_name
local rgb = require("SLib.color").srgb_to_linear
local valid, safe, add = widgets.valid, widgets.safe, widgets.add
local rect = style.rect
local pal = {}

-- Copy the Slate brush, including its material, margins and draw mode. The
-- template belongs to the current screen and must keep its own parent.
local function image(ui, source, x, y, w, h, z)
    if not valid(source) then
        return
    end
    local copy = widgets.construct(ui.tree, "/Script/UMG.Image")
    if not valid(copy) then
        return
    end
    local ok = pcall(function()
        copy:SetBrush(source.Brush)
        copy:SetColorAndOpacity(source.ColorAndOpacity)
        copy:SetVisibility(3)
    end)
    if not ok then
        return
    end
    pcall(function()
        copy:SetRenderOpacity(source:GetRenderOpacity())
    end)
    if valid(add(ui.panel, copy, x, y, w, h, z)) then
        return copy
    end
end

function pal.backdrop(ui, width, height, base, blur_source)
    -- PalListHead is inset by 20. The gradient extends 10 beyond PalList
    -- while the blur stops 18 inside it, leaving the feathered rim clear.
    local blur = widgets.construct(ui.tree, "/Script/UMG.BackgroundBlur")
    if valid(blur) then
        local strength = valid(blur_source) and safe(function()
            return blur_source.BlurStrength
        end)
        pcall(function()
            blur:SetBlurStrength(strength or 8)
        end)
        pcall(function()
            blur:SetVisibility(3)
        end)
        add(ui.panel, blur, -2, -2, width + 4, height + 4, -2)
    end
    if image(ui, base, -30, -30, width + 60, height + 60, -1) then
        return
    end
    return rect(ui, rgb(7, 17, 25, 0.85), -8, -5, width + 16, height + 10, -1)
end

function pal.dialog(ui, width, height)
    local bg = style.window(ui, width, height)
    local base = valid(bg) and safe(function()
        return bg.WidgetTree.RootWidget:GetChildAt(0)
    end)
    if valid(base) and pcall(function()
        base:SetRenderOpacity(1)
    end) then
        return bg
    end
    return rect(ui, rgb(8, 19, 25, 0.98), 0, 0, width, height, -1)
end

local SLOT = "/Game/Pal/Blueprint/UI/Thumbnails/Character/WBP_PalCommonCharacterSlot"

-- SetupByCharacterID paints the icon and rarity without binding another
-- inventory slot to a live handle. Input remains with the caller.
function pal.character_slot(ui, species, x, y, size, expedition, plus)
    local slot = widgets.blueprint(ui.pc, SLOT)
    if not valid(slot) then
        return
    end
    if not valid(add(ui.panel, slot, x, y, size, size, 3)) then
        return
    end
    local ok = pcall(function()
        slot:SetVisibility(3)
        if species then
            slot:SetupByCharacterID(FName(species))
            if expedition then
                slot:SetForceExpeditionMark(true)
                slot:DisplayBanMark(true)
            end
        else
            slot.WBP_PalCommonCharacterIcon:SetVisibility(1)
            slot.Image_Plus:SetVisibility(plus and 3 or 1)
        end
    end)
    if ok then
        return slot
    end
    pcall(function()
        slot:RemoveFromParent()
    end)
end

function pal.favorite(slot, index)
    return valid(slot) and pcall(function()
        slot:OnUpdateFavorite_Binded(index or 0)
    end)
end

local function child_named(parent, name)
    if not valid(parent) then
        return
    end
    local count = safe(function()
        return parent:GetChildrenCount()
    end) or 0
    for i = 0, count - 1 do
        local child = safe(function()
            return parent:GetChildAt(i)
        end)
        if valid(child) and safe(function()
            return child:GetFName():ToString()
        end) == name then
            return child
        end
    end
end

-- These designer widgets are not all exposed as Blueprint properties.
local function party_head(ui)
    local root = safe(function()
        return ui.screen.WidgetTree.RootWidget
    end)
    if ui.team then
        return child_named(root, "TextHead")
    end
    local list = child_named(root, "PalList")
    return child_named(child_named(list, "CanvasPanel_2"), "PalListHead")
end

local function party_title(ui, title, source, width, height)
    local size, inset = ui.team and 14 or 12, ui.team and 12 or 14
    local tint = ui.team and rgb(166, 240, 255) or rgb(248, 255, 255)
    local text = widgets.text(ui.tree, title, size, tint, true)
    if not valid(text) then
        return
    end
    -- The native font material supplies the color. Tinting it again darkens the title.
    local copied = valid(source)
        and pcall(function()
            text:SetFont(source.Font)
            text:SetColorAndOpacity(source.ColorAndOpacity)
        end)
    if not copied then
        pcall(function()
            local font = text.Font
            if valid(ui.font_source) then
                font.FontObject = ui.font_source.Font.FontObject
            end
            font.TypefaceFontName = FName("Medium")
            font.LetterSpacing = 120
            text:SetFont(font)
        end)
    end
    local slot = add(ui.panel, text, inset, height / 2, width - inset * 2, height, 4)
    if valid(slot) then
        pcall(function()
            slot:SetAlignment({ X = 0, Y = 0.5 })
        end)
        pcall(function()
            slot:SetAutoSize(true)
        end)
    end
end

local function party_header(ui, title, title_width)
    local width, height = ui.design.width, ui.design.height
    local head = ui.head
    local h = ui.team and 32 or 28
    local base = ui.team and rgb(35, 58, 61) or rgb(57, 68, 69)
    local corner = ui.team and rgb(248, 245, 239) or rgb(243, 242, 240, 0.5)
    local bg = child_named(head, ui.team and "ListHeadBase" or "HeadBase")
    if not image(ui, bg, 0, 0, width, h, 0) then
        rect(ui, base, 0, 0, width, h, 0)
    end
    local frame = child_named(head, ui.team and "ListHeadBase_1" or "HeadFrame")
    local border = valid(frame) and rect(ui, rgb(255, 255, 255, 0), 0, 0, width, h, 1)
    if
        not valid(border)
        or not pcall(function()
            border:SetBrush(frame.Brush)
            border:SetBrushColor(frame.ColorAndOpacity)
        end)
    then
        local edge = ui.team and rgb(116, 131, 133) or rgb(83, 92, 93)
        rect(ui, edge, 0, 0, width, 1, 1)
        rect(ui, edge, 0, h - 1, width, 1, 1)
        rect(ui, edge, 0, 1, 1, h - 2, 1)
        rect(ui, edge, width - 1, 1, 1, h - 2, 1)
    end
    local inset, thickness = ui.team and 10 or 2, ui.team and 2 or 3
    local dash = ui.team and rgb(255, 255, 255) or rgb(242, 242, 241, 0.3)
    local dot = child_named(head, ui.team and "ListHeadDot_0" or "HeadDot_0")
    for _, x in ipairs({ 0, width - 2 }) do
        for _, y in ipairs({ 0, h - 2 }) do
            if not image(ui, dot, x, y, 2, 2, 2) then
                rect(ui, corner, x, y, 2, 2, 2)
            end
        end
        local dx = x == 0 and inset or width - inset - 6
        -- The party menu already draws ListDot_2 and ListDot_3 below this header.
        if not ui.team then
            rect(ui, dash, dx, 34, 6, thickness, 1)
        end
        rect(ui, dash, dx, height - thickness, 6, thickness, 1)
    end
    party_title(
        ui,
        title,
        child_named(head, ui.team and "Text_OtomoPalTitle" or "BP_PalTextBlock_C_115"),
        title_width or width,
        h
    )
end

function pal.party_backdrop(ui)
    local list = valid(ui.head) and safe(function()
        return ui.head:GetParent()
    end)
    local base = child_named(list, "PalBoxBase_1")
    if not valid(base) then
        base = safe(function()
            return ui.screen.PalBoxBase
        end)
    end
    pal.backdrop(ui, ui.design.width, ui.design.height, base, child_named(list, "BackgroundBlur_1"))
end

-- Some row decorations are designer children, not reflected properties.
function pal.card_style(row)
    local root = valid(row) and safe(function()
        return row.WidgetTree.RootWidget
    end)
    local base, frame = child_named(root, "PalSelect_base"), child_named(root, "PalSelect_base_1")
    if not valid(base) or not valid(frame) then
        return
    end
    local triangles = child_named(root, "PalSelect_BaseTri")
    local pattern = {}
    if valid(triangles) then
        for i = 0, 4 do
            local part = child_named(triangles, "PalSelect_BaseTri_" .. i)
            if valid(part) then
                pattern[#pattern + 1] = part
            end
        end
    end
    return {
        base = base,
        frame = frame,
        shadow = child_named(root, "PalSelect_base_Shadow"),
        pattern = pattern,
    }
end

function pal.card(ui, source, x, y, w, h)
    if not source then
        return
    end
    image(ui, source.shadow, x + 3, y + 4, w, h, 0)
    image(ui, source.base, x, y, w, h, 1)
    local step = h * 0.65
    for i, part in ipairs(source.pattern) do
        local tri = image(ui, part, x + (i - 1) * step, y, step * 2, h, 2)
        if valid(tri) then
            pcall(function()
                tri:SetRenderTransformAngle(part.RenderTransform.Angle)
            end)
        end
    end
    local frame = image(ui, source.frame, x, y, w, h, 3)
    -- UE4SS exposes a live struct. Snapshot the unhovered color before tinting.
    local tint = valid(frame)
        and safe(function()
            local c = frame.ColorAndOpacity
            return { R = c.R, G = c.G, B = c.B, A = c.A }
        end)
    return frame, tint
end

local function box_slot(slot, source)
    slot:SetPadding(source.Padding)
    slot:SetHorizontalAlignment(source.HorizontalAlignment)
    slot:SetVerticalAlignment(source.VerticalAlignment)
    slot:SetSize(source.Size)
end

-- Each equipment row is a designer-built VerticalBox, not a standalone
-- blueprint. Rebuild only its layout, keeping the live button and its bindings.
function pal.equipment_section(ui, ref, title, button, column)
    local canvas = safe(function()
        return ui.page.Canvas_EquipmentSlots
    end)
    local row = layout.equipment_row(canvas, ref)
    if not row or not valid(button) then
        return
    end
    return safe(function()
        local panel = widgets.construct(ui.tree, "/Script/UMG.VerticalBox")
        local header = widgets.construct(ui.tree, "/Script/UMG.HorizontalBox")
        local size = widgets.construct(ui.tree, "/Script/UMG.SizeBox")
        panel:SetVisibility(4)
        header:SetVisibility(3)
        size:SetVisibility(4)
        box_slot(panel:AddChildToVerticalBox(header), row.header.Slot)
        box_slot(panel:AddChildToVerticalBox(size), row.size.Slot)
        size:SetWidthOverride(row.w)
        size:SetHeightOverride(row.w)
        local label
        for i = 0, row.header:GetChildrenCount() - 1 do
            local source = row.header:GetChildAt(i)
            local kind = class_name(source)
            local child
            if kind == "BP_PalTextBlock_C" then
                child =
                    widgets.construct(ui.tree, "/Game/Pal/Blueprint/UI/PalTextBlock/BP_PalTextBlock.BP_PalTextBlock_C")
                child:SetFont(source.Font)
                child:SetColorAndOpacity(source.ColorAndOpacity)
                child:SetText(FText(title))
                label = child
            elseif kind == "Image" then
                child = widgets.construct(ui.tree, "/Script/UMG.Image")
                child:SetBrush(source.Brush)
                child:SetColorAndOpacity(source.ColorAndOpacity)
                child:SetRenderOpacity(source:GetRenderOpacity())
            elseif kind == "Spacer" then
                child = widgets.construct(ui.tree, "/Script/UMG.Spacer")
                child:SetSize(source.Size)
            else
                return
            end
            box_slot(header:AddChildToHorizontalBox(child), source.Slot)
        end
        if not label then
            return
        end
        local x, y, scale = layout.section_position(row, column)
        if scale ~= 1 then
            panel:SetRenderTransformPivot({ X = 0, Y = 0 })
            panel:SetRenderScale({ X = scale, Y = scale })
        end
        if not valid(add(canvas, panel, x, y, row.bounds.X, row.bounds.Y, 50)) then
            return
        end
        local ok, slot = pcall(function()
            return size:AddChild(button)
        end)
        if ok and valid(slot) then
            return panel
        end
        panel:RemoveFromParent()
    end)
end

function pal.equipment_heading(ui, page, label, size)
    local head = safe(function()
        return page.VerticalBox_Glider:GetChildAt(0)
    end)
    local source = child_named(head, "Text_Glider")
    if valid(source) and valid(label) then
        pcall(function()
            label:SetFont(source.Font)
            local font = label.Font
            font.Size = size
            label:SetFont(font)
            label:SetColorAndOpacity(source.ColorAndOpacity)
        end)
    end
    if not image(ui, child_named(head, "NameHead_5"), -15, -33, 3, 23, 2) then
        rect(ui, rgb(160, 237, 250), -15, -33, 3, 23, 2)
    end
end

pal.child, pal.image = child_named, image
pal.party_head, pal.party_header = party_head, party_header
return pal
