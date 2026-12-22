local layout = require("SLib.inventory_layout")
local widgets = require("SLib.widgets")
local valid, safe, address, add = widgets.valid, widgets.safe, widgets.address, widgets.add
local pal = require("SLib.pal_ui")
local rgb = require("SLib.color").srgb_to_linear
local heading = rgb(160, 237, 250)
local cells = {}

local function text(ui, panel, value, x, y, w, h, size, color, align)
    local label = widgets.text(ui.tree, value, size, color, true)
    if not valid(label) then
        return
    end
    pcall(function()
        label:SetJustification(align or 1)
    end)
    pcall(function()
        label:SetClipping(1)
    end)
    add(panel, label, x, y, w, h, 5)
    return label
end

local function fallback_panel(ui, c, title)
    -- Palworld's animated focus frame reads the button's layout size, before
    -- render transforms. Keep the hit box unscaled and scale only the art.
    local outer = widgets.construct(ui.tree, "/Script/UMG.CanvasPanel")
    local panel = widgets.construct(ui.tree, "/Script/UMG.CanvasPanel")
    if not valid(add(outer, panel, 0, 0, 92, 92, 0)) then
        return
    end
    c.outer, c.art = outer, panel
    pcall(function()
        outer:SetVisibility(4)
    end)
    pcall(function()
        panel:SetRenderTransformPivot({ X = 0, Y = 0 })
    end)
    pcall(function()
        panel:SetVisibility(4)
    end)
    pcall(function()
        panel:SetClipping(0)
    end)
    if not c.native and ui.equipment then
        local ref = ui.equipment[c.row]
        local row = layout.equipment_row(ui.page.Canvas_EquipmentSlots, ref)
        if row then
            c.panel = pal.equipment_section(ui, ref, title, outer, c.column)
            if c.panel then
                c.host, c.local_size = ui.page.Canvas_EquipmentSlots, row.w
                panel:SetRenderScale({ X = row.w / 92, Y = row.w / 92 })
                return outer
            end
        end
    end
    local slot = add(ui.canvas, outer, 0, 0, 92, 92, 50)
    if not valid(slot) then
        return
    end
    c.panel, c.slot = outer, slot
    local label = text(ui, panel, title, 1, -30, 100, 25, 13, heading, 0)
    pal.equipment_heading({ tree = ui.tree, panel = panel }, ui.page, label, 13)
    return outer
end

function cells.mount(ui, c, title, fallback)
    local row = c.row
    if not ui.claimed[row] or (not c.native and not fallback) then
        return
    end
    c.column = ui.columns[row]
    if c.native then
        pcall(function()
            c.native.IsEnableDragDrop = c.can_drag and not ui.receiving
        end)
        if ui.equipment then
            c.panel = pal.equipment_section(ui, ui.equipment[row], title, c.native, c.column)
            if c.panel then
                c.host, c.btn = ui.page.Canvas_EquipmentSlots, c.native
            end
        end
    end
    if not c.panel then
        if not fallback_panel(ui, c, title) then
            return
        end
        if c.native then
            c.btn, c.hit = c.native, add(c.panel, c.native, 0, 0, 92, 92, 10)
        else
            c.btn, c.hit = fallback(ui, c)
            if c.local_size and valid(c.hit) then
                c.hit:SetSize({ X = c.local_size, Y = c.local_size })
            end
        end
    end
    ui.cells[#ui.cells + 1] = c
    c.button_id = address(c.btn)
    if valid(c.btn) then
        c.inner_id = address(safe(function()
            return c.btn.WBP_PalInvisibleButton
        end))
    end
    ui.by_row[row] = c
    return c
end

local function align(ui, c)
    if not valid(c.panel) then
        return
    end
    local r = ui.rows[c.row]
    local x, width = layout.cell_bounds(r, c.column)
    local scale = width / 92
    if x == c.x and r.y == c.y and scale == c.scale then
        return
    end
    c.x, c.y, c.scale, c.w = x, r.y, scale, width
    if c.tiles then
        local ratio = c.local_size and c.local_size / 92 or scale
        for _, tile in ipairs(c.tiles) do
            pcall(function()
                tile.slot:SetPosition({ X = tile.x * ratio, Y = tile.y * ratio })
                tile.slot:SetSize({ X = tile.size * ratio, Y = tile.size * ratio })
            end)
        end
    end
    -- Native sections inherit the equipment canvas transform. Keep the
    -- viewport coordinates only for drag fallback when Slate reports NaN.
    if c.host or not valid(c.slot) then
        return
    end
    pcall(function()
        c.slot:SetPosition({ X = x, Y = r.y })
        c.slot:SetSize({ X = width, Y = width })
        if valid(c.hit) then
            c.hit:SetSize({ X = width, Y = width })
        end
        c.art:SetRenderScale({ X = scale, Y = scale })
    end)
    local pos = safe(function()
        return c.slot:GetPosition()
    end)
    if pos then
        pcall(function()
            c.panel:SetRenderTranslation({ X = x - pos.X, Y = r.y - pos.Y })
        end)
    end
end

function cells.place(ui, highlight)
    for _, c in ipairs(ui.cells) do
        align(ui, c)
        if highlight and not c.native then
            highlight(c)
        end
    end
end

return cells
