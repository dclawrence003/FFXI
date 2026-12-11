-- Actual addon entry, model, raw decoding and runtime; simulated client/server.
-- SPDX-License-Identifier: MIT
package.path = 'addons/Supplies/?.lua;' .. package.path
local Model = require('lib/model')
local Protocol = require('lib/protocol')
local catalog = require('lib/catalog')
local profiles = require('profiles')
local passed = 0
local function eq(actual, expected, label)
    assert(actual == expected, (label or 'value') .. ': expected ' .. tostring(expected) .. ', got ' .. tostring(actual))
end
local function test(name, body)
    body()
    passed = passed+1
    print('PASS ' .. name)
end
local function le(n, bytes)
    local out = {}
    for i=1,bytes do out[i]=string.char(n%256); n=math.floor(n/256) end
    return table.concat(out)
end
local function header(id, body)
    return le(id+(#body/4+1)*512, 2) .. '\0\0' .. body
end
local function menu(npc, zone, id, kind)
    if kind == 0x032 then
        return header(kind, le(npc.id,4)..le(npc.index,2)..le(zone,2)..le(id,2)..string.rep('\0',6))
    end
    return header(0x034, le(npc.id,4)..string.rep('\0',32)..le(npc.index,2)..le(zone,2)..le(id,2)..string.rep('\0',6))
end
local function shop(start, offers)
    local body = le(start,2)..'\0\0'
    for _, row in ipairs(offers) do
        -- Deliberately set the unused wire ShopIndex to zero on every row.
        body = body..le(row.price,4)..le(row.id,2)..string.rep('\0',6)
    end
    return header(0x03C, body)
end
local function receipt(slot, count)
    return header(0x03F, le(slot,2)..le(1,2)..le(count,4))
end
local function deepcopy(value)
    if type(value) ~= 'table' then return value end
    local out = {}
    for k,v in pairs(value) do out[k]=deepcopy(v) end
    return out
end
local function fixture(name, zone)
    local f = {now=100, events={}, messages={}, sent={}, queued={}, saves={}, defer=false,
        player={name=name or 'Dolomedes',status=0}, info={logged_in=true,zone=zone or 232},
        items={gil=2000000,inventory={max=80,count=0}},
        npc={id=17727999,index=127,name='Curio Vendor Moogle',is_npc=true,valid_target=true,distance=4}}
    function f:event(event, ...)
        return self.events[event](...)
    end
    function f:advance(seconds)
        self.now = self.now + seconds
        self:event('prerender')
    end
    function f:command(...)
        self:event('addon command', ...)
    end
    function f:incoming(id, raw, injected, blocked)
        return self:event('incoming chunk', id, raw, nil, injected or false, blocked or false)
    end
    function f:has_message(text)
        for _, message in ipairs(self.messages) do
            if message:find(text,1,true) then return true end
        end
        return false
    end
    function f:amount(id) return Model.count(self.items.inventory,id) end
    function f:add(id, amount)
        local item
        for _, candidate in ipairs(catalog) do if candidate.id == id then item=candidate end end
        local stack = item and item.stack or 1
        local bag = self.items.inventory
        for i=1,bag.max do
            local held=bag[i]
            if held and held.id==id and held.status==0 then
                local add=math.min(amount,stack-held.count)
                held.count=held.count+add; amount=amount-add
            end
        end
        for i=1,bag.max do
            if amount == 0 then break end
            if not bag[i] or bag[i].id == 0 then
                local add=math.min(amount,stack)
                bag[i]={id=id,count=add,status=0}; amount=amount-add
                bag.count=bag.count+1
            end
        end
        assert(amount==0,'fixture purchase overflow')
    end
    function f:only(key, amount)
        for _, item in ipairs(catalog) do self.settings.targets[item.key]=0 end
        self.settings.targets[key]=amount
    end
    function f:offers(category)
        local rows = {}
        -- Shop order deliberately differs from catalog/plan order.
        for index=#catalog,1,-1 do
            local item=catalog[index]
            if item.category==category and not (self.omit and self.omit[item.id]) then
                rows[#rows+1]={id=item.id,price=100+index*10}
            end
        end
        return rows
    end
    function f:open(offers, kind)
        eq(self.runtime.phase,'opening')
        eq(self:incoming(kind or 0x034, menu(self.npc,self.info.zone,9601,kind)),true)
        self:advance(0.7)
        eq(self.runtime.phase,'shop')
        self.shop = offers or self:offers(self.runtime.category)
        eq(self:incoming(0x03E,header(0x03E,le(#self.shop,2)..'\0\0')),true)
        eq(self:incoming(0x03C,shop(0,self.shop)),true)
        self:advance(1.6)
        eq(self.runtime.phase,'buying')
        self:advance(0.1)
    end
    function f:fulfil(mode)
        local request=self.sent[#self.sent]
        eq(request.id,0x083)
        local fields=request.fields
        local offer=self.shop[fields['Shop Slot']+1]
        assert(offer,'requested slot must come from the current shop')
        local qty=fields.Count
        assert(qty>0 and qty<=12,'purchase bounded to one stack')
        if mode~='inventory_first' then self:incoming(0x03F,receipt(fields['Shop Slot'],qty)) end
        self:add(offer.id,qty)
        self.items.gil=self.items.gil-offer.price*qty
        if mode=='inventory_first' then self:advance(0.1); self:incoming(0x03F,receipt(fields['Shop Slot'],qty)) end
        self:advance(0.1)
    end
    function f:run()
        for _=1,1000 do
            if not self.runtime.active then return end
            if self.runtime.phase=='opening' then self:open()
            elseif self.runtime.phase=='receipt' then self:fulfil('inventory_first')
            else self:advance(0.7) end
        end
        error('run did not terminate')
    end
    function f:flush(blocked, modified)
        local queue=self.queued; self.queued={}
        for _, packet in ipairs(queue) do
            local raw=packet.raw
            local denied=self:event('outgoing chunk',packet.id,raw,modified,true,blocked or false)
            if not denied and not blocked then self.sent[#self.sent+1]=packet end
        end
    end
    _G._addon={}
    _G.windower={
        register_event=function(event, fn) f.events[event]=fn end,
        add_to_chat=function(_,message) f.messages[#f.messages+1]=message end,
        ffxi={get_player=function() return f.player end, get_info=function() return f.info end,
            get_items=function() return f.items end, get_mob_array=function() return {f.npc} end,
            get_mob_by_index=function(index) if index==f.npc.index then return f.npc end end},
    }
    package.loaded.config=nil; package.loaded.packets=nil; package.loaded.socket=nil
    package.preload.config=function() return {
        load=function(defaults) f.settings=deepcopy(defaults); return f.settings end,
        save=function(settings,character) f.saves[character]=deepcopy(settings) end,
    } end
    package.preload.socket=function() return {gettime=function() return f.now end} end
    package.preload.packets=function()
        local p={}
        function p.new(direction,id,fields) eq(direction,'outgoing'); return {id=id,fields=fields} end
        function p.build(packet)
            local id,fields=packet.id,packet.fields
            local body
            if id==0x083 then
                body=le(fields.Count,4)..le(fields._unknown2,2)..le(fields['Shop Slot'],1)..le(fields._unknown3,1)..le(fields._unknown4,4)
            elseif id==0x05B then
                body=le(fields.Target,4)..le(fields['Option Index'],2)..le(fields._unknown1,2)..le(fields['Target Index'],2)
                    ..le(fields['Automated Message'] and 1 or 0,1)..'\0'..le(fields.Zone,2)..le(fields['Menu ID'],2)
            elseif id==0x01A then
                body=le(fields.Target,4)..le(fields['Target Index'],2)..le(fields.Category,2)..string.rep('\0',16)
            else error('unexpected outgoing packet') end
            return header(id,body)
        end
        function p.inject(packet)
            packet.raw=p.build(packet)
            f.queued[#f.queued+1]=packet
            if not f.defer then f:flush() end
        end
        return p
    end
    f.runtime=assert(loadfile('addons/Supplies/Supplies.lua'))()
    return f
end

test('shop-open declares an item count, including counts other than four',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
    -- Protocol-derived input, not a captured retail packet. XiPackets 0x003E:
    -- uint16 ShopListNum at offset 4, uint16 padding at offset 6.
    eq(f:incoming(0x03E,header(0x03E,le(26,2)..'\0\0')),true,
        'valid 26-item shop announcement must be accepted')
    eq(f.runtime.active,true)
    eq(#f.sent,2,'announcement alone must not purchase')
end)

test('all six profiles complete, excess preserved, second start is a no-op', function()
    local expected_food={Dolomedes=2,Tackleberry=3,Kickpuncher=2,Barneystinson=4,Smalls=4,Achoo=4}
    for name,food_count in pairs(expected_food) do
        local f=fixture(name)
        f:add(4151,5); f:add(4154,18); f:add(4164,17)
        f:command('start'); f:run()
        eq(f.runtime.phase,'complete',name)
        eq(f:amount(4151),12); eq(f:amount(4154),18); eq(f:amount(4164),24)
        for id,amount in pairs({[4155]=12,[4165]=24,[4172]=1,[4173]=1,[5759]=12,[6343]=12}) do
            eq(f:amount(id),amount,name..' required stock '..id)
        end
        local mage=name=='Barneystinson' or name=='Smalls' or name=='Achoo'
        eq(f:amount(6339),mage and 12 or 0); eq(f:amount(5777),mage and 12 or 0)
        local foods=0
        for _,item in ipairs(catalog) do
            if item.category==4 and f:amount(item.id)>0 then foods=foods+1; eq(f:amount(item.id),12,item.name) end
        end
        eq(foods,food_count,name..' foods')
        eq(f:amount(5758),name=='Tackleberry' and 12 or 0,'Black Curry Bun isolation')
        local sent=#f.sent; f:command('start'); eq(#f.sent,sent)
    end
end)

test('all three Curio zones and both supported menu layouts',function()
    for _,zone in ipairs({232,236,240}) do
        local f=fixture('Dolo',zone); f:only('echo_drops',1)
        f:command('start'); f:open(nil,0x032); f:run(); eq(f.runtime.phase,'complete')
    end
end)

test('split/out-of-order pages use page offset, not unused ShopIndex',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
    local p1=shop(0,{{id=4154,price=100}})
    local p2=shop(1,{{id=4151,price=700}})
    f:incoming(0x03C,p2); f:advance(2); eq(#f.sent,2,'no open signal yet')
    f:incoming(0x03E,header(0x03E,le(2,2)..'\0\0'))
    f:incoming(0x03C,p1); f:incoming(0x03C,p1)
    f:advance(1); eq(#f.sent,2,'settling')
    f:advance(0.6); f:advance(0.1)
    eq(f.sent[3].fields['Shop Slot'],1)
    eq(f.runtime.pending.cost,700)
end)

test('ack, inventory and gil must all agree before next purchase',function()
    local f=fixture(); f:only('prism_powder',24); f:command('start'); f:open()
    local pending=f.runtime.pending; local sent=#f.sent
    f:incoming(0x03F,receipt(pending.slot,12)); f:advance(2); eq(#f.sent,sent)
    f:add(4164,12); f:advance(2); eq(#f.sent,sent)
    f.items.gil=f.items.gil-pending.cost; f:advance(0.1)
    eq(f.runtime.pending,nil)
    f:advance(0.7); eq(#f.sent,sent+1)
    f:fulfil(); f:run(); eq(f:amount(4164),24)
end)

test('full inventory can fill an existing partial stack',function()
    local f=fixture(); f:only('echo_drops',12); f.items.inventory.max=2
    f:add(4151,4); f:add(9999,1)
    f:command('start'); f:open(); eq(f.runtime.pending.quantity,8)
    f:fulfil(); f:run(); eq(f.runtime.phase,'complete')
end)

test('full bag shortages and Rare items elsewhere are reported',function()
    local f=fixture(); f:only('reraiser',1); f.settings.targets.echo_drops=12
    f.items.sack={[1]={id=4172,count=1,status=0},max=80,count=1}
    f.items.inventory.max=1; f:add(9999,1)
    f:command('start'); f:run()
    eq(f.runtime.phase,'incomplete'); eq(#f.sent,2)
    assert(f:has_message('Inventory full')); assert(f:has_message('already in sack'))
end)

test('gil reserve permits an affordable partial purchase then reports shortage',function()
    local f=fixture(); f:only('echo_drops',12); f.items.gil=1250; f.settings.gil_reserve=1000
    f:command('start'); f:open({{id=4151,price=100}})
    eq(f.runtime.pending.quantity,2); f:fulfil(); f:run()
    eq(f.items.gil,1050); eq(f:amount(4151),2); eq(f.runtime.phase,'incomplete')
end)

test('missing stock is skipped without buying a different shop slot',function()
    local f=fixture(); f:only('echo_drops',12); f.omit={[4151]=true}
    f:command('start'); f:run(); eq(#f.sent,2); eq(f.runtime.phase,'incomplete')
    assert(f:has_message('not offered'))
end)

test('timeout never retries, restart refuses, late receipts can reconcile while stopped',function()
    local f=fixture(); f:only('echo_drops',12); f:command('start'); f:open()
    local sent=#f.sent; f:advance(13); eq(f.runtime.active,false)
    f:command('start'); f:advance(30); eq(#f.sent,sent)
    assert(f.runtime.pending); f:fulfil(); eq(f.runtime.pending,nil); eq(f.runtime.active,false)
    f:command('start'); eq(#f.sent,sent); eq(f.runtime.phase,'complete')
end)

test('explicit resolution requires timeout, idle and operator confirmation',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start'); f:open()
    f:command('stop'); f:command('resolve','confirm'); assert(f.runtime.pending)
    f:advance(13); f:command('resolve'); assert(f.runtime.pending)
    f.info.menu_open=true; f:command('resolve','confirm'); assert(f.runtime.pending)
    f.info.menu_open=false; f:command('resolve','confirm'); eq(f.runtime.pending,nil)
end)

test('stop cancels only the owned menu and suppresses future queued actions',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    f:incoming(0x034,menu(f.npc,232,9601)); f:command('stop')
    eq(f.sent[#f.sent].fields['Option Index'],0); eq(f.sent[#f.sent].fields._unknown1,16384)
    local sent=#f.sent; f:advance(30); eq(#f.sent,sent)
    f=fixture(); f:only('echo_drops',1); f.defer=true
    f:command('start'); f:command('stop'); f:flush(); eq(#f.sent,0)
end)

test('stop after submission still accounts for receipt, never resumes shopping',function()
    local f=fixture(); f:only('prism_powder',24); f:command('start'); f:open()
    f:command('stop'); local sent=#f.sent
    f:fulfil(); f:advance(30); eq(#f.sent,sent); eq(f:amount(4164),12)
    eq(f.runtime.active,false); eq(f.runtime.pending,nil)
end)

test('foreign purchases or injected addon interactions stop without blocking manual control',function()
    for _,injected in ipairs({false,true}) do
        local f=fixture(); f:only('echo_drops',1); f:command('start')
        eq(f:event('outgoing chunk',0x083,header(0x083,string.rep('\0',12)),nil,injected,false),nil)
        eq(f.runtime.active,false); eq(#f.sent,1)
    end
end)

test('range, identity, zoning and login boundaries prevent further purchases',function()
    local changes={
        function(f) f.npc.distance=49 end,
        function(f) f.npc.id=f.npc.id+1 end,
        function(f) f.info.zone=236 end,
        function(f) f.info.zoning=true end,
        function(f) f.player.name='Achoo' end,
        function(f) f.player.status=1 end,
        function(f) f.info.logged_in=false end,
    }
    for _,change in ipairs(changes) do
        local f=fixture(); f:only('echo_drops',1); f:command('start')
        change(f); f:advance(1); eq(f.runtime.active,false); eq(#f.sent,1)
    end
end)

test('unexpected, blocked, synthetic or locked menus do not authorize purchases',function()
    for _,case in ipairs({'locked','wrong_npc','wrong_zone','blocked','injected'}) do
        local f=fixture(); f:only('echo_drops',1); f:command('start')
        local npc=deepcopy(f.npc); if case=='wrong_npc' then npc.id=npc.id+1 end
        local raw=menu(npc,case=='wrong_zone' and 236 or 232,case=='locked' and 9600 or 9601)
        eq(f:incoming(0x034,raw,case=='injected',case=='blocked'),nil)
        f:advance(13); eq(#f.sent,case=='injected' and 2 or 1)
        for _,packet in ipairs(f.sent) do eq(packet.id,0x01A,'only initial interactions allowed') end
    end
end)

test('missing, malformed and conflicting shop pages stop before purchase',function()
    for _,case in ipairs({'hole','malformed','conflict'}) do
        local f=fixture(); f:only('echo_drops',1); f:command('start')
        f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
        f:incoming(0x03E,header(0x03E,le(case=='hole' and 2 or 1,2)..'\0\0'))
        if case=='hole' then f:incoming(0x03C,shop(1,{{id=4151,price=100}}))
        elseif case=='malformed' then f:incoming(0x03C,'bad')
        else
            f:incoming(0x03C,shop(0,{{id=4151,price=100}}))
            f:incoming(0x03C,shop(0,{{id=4151,price=200}}))
        end
        f:advance(13); eq(f.runtime.active,false); eq(#f.sent,2)
    end
end)

test('late changed shop list and mismatched receipt cannot resume spending',function()
    local f=fixture(); f:only('echo_drops',12); f:command('start'); f:open()
    f:incoming(0x03C,shop(0,{{id=4151,price=1}})); eq(f.runtime.active,false)
    local sent=#f.sent; f:advance(20); eq(#f.sent,sent)
    f=fixture(); f:only('echo_drops',12); f:command('start'); f:open()
    f:incoming(0x03F,receipt(f.runtime.pending.slot,1)); eq(f.runtime.active,false)
    assert(f.runtime.pending)
end)

test('synthetic receipts and acknowledgments without inventory cannot claim completion',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start'); f:open()
    local p=f.runtime.pending
    f:incoming(0x03F,receipt(p.slot,p.quantity),true)
    f:add(4151,1); f.items.gil=f.items.gil-p.cost; f:advance(13)
    assert(f.runtime.pending); eq(f.runtime.phase,'stopped')
end)

test('loaded inventory and valid quantities are mandatory',function()
    local f=fixture(); f.items.inventory.count=1; f:command('start'); eq(#f.sent,0)
    f.items.inventory.count=0; f.settings.targets.reraiser=2
    f:command('start'); eq(#f.sent,0)
    f.settings.targets.reraiser=-1; f.info.menu_open=true
    f:command('start'); eq(#f.sent,0)
end)

test('configuration commands save only this character and reject invalid targets',function()
    local f=fixture('Tackleberry')
    f:command('set','Black Curry Bun','24'); eq(f.settings.targets.black_curry_bun,24)
    assert(f.saves.Tackleberry); eq(f.saves.Dolomedes,nil)
    f:command('set','Hi Reraiser','2'); eq(f.settings.targets.hi_reraiser,-1)
    f:command('set','Echo','Drops','0'); eq(f.settings.targets.echo_drops,0)
    f:command('set','Prism Powder','-2'); eq(f.settings.targets.prism_powder,-1)
    f:command('set','Prism Powder','1.2'); eq(f.settings.targets.prism_powder,-1)
    f:command('reset','Black Curry Bun'); eq(f.settings.targets.black_curry_bun,-1)
    f:command('reserve','12345'); eq(f.settings.gil_reserve,12345)
    f:command('plan'); eq(#f.sent,0)
end)

test('consumption during a run never expands the initial purchase budget',function()
    local f=fixture(); f:only('prism_powder',24); f:add(4164,12)
    f:command('start'); f.items.inventory[1].count=6; f:open(); f:fulfil(); f:run()
    eq(f:amount(4164),18); eq(f.runtime.phase,'incomplete')
    eq(f.runtime.rows[4].bought,12)
end)

test('binary parser rejects overflow, duplicate identity, zero price and bad lengths',function()
    eq(Protocol.shop(shop(256,{{id=4151,price=100}})),nil)
    eq(Protocol.shop(shop(0,{{id=4151,price=0}})),nil)
    eq(Protocol.shop(shop(0,{{id=4151,price=1},{id=4151,price=2}})),nil)
    eq(Protocol.shop(shop(0,{{id=4151,price=100}})..'\0'),nil)
    eq(Protocol.receipt('bad'),nil)
end)

test('modified vendor responses and blocked queued packets cannot advance a run',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    local raw=menu(f.npc,232,9601)
    f:event('incoming chunk',0x034,raw,menu(f.npc,232,9600),false,false)
    eq(f.runtime.active,false); eq(#f.sent,1)
    f=fixture(); f:only('echo_drops',1); f.defer=true; f:command('start')
    f:flush(true); eq(#f.sent,0); eq(f.runtime.active,false)
end)

test('a queued purchase rechecks stock, funds, capacity and idle status before transmission',function()
    local changes={
        function(f) f:add(4151,12) end,
        function(f) f.items.gil=0 end,
        function(f) f.items.inventory.max=1; f:add(9999,1) end,
        function(f) f.player.status=1 end,
    }
    for _,change in ipairs(changes) do
        local f=fixture(); f:only('echo_drops',12); f:command('start')
        f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
        f:incoming(0x03E,header(0x03E,le(1,2)..'\0\0'))
        f:incoming(0x03C,shop(0,{{id=4151,price=100}}))
        f:advance(1.6); f.defer=true; f:advance(0.1)
        eq(#f.queued,1); change(f); f:flush()
        eq(#f.sent,2,'changed purchase must not be transmitted')
        eq(f.runtime.pending,nil,'unsent purchase is not uncertain')
    end
end)

test('a 26-item shop purchases from the last page using its actual offset',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
    local first,last={},{}
    for i=1,19 do first[#first+1]={id=30000+i,price=100} end
    for i=20,25 do last[#last+1]={id=30000+i,price=100} end
    last[#last+1]={id=4151,price=700}
    f:incoming(0x03E,header(0x03E,le(26,2)..'\0\0'))
    f:incoming(0x03C,shop(0,first)); f:advance(3)
    eq(f.runtime.phase,'shop'); eq(#f.sent,2)
    f:incoming(0x03C,shop(19,last)); f:advance(1.6); f:advance(0.1)
    eq(f.sent[3].fields['Shop Slot'],25); eq(f.runtime.pending.cost,700)
end)

test('complete announced list is required even if the wanted item arrived first',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
    f:incoming(0x03E,header(0x03E,le(3,2)..'\0\0'))
    f:incoming(0x03C,shop(0,{{id=4151,price=700}}))
    f:incoming(0x03C,shop(2,{{id=4155,price=3000}}))
    f:advance(3); eq(f.runtime.phase,'shop'); eq(#f.sent,2)
    f:incoming(0x03C,shop(1,{{id=4154,price=1000}}))
    f:advance(1.6); f:advance(0.1); eq(f.sent[3].fields['Shop Slot'],0)
end)

test('missing tail or announcement times out with exact stage and no purchase retry',function()
    for _,announced in ipairs({true,false}) do
        local f=fixture(); f:only('echo_drops',1); f:command('start')
        f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
        if announced then f:incoming(0x03E,header(0x03E,le(2,2)..'\0\0')) end
        f:incoming(0x03C,shop(0,{{id=4151,price=700}}))
        f:advance(13); eq(#f.sent,2); eq(f.runtime.active,false)
        assert(f:has_message('waiting for shop data'))
        assert(f:has_message(announced and '1/2 shop entries' or '1/? shop entries'))
        f:command('status'); assert(f:has_message('Last stop (shop)'))
    end
end)

test('zero-item shops finish with shortages; count uses both bytes and validates bounds',function()
    eq(Protocol.shop_open(header(0x03E,le(256,2)..'\0\0')).count,256)
    eq(Protocol.shop_open(header(0x03E,le(260,2)..'\0\0')),nil)
    eq(Protocol.shop_open('short'),nil)
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
    f:incoming(0x03E,header(0x03E,'\0\0\0\0')); f:advance(1.6); f:run()
    eq(f.runtime.phase,'incomplete'); eq(#f.sent,2)
end)

test('conflicting counts and pages beyond the announced list stop spending',function()
    for _,case in ipairs({'changed_count','excess_rows','overlap'}) do
        local f=fixture(); f:only('echo_drops',1); f:command('start')
        f:incoming(0x034,menu(f.npc,232,9601)); f:advance(0.7)
        f:incoming(0x03E,header(0x03E,le(2,2)..'\0\0'))
        f:incoming(0x03E,header(0x03E,le(2,2)..'\0\0'))
        if case=='changed_count' then f:incoming(0x03E,header(0x03E,le(1,2)..'\0\0'))
        elseif case=='excess_rows' then f:incoming(0x03C,shop(2,{{id=4151,price=100}}))
        else
            f:incoming(0x03C,shop(0,{{id=4151,price=100},{id=4154,price=100}}))
            f:incoming(0x03C,shop(1,{{id=4155,price=100}}))
        end
        f:advance(2); eq(f.runtime.active,false); eq(#f.sent,2)
    end
end)

test('unanswered initial interaction retries within a three-attempt limit',function()
    local f=fixture(); f:only('echo_drops',1); f:command('start'); f:advance(13)
    eq(f.runtime.active,true); eq(#f.sent,2); eq(f.sent[2].id,0x01A)
    f:open(); f:fulfil(); f:run(); eq(f.runtime.phase,'complete')
    f=fixture(); f:only('echo_drops',1); f:command('start')
    f:advance(13); f:advance(13); f:advance(13); f:advance(60)
    eq(#f.sent,3); eq(f.runtime.active,false)
    assert(f:has_message('waiting for NPC menu after 3 attempt(s)'))
end)

test('opening retry yields to menus, stop, and a late matching response',function()
    for _,case in ipairs({'menu','event','stop'}) do
        local f=fixture(); f:only('echo_drops',1); f:command('start')
        if case=='menu' then f.info.menu_open=true
        elseif case=='event' then f.player.status=4
        else f:command('stop') end
        f:advance(13); eq(#f.sent,1); eq(f.runtime.active,false)
    end
    local f=fixture(); f:only('echo_drops',1); f:command('start')
    f.defer=true; f:advance(13); eq(#f.queued,1)
    f:incoming(0x034,menu(f.npc,232,9601)); f:flush()
    eq(#f.sent,1,'late reply must suppress obsolete queued retry')
    eq(f.runtime.phase,'select'); eq(f.runtime.active,true)
end)

test('day 5 buys exactly 20 extra stacks for every profile regardless of existing stock',function()
    for _,name in ipairs({'Dolomedes','Tackleberry','Kickpuncher','Barneystinson','Smalls','Achoo'}) do
        for _,have in ipairs({0,5,12,72}) do
            local f=fixture(name); f:add(6343,have)
            f.settings.targets.grape_daifuku=24
            f:command('day','5'); f:run()
            eq(f.runtime.phase,'complete'); eq(f:amount(6343),have+240)
            eq(f.runtime.rows[1].bought,240); eq(#f.sent,22,'two opening packets plus twenty purchases')
            for _,packet in ipairs(f.sent) do
                if packet.id==0x05B then eq(packet.fields['Option Index'],4,'food shop only') end
                if packet.id==0x083 then
                    eq(f.shop[packet.fields['Shop Slot']+1].id,6343,'only Grape Daifuku')
                    eq(packet.fields.Count,12,'twelve items per stack')
                end
            end
            eq(f.settings.targets.grape_daifuku,24); eq(next(f.saves),nil,'day never saves a target')
            f:command('status'); assert(f:has_message('bought 240/240 Grape Daifuku'))
            f:command('start'); f:run()
            eq(f.runtime.phase,'complete'); eq(f.runtime.days,nil)
            eq(f:amount(6343),have+240,'normal top-up preserves extra stock')
            eq(f:amount(4151),12,'normal medicine restocking still works')
        end
    end
end)

test('each explicit day command is a new purchase, including with a disabled normal target',function()
    local f=fixture(); f:only('grape_daifuku',0)
    for repeat_count=1,2 do
        f:command('day','1'); f:run()
        eq(f:amount(6343),48*repeat_count); eq(f.runtime.phase,'complete')
    end
    eq(f.settings.targets.grape_daifuku,0); eq(next(f.saves),nil)
    local sent=#f.sent; f:command('start'); eq(#f.sent,sent); eq(f.runtime.days,nil)
end)

test('day rejects missing, fractional, negative, oversized and extra arguments without interaction',function()
    local invalid={{'day'},{'day',''},{'day','0'},{'day','-1'},{'day','1.5'},
        {'day','nan'},{'day','inf'},{'day','1e999'},{'day','1000'},{'day','five'},{'day','5','extra'}}
    for _,args in ipairs(invalid) do
        local f=fixture(); f:command(unpack(args))
        eq(#f.sent,0); eq(f.runtime.active,false); eq(next(f.saves),nil)
        assert(f:has_message('Use day <1-999 whole days>'))
    end
end)

test('day respects gil reserve and reports the unpurchased amount',function()
    local f=fixture(); f.items.gil=2500; f.settings.gil_reserve=1000
    f:command('day','5'); f:open({{id=6343,price=100}}); f:run()
    eq(f:amount(6343),15); eq(f.items.gil,1000); eq(f.runtime.phase,'incomplete')
    eq(f.runtime.rows[1].remaining,225); assert(f:has_message('insufficient gil after reserve'))
    assert(f:has_message('Bought 15/240 Grape Daifuku.'))
end)

test('day uses partial stack room and stops at capacity without moving other bags',function()
    local f=fixture(); f.items.inventory.max=2; f:add(9999,1); f:add(6343,5)
    f.items.sack={[1]={id=6343,count=12}}
    f:command('day','5'); f:run()
    eq(f:amount(6343),12); eq(f.runtime.rows[1].bought,7); eq(f.runtime.rows[1].remaining,233)
    eq(f.items.sack[1].count,12); eq(f.runtime.phase,'incomplete'); assert(f:has_message('Inventory full'))
    f=fixture(); f:command('day','999'); f:run()
    eq(f:amount(6343),960); eq(f.runtime.rows[1].bought,960); eq(f.runtime.phase,'incomplete')
    eq(f.runtime.rows[1].remaining,47952-960,'large orders remain bounded by inventory space')
end)

test('day missing stock and normal start preconditions cannot spend',function()
    local f=fixture(); f.omit={[6343]=true}; f:command('day','1'); f:run()
    eq(#f.sent,2); eq(f.runtime.rows[1].bought,0); eq(f.runtime.phase,'incomplete')
    assert(f:has_message('not offered'))
    for _,change in ipairs({
        function(g) g.npc.distance=49 end,
        function(g) g.info.zone=1 end,
        function(g) g.info.menu_open=true end,
        function(g) g.player.status=1 end,
        function(g) g.items.inventory.count=1 end,
    }) do
        f=fixture(); change(f); f:command('day','1'); eq(#f.sent,0)
    end
end)

test('day cannot replace active or unresolved work and stopping never repeats a purchase',function()
    for _,interruption in ipairs({'stop','timeout'}) do
        local f=fixture(); f:command('day','1'); f:open()
        local row=f.runtime.rows[1]; local sent=#f.sent
        f:command('day','5'); eq(f.runtime.rows[1],row); eq(row.extra,48); eq(#f.sent,sent)
        if interruption=='stop' then f:command('stop') else f:advance(13) end
        f:command('day','5'); f:command('start'); f:advance(30)
        eq(#f.sent,sent); assert(f.runtime.pending)
        f:fulfil(); f:advance(30)
        eq(#f.sent,sent); eq(f:amount(6343),12); eq(f.runtime.active,false); eq(f.runtime.pending,nil)
        f:command('status'); assert(f:has_message('bought 12/48 Grape Daifuku; 36 still to buy'))
    end
    local f=fixture(); f:command('start'); local rows=f.runtime.rows
    f:command('day','5'); eq(f.runtime.rows,rows); eq(f.runtime.days,nil)
    f=fixture(); f.defer=true; f:command('day','5'); f:command('stop'); f:flush(); eq(#f.sent,0)
end)

test('inventory changes during a day order never change its explicit purchase quantity',function()
    for _,change in ipairs({-6,24}) do
        local f=fixture(); f:add(6343,12); f:command('day','1')
        if change<0 then f.items.inventory[1].count=6 else f:add(6343,change) end
        f:run(); eq(f.runtime.phase,'complete'); eq(f.runtime.rows[1].bought,48)
        eq(f:amount(6343),12+change+48); eq(#f.sent,6)
    end
end)

print(('Supplies: %d behavioral scenarios passed (simulated client/server).'):format(passed))
