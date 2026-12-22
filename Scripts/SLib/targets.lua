local tracker = {}
tracker.__index = tracker

tracker.suppress_s = 4.0

local function same_id(a, b)
    return a and a.id == b.id
end

function tracker.new(policy)
    policy = policy or {}
    return setmetatable(
        {
            same = policy.same or same_id,
            grace = policy.grace or 0,
            delay = policy.delay or 0,
            challenge = policy.challenge,
        },
        tracker
    )
end

function tracker:reset()
    self.current, self.challenger, self.started = nil, nil, nil
    self.suppressed_id = nil
    self.suppressed_until = nil
end

function tracker:suppress(target_id, now, duration)
    if not target_id then
        return
    end
    self.suppressed_id = target_id
    self.suppressed_until = (now or 0) + (duration or tracker.suppress_s)
end

function tracker:is_suppressed(target_id, now)
    if not target_id or self.suppressed_id ~= target_id or not self.suppressed_until then
        return false
    end
    if (now or 0) >= self.suppressed_until then
        self.suppressed_id, self.suppressed_until = nil, nil
        return false
    end
    return true
end

function tracker:update(now, hit)
    now = now or 0
    if hit and hit.id then
        local same = self.same(self.current, hit)
        local entry = {}
        for k, v in pairs(hit) do
            entry[k] = v
        end
        entry.since = same and self.current.since or now
        if self.suppressed_id and self.suppressed_id ~= hit.id then
            self.suppressed_id, self.suppressed_until = nil, nil
        end
        self.current = entry
        return self.current
    end
    self.current = nil
    return nil
end

function tracker:select(now, items, invalid, evaluate)
    local old, current, best, observed = self.current
    for _, item in ipairs(items) do
        if old and old.id == item.id then
            observed = true
        end
        local same = self.same(old, item)
        local next_item = evaluate(item, same)
        if next_item then
            next_item.since, next_item.seen = same and old.since or now, now
            if same then
                current = next_item
            elseif
                not best
                or next_item.score > best.score
                or (next_item.score == best.score and tostring(item.id) < tostring(best.id))
            then
                best = next_item
            end
        end
    end
    if old and old.seen and not observed and not (invalid and invalid[old.id]) and now - old.seen <= self.grace then
        current = evaluate(old, true)
        if current then
            current.since, current.seen, current.actionable = old.since, old.seen, false
        end
    end
    if current and best and (not self.challenge or self.challenge(current, best)) then
        if not self.same(self.challenger, best) then
            self.challenger, self.started = best, now
        end
        if now - self.started >= self.delay then
            current, self.challenger = nil, nil
        end
    else
        self.challenger = nil
    end
    self.current = current or best
    return self.current
end

return tracker
