local adapter = require("SLib.inventory")
local layout = require("SLib.inventory_layout")
local widgets = require("SLib.widgets")
local valid, safe, address = widgets.valid, widgets.safe, widgets.address
local cells = require("SLib.inventory_cells")
local input = require("SLib.inventory_input")
local coordination = require("SLib.inventory_coordination")
local anchors = layout.equipment_anchors
local view = { cell = cells.mount }

function view.defer(run, after_setup)
    if after_setup and ProcessEventAvailable and EGameThreadMethod then
        ExecuteInGameThread(run, EGameThreadMethod.ProcessEvent)
    elseif EngineTickAvailable and EGameThreadMethod then
        ExecuteInGameThread(run, EGameThreadMethod.EngineTick)
    else
        ExecuteInGameThread(run)
    end
end

local function clear(ui)
    widgets.release(ui)
    for _, cell in ipairs(ui.cells) do
        if valid(cell.panel) then
            pcall(function()
                cell.panel:RemoveFromParent()
            end)
        end
    end
    ui.cells, ui.by_row, ui.signature = {}, {}, nil
end

local function release_row(ui, row)
    ui.session:release(anchors[row] .. (ui.columns[row] == 2 and ":2" or ""))
    ui.columns[row], ui.claimed[row], ui.count = nil, nil, ui.count - 1
end

local function release_rows(ui)
    for row in pairs(ui.claimed) do
        release_row(ui, row)
    end
end

local function retire(ui)
    input.reset(ui)
    ui.state, ui.expanded = nil, nil
    clear(ui)
    release_rows(ui)
end

function view.new(options)
    local inventory, active, queued = {}, nil, nil
    local context = options.context or require("SLib.context").get_context
    local handlers = input.bind(inventory, options)

    function inventory.close()
        queued = nil
        if active then
            retire(active)
            active.session:close()
            if valid(active.host) then
                pcall(function()
                    active.host:RemoveFromParent()
                end)
            end
        end
        active = nil
    end

    function inventory.current(ui)
        return ui
            and active == ui
            and not ui.suspended
            and ui.session:current()
            and layout.visible(ui.page)
            and layout.equipment_visible(ui.page)
    end

    function inventory.live(ui)
        local ctx = context()
        return coordination.identity(ctx) == ui.session.scope
            and ctx.holder_id == ui.holder
            and layout.find_page(ctx.pc, ui.page) ~= nil
    end

    local function suspend_if_hidden(ui)
        if layout.equipment_visible(ui.page) then
            return false
        end
        if not ui.suspended then
            ui.suspended = true
            retire(ui)
        end
        return true
    end

    function inventory.active_page()
        return active
    end

    function inventory.active()
        return active ~= nil
    end

    local function place(ui)
        cells.place(ui, options.highlight)
    end

    -- Between normal session polls only refresh geometry, hover and focus.
    -- A submitted command always bypasses the display cache.
    function inventory.idle()
        local ui = active
        if
            not ui
            or ui.busy
            or not valid(ui.pc)
            or not layout.visible(ui.page)
            or safe(function()
                return ui.pc.bShowMouseCursor
            end) ~= true
        then
            return false
        end
        if ui.ticks >= 5 or not ui.session:current() then
            return false
        end
        ui.ticks = ui.ticks + 1
        if suspend_if_hidden(ui) then
            return true
        end
        if ui.suspended then
            return false
        end
        if ui.signature then
            local rows = layout.find(ui)
            if not rows then
                return false
            end
            ui.rows = rows
            place(ui)
        end
        return true
    end

    local function hide(ui, reason)
        if ui.warning ~= reason then
            print("[" .. options.owner .. "] Inventory hidden: " .. reason .. "\n")
            ui.warning = reason
        end
        retire(ui)
    end

    -- Setup supersedes an earlier construction notification. A retry is
    -- allowed on the next tick if Slate hasn't measured the tree yet.
    function inventory.watch(capture, mount, defer)
        defer = defer or view.defer
        local function wake(page, setup)
            local id, token = address(page), capture()
            if not id or not token or (queued and queued.id == id and not setup) then
                return
            end
            local ticket = { id = id }
            queued = ticket
            local function run(retry)
                if queued ~= ticket then
                    return
                end
                queued = nil
                if address(page) ~= id or token ~= capture() then
                    return
                end
                if mount(page, setup) == "pending" and not retry and not queued then
                    queued = ticket
                    defer(function()
                        run(true)
                    end)
                end
            end
            defer(run, setup)
        end
        layout.watch_page(wake, function(page)
            wake(page, true)
        end)
    end

    function inventory.cancel_mount()
        queued = nil
    end

    function inventory.poll(ctx, busy, refresh, candidate, ...)
        local scope = coordination.identity(ctx)
        if not scope then
            return inventory.close()
        end
        if
            active
            and (
                scope ~= active.session.scope
                or ctx.holder_id ~= active.holder
                or not active.session:current()
                or not layout.find_page(ctx.pc, active.page)
            )
        then
            inventory.close()
        end
        if candidate then
            -- The active page passed the same ownership and visibility check above.
            if not active or address(active.page) ~= address(candidate) then
                if not layout.find_page(ctx.pc, candidate) then
                    return
                end
                if active then
                    inventory.close()
                end
            end
            if active and active.signature and address(active.pc) == address(ctx.pc) then
                return
            end
        end
        if not active then
            local page = candidate or layout.find_page(ctx.pc)
            if not page then
                return
            end
            active = {
                page = page,
                pc = ctx.pc,
                holder = ctx.holder_id,
                actions = {},
                cells = {},
                by_row = {},
                claimed = {},
                columns = {},
                count = 0,
                session = adapter.session(options.owner, ctx),
            }
            adapter.install_input(handlers, options.report)
        end
        local ui = active
        ui.ctx, ui.refresh = ctx, refresh or ui.refresh
        ui.ticks, ui.busy = 0, busy
        if suspend_if_hidden(ui) then
            return
        end
        ui.suspended = nil
        if not valid(ui.canvas) or not valid(ui.tree) then
            local reason = layout.open(ui)
            if reason then
                if candidate then
                    return "pending"
                end
                return hide(ui, reason)
            end
        end
        local rows, source = layout.find(ui)
        if candidate and not rows then
            return "pending"
        end
        if not rows then
            return hide(ui, "geometry unavailable on " .. ui.root_class)
        end
        if not widgets.install() then
            return hide(ui, "click hook unavailable")
        end
        ui.rows = rows
        -- Never move a target under a pending press or drag.
        if not (ui.drag or ui.dragging or ui.pending or ui.quick or ui.busy) then
            for _, row in ipairs(options.rows) do
                if options.visible and not options.visible(ui, row) then
                    if ui.claimed[row] then
                        release_row(ui, row)
                    end
                elseif ui.columns[row] ~= 1 then
                    local column = ui.session:place(anchors[row])
                    if column and column ~= ui.columns[row] then
                        if not ui.claimed[row] then
                            ui.count = ui.count + 1
                        end
                        ui.columns[row], ui.claimed[row], ui.signature = column, true, nil
                    end
                end
            end
        end
        if ui.count == 0 then
            return
        end
        local signature, reason = options.read(ui, ...)
        if not signature then
            return hide(ui, reason or "inventory unavailable")
        end
        ui.warning = nil
        for _, c in ipairs(ui.cells) do
            if
                not valid(c.panel)
                or address(safe(function()
                    return c.panel:GetParent()
                end)) ~= address(c.host or ui.canvas)
                or (options.changed and options.changed(ui, c))
            then
                ui.signature = nil
            end
        end
        if ui.signature ~= signature or #ui.cells ~= ui.count then
            clear(ui)
            ui.signature = signature
            for _, row in ipairs(options.rows) do
                if ui.claimed[row] then
                    options.draw(ui, row)
                    if not ui.by_row[row] then
                        release_row(ui, row)
                    end
                end
            end
        end
        place(ui)
        if options.mounted then
            options.mounted(ui, source)
        end
        ui.attached = source
    end

    return inventory
