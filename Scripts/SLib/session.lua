---@class SLib.Session
---@field owner table<string, string|integer>
---@field pawn integer
local session = {}
session.__index = session

local function valid(value)
    return (type(value) == "string" and value ~= "") or math.type(value) == "integer"
end

-- Capture only scalar identities. A party operation need not depend on the Palbox.
---@param ctx SLib.Context?
---@param ... string Extra identity fields
---@return SLib.Session?
function session.capture(ctx, ...)
    if not ctx or not valid(ctx.pawn_id) then
        return
    end
    local owner = {}
    for _, field in ipairs({ "world", "player", "controller_id", "token", ... }) do
        if not valid(ctx[field]) then
            return
        end
        owner[field] = ctx[field]
    end
    return setmetatable({ owner = owner, pawn = ctx.pawn_id }, session)
end

function session:same_owner(ctx)
    if not ctx then
        return false
    end
    for field, value in pairs(self.owner) do
        if ctx[field] ~= value then
            return false
        end
    end
    return true
end

---@param ctx SLib.Context?
---@param alternate_pawn? integer
---@return boolean
function session:matches(ctx, alternate_pawn)
    if not self:same_owner(ctx) then
        return false
    end
    ---@cast ctx SLib.Context
    return ctx.pawn_id == self.pawn or (valid(alternate_pawn) and ctx.pawn_id == alternate_pawn)
end

return session
