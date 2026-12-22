-- Run once on the GameThread in an isolated probe state with both adapter paths on package.path.
local ctx = ...
local pals = require("SLib.pals")
local ue = require("SLib.ue4ss_read")
local monitor = require("BaseMonitor.ue4ss_adapter")
local dumper = require("PalDumper.ue4ss_adapter").create()
local counts = { workers = 0, party = 0, box = 0, details = 0 }

local function compare(entry, expected)
    assert(entry and entry.stable_id == expected.stable_id, "InstanceId mismatch")
    assert(entry.species_id == expected.species_id and entry.level == expected.level, "Summary mismatch")
    assert(entry.passives == nil, "Unexpected eager read")
end

local bases = monitor.snapshot_bases(false)
for _, base in ipairs(bases) do
    if #base.pals > 0 then
        local camp = assert(base.camp_model)
        local director = ue.safe(function()
            return camp:GetWorkerDirector()
        end) or camp.WorkerDirector
        local container = ue.safe(function()
            return director:GetCharacterContainer()
        end) or director.CharacterContainer or director.TargetContainer
        local by_id = {}
        for i = 0, container:Num() - 1 do
            local slot, entry = pals.inspect(container, i)
            assert(slot, "Worker slot unreadable")
            if entry then
                by_id[entry.stable_id] = entry
            end
        end
        for _, worker in ipairs(base.pals) do
            local entry = by_id[worker.stable_id]
            compare(entry, worker)
            assert(entry.dead == worker.is_dead, "Health state mismatch")
            counts.workers = counts.workers + 1
        end
    end
end

local function check_export(entries, container, key)
    for i, row in ipairs(entries) do
        local _, entry = pals.inspect(container, row.slot_index)
        compare(entry, row.raw)
        counts[key] = counts[key] + 1
        if i == 1 or i == #entries then
            local _, handle = pals.find(container, row.slot_index, entry.stable_id)
            assert(ue.address(handle) == ue.address(entry.handle), "Handle mismatch")
            local skills = assert(pals.details(entry, pals.passives))
            assert(table.concat(skills, ",") == table.concat(row.raw.passive_ids, ","), "Passive mismatch")
            counts.details = counts.details + 1
        end
    end
end

check_export(dumper.read_party(), ctx.otomo_container, "party")
check_export(dumper.read_palbox().entries, ctx.palbox_container, "box")
assert(counts.workers > 0 and counts.party > 0 and counts.box > 0, "Incomplete fixture")
return counts
