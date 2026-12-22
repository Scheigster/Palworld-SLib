local shared = {}
local prefix = "SLib.inventory."
local legacy_busy, legacy_resize = prefix .. "busy", prefix .. "resizeBlocked"
local registry = prefix .. "claims"
local fallback = {}

local function get(key)
    if ModRef then
        return ModRef:GetSharedVariable(key)
    end
    return fallback[key]
end

local function put(key, value)
    if ModRef then
        ModRef:SetSharedVariable(key, value)
    else
        fallback[key] = value
    end
end

---@param ctx SLib.Context?
---@return string?
function shared.identity(ctx)
    if ctx and ctx.world and ctx.player and ctx.token and ctx.controller_id and ctx.pawn_id and ctx.box_id then
        local key = table.concat({ ctx.world, ctx.player, ctx.token, ctx.controller_id, ctx.pawn_id, ctx.box_id }, ":")
        if not key:find("%s") then
            return key
        end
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

local refusals = prefix .. "refusals"
local function record(self, resource, reason, blocker, held)
    local previous = get(refusals) or ""
    local row = reason
            and table.concat({
                self.owner,
                self.scope,
                resource,
                reason,
                blocker or self.owner,
                held or resource,
            }, " ") .. "\n"
        or ""
    local other = previous:gsub("(%S+) [^\n]+\n", function(owner)
        if owner == self.owner then
            return ""
        end
    end)
    if other .. row ~= previous then
        put(refusals, other .. row)
    end
    return false, reason, blocker
end

function shared.diagnostics(ctx)
    local scope = ctx and assert(shared.identity(ctx), "Missing inventory session identity")
    local result = { claims = {}, refusals = {} }
    for owner, key, name in claims() do
        if not scope or key == "*" or key == scope then
            table.insert(result.claims, { owner = owner, scope = key, resource = name })
        end
    end
    for owner, key, name, reason, blocker, held in (get(refusals) or ""):gmatch("(%S+) (%S+) (%S+) (%S+) (%S+) (%S+)\n") do
        if not scope or key == scope then
            table.insert(
                result.refusals,
                { owner = owner, scope = key, resource = name, reason = reason, blocker = blocker, held = held }
            )
        end
    end
    return result
end

local function update(self, resource, enabled)
    if not resource then
        record(self)
    end
    local rows, busy, resize = {}, false, false
    local function add(owner, scope, name)
        rows[#rows + 1] = owner .. " " .. scope .. " " .. name .. "\n"
        if name == "busy" or name == "gesture" then
            busy = true
        end
        if name == "resize" then
            resize = true
        end
    end
    for owner, scope, name in claims() do
        if owner ~= self.owner or (resource and resource ~= name) then
            add(owner, scope, name)
        end
    end
    if enabled then
        add(self.owner, self.scope, resource)
    end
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
            if name == resource or (resource == "busy" and name == "gesture") then
                return owner, name
            end
        end
    end
    return false
end

function session:available()
    return self:current() and not self.running and not conflict(self, "busy")
end

local function acquire(self, resource)
    if not self:current() then
        return false, "stale"
    end
    local anchor = resource:find("^anchor:")
    if not anchor then
        if self.running then
            return record(self, resource, "running", self.owner, "busy")
        end
        if self.dragging then
            return record(self, resource, "dragging", self.owner, "gesture")
        end
    end
    local owner, held = conflict(self, anchor and resource or "busy")
    if owner then
        return record(self, resource, "occupied", owner, held)
    end
    return true
end

function session:begin()
    local ok, reason, owner = acquire(self, "busy")
    if not ok then
        return false, reason, owner
    end
    update(self, "busy", true)
    self.running = true
    return true
end

function session:finish()
    if self.running and self:current() then
        update(self, "busy", false)
    end
    self.running = false
end

function session:gesture(active)
    if not self:current() then
        return false, "stale"
    end
    if active then
        local ok, reason, owner = acquire(self, "gesture")
        if not ok then
            return false, reason, owner
        end
    end
    self.dragging = active
    update(self, "gesture", active)
    return true
end

function session:claim(anchor)
    assert(anchor:match("^[%w_.:-]+$"))
    local name = "anchor:" .. anchor
    local ok, reason, owner = acquire(self, name)
    if not ok then
        return false, reason, owner
    end
    if not self.anchors[anchor] then
        update(self, name, true)
        self.anchors[anchor] = true
    end
    return true
end

function session:place(anchor)
    if not self:current() then
        return nil, "stale"
    end
    local secondary_anchor = anchor .. ":2"
    if self:claim(anchor) then
        self:release(secondary_anchor)
        return 1
    end
    local ok, reason, owner = self:claim(secondary_anchor)
    if ok then
        return 2
    end
    return nil, reason, owner
end

function session:release(anchor)
    if self.anchors[anchor] and self:current() then
        update(self, "anchor:" .. anchor, false)
        self.anchors[anchor] = nil
    end
end

function session:block_resize(active)
    if self:current() then
        update(self, "resize", active)
    end
end

function session:resize_blocked()
    return not self:current() or not not conflict(self, "resize")
end

function session:close()
    if self:current() then
        update(self)
    end
    self.closed = true
end

function shared.session(owner, ctx)
    assert(owner:match("^[%a_][%w_.-]*$"))
    local scope = assert(shared.identity(ctx), "Missing inventory session identity")
    local key = prefix .. "session." .. owner
    local self = setmetatable({ owner = owner, scope = scope, anchors = {}, key = key, id = shared.next_id() }, session)
    put(key, self.id)
    update(self)
    return self
end

-- The original one-argument API has no context. Keep it global, with
-- independent ownership even when two mods call it from identical code.
local legacy
local function flag(name, active)
    if not ModRef then
        return
    end
    legacy = legacy or { owner = "#" .. shared.next_id(), scope = "*" }
    update(legacy, name, active)
end

function shared.block_resize(active)
    flag("resize", active)
end
function shared.set_busy(active)
    flag("busy", active)
end
local function blocked(key, resource, ctx)
    if get(key) ~= true then
        return false
    end
    local scope = shared.identity(ctx)
    return not scope or not not conflict({ scope = scope }, resource)
end

function shared.busy(ctx)
    return blocked(legacy_busy, "busy", ctx)
end
function shared.resize_blocked(ctx)
    return blocked(legacy_resize, "resize", ctx)
end

return shared
