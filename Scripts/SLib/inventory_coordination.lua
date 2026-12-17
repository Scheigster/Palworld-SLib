local shared = {}
local prefix = "SLib.inventory."
local legacy_busy, legacy_resize = prefix .. "busy", prefix .. "resizeBlocked"
local registry = prefix .. "claims"
local fallback = {}

local function get(key)
    if ModRef then return ModRef:GetSharedVariable(key) end
    return fallback[key]
end

local function put(key, value)
    if ModRef then ModRef:SetSharedVariable(key, value) else fallback[key] = value end
end

function shared.identity(ctx)
    if ctx and ctx.world and ctx.player and ctx.token and ctx.controller_id and ctx.pawn_id and ctx.box_id then
        local key = table.concat({ctx.world, ctx.player, ctx.token, ctx.controller_id, ctx.pawn_id, ctx.box_id}, ":")
        if not key:find("%s") then return key end
    end
end

function shared.next_id()
    local key = prefix .. "sequence"
    local id = tostring((math.tointeger(get(key)) or 0) + 1)
    put(key, id)
    return id
end

-- Cooperative, serialized GameThread callbacks only. ModRef has no compare-and-swap.
local session = {}
session.__index = session

local function claims()
    return (get(registry) or ""):gmatch("(%S+) (%S+) (%S+)\n")
end

local function update(self, resource, enabled)
    local rows, busy, resize = {}, false, false
    local function add(owner, scope, name)
        rows[#rows + 1] = owner .. " " .. scope .. " " .. name .. "\n"
        if name == "busy" or name == "gesture" then busy = true end
        if name == "resize" then resize = true end
    end
    for owner, scope, name in claims() do
        if owner ~= self.owner or (resource and resource ~= name) then add(owner, scope, name) end
    end
    if enabled then add(self.owner, self.scope, resource) end
    put(registry, table.concat(rows))
    put(legacy_busy, busy)
    put(legacy_resize, resize)
end

function session:current()
    return not self.closed and get(self.key) == self.id
end

local function conflict(self, resource)
    for owner, scope, name in claims() do
        if owner ~= self.owner and (scope == "*" or scope == self.scope) then
            if name == resource or (resource == "busy" and name == "gesture") then return true end
        end
    end
    return false
end

function session:available()
    return self:current() and not self.running and not conflict(self, "busy")
end

function session:begin()
    if self.dragging or not self:available() then return false end
    update(self, "busy", true)
    self.running = true
    return true
end

function session:finish()
    if self.running and self:current() then update(self, "busy", false) end
    self.running = false
end

function session:gesture(active)
    if not self:current() or (active and (self.dragging or not self:available())) then return false end
    self.dragging = active
    update(self, "gesture", active)
    return true
end

function session:claim(anchor)
    assert(anchor:match("^[%w_.:-]+$"))
    local name = "anchor:" .. anchor
    if not self:current() or conflict(self, name) then return false end
    update(self, name, true)
    return true
end

function session:release(anchor)
    if self:current() then update(self, "anchor:" .. anchor, false) end
end

function session:block_resize(active)
    if self:current() then update(self, "resize", active) end
end

function session:resize_blocked()
    return not self:current() or conflict(self, "resize")
end

function session:close()
    if self:current() then update(self) end
    self.closed = true
end

function shared.session(owner, ctx)
    assert(owner:match("^[%a_][%w_.-]*$"))
    local scope = assert(shared.identity(ctx), "Missing inventory session identity")
    local key = prefix .. "session." .. owner
    local self = setmetatable({ owner = owner, scope = scope, key = key, id = shared.next_id() }, session)
    put(key, self.id)
    update(self)
    return self
end

-- The original one-argument API has no context. Keep it global, with
-- independent ownership even when two mods call it from identical code.
local legacy
local function flag(name, active)
    if not ModRef then return end
    legacy = legacy or { owner = "#" .. shared.next_id(), scope = "*" }
    update(legacy, name, active)
end

function shared.block_resize(active) flag("resize", active) end
function shared.set_busy(active) flag("busy", active) end
local function blocked(key, resource, ctx)
    if get(key) ~= true then return false end
    local scope = shared.identity(ctx)
    return not scope or conflict({ scope = scope }, resource)
end

function shared.busy(ctx) return blocked(legacy_busy, "busy", ctx) end
function shared.resize_blocked(ctx) return blocked(legacy_resize, "resize", ctx) end

return shared
