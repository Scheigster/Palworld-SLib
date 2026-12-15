"""Strict, read-only subset of the Palworld 1.0.5 GVAS item format."""

import re
import struct


INVENTORIES = ("Common", "DropSlot", "Essential", "WeaponLoadOut", "PlayerEquipArmor", "FoodEquip")


def _name(text):
    return struct.pack("<i", len(text) + 1) + text.encode("ascii") + b"\0"


def _guid(data):
    if len(data) != 16:
        raise ValueError("Truncated GUID")
    return "%08X%08X%08X%08X" % struct.unpack("<4I", data)


def _string(data):
    length, = struct.unpack_from("<i", data)
    size, encoding = (length, "ascii") if length > 0 else (-2 * length, "utf-16-le")
    name = data[4:4 + size].decode(encoding)
    if len(data) < 4 + size or not name.endswith("\0") or not name[:-1] or "\0" in name[:-1]:
        raise ValueError("Invalid saved string")
    return name[:-1], 4 + size


def saved_item(raw):
    index, count = struct.unpack_from("<ii", raw)
    name, size = _string(raw[8:])
    tail = raw[8 + size:]
    if len(tail) not in (52, 57) or index < 0 or count <= 0:
        raise ValueError("Unknown or invalid item slot layout")
    return {"slot": index, "static": name, "count": count,
            "created": _guid(tail[:16]), "local": _guid(tail[16:32])}


def _field(data, name, kind, subtype="", offset=None, *, value_type="StructProperty"):
    tag = _name(name) + _name(kind + "Property")
    if offset is None:
        if data.count(tag) != 1:
            raise ValueError(f"Missing or ambiguous {name}")
        offset = data.index(tag)
    if not data.startswith(tag, offset):
        raise ValueError(f"Expected {name}")
    pos = offset + len(tag)
    length, = struct.unpack_from("<Q", data, pos)
    extra = _name(subtype) if subtype else b""
    if kind == "Struct":
        extra += bytes(16)
    if kind == "Map":
        extra += _name(value_type)
    start = pos + 8 + len(extra) + 1
    if not data.startswith(extra + b"\0", pos + 8) or start + length > len(data):
        raise ValueError(f"Invalid {name} header or size")
    return data[start:start + length], start + length


def _records(data, name, subtype):
    array, end = _field(data, name, "Array", "StructProperty")
    count, = struct.unpack_from("<I", array)
    records, boundary = _field(array, name, "Struct", subtype, 4)
    pos, rows = 0, []
    for _ in range(count):
        raw, pos = _field(records, "RawData", "Array", "ByteProperty", pos)
        _, pos = _field(records, "CustomVersionData", "Array", "ByteProperty", pos)
        if not records.startswith(_name("None"), pos) or struct.unpack_from("<I", raw)[0] != len(raw) - 4:
            raise ValueError(f"Malformed record in {name}")
        pos += len(_name("None"))
        rows.append(raw[4:])
    if pos != len(records) or boundary != len(array):
        raise ValueError(f"Unexpected data in {name}")
    return rows, end


def world_name(meta):
    value, _ = _field(meta, "WorldName", "Str")
    name, size = _string(value)
    if size != len(value):
        raise ValueError("Invalid world name")
    return name


def container_records(level):
    data, _ = _field(level, "ItemContainerSaveData", "Map", "StructProperty")
    removed, total = struct.unpack_from("<II", data)
    key = _name("ID") + _name("StructProperty")
    offsets = [m.start() for m in re.finditer(re.escape(key), data)]
    if removed or len(offsets) != total or not offsets or offsets[0] != 8:
        raise ValueError("Unexpected item container map layout")
    entries = {}
    for pos, end in zip(offsets, offsets[1:] + [len(data)]):
        raw_id, start = _field(data, "ID", "Struct", "Guid", pos)
        if len(raw_id) != 16 or not any(raw_id) or raw_id in entries or not data.startswith(_name("None"), start):
            raise ValueError("Invalid or duplicate container key")
        entries[raw_id] = data[start + len(_name("None")):end]
    return entries


def container(containers, raw_id, *, allow_zero=False):
    if raw_id not in containers or not any(raw_id):
        raise ValueError("Missing container")
    entry = containers[raw_id]
    rows, pos = _records(entry, "Slots", "PalItemSlotSaveData")
    size, _ = _field(entry, "SlotNum", "Int", offset=pos)
    capacity, = struct.unpack("<i", size)
    items = sorted(map(saved_item, rows), key=lambda item: item["slot"])
    indices = {item["slot"] for item in items}
    if capacity < (0 if allow_zero else 1) or len(indices) != len(items) or max(indices, default=-1) >= capacity:
        raise ValueError("Invalid container capacity or slot index")
    return {"id": _guid(raw_id), "capacity": capacity, "items": items}


def inventory_keys(player, uid):
    user, _ = _field(player, "SaveData", "Struct", "PalWorldPlayerSaveData")
    saved_uid, _ = _field(user, "PlayerUId", "Struct", "Guid", 0)
    if _guid(saved_uid) != uid:
        raise ValueError("Unexpected saved player")
    info, _ = _field(user, "InventoryInfo", "Struct", "PalPlayerDataInventoryInfo")
    result = {}
    for name in INVENTORIES:
        key, _ = _field(info, name + "ContainerId", "Struct", "PalContainerId")
        raw_id, _ = _field(key, "ID", "Struct", "Guid", 0)
        if len(raw_id) != 16 or not any(raw_id) or raw_id in result.values():
            raise ValueError("Invalid or shared inventory key")
        result[name] = raw_id
    return result


def inventory(containers, player, uid):
    return {key: container(containers, raw, allow_zero=True) for key, raw in inventory_keys(player, uid).items()}


def dynamic_items(level, containers):
    records, _ = _records(level, "DynamicItemSaveData", "PalDynamicItemSaveData")
    items = {}
    for raw in records:
        identity = _guid(raw[:16]), _guid(raw[16:32])
        if not any(raw[16:32]) or identity in items:
            raise ValueError("Invalid or duplicate saved dynamic item")
        items[identity], _ = _string(raw[32:])
    hits = sum(any(key in row for key in containers) for row in records)
    return items, hits
