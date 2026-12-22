local gestures = {}

-- Sample in frame time. Both edges can occur between two polls, even while down.
function gestures.button(limits)
    local start, deadline, single, second, edge_frame, held
    return function(now, down, edges)
        local quick = edges and edge_frame ~= now
        if quick then
            edge_frame = now
        end
        if held then
            held = down
            return
        end
        local result
        if deadline and now > deadline then
            if single then
                result = "tap"
            end
            deadline = nil
        end
        if down then
            if quick and start then
                second, start = now - start <= limits.click, now
            elseif not start then
                second, start, deadline = deadline ~= nil, now, nil
            elseif limits.hold and now - start >= limits.hold then
                held, start = true, nil
                return "hold"
            end
        elseif start or quick then
            local elapsed = start and now - start or 0
            local double = start and second or deadline ~= nil
            start = nil
            if elapsed <= limits.click then
                if double then
                    deadline = nil
                    return "double"
                end
                single, deadline = elapsed <= limits.tap, now + limits.gap
            end
        end
        return result, start or deadline
    end
end

return gestures
