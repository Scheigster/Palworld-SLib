local function srgb_to_linear(r, g, b, a)
    local function ch(v)
        local c = math.max(0.0, math.min(1.0, (tonumber(v) or 0) / 255.0))
        if c <= 0.04045 then
            return c / 12.92
        end
        return ((c + 0.055) / 1.055) ^ 2.4
    end
    return {
        R = ch(r),
        G = ch(g),
        B = ch(b),
        A = a == nil and 1.0 or tonumber(a) or 1.0,
    }
end

return { srgb_to_linear = srgb_to_linear }
