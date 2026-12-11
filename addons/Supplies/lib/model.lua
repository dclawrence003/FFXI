-- SPDX-License-Identifier: MIT
-- Designed and directed by Don Lawrence; developed using OpenAI Codex.
local M = {}

function M.integer(value, minimum, maximum)
    return type(value) == 'number' and value == math.floor(value)
        and value >= minimum and value <= maximum
end

function M.count(bag, id)
    local total = 0
    for slot, item in pairs(bag or {}) do
        if type(slot) == 'number' and slot > 0 and type(item) == 'table'
                and item.id == id and M.integer(item.count, 0, 999) then
            total = total + item.count
        end
    end
    return total
end

function M.inventory_ready(items)
    local bag = items and items.inventory
    if type(bag) ~= 'table' or not M.integer(bag.max, 1, 80)
            or not M.integer(bag.count, 0, bag.max)
            or not M.integer(items.gil, 0, 999999999) then
        return false
    end
    local occupied = 0
    for slot = 1, bag.max do
        local item = bag[slot]
        if item and item.id and item.id ~= 0 then
            if not M.integer(item.count, 1, 999) then return false end
            occupied = occupied + 1
        end
    end
    -- Refuse a half-loaded inventory snapshot rather than interpreting it as empty.
    return occupied == bag.count
end

function M.capacity(bag, item)
    local room = (bag.max - bag.count) * item.stack
    for slot = 1, bag.max do
        local held = bag[slot]
        if held and held.id == item.id and held.status == 0 then
            room = room + math.max(0, item.stack - held.count)
        end
    end
    return room
end

function M.other_bag(items, id)
    -- Numeric bag IDs are resolved by Windower to these API keys. Temporary
    -- items and equipment slot references are deliberately excluded.
    for _, key in ipairs({'safe','storage','locker','satchel','sack','case',
            'wardrobe','safe2','wardrobe2','wardrobe3','wardrobe4','wardrobe5',
            'wardrobe6','wardrobe7','wardrobe8'}) do
        if M.count(items[key], id) > 0 then return key end
    end
end

function M.plan(catalog, profiles, name, overrides, items)
    name = name:lower()
    name = profiles.aliases[name] or name
    local food = profiles.characters[name] or {}
    local rows = {}
    for _, item in ipairs(catalog) do
        local target = food[item.key] or profiles.common[item.key] or 0
        local override = overrides[item.key]
        if override ~= nil and override ~= -1 then target = override end
        if not M.integer(target, 0, item.rare and 1 or 999) then
            return nil, 'Invalid target for ' .. item.name
        end
        local have = M.count(items.inventory, item.id)
        rows[#rows + 1] = {item=item, target=target, have=have,
            remaining=math.max(0, target-have), bought=0}
    end
    return rows
end

function M.find(catalog, value)
    local function normalize(text)
        return tostring(text):lower():gsub('[^%w]', '')
    end
    value = normalize(value)
    if value == 'rolandaifuku' then value = 'rolanberrydaifuku' end
    for _, item in ipairs(catalog) do
        if value == normalize(item.key) or value == normalize(item.name)
                or value == tostring(item.id) then return item end
    end
end

return M
