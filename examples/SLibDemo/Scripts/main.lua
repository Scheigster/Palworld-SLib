local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or "."
package.path = root .. "/../SLib/Scripts/?.lua;" .. package.path
local ok, version = pcall(require, "SLib.version")
if not ok or version.major ~= 1 or version.minor < 11 then
    print("[SLibDemo] SLib 1.11 or later (1.x) required.\n")
    return
end

local context = require("SLib.context")
local coordination = require("SLib.inventory_coordination")
local view = require("SLib.inventory_view")
local ue = require("SLib.ue4ss_read")
local text = require("SLib.i18n").catalog({
    samples = { "Essai", "Try" },
    choose = { "Choisir", "Pick one" },
}, { "fr", "en" }, "en")

local language
local grid = {
    row = 2,
    items = {
        { key = "Giga", empty_icon = "PalSphere_Giga" },
        { key = "Hyper", empty_icon = "PalSphere_Tera" },
        { key = "Ultra", empty_icon = "PalSphere_Master" },
        { key = "Mega", empty_icon = "PalSphere_Mega" },
    },
}
local slot = { row = 1, key = "preview", empty_icon = "PalSphere", grid = grid }
local panel = view.declare({
    owner = "SLibDemo",
    slots = { slot },
    read = function(ui)
        ui.state = { preview = ui.sample or false }
        for _, item in ipairs(grid.items) do
            ui.state[item.key] = false
        end
        grid.title = ui.caption or text(language, "choose")
        return ui.caption or "empty"
    end,
    activate = function(key, ui)
        for _, item in ipairs(grid.items) do
            if key == item.key then
                ui.sample, ui.caption = item.empty_icon, key
                ui.refresh()
                return
            end
        end
    end,
})

local function identity()
    local ctx = context.get_context()
    local scope = coordination.identity(ctx)
    if scope then
        ---@cast ctx SLib.Context
        return scope .. ":" .. ctx.holder_id
    end
end

local function refresh()
    local ctx = context.get_context()
    if not ctx or not ue.safe(function()
        return ctx.pc.bShowMouseCursor
    end) then
        return panel.close()
    end
    panel.poll(ctx, false, refresh)
end

local scheduled = false
local function schedule()
    if scheduled or not panel.active() then
        return
    end
    scheduled = true
    local function tick()
        scheduled = false
        if not panel.idle() then
            refresh()
        end
        schedule()
    end
    if ExecuteInGameThreadWithDelay then
        ExecuteInGameThreadWithDelay(150, tick)
    else
        ExecuteWithDelay(150, function()
            ExecuteInGameThread(tick)
        end)
    end
end

panel.watch(identity, function(page)
    language = context.culture()
    slot.title = text(language, "samples")
    local result = panel.poll(context.get_context(), false, refresh, page)
    schedule()
    return result
end)
