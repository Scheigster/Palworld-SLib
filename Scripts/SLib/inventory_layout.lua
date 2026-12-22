local ue = require("SLib.ue4ss_read")
local widgets = require("SLib.widgets")
local adapter = require("SLib.context")
local safe, valid, address = widgets.safe, widgets.valid, widgets.address
local layout = {}
local PAGE = "/Game/Pal/Blueprint/UI/UserInterface/MainMenu/InventoryEquipment/"
    .. "WBP_InventoryEquipment.WBP_InventoryEquipment_C"

-- A UserWidget's root has no panel parent. Traverse its WidgetTree outer
-- to reach the next UserWidget, including nested equipment slot buttons.
local function parent(node)
    local p = safe(function()
        return node:GetParent()
    end)
    if valid(p) then
        return p
    end
    local tree = safe(function()
        return node:GetOuter()
    end)
    if valid(tree) then
        return safe(function()
            return tree:GetOuter()
        end)
    end
end

function layout.visible(page)
    if not valid(page) or safe(function()
        return page:IsVisible()
    end) ~= true then
        return false
    end
    local node = page
    for _ = 1, 24 do
        local p = parent(node)
        if not valid(p) then
            break
        end
        if safe(function()
            return p:IsVisible()
        end) == false then
            return false
        end
        local active = safe(function()
            return p:GetActiveWidget()
        end)
        if valid(active) and address(active) ~= address(node) then
            return false
        end
        node = p
    end
    return true
end

-- Quick Stack replaces only the right side of WBP_InventoryEquipment.
-- Its root and cached equipment geometry stay visible to Slate.
local function panel_visible(panel)
    if not valid(panel) then
        return
    end
    local shown = safe(function()
        return panel:IsVisible()
    end)
    if shown ~= nil then
        return shown
    end
    local visibility = safe(function()
        return panel:GetVisibility()
    end)
    if type(visibility) == "number" then
        return visibility ~= 1 and visibility ~= 2
    end
end

function layout.equipment_visible(page)
    if not valid(page) then
        return false
    end
    local quick = safe(function()
        return page.Canvas_QuickStack
    end)
    if panel_visible(quick) then
        return false
    end
    local equipment = safe(function()
        return page.Canvas_EquipmentSlots
    end)
    return panel_visible(equipment) ~= false
end

local function measure(slate, ref, canvas)
    if not valid(ref) or not valid(canvas) then
        return
    end
    return safe(function()
        local g, p = ref:GetCachedGeometry(), canvas:GetCachedGeometry()
        local size = slate:GetLocalSize(g)
        local function point(x, y)
            return slate:AbsoluteToLocal(p, slate:LocalToAbsolute(g, { X = x, Y = y }))
        end
        local a, b = point(0, 0), point(size.X, size.Y)
        local w, h = b.X - a.X, b.Y - a.Y
        if w > 20 and w < 320 and math.abs(w - h) < w * 0.18 and a.X > w * 1.34 and a.Y > 0 then
            return { x = a.X, y = a.Y, w = w, ref = ref, canvas = canvas }
        end
    end)
end

