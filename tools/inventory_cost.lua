-- Run once in a dedicated UEBridge state with the local inventory visible.
local ctx, demo_path = ...
local inventory = require("SLib.inventory")
local layout = require("SLib.inventory_layout")
local page = assert(layout.find_page(ctx.pc))
assert(layout.equipment_visible(page))
for _, claim in ipairs(inventory.diagnostics(ctx).claims) do
    assert(claim.owner ~= "SLibDemo", "Remove SLibDemo before benchmarking")
end
local panel = dofile(demo_path)(function() end)
local find, construct, all = StaticFindObject, StaticConstructObject, FindAllOf
local lookups, created, scans = 0, 0, 0
local function run(n, fn)
    lookups, created, scans = 0, 0, 0
    local start = os.clock()
    for _ = 1, n do
        fn()
    end
    return { n, lookups, created, scans, (os.clock() - start) * 1000 }
end

-- Engine calls from required modules use the global environment of this Lua state.
_G.StaticFindObject = function(...)
    lookups = lookups + 1
    return find(...)
end
_G.StaticConstructObject = function(...)
    created = created + 1
    return construct(...)
end
_G.FindAllOf = function(...)
    scans = scans + 1
    return all(...)
end
local ok, result = pcall(function()
    local function mount()
        panel.poll(ctx, false, nil, page)
    end
    local idle = run(10000, panel.idle)
    local first = run(1, mount)
    assert(#panel.active_page().cells == 2, "Expected two free anchors")
    local repeated = run(20, mount)
    local steady = run(10, function()
        panel.poll(ctx, false)
    end)
    local warm = run(5, function()
        panel.close()
        mount()
    end)
    return { idle = idle, first = first, repeated = repeated, steady = steady, warm = warm }
end)
_G.StaticFindObject, _G.StaticConstructObject, _G.FindAllOf = find, construct, all
panel.close()
assert(ok, result)
return result
