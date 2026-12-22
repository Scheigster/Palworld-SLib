local stock = {}
local root = debug.getinfo(1, "S").source:match("^@(.*)[/\\]SLib[/\\]Scripts[/\\]SLib[/\\]")
local channel = "SLib.sphereStock.v1"

local shared = require("SLib.inventory_coordination")
local identity = shared.identity
local providers = "SLib.sphereStock.providers"
local containers = "SLib.sphereStock.containers"
local published = {}

local function entries(registry)
    return (ModRef:GetSharedVariable(registry or providers) or ""):gmatch("(%d+) (%S+) (%S+)\n")
end

local function replace(module, previous, key, mode)
    local id = key and shared.next_id()
    for _, registry in ipairs({ providers, containers }) do
        local rows, latest = {}
        local function add(token, name, scope)
            rows[#rows + 1] = token .. " " .. name .. " " .. scope .. "\n"
            latest = name .. ":" .. scope
        end
        for token, name, scope in entries(registry) do
            if name ~= module or (not key and token ~= previous) then
                add(token, name, scope)
            end
        end
        if key and registry == mode then
            add(id, module, key)
        end
        local value = table.concat(rows)
        if value ~= (ModRef:GetSharedVariable(registry) or "") then
            ModRef:SetSharedVariable(registry, value)
            if registry == providers then
                ModRef:SetSharedVariable(channel, latest)
            end
        end
    end
    published[module] = id
end

---@param module string
---@param ctx SLib.Context?
---@param kind? 'containers'
function stock.publish(module, ctx, kind)
    if not ModRef or type(module) ~= "string" or not module:match("^%a[%w_]*%.stock$") then
        return
    end
    assert(kind == nil or kind == "containers", "Unknown stock provider kind")
    local key, previous = identity(ctx), published[module]
    if not key and not previous then
        return
    end
    replace(module, previous, key, kind and containers or providers)
    local id = published[module]
    if id then
        return function()
            if published[module] == id then
                replace(module, id)
            end
        end
    end
end

-- Among providers of complete totals (including Common), the latest match wins.
-- Container contributions are handled separately by collect.
local function select_provider(key)
    if not ModRef or not key then
        return
    end
    local module, generation
    for id, name, scope in entries() do
        if scope == key then
            module, generation = name, id
        end
    end
    if generation then
        return generation, module
    end
    local value = ModRef:GetSharedVariable(channel)
    if type(value) ~= "string" then
        return
    end
    local name, scope = value:match("^(%a[%w_]*%.stock):(.+)$")
    if scope == key then
        return value, name
    end
end

-- Only module names, session keys and generation IDs cross Lua states.
local function load_provider(module, owner)
    local mod = module:match("^(%a[%w_]*)%.stock$")
    if not mod then
        return
    end
    local path = package.path
    if root then
        package.path = root .. "/" .. mod .. "/Scripts/?.lua;" .. path
    end
    local ok, read = pcall(require, module)
    package.path = path
    if ok then
        return read(owner)
    end
end

local function equal(a, b)
    for k, v in pairs(a) do
        if b[k] ~= v then
            return false
        end
    end
    for k, v in pairs(b) do
        if a[k] ~= v then
            return false
        end
    end
    return true
end

local function merge(total, seen, parts)
    if type(parts) ~= "table" then
        return false
    end
    for key, counts in pairs(parts) do
        if type(key) ~= "string" or key == "" or type(counts) ~= "table" then
            return false
        end
        if seen[key] then
            if not equal(seen[key], counts) then
                return false
            end
        else
            seen[key] = counts
            for id, n in pairs(counts) do
                if type(id) ~= "string" or math.type(n) ~= "integer" or n < 0 or n > 0x7fffffff then
                    return false
                end
                total[id] = (total[id] or 0) + n
            end
        end
    end
    return true
end

local function sources(key)
    local generation, module = select_provider(key)
    local names, ids = {}, { generation or "-" }
    for id, name, scope in entries(containers) do
        if scope == key then
            names[#names + 1], ids[#ids + 1] = name, id
        end
    end
    if generation or #names > 0 then
        return table.concat(ids, ":"), module, names
    end
end

local function collect(owner, module, names)
    local total, seen = {}, {}
    if module then
        local counts, parts = load_provider(module, owner)
        if type(counts) ~= "table" then
            return
        end
        -- An opaque legacy total has unknown overlap. Never add to it.
        if not parts then
            return counts
        end
        if not merge(total, seen, parts) or not equal(total, counts) then
            return
        end
        if #names == 0 then
            return counts
        end
    end
    for _, name in ipairs(names) do
        if not merge(total, seen, load_provider(name, owner)) then
            return
        end
    end
    if next(seen) then
        return total
    end
end

---@alias SLib.StockReader fun(owner: SLib.Context): table<string, integer>?
---@param ctx SLib.Context
---@return SLib.StockReader?
function stock.reader(ctx)
    local key = identity(ctx)
    if not ModRef or not key then
        return
    end
    local generation, module, names = sources(key)
    if not generation then
        return
    end
    return function(owner)
        if key ~= identity(owner) or generation ~= sources(key) then
            return
        end
        local result = collect(owner, module, names)
        if key == identity(owner) and generation == sources(key) then
            return result
        end
    end
end

return stock
