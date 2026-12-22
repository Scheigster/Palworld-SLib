local json = require("SLib.json")
local journal = {}

---@alias SLib.Validator fun(record: table): boolean
---Read exactly one file. Missing files return nil, other failures raise.
---@param path string
---@return table?
function journal.read(path)
    local file, err, code = io.open(path, "rb")
    if not file then
        if code == 2 then
            return nil
        end
        error(err)
    end
    local data, issue = file:read(1024 * 1024 + 1)
    file:close()
    assert(data and #data <= 1024 * 1024, issue or "Empty or oversized journal")
    local value = json.decode(data)
    assert(type(value) == "table", "Invalid journal")
    return value
end

---Only a missing primary permits restoring the previous committed file.
---@param path string
---@param validate SLib.Validator
---@return table?
function journal.load(path, validate)
    local record = journal.read(path)
    if record then
        assert(validate(record), "Invalid journal schema")
        return record
    end
    local backup = journal.read(path .. ".bak")
    if backup then
        assert(validate(backup), "Invalid backup schema")
        assert(os.rename(path .. ".bak", path))
    end
    return backup
end

local function save(path, record, validate, keep_backup)
    assert(type(record) == "table", "Expected a record")
    local data = json.encode(record)
    assert(#data <= 1024 * 1024 and validate(json.decode(data)), "Invalid journal")
    local previous = journal.load(path, validate)
    local tmp, backup = path .. ".tmp", path .. ".bak"
    local file = io.open(tmp, "wb")
    if not file then
        return false
    end
    local wrote = file:write(data)
    if not file:close() or not wrote then
        return false
    end
    -- Windows rename cannot replace a file. Preserve the old copy across both renames.
    if previous then
        os.remove(backup)
        if not os.rename(path, backup) then
            return false
        end
    end
    if not os.rename(tmp, path) then
        if previous then
            os.rename(backup, path)
        end
        return false
    end
    if previous and not keep_backup then
        os.remove(backup)
    end
    return true
end

---Single writer per path. The validator sees the decoded data.
---@param path string
---@param record table
---@param validate SLib.Validator
---@param keep_backup? boolean
---@return boolean
function journal.save(path, record, validate, keep_backup)
    local ok, saved = pcall(save, path, record, validate, keep_backup)
    return ok and saved == true
end

return journal
