local stock = {}
local root = debug.getinfo(1, "S").source:match("^@(.*)[/\\]SLib[/\\]Scripts[/\\]SLib[/\\]")
local channel = "SLib.sphereStock.v1"

local function identity(ctx)
    if ctx and ctx.world and ctx.player and ctx.token and ctx.controller_id and ctx.pawn_id and ctx.box_id then
        return table.concat({ctx.world, ctx.player, ctx.token, ctx.controller_id, ctx.pawn_id, ctx.box_id}, ":")
    end
end

function stock.publish(module, ctx)
    local key = identity(ctx)
    if ModRef then ModRef:SetSharedVariable(channel, key and (module .. ":" .. key) or nil) end
end

-- UE4SS isolates Lua states. Only the identity crosses the boundary.
-- Load the read-only provider in the caller's state and revalidate on every read.
function stock.reader(ctx)
    local value = ModRef and ModRef:GetSharedVariable(channel)
    if type(value) ~= "string" then return end
    local module, key = value:match("^(%a[%w_]*%.stock):(.+)$")
    if not module or key ~= identity(ctx) then return end
    return function(owner)
        if key ~= identity(owner) or value ~= ModRef:GetSharedVariable(channel) then return end
        local mod = module:match("^([%w_]+)%.")
        local path = package.path
        if root then package.path = root .. "/" .. mod .. "/Scripts/?.lua;" .. path end
        local ok, read = pcall(require, module)
        package.path = path
        if ok then return read(owner) end
    end
end

return stock
