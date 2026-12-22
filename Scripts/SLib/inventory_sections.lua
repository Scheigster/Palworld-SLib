local adapter = require("SLib.inventory")
local pal = require("SLib.pal_ui")
local widgets = require("SLib.widgets")
local valid, safe, add = widgets.valid, widgets.safe, widgets.add
local rgb = require("SLib.color").srgb_to_linear
local sections = {}

local function paint(ui, cell, item, x, y, size)
    local ref = ui.equipment and ui.equipment[cell.row]
    local art = { tree = ui.tree, panel = cell.art }
    local base = safe(function()
        return ref.Base
    end)
    if not pal.image(art, base, x, y, size, size, 0) then
        add(cell.art, widgets.border(ui.tree, rgb(7, 17, 25, 0.9), true), x, y, size, size, 0)
    end
    local body = safe(function()
        return base:GetParent()
    end)
    pal.image(art, pal.child(body, "Frame"), x, y, size, size, 2)
    local icon = widgets.construct(ui.tree, "/Script/UMG.Image")
    local content = ui.state[item.key]
    if adapter.item_texture(icon, content or item.empty_icon) then
        pcall(function()
            icon:SetVisibility(3)
            icon:SetRenderOpacity(content and 1 or 0.44)
        end)
        add(cell.art, icon, x + size * 0.1, y + size * 0.1, size * 0.8, size * 0.8, 1)
    end
    return pal.image(
        art,
        safe(function()
            return ref.FocusFrame
        end),
        x,
        y,
        size,
        size,
        3
    )
end

local function highlight(c)
    for _, tile in ipairs(c.tiles) do
        if valid(tile.focus) then
            local focus = widgets.hovered(tile.btn)
                or safe(function()
                    return tile.btn:HasKeyboardFocus() or tile.btn:HasFocusedDescendants()
                end)
            pcall(function()
                tile.focus:SetRenderOpacity(focus and 1 or 0)
            end)
        end
    end
end

function sections.declare(view, options)
    local panel, rows, specs, parents = nil, {}, {}, {}
    local function register(spec, parent)
        local row = spec.row
        assert(math.type(row) == "integer" and row >= 1 and row <= 4 and not specs[row], "Invalid equipment row")
        rows[#rows + 1], specs[row], parents[row] = row, spec, parent
    end
    for _, slot in ipairs(options.slots) do
        register(slot)
        if slot.grid then
            assert(#slot.grid.items > 0 and #slot.grid.items <= 9, "Expected 1 to 9 grid entries")
            register(slot.grid, slot.row)
        end
    end

    local function visible(ui, row)
        local parent = parents[row]
        return not parent or (ui.expanded == parent and ui.claimed[parent])
    end

    local function read(ui)
        if not options.read then
            ui.state = {}
            return "preview"
        end
        local signature, reason = options.read(ui)
        if not signature then
            return nil, reason
        end
        for _, row in ipairs(rows) do
            if ui.claimed[row] then
                local spec = specs[row]
                for _, item in ipairs(spec.items or { spec }) do
                    local value = ui.state and ui.state[item.key]
                    if value ~= false and (type(value) ~= "string" or value == "") then
                        return nil, "Missing " .. item.key
                    end
                end
            end
        end
        return signature
    end

    local function draw(ui, row)
        local spec = specs[row]
        local function button(cell, item, x, y, size)
            local function click()
                if
                    not panel.current(ui)
                    or not panel.live(ui)
                    or ui.by_row[row] ~= cell
                    or ui.busy
                    or ui.dragging
                    or ui.receiving
                    or ui.pending
                    or not ui.session:available()
                then
                    return
                end
                if item.grid then
                    if ui.expanded == row then
                        ui.expanded = nil
                    else
                        ui.expanded = row
                    end
                    ui.signature = nil
                    panel.poll(ui.ctx, false, ui.refresh)
                elseif options.activate then
                    options.activate(item.key, ui)
                end
            end
            local btn = widgets.button(ui, item.title or item.key, click)
            if not valid(btn) then
                return
            end
            pcall(function()
                btn:SetRenderOpacity(0.001)
            end)
            local focus = paint(ui, cell, item, x, y, size)
            local slot = add(cell.outer, btn, x, y, size, size, 10)
            if not valid(slot) then
                return
            end
            table.insert(cell.tiles, { btn = btn, focus = focus, slot = slot, x = x, y = y, size = size })
            return btn, slot
        end
        local function mount(_, cell)
            if not spec.items then
                return button(cell, spec, 0, 0, 92)
            end
            local side = math.ceil(math.sqrt(#spec.items))
            local pitch = 96 / side
            for i, item in ipairs(spec.items) do
                button(cell, item, (i - 1) % side * pitch, (i - 1) // side * pitch, pitch - 4)
            end
        end
        local title = spec.title
        if spec.grid then
            title = title .. (ui.expanded == row and " -" or " +")
        end
        view.cell(ui, { row = row, tiles = {}, role = spec.key }, title, mount)
    end

    panel = view.new({
        owner = options.owner,
        rows = rows,
        context = options.context,
        report = options.report,
        visible = visible,
        read = read,
        draw = draw,
        highlight = highlight,
    })
    return panel
end

return sections
