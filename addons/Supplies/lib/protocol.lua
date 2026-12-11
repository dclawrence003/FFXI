-- SPDX-License-Identifier: MIT
-- Narrow runtime decoding for Supplies. Evidence capture/replay belongs to PartyOps.
-- Layout references: Windower packets/fields.lua and atom0s/XiPackets 0x003C/0x003E.
local P = {}
local function u16(raw, pos)
    local a, b = raw:byte(pos, pos+1)
    return a + b*256
end
local function u32(raw, pos)
    return u16(raw, pos) + u16(raw, pos+2)*65536
end

function P.menu(id, raw)
    if type(raw) ~= 'string' then return nil end
    local offset
    if id == 0x032 and #raw >= 16 then offset = 9 end
    if id == 0x034 and #raw >= 48 then offset = 41 end
    if not offset then return nil end
    return {npc=u32(raw, 5), index=u16(raw, offset),
        zone=u16(raw, offset+2), menu=u16(raw, offset+4)}
end

function P.shop_open(raw)
    if type(raw) ~= 'string' or #raw < 8 then return nil, 'Malformed shop-open response' end
    -- XiPackets GP_SERV_COMMAND_SHOP_OPEN: uint16 ShopListNum, not a type byte.
    -- The purchase protocol has an eight-bit slot, so we can address 256 items.
    local count = u16(raw, 5)
    if count > 256 then return nil, 'Shop exceeds the supported 256 item slots' end
    return {count=count}
end

function P.shop(raw)
    if type(raw) ~= 'string' or #raw < 20 or (#raw-8)%12 ~= 0 then
        return nil, 'Malformed shop item list'
    end
    local rows, ids = {}, {}
    local start = u16(raw, 5)
    for pos = 9, #raw, 12 do
        local price, id = u32(raw, pos), u16(raw, pos+4)
        -- The retail client indexes by page offset + row. The byte labelled
        -- ShopIndex inside each row is unused by the client; do not trust it.
        local slot = start + (pos-9)/12
        if id == 0 or slot > 255 or price == 0 or price > 999999999
                or ids[id] then
            return nil, 'Invalid or duplicate shop item'
        end
        ids[id] = true
        rows[#rows+1] = {id=id, price=price, slot=slot}
    end
    return {start=start, rows=rows}
end

function P.receipt(raw)
    if type(raw) ~= 'string' or #raw < 12 then return nil end
    return {slot=u16(raw, 5), count=u32(raw, 9)}
end

return P
