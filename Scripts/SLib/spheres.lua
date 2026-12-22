local spheres = {
    list = {
        { id = "PalSphere", key = "sphere_pal", power = 7 },
        { id = "PalSphere_Mega", key = "sphere_mega", power = 14 },
        { id = "PalSphere_Giga", key = "sphere_giga", power = 20 },
        { id = "PalSphere_Tera", key = "sphere_tera", power = 27 },
        { id = "PalSphere_Master", key = "sphere_master", power = 33 },
        { id = "PalSphere_Legend", key = "sphere_legend", power = 38 },
        { id = "PalSphere_Ultimate", key = "sphere_ultimate", power = 44 },
        { id = "PalSphere_Exotic", key = "sphere_exotic", power = 50 },
        { id = "PalSphere_Ancient_1", key = "sphere_ancient_1", power = 58 },
        { id = "PalSphere_Ancient_2", key = "sphere_ancient_2", power = 64 },
    },
    by_id = {},
}

local by_lower = {}
for i, entry in ipairs(spheres.list) do
    entry.tier = i
    spheres.by_id[entry.id] = entry
    by_lower[entry.id:lower()] = entry
end

local function normalize_id(id)
    if type(id) ~= "string" then
        return nil
    end
    local trimmed = id:match("^%s*(.-)%s*$")
    if trimmed == "" then
        return nil
    end
    local found = spheres.by_id[trimmed] or by_lower[trimmed:lower()]
    return found and found.id or trimmed
end
spheres.normalize_id = normalize_id

function spheres.find(id)
    local canonical = normalize_id(id)
    return canonical and spheres.by_id[canonical] or nil
end

return spheres