end

---@class SLib.Tile
---@field key string
---@field title? string
---@field empty_icon? string

---@alias SLib.Row 1|2|3|4
---@class SLib.Grid
---@field row SLib.Row
---@field title string
---@field items SLib.Tile[] One to nine entries

---@class SLib.Slot : SLib.Tile
---@field row SLib.Row
---@field title string
---@field grid? SLib.Grid

---@class SLib.Page
---@field ctx SLib.Context
---@field page SLib.Object
---@field pc SLib.Object
---@field claimed table<integer, boolean>
---@field columns table<integer, integer>
---@field state table<string, string|false> False means confirmed empty
---@field [string] any Consumer-specific ephemeral fields
---@field expanded? integer
---@field refresh fun()

---@class SLib.Sections
---@field owner string Unique across mods
---@field slots SLib.Slot[]
---@field read? fun(ui: SLib.Page): string?, string? Signature or nil and failure reason
---@field activate? fun(key: string, ui: SLib.Page)
---@field context? fun(): SLib.Context?
---@field report? fun(fmt: string, ...)

---@alias SLib.Capture fun(): string?
---@alias SLib.Defer fun(run: fun(), setup: boolean?)
---@alias SLib.Mount fun(page: SLib.Object, setup: boolean?): 'pending'?
---@class SLib.Panel
---@field active fun(): boolean
---@field active_page fun(): SLib.Page?
---@field watch fun(capture: SLib.Capture, mount: SLib.Mount, defer?: SLib.Defer)
---@field cancel_mount fun()
---@field poll fun(ctx: SLib.Context?, busy: boolean, refresh: fun(), candidate?: SLib.Object): 'pending'?
---@field idle fun(): boolean
---@field close fun()
---@field current fun(ui: SLib.Page): boolean?
---@field live fun(ui: SLib.Page): boolean
---@field sample fun(pc: SLib.Object)
---@field right_click fun(ui: SLib.Page, origin?: string, cell?: table)
---@field cancel_drag fun()

---Use one panel per Lua state. Pass a refresh callback for Quick Stack.
---@param options SLib.Sections
---@return SLib.Panel
function view.declare(options)
    return require("SLib.inventory_sections").declare(view, options)
end

return view
