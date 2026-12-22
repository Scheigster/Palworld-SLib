local i18n = {}

---@param locale? string
---@return string
function i18n.language(locale)
    return (locale or ""):lower():match("^[^_%-]+") or ""
end

---@alias SLib.Translate fun(locale: string?, key: string, ...): string
---@param rows table<string, table<integer, string>>
---@param languages string[] Ordered column names, e.g. {"fr", "en"}.
---@param fallback string
---@return SLib.Translate
function i18n.catalog(rows, languages, fallback)
    local columns = {}
    for i, lang in ipairs(languages) do
        columns[lang] = i
    end
    local default = assert(columns[fallback], "Unknown fallback language")
    local function format(text, ...)
        if type(text) ~= "string" then
            return
        end
        local ok, result = pcall(string.format, text, ...)
        if ok then
            return result
        end
    end
    return function(locale, key, ...)
        local row = rows[key]
        if not row then
            return key
        end
        local column = columns[i18n.language(locale)]
        if column and column ~= default then
            local translated = format(row[column], ...)
            if translated then
                return translated
            end
        end
        return format(row[default], ...) or key
    end
end

---@param locale? string
---@param value number
---@param places? integer Default 1.
---@return string
function i18n.decimal(locale, value, places)
    local number = string.format("%." .. (places or 1) .. "f", value)
    local separator = i18n.language(locale) == "fr" and "," or "."
    return (number:gsub("[.,]", separator))
end

return i18n