-- The equipment column has five square cells, spaced farther apart than
-- the inventory and weapon grids. The fifth is only a geometry reference.
local function find_equipment_column(rows)
    table.sort(rows, function(a, b)
        return a.y < b.y
    end)
    local best
    for i, first in ipairs(rows) do
        local group = { first }
        for j = i + 1, #rows do
            local row = rows[j]
            local gap = (row.y - group[#group].y) / first.w
            if
                math.abs(row.x - first.x) < first.w * 0.15
                and math.abs(row.w - first.w) < first.w * 0.15
                and address(first.canvas) == address(row.canvas)
                and gap > 1.38
                and gap < 2.12
            then
                group[#group + 1] = row
                if #group == 5 then
                    if not best or first.x > best[1].x then
                        best = group
                    end
                    break
                end
            end
        end
    end
    return best
end

-- Scope discovery to this page. In particular, never enumerate all item
-- widgets in the world when the inventory uses a different slot class.
local function discover(root)
    local queue, refs, canvas, overlay = { root }, {}
    for i = 1, 256 do
        local node = queue[i]
        if not node then
            break
        end
        local class = adapter.class_name(node)
        if class == "CanvasPanel" and not canvas then
            canvas = node
        end
        if class == "Overlay" and not overlay then
            overlay = node
        end
        if class:find("ItemSlot", 1, true) then
            refs[#refs + 1] = node
        else
            local count = safe(function()
                return node:GetChildrenCount()
            end) or 0
            for j = 0, math.min(count, 256 - #queue) - 1 do
                local child = safe(function()
                    return node:GetChildAt(j)
                end)
                if valid(child) then
                    queue[#queue + 1] = child
                end
            end
        end
    end
    return canvas, refs, overlay
end

local function mount_overlay(ui, overlay)
    local canvas = widgets.construct(ui.tree, "/Script/UMG.CanvasPanel")
    if not valid(canvas) then
        return
    end
    local ok = pcall(function()
        canvas:SetVisibility(4) -- SelfHitTestInvisible, keep the page interactive.
        local slot = overlay:AddChildToOverlay(canvas)
        assert(valid(slot))
        slot:SetHorizontalAlignment(0)
        slot:SetVerticalAlignment(0)
    end)
    if not ok then
        pcall(function()
            canvas:RemoveFromParent()
        end)
        return
    end
    ui.host, ui.canvas = canvas, canvas
end

-- These four named properties belong to WBP_InventoryEquipment_C in 1.0.5.
-- They are available even if the widget tree stops at a nested UserWidget.
layout.equipment_anchors = { "Head", "Body", "Shield", "Glider" }

local function equipment_buttons(page)
    local refs = {}
    for i, key in ipairs(layout.equipment_anchors) do
        local ref = safe(function()
            return page["WBP_ItemSlotButton_" .. key]
        end)
        if not valid(ref) then
            return
        end
        refs[i] = ref
    end
    return refs
end

function layout.open(ui)
    local tree = safe(function()
        return ui.page.WidgetTree
    end)
    if not valid(tree) then
        tree = safe(function()
            return ui.page:GetOuter()
        end)
    end
    if not valid(tree) then
        return "no inventory WidgetTree"
    end
    local root = safe(function()
        return tree.RootWidget
    end)
    if not valid(root) then
        return "no inventory root"
    end
    ui.tree, ui.equipment = tree, equipment_buttons(ui.page)
    ui.root_class = adapter.class_name(root)
    ui.canvas, ui.refs, ui.recheck_refs = nil, {}, nil
    local overlay
    if ui.equipment and ui.root_class == "CanvasPanel" then
        ui.canvas = root
    elseif ui.equipment and ui.root_class == "Overlay" then
        overlay = root
    else
        ui.canvas, ui.refs, overlay = discover(root)
    end
    if valid(overlay) and (not ui.canvas or ui.root_class == "Overlay") then
        mount_overlay(ui, overlay)
        if not valid(ui.canvas) and ui.equipment then
            ui.canvas, ui.refs = discover(root)
        end
    end
    ui.slate = safe(function()
        return StaticFindObject("/Script/UMG.Default__SlateBlueprintLibrary")
    end)
    ui.lib = safe(function()
        return StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    end)
    ui.widget_lib = safe(function()
        return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    end)
    if not valid(ui.canvas) then
        local node = ui.page
        for _ = 1, 12 do
            node = parent(node)
            if not valid(node) then
                break
            end
            if adapter.class_name(node) == "CanvasPanel" then
                ui.canvas = node
                break
            end
        end
    end
    if not valid(ui.canvas) then
        return "no canvas under " .. ui.root_class
    end
end

local function canvas_position(ui)
    if not valid(ui.lib) or not valid(ui.pc) or not valid(ui.canvas) then
        return
    end
    local mouse, origin = ue.viewport_mouse(ui.lib, ui.pc)
    if not mouse then
        return
    end
    -- In viewport mode the cells and mouse already use the same DPI-scaled
    -- coordinates. Round-tripping through Slate can yield NaN during a drag.
    if ui.attached == "viewport" then
        return mouse, origin
    end
    return ue.canvas_point(ui.lib, ui.pc, ui.slate, ui.canvas, mouse), "canvas"
end

function layout.target(ui, dragged_role)
    for _, c in ipairs(ui.cells) do
        if valid(c.btn) and safe(function()
            return c.btn:IsHovered()
        end) then
            return c, "hover"
        end
        local inner = valid(c.btn) and safe(function()
            return c.btn.WBP_PalInvisibleButton
        end)
        if valid(inner) and safe(function()
            return inner:IsHovered()
        end) then
            return c, "button"
        end
    end
    local pos, origin = canvas_position(ui)
    if pos then
        for _, c in ipairs(ui.cells) do
            local w = c.w or ui.rows[c.row].w
            -- Only a compatible drop gets extra room. The equipment column
            -- starts 0.34 cell widths away and keeps its own mouse events.
            local compatible = dragged_role ~= nil and dragged_role == c.role
                or (type(dragged_role) == "function" and dragged_role(c.role))
            local pad = compatible and w * 0.25 or 0
            -- The narrow strip between the bag and weapons has no horizontal margin.
            local horizontal = c.column == 2 and 0 or pad
            if
                c.x
                and pos.X >= c.x - horizontal
                and pos.X < c.x + w + horizontal
                and pos.Y >= c.y - pad
                and pos.Y < c.y + w + pad
            then
                return c, ("%s x=%.1f y=%.1f"):format(origin, pos.X, pos.Y)
            end
        end
        return nil, ("outside %s x=%.1f y=%.1f"):format(origin, pos.X, pos.Y)
    end
    if valid(ui.lib) and valid(ui.slate) then
        local mouse = safe(function()
            return ue.point(ui.lib:GetMousePositionOnPlatform())
        end)
        for _, c in ipairs(ui.cells) do
            if
                mouse
                and valid(c.btn)
                and safe(function()
                    return ui.slate:IsUnderLocation(c.btn:GetCachedGeometry(), mouse)
                end)
            then
                return c, "platform"
            end
        end
    end
    return nil, "no hit"
end

-- The neighbouring column is 102 layout units to the left of a 76-unit slot.
-- Only round in the designer canvas. Measured screen coordinates include DPI.
local function equipment_offset(width)
    return width * 102 / 76
end

-- Steam 1.1: 72 units to the left of the weapon column are clear. A
-- second full-size neighbour would cover the character preview.
local compact = 0.76
function layout.section_position(row, column)
    if column ~= 2 then
        return row.neighbour_x, row.y, 1
    end
    return row.x - 536 * row.w / 76, row.y + (1 - compact) * 28 * row.w / 76, compact
end

function layout.cell_bounds(row, column)
    if column ~= 2 then
        return row.neighbour_x or row.x - 1.5 * row.w, row.w
    end
    -- Measured buttons are inset 12 units from the section's left edge.
    local offset = row.neighbour_x and (536 + 12 * (1 - compact)) / 76 or 7.2
    return row.x - offset * row.w, compact * row.w
end

local function native_rows(ui)
    if not ui.equipment or not valid(ui.slate) then
        return
    end
    local rows = {}
    for i, ref in ipairs(ui.equipment) do
        local row = measure(ui.slate, ref, ui.canvas)
        if not row or (i > 1 and row.y <= rows[i - 1].y) then
            return
        end
        row.neighbour_x = row.x - equipment_offset(row.w)
        rows[i] = row
    end
    return rows
end

local function measured(ui)
    if not valid(ui.slate) or #ui.refs < 5 then
        return
    end
    local rows = {}
    for _, ref in ipairs(ui.refs) do
        local row = measure(ui.slate, ref, ui.canvas)
        if row then
            rows[#rows + 1] = row
        end
    end
    local group = find_equipment_column(rows)
    if group then
        ui.refs = {}
        for i, row in ipairs(group) do
            ui.refs[i] = row.ref
        end
    elseif #rows == 0 and not ui.recheck_refs then
        -- Slate may not have laid out the newly constructed page yet.
        ui.recheck_refs = true
    else
        ui.refs = {}
    end
    return group
end

local function canvas_bounds(ui)
    if valid(ui.slate) then
        local rect = safe(function()
            local g = ui.canvas:GetCachedGeometry()
            local size = ui.slate:GetLocalSize(g)
            if size.X > 0 and size.Y > 0 then
                return { w = size.X, h = size.Y }
            end
        end)
        if rect then
            return rect
        end
    end
    if valid(ui.lib) and valid(ui.pc) then
        return safe(function()
            local size = ui.lib:GetViewportSize(ui.pc)
            local dpi = ui.lib:GetViewportScale(ui.pc)
            if dpi > 0 then
                return { w = size.X / dpi, h = size.Y / dpi }
            end
        end)
    end
end

-- Palworld 1.0.5: the centred inventory content is 1704 x 890 on a
-- 2000 x 1133 viewport. Some builds expose only this inner panel to Lua.
function layout.find(ui)
    if not valid(ui.canvas) then
        return
    end
    local native = native_rows(ui)
    if native then
        return native, "buttons"
    end
    local group = measured(ui)
    if group then
        return group, "equipment"
    end
    local rect = canvas_bounds(ui)
    if not rect then
        return
    end
    local w, h = rect.w, rect.h
    if not (w > 0 and w < 20000 and h > 0 and h < 20000) then
        return
    end
    local scale, x, y, source
    if math.abs(w / h - 1704 / 890) < 0.06 then
        scale, x, y, source = w / 1704, 1190, 96, "content"
    else
        scale = math.min(w / 2000, h / 1125)
        x, y, source = w / (2 * scale) + 345, h / (2 * scale) - 335, "viewport"
    end
    -- The shield and glider do not share the head/body spacing.
    local rows = {}
    for i, offset in ipairs({ 1.5, 141.5, 275, 418.5 }) do
        rows[i] = { x = x * scale, y = (y + offset) * scale, w = 80 * scale }
    end
    return rows, source
end

local function equipment_row(canvas, ref)
    local size = ref:GetParent()
    if not valid(size) then
        return
    end
    local box = size:GetParent()
    if
        not valid(box)
        or address(box:GetParent()) ~= address(canvas)
        or box:GetChildrenCount() ~= 2
        or address(box:GetChildAt(1)) ~= address(size)
    then
        return
    end
    local slot = box.Slot
    local anchors, pivot = slot:GetAnchors(), slot:GetAlignment()
    for _, v in ipairs({ anchors.Minimum, anchors.Maximum, pivot }) do
        if v.X ~= 0 or v.Y ~= 0 then
            return
        end
    end
    local title = box:GetChildAt(0)
    if not valid(title) then
        return
    end
    local cell = size:GetDesiredSize()
    local w, h = cell.X, cell.Y
    if w == 0 and h == 0 then
        w, h = size.WidthOverride, size.HeightOverride
    end
    local pos, bounds = slot:GetPosition(), slot:GetSize()
    if
        size.Slot.HorizontalAlignment ~= 3
        or size.Slot.VerticalAlignment ~= 0
        or w ~= h
        or w <= 0
        or bounds.X < w
        or bounds.Y < h
    then
        return
    end
    return {
        header = title,
        size = size,
        x = pos.X,
        y = pos.Y,
        bounds = bounds,
        w = w,
        neighbour_x = pos.X - math.floor(equipment_offset(w) + 0.5),
    }
end

function layout.equipment_row(canvas, ref)
    if not valid(canvas) or not valid(ref) then
        return
    end
    return safe(function()
        return equipment_row(canvas, ref)
    end)
end

local function modifier_row(canvas, ref)
    local row = layout.equipment_row(canvas, ref)
    if not row then
        return
    end
    local height = row.header:GetDesiredSize().Y
    if height <= 0 or height + row.w > row.bounds.Y then
        return
    end
    local top, padding = row.header.Slot.Padding, row.size.Slot.Padding
    return {
        x = row.x + row.bounds.X - padding.Right - row.w,
        w = row.w,
        y = row.y + top.Top + height + top.Bottom + padding.Top,
    }
end

function layout.modifier_neighbour(ui)
    if not layout.equipment_visible(ui.page) then
        return
    end
    local ref = safe(function()
        return ui.page.WBP_ItemSlotButton_Modifier
    end)
    if not valid(ref) then
        return
    end
    local canvas = safe(function()
        return ui.page.Canvas_EquipmentSlots
    end)
    if not valid(canvas) then
        canvas = ui.canvas
    end
    local row = measure(ui.slate, ref, canvas) or safe(function()
        return modifier_row(canvas, ref)
    end)
    if not row then
        return
    end
    return { canvas = canvas, x = row.x - 1.34 * row.w, y = row.y, w = row.w }
end

-- Construction can precede WidgetTree initialization. Only signal here and
-- let the consumer revalidate its session and the page on the GameThread.
function layout.watch_page(wake, setup)
    local bound = false
    local function hook(event, callback)
        local path = PAGE .. ":" .. event
        if not valid(safe(function()
            return StaticFindObject(path)
        end)) then
            return false
        end
        return pcall(RegisterHook, path, function(param)
            local page = ue.unwrap(param)
            if valid(page) then
                callback(page)
            end
        end)
    end
    local function bind()
        if not bound then
            bound = (setup and hook("Setup", setup)) or hook("Construct", wake)
        end
    end
    bind()
    pcall(NotifyOnNewObject, PAGE, function(page)
        bind()
        wake(page)
    end)
end

local function local_page(pc, page)
    if not layout.visible(page) then
        return
    end
    local name = safe(function()
        return page:GetFullName()
    end) or ""
    local owner = safe(function()
        return page:GetOwningPlayer()
    end)
    if not name:find("Default__", 1, true) and (not valid(owner) or address(owner) == address(pc)) then
        return page
    end
end

function layout.find_page(pc, candidate)
    if candidate ~= nil then
        return local_page(pc, candidate)
    end
    for _, page in
        ipairs(safe(function()
            return FindAllOf("WBP_InventoryEquipment_C")
        end) or {})
    do
        if local_page(pc, page) then
            return page
        end
    end
end

return layout
