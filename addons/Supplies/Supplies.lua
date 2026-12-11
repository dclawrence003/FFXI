-- SPDX-License-Identifier: MIT
-- Copyright (c) 2026 Don Lawrence. See LICENSE.
-- Designed and directed by Don Lawrence; developed using OpenAI Codex.
_addon.name = 'Supplies'
_addon.author = 'Don Lawrence / OpenAI Codex'
_addon.version = '0.1.3'
_addon.commands = {'supplies'}

local config = require('config')
local packets = require('packets')
local socket = require('socket')
local catalog = require('lib/catalog')
local profiles = require('profiles')
local Model = require('lib/model')
local Runtime = require('lib/runtime')

local defaults = {gil_reserve=0, targets={}}
for _, item in ipairs(catalog) do defaults.targets[item.key] = -1 end
local settings = config.load(defaults)
local own_packets = {}
local runtime

local function chat(message)
    windower.add_to_chat(207, '[Supplies] ' .. message)
end

runtime = Runtime.new({
    chat=chat, now=socket.gettime,
    player=windower.ffxi.get_player, info=windower.ffxi.get_info,
    items=windower.ffxi.get_items, mobs=windower.ffxi.get_mob_array,
    mob=windower.ffxi.get_mob_by_index,
    send=function(id, fields, allowed, rejected)
        if not allowed() then rejected(); return end
        local packet = packets.new('outgoing', id, fields)
        local ticket = {id=id, payload=packets.build(packet):sub(5), allowed=allowed, rejected=rejected}
        own_packets[#own_packets+1] = ticket
        local ok, err = pcall(packets.inject, packet)
        if not ok then
            for i, queued in ipairs(own_packets) do
                if queued == ticket then table.remove(own_packets, i); break end
            end
            error(err)
        end
    end,
}, settings, catalog, profiles)

local next_tick = 0
windower.register_event('prerender', function()
    local now = socket.gettime()
    if now >= next_tick then next_tick=now+0.1; runtime:tick() end
end)
windower.register_event('incoming chunk', function(id, original, modified, injected, blocked)
    if modified and modified ~= original and (id == 0x032 or id == 0x034
            or id == 0x03C or id == 0x03E or id == 0x03F) then
        runtime:stop('Another addon modified the vendor response.', false)
        return
    end
    return runtime:incoming(id, original, injected, blocked)
end)

windower.register_event('outgoing chunk', function(id, original, modified, injected, blocked)
    if injected then
        for index, ticket in ipairs(own_packets) do
            if id == ticket.id and original:sub(5) == ticket.payload then
                table.remove(own_packets, index)
                if blocked or (modified and modified:sub(5) ~= ticket.payload) or not ticket.allowed() then
                    ticket.rejected()
                    return true
                end
                return
            end
        end
    end
    if not blocked then runtime:foreign_outgoing(id) end
end)
windower.register_event('zone change', function() runtime:stop('Zone changed.', false) end)
windower.register_event('logout', function() runtime:stop('Logged out.', false) end)
windower.register_event('unload', function() runtime:stop('Unloaded.') end)

windower.register_event('addon command', function(...)
    local args = {...}
    local command = (args[1] or 'start'):lower()
    if command == 'start' then runtime:start()
    elseif command == 'day' then
        local days = tonumber(args[2])
        if #args ~= 2 or not Model.integer(days, 1, 999) then
            chat('Use day <1-999 whole days>. Each day buys 4 extra stacks of Grape Daifuku.')
            return
        end
        runtime:start(days)
    elseif command == 'stop' then runtime:stop('Stopped by operator.')
    elseif command == 'status' or command == 'plan' then runtime:report()
    elseif command == 'resolve' then runtime:resolve(args[2])
    elseif command == 'set' or command == 'reset' or command == 'reserve' then
        local player = windower.ffxi.get_player()
        if not player then chat('Log in before changing character settings.'); return end
        if runtime.active or runtime.pending then chat('Stop and resolve the current run before editing targets.'); return end
        if command == 'reserve' then
            local amount = tonumber(args[2])
            if not Model.integer(amount, 0, 999999999) then chat('Use reserve <gil>.'); return end
            settings.gil_reserve = amount
            chat('Gil reserve: ' .. amount)
        else
            local last = command == 'set' and #args-1 or #args
            local item = Model.find(catalog, table.concat(args, ' ', 2, last))
            local amount = command == 'reset' and -1 or tonumber(args[#args])
            if not item or not Model.integer(amount, command == 'reset' and -1 or 0,
                    item and item.rare and 1 or 999) then
                chat('Use set "Item Name" <quantity> or reset "Item Name". See README for supported items.')
                return
            end
            settings.targets[item.key] = amount
            chat(item.name .. ': ' .. (amount == -1 and 'profile default restored' or ('target ' .. amount)))
        end
        config.save(settings, player.name)
    else
        chat('Always be prepared. //supplies start | plan | status | stop')
        chat('day <number>: buy 4 extra stacks of Grape Daifuku per day for this run.')
        chat('set "Item Name" <quantity> | reset "Item Name" | reserve <gil>')
        chat('Each command applies to this character. Targets count main Inventory only.')
    end
end)

return runtime
