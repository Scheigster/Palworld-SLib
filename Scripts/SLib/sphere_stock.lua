local stock = {}
local root = debug.getinfo(1, "S").source:match("^@(.*)[/\\]SLib[/\\]Scripts[/\\]SLib[/\\]")
local channel = "SLib.sphereStock.v1"

local shared = require("SLib.inventory_coordination")
local identity = shared.identity
local providers = "SLib.sphereStock.providers"
local published = {}

local function entries()
    return (ModRef:GetSharedVariable(providers) or ""):gmatch("(%d+) (%S+) (%S+)\n")
end

local function replace(module, previous, key)
    local rows, latest = {}
    local function add(id, name, scope)
        rows[#rows + 1] = id .. " " .. name .. " " .. scope .. "\n"
        latest = name .. ":" .. scope
    end
    for id, name, scope in entries() do
        if name ~= module or (not key and id ~= previous) then add(id, name, scope) end
    end
    if key then
        published[module] = shared.next_id()
        add(published[module], module, key)
    else
        published[module] = nil
    end
    ModRef:SetSharedVariable(providers, table.concat(rows))
    ModRef:SetSharedVariable(channel, latest)
end

function stock.publish(module, ctx)
    if not ModRef or type(module) ~= "string" or not module:match("^%a[%w_]*%.stock$") then return end
    local key, previous = identity(ctx), published[module]
    if not key and not previous then return end
    replace(module, previous, key)
    local id = published[module]
    if id then
        return function()
            if published[module] == id then replace(module, id) end
        end
    end
end

-- Providers report complete totals including Common. Select only the last
-- matching publication, falling back to the previous one on withdrawal.
local function select_provider(key)
    if not ModRef or not key then return end
    local module, generation
    for id, name, scope in entries() do
        if scope == key then module, generation = name, id end
    end
    if generation then return generation, module end
    local value = ModRef:GetSharedVariable(channel)
    if type(value) ~= "string" then return end
    local name, scope = value:match("^(%a[%w_]*%.stock):(.+)$")
    if scope == key then return value, name end
end

-- UE4SS isolates Lua states. Only the identity crosses the boundary.
-- Load the read-only provider in the caller's state and revalidate on every read.
function stock.reader(ctx)
    local key = identity(ctx)
    local generation, module = select_provider(key)
    if not generation or not module:match("^%a[%w_]*%.stock$") then return end
    return function(owner)
        if key ~= identity(owner) or generation ~= select_provider(key) then return end
        local mod = module:match("^([%w_]+)%.")
        local path = package.path
        if root then package.path = root .. "/" .. mod .. "/Scripts/?.lua;" .. path end
        local ok, read = pcall(require, module)
        package.path = path
        if ok then return read(owner) end
    end
end

return stock
