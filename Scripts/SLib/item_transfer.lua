---@class SLib.Transfer
---@field read fun(): table?, SLib.Send?
local transfer = {}
transfer.__index = transfer

---@alias SLib.Send fun(source: table, target: table, count: integer, swap: boolean?)
---@param read fun(): table?, SLib.Send?
---@return SLib.Transfer
function transfer.new(read)
    return setmetatable({ read = read }, transfer)
end

---@param plan table
---@param validate fun(snapshot: table, plan: table, after: boolean): boolean
---@return table? ticket
function transfer:stage(plan, validate)
    if self.pending or self.uncertain then
        return
    end
    plan.ticket, plan.validate = {}, validate
    self.pending = plan
    return plan.ticket
end

function transfer:cancel(ticket)
    if self.pending and self.pending.ticket == ticket then
        self.pending = nil
        return true
    end
end

local function checked(read, plan, after)
    local view, send = read()
    if view and plan.validate(view, plan, after) then
        return after or send
    end
    if after and view and plan.validate(view, plan, false) then
        return "pending"
    end
end

---@param ticket table
---@return boolean? sent
function transfer:dispatch(ticket)
    local plan = self.pending
    if not self:cancel(ticket) then
        return
    end
    -- Lock before calling consumer code, including reads that might re-enter.
    self.uncertain = true
    local ok, send = pcall(checked, self.read, plan, false)
    if not ok or type(send) ~= "function" then
        self.uncertain = false
        return
    end
    -- A listener may throw after native acceptance. Only readback can settle it.
    pcall(send, plan.from, plan.to, plan.n, plan.swap)
    self.sent = plan
    return true
end

---@param ticket table
---@param more? boolean
---@return integer? count
---@return 'pending'|'uncertain'|nil reason
function transfer:confirm(ticket, more)
    local plan = self.sent
    if not plan or plan.ticket ~= ticket then
        return
    end
    self.sent = nil
    local ok, result = pcall(checked, self.read, plan, true)
    if ok and result == "pending" and more then
        self.sent = plan
        return nil, "pending"
    end
    if not ok or result ~= true then
        return nil, "uncertain"
    end
    self.uncertain = false
    return plan.n
end

function transfer:commit(ticket)
    if self:dispatch(ticket) then
        return self:confirm(ticket)
    end
end

-- Schedule observations only. The caller owns GameThread dispatch and session resolution.
function transfer.observe(later, delays, read, matches, finish)
    ---@type integer?
    local next_attempt = 1
    local cancelled = false
    local function schedule(i)
        later(delays[i], function(owner)
            if cancelled or next_attempt ~= i then
                return
            end
            next_attempt = nil
            local view = read(owner)
            if cancelled or not view then
                return
            end
            local confirmed = matches(view)
            if cancelled then
                return
            end
            if confirmed or i == #delays then
                return finish(view, owner, i, confirmed)
            end
            next_attempt = i + 1
            schedule(i + 1)
        end)
    end
    schedule(1)
    return function()
        cancelled = true
    end
end

local function positive(n)
    return math.type(n) == "integer" and n > 0 and n <= 0x7fffffff
end

local function endpoint(view, area, index)
    if math.type(index) ~= "integer" or index < 0 then
        return
    end
    local slot = view[area] and view[area][index + 1]
    if not slot or slot.restricted == false then
        return
    end
    if slot.count == 0 then
        if slot.id ~= nil then
            return
        end
    elseif not slot.id or not positive(slot.count) or not positive(slot.limit) or slot.count > slot.limit then
        return
    end
    return { area = area, index = index, address = slot.address, id = slot.id, count = slot.count, limit = slot.limit }
end

local function matches(view, position, delta, id)
    local slot = endpoint(view, position.area, position.index)
    local n = position.count + delta
    return slot
        and slot.address == position.address
        and slot.count == n
        and slot.id == (n > 0 and id or nil)
        and (delta ~= 0 or slot.limit == position.limit)
end

local function stacks(view, plan, after)
    local n = after and plan.n or 0
    return view.scope == plan.scope
        and matches(view, plan.from, -n, plan.from.id)
        and matches(view, plan.to, n, plan.from.id)
        and (not plan.guard or plan.guard(view))
end

function transfer:prepare(view, source, index, target, slot, amount, guard)
    if not view or not view.scope or not positive(amount) or (source == target and index == slot) then
        return
    end
    local a, b = endpoint(view, source, index), endpoint(view, target, slot)
    if
        not a
        or not b
        or (a.address and a.address == b.address)
        or a.count < amount
        or (b.id and b.id ~= a.id)
        or (b.limit ~= nil and not positive(b.limit))
    then
        return
    end
    local n = math.min(amount, (b.limit or a.limit) - b.count)
    if n <= 0 or (guard and not guard(view)) then
        return
    end
    return self:stage({ scope = view.scope, from = a, to = b, n = n, guard = guard }, stacks)
end

return transfer
