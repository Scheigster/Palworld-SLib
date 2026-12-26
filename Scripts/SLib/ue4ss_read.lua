local ue = {}

function ue.safe(fn)
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    return nil
end

local function is_valid(obj)
    return obj:IsValid()
end

local function get_address(obj)
    return obj:GetAddress()
end

function ue.valid(obj)
    if not obj then
        return false
    end
    local ok, valid = pcall(is_valid, obj)
    return ok and valid == true
end

function ue.address(obj)
    if not ue.valid(obj) then
        return nil
    end
    local ok, address = pcall(get_address, obj)
    if ok then
        return address
    end
    return nil
end

function ue.unwrap(param)
    if param == nil then
        return nil
    end
    local inner = ue.safe(function()
        return param:get()
    end)
    if inner ~= nil then
        return inner
    end
    return param
end

function ue.viewport(layout, pc)
    local size, dpi = layout:GetViewportSize(pc), layout:GetViewportScale(pc)
    if not dpi or dpi <= 0 then
        return
    end
    return size.X / dpi, size.Y / dpi
end

function ue.project(layout, pc, point, width, height)
    local pos = {}
    if not layout:ProjectWorldLocationToWidgetPosition(pc, point, pos, true) then
        return
    end
    pos = pos.ScreenPosition or pos
    if pos.X >= 0 and pos.Y >= 0 and pos.X <= width and pos.Y <= height then
        return pos
    end
end

local function finite(n)
    return type(n) == "number" and n > -math.huge and n < math.huge
end

function ue.point(vector)
    if not vector then
        return
    end
    local x, y = tonumber(vector.X), tonumber(vector.Y)
    if finite(x) and finite(y) then
        return { X = x, Y = y }
    end
end

function ue.viewport_mouse(lib, pc)
    if not ue.valid(lib) or not ue.valid(pc) then
        return
    end
    local mouse = ue.safe(function()
        return ue.point(lib:GetMousePositionOnViewport(pc))
    end)
    if mouse then
        return mouse, "viewport"
    end
    -- PlayerController gives physical pixels. Convert only that source.
    local scaled = ue.safe(function()
        local x, y = {}, {}
        if pc:GetMousePosition(x, y) ~= true then
            return
        end
        local dpi = lib:GetViewportScale(pc)
        if not finite(dpi) or dpi <= 0 then
            return
        end
        return ue.point({ X = x.LocationX / dpi, Y = y.LocationY / dpi })
    end)
    return scaled, "controller"
end

function ue.canvas_point(lib, pc, slate, canvas, mouse)
    if not mouse or not ue.valid(slate) or not ue.valid(canvas) then
        return
    end
    return ue.safe(function()
        local absolute = ue.point(slate:LocalToAbsolute(lib:GetViewportWidgetGeometry(pc), mouse))
        if absolute then
            return ue.point(slate:AbsoluteToLocal(canvas:GetCachedGeometry(), absolute))
        end
    end)
end

return ue
