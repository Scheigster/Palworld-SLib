local i18n = require("SLib.i18n")
local menu = {}

local function read(path)
    local f = io.open(path, "rb")
    if not f then
        return
    end
    local text = f:read("a")
    f:close()
    return text
end

local function decode(text)
    if not text then
        return
    end
    if text:sub(1, 3) == "\239\187\191" then
        text = text:sub(4)
    end
    local chunk = load(text, "DarnMenu_user", "t", {})
    if not chunk then
        return
    end
    local ok, value = pcall(chunk)
    if ok and type(value) == "table" then
        return value
    end
end

local function register(writers, dir, name, page)
    assert(writers.write(dir .. "DarnMenu_schema_" .. name .. ".lua", page))
    local path = dir .. "DarnMenu_schema_index.lua"
    local state = writers.readState(path)
    local names = state.value or {}
    for _, existing in ipairs(names) do
        if existing == name then
            return
        end
    end
    names[#names + 1] = name
    assert(writers.write(path, names, { expectedRaw = state.primaryRaw, expectMissing = not state.primaryRaw }))
end

function menu.open(name, root, config, log, culture, settings, schema, technical_settings)
    local dir = root .. "/../shared/"
    local path, last = dir .. name .. "_user.lua", dir .. name .. "_last.lua"
    local chunk = loadfile(root .. "/../DarnMenu/Scripts/writers.lua")
    local ok, writers = pcall(function()
        return chunk and chunk()
    end)
    if not ok or type(writers) ~= "table" or not writers.readState or not writers.write then
        writers = nil
    end
    local text = read(path)
    local user = decode(text)
    local backup = not user and decode(read(path .. ".bak"))
    local imported, import_issue
    if not user and not text and not backup then
        imported, import_issue = settings.import(config)
    end
    local cfg, issue, draft = settings.resolve(user or imported or {})
    issue = issue or import_issue
    if not user and (text or backup) then
        issue = name .. "_user.lua"
    end
    if issue then
        if not draft or not writers then
            log("Invalid settings: %s", issue)
        end
        cfg = settings.resolve(decode(read(last)) or backup or {}) or settings.resolve({})
    end
    local technical_issue = technical_settings and technical_settings(cfg, config)
    if cfg.hints then
        cfg.hints.file = (user or text or backup) and "shared/" .. name .. "_user.lua" or "Scripts/config.lua"
    end
    local selected, native, published = draft or cfg, {}, nil
    local function refresh(bindings)
        native = bindings or native
        local locale = cfg.language == "auto" and culture and culture() or cfg.language
        local lang = i18n.language(locale) == "fr" and "fr" or "en"
        if not writers then
            return lang
        end
        local conflicts, signature = nil, lang
        if schema.conflicts then
            conflicts, signature = schema.conflicts(lang, selected, native)
        end
        if published ~= signature then
            local success, err = pcall(function()
                register(writers, dir, name, schema.build(lang, conflicts))
            end)
            if success then
                published = signature
            else
                log("DarnMenu registration failed: %s", tostring(err))
            end
        end
        return lang
    end
    local function remember(values)
        if not writers then
            return
        end
        local success, saved, err = pcall(writers.write, last, values)
        if not success or not saved then
            log("DarnMenu backup failed: %s", tostring(err or saved))
        end
    end
    if writers then
        if imported and not issue then
            local success, err = pcall(function()
                if writers.readState(path).status ~= "missing" then
                    return
                end
                assert(writers.write(path, imported, { expectMissing = true }))
                text, user = read(path), imported
                if cfg.hints then
                    cfg.hints.file = "shared/" .. name .. "_user.lua"
                end
            end)
            if not success then
                log("DarnMenu import failed: %s", tostring(err))
            end
        end
        if user and not issue then
            remember(user)
        end
        if cfg.language ~= "auto" or not culture then
            refresh()
        end
    end
    local function poll()
        if not writers and not text then
            return
        end
        local next_text = read(path)
        if not next_text or text == next_text then
            return
        end
        text = next_text
        local values = decode(text)
        if not values then
            return nil, name .. "_user.lua"
        end
        local next_cfg, err, pending = settings.resolve(values)
        if pending then
            selected = pending
            if not writers then
                log("Invalid settings: %s", err)
            end
            refresh()
            return
        end
        if not next_cfg then
            return nil, err
        end
        selected = next_cfg
        for k in pairs(schema.live) do
            cfg[k] = next_cfg[k]
        end
        remember(values)
        return true, nil, refresh()
    end
    if draft then
        issue = nil
    end
    return cfg, poll, issue or technical_issue, refresh
end

return menu
