-- SPDX-License-Identifier: MIT
-- Designed and directed by Don Lawrence; developed using OpenAI Codex.
local Model = require('lib/model')
local Protocol = require('lib/protocol')
local Runtime = {}
Runtime.__index = Runtime

local ZONES = {[232]=true, [236]=true, [240]=true}
local NPC_NAME = 'Curio Vendor Moogle'
local MENU_ID = 9601
local RANGE_SQUARED = 36
local TIMEOUT = 12
local OPEN_ATTEMPTS = 3
local SETTLE = 1.5
local STEP_DELAY = 0.6

function Runtime.new(api, settings, catalog, profiles)
    return setmetatable({api=api, settings=settings, catalog=catalog,
        profiles=profiles, active=false, phase='idle', generation=0, spent=0}, Runtime)
end

function Runtime:say(text)
    self.api.chat(text)
end

function Runtime:context()
    local player, info = self.api.player(), self.api.info()
    return player and info and info.logged_in and not info.zoning
        and player.name == self.owner and info.zone == self.zone
end

function Runtime:near_vendor()
    local npc = self.npc and self.api.mob(self.npc.index)
    return npc and npc.id == self.npc.id and npc.name == NPC_NAME
        and npc.is_npc and npc.valid_target and type(npc.distance) == 'number'
        and npc.distance <= RANGE_SQUARED
end

function Runtime:send(id, fields, cancel)
    local generation = self.generation
    local pending = self.pending
    local open_attempt = self.open_attempt
    local function allowed()
        if self.generation ~= generation or not self:context() then return false end
        if cancel then return true end
        if not self.active or not self:near_vendor() then return false end
        local player = self.api.player()
        if player.status ~= 0 and player.status ~= 4 then return false end
        if id == 0x01A then
            return self.phase == 'opening' and self.open_attempt == open_attempt
                and player.status == 0 and not self.api.info().menu_open
        end
        if id == 0x083 then
            local items = self.api.items()
            return pending and self.pending == pending and player.status == 0
                and not self.api.info().menu_open and Model.inventory_ready(items)
                and Model.count(items.inventory, pending.row.item.id) == pending.before
                and Model.capacity(items.inventory, pending.row.item) >= pending.quantity
                and items.gil-self.settings.gil_reserve >= pending.cost
        end
        return true
    end
    local function rejected()
        if id == 0x083 and self.pending == pending then self.pending = nil end
        -- A late valid reply can make a queued opening retry unnecessary.
        if id == 0x01A and self.generation == generation
                and (self.phase ~= 'opening' or self.open_attempt ~= open_attempt) then return end
        if self.generation == generation then
            self:stop('Unsent action cancelled because its packet or preconditions changed.', false)
        end
    end
    local ok, err = pcall(self.api.send, id, fields, allowed, rejected)
    if not ok then self:stop('Packet submission failed: ' .. tostring(err), false) end
    return ok
end

function Runtime:dialog(option, cancel)
    local menu = self.menu
    if not menu then return false end
    return self:send(0x05B, {
        ['Target']=menu.npc, ['Target Index']=menu.index,
        ['Zone']=menu.zone, ['Menu ID']=menu.menu,
        ['Option Index']=option, ['_unknown1']=cancel and 16384 or 0,
        ['Automated Message']=false,
    }, cancel)
end

function Runtime:stop(reason, cancel)
    local was_active = self.active
    if was_active then self.last_reason, self.stopped_phase = reason, self.phase end
    self.active = false
    self.generation = self.generation + 1
    self.phase = 'stopped'
    if cancel ~= false and self.menu and self:context() then self:dialog(0, true) end
    self.menu = nil
    if reason and (was_active or self.pending) then
        self:say(reason .. (self.pending
            and ' Last purchase is still being reconciled; it will not be repeated.' or ''))
    end
end

function Runtime:report()
    local player = self.api.player()
    local items = self.api.items()
    if not player or not Model.inventory_ready(items) then
        self:say('Inventory is not ready. Wait for login/inventory loading.')
        return
    end
    local rows, err = Model.plan(self.catalog, self.profiles, player.name,
        self.settings.targets, items)
    if not rows then self:say(err); return end
    self:say(player.name .. ': ' .. self.phase .. '; main Inventory targets.')
    if self.last_reason then self:say('Last stop (' .. self.stopped_phase .. '): ' .. self.last_reason) end
    if self.days and self.owner == player.name then
        local row = self.rows[1]
        self:say(('Day order (%d days): bought %d/%d %s; %d still to buy.'):format(
            self.days, row.bought, row.extra, row.item.name, row.remaining))
    end
    for _, row in ipairs(rows) do
        if row.target > 0 then
            local detail = row.remaining == 0 and 'ready' or ('need ' .. row.remaining)
            local other = row.item.rare and Model.other_bag(items, row.item.id)
            if other and row.remaining > 0 then detail = 'move existing Rare item from ' .. other end
            self:say(('%s: %d/%d (%s)'):format(row.item.name, row.have, row.target, detail))
        end
    end
    if self.pending then self:say('Unresolved purchase: ' .. self.pending.row.item.name) end
end

function Runtime:start(days)
    if self.active then self:say('Already running. Use stop to end this run.'); return end
    if self.pending then self:say('Cannot start with an unresolved purchase. Use status.'); return end
    if days ~= nil and not Model.integer(days, 1, 999) then
        self:say('Use day <1-999 whole days>.'); return
    end
    local player, info, items = self.api.player(), self.api.info(), self.api.items()
    if not player or not info or not info.logged_in or info.zoning
            or player.status ~= 0 or info.menu_open then
        self:say('Start while idle, with menus closed and inventory loaded.'); return
    end
    if not Model.inventory_ready(items) then self:say('Inventory is not ready.'); return end
    if not Model.integer(self.settings.gil_reserve, 0, 999999999) then
        self:say('Invalid gil_reserve setting.'); return
    end
    local rows, err
    if days then
        local item = Model.find(self.catalog, 'grape_daifuku')
        if not item then self:say('Grape Daifuku is missing from the catalog.'); return end
        local quantity = days * 4 * item.stack
        local have = Model.count(items.inventory, item.id)
        -- One explicit purchase budget, independent of saved stock targets.
        rows = {{item=item, target=have+quantity, have=have,
            remaining=quantity, bought=0, extra=quantity}}
    else
        rows, err = Model.plan(self.catalog, self.profiles, player.name,
            self.settings.targets, items)
    end
    if not rows then self:say(err); return end
    local deficit = 0
    for _, row in ipairs(rows) do deficit = deficit + row.remaining end
    if deficit == 0 then
        self.days = nil
        self.phase='complete'; self:say('Already prepared: all targets met.'); return
    end
    if not ZONES[info.zone] then
        self:say('Use a Curio Vendor Moogle in Port San d\'Oria, Port Bastok or Port Windurst.'); return
    end
    local nearest
    for _, mob in pairs(self.api.mobs() or {}) do
        if mob.name == NPC_NAME and mob.is_npc and mob.valid_target
                and type(mob.distance) == 'number' and mob.distance <= RANGE_SQUARED
                and (not nearest or mob.distance < nearest.distance) then nearest = mob end
    end
    if not nearest then self:say('Stand within 6 yalms of a Curio Vendor Moogle.'); return end
    self.generation = self.generation + 1
    self.owner, self.zone, self.npc = player.name, info.zone, {id=nearest.id, index=nearest.index}
    self.rows, self.spent, self.category_index = rows, 0, 0
    self.days = days
    self.last_reason, self.stopped_phase = nil, nil
    self.active, self.phase, self.menu = true, 'between', nil
    self.due = self.api.now()
    if days then
        self:say(('%s: buying %d extra stacks of Grape Daifuku (%d items, %d days).'):format(
            player.name, days*4, deficit, days))
    else
        self:say(player.name .. ': preparing supplies (' .. deficit .. ' items missing).')
    end
    self:tick()
end

function Runtime:finish()
    local items, missing = self.api.items(), 0
    if not Model.inventory_ready(items) then self:stop('Inventory became unavailable.'); return end
    for _, row in ipairs(self.rows) do
        local short = row.extra and row.remaining
            or math.max(0, row.target - Model.count(items.inventory, row.item.id))
        missing = missing + short
        if short > 0 then
            self:say(('%s: still need %d (%s).'):format(row.item.name, short,
                row.reason or 'inventory changed during this run'))
        end
    end
    self.active, self.phase = false, missing == 0 and 'complete' or 'incomplete'
    self.generation = self.generation + 1
    local result = missing == 0 and 'Always be prepared! All targets met.' or 'Finished with shortages.'
    if self.days then
        local row = self.rows[1]
        result = ('Day order %s Bought %d/%d %s.'):format(
            missing == 0 and 'complete.' or 'finished with shortages.', row.bought, row.extra, row.item.name)
    end
    self:say(('%s Confirmed spending: %d gil.'):format(result, self.spent))
end

function Runtime:open_vendor()
    self.open_attempt = self.open_attempt + 1
    self.phase, self.deadline = 'opening', self.api.now() + TIMEOUT
    self:send(0x01A, {['Target']=self.npc.id, ['Target Index']=self.npc.index,
        ['Category']=0})
end

function Runtime:next_category()
    local categories = {1, 4}
    repeat
        self.category_index = self.category_index + 1
        self.category = categories[self.category_index]
        if not self.category then self:finish(); return end
        local needed = false
        for _, row in ipairs(self.rows) do
            if row.item.category == self.category and row.remaining > 0 then needed=true end
        end
        if needed then break end
    until false
    self.pages, self.offers, self.shop_open, self.last_page = {}, {}, false, nil
    self.menu, self.shop_count, self.open_attempt = nil, nil, 0
    self:open_vendor()
end

function Runtime:freeze_shop()
    if self.shop_count == nil then return end
    local starts, slots, offers, expected = {}, {}, {}, 0
    for start in pairs(self.pages) do starts[#starts+1]=start end
    table.sort(starts)
    for _, start in ipairs(starts) do
        if start > expected then return end -- Wait for a missing middle page until deadline.
        if start < expected then self:stop('Overlapping shop pages; no further purchases.'); return end
        local page = self.pages[start].page
        for _, offer in ipairs(page.rows) do
            if slots[offer.slot] or offers[offer.id] then
                self:stop('Conflicting shop slots; no further purchases.'); return
            end
            slots[offer.slot], offers[offer.id] = true, offer
        end
        expected = expected + #page.rows
    end
    if expected < self.shop_count then return end -- The final page may arrive later.
    if expected > self.shop_count then self:stop('Shop list exceeds its announced item count.'); return end
    self.offers, self.phase, self.due = offers, 'buying', self.api.now()
end

function Runtime:shop_progress()
    local received = 0
    for _, entry in pairs(self.pages or {}) do received = received + #entry.page.rows end
    return ('category %s, %d/%s shop entries'):format(tostring(self.category), received,
        self.shop_count == nil and '?' or tostring(self.shop_count))
end

function Runtime:buy_next()
    local items = self.api.items()
    if not Model.inventory_ready(items) then self:stop('Inventory became unavailable.'); return end
    for _, row in ipairs(self.rows) do
        local item = row.item
        if item.category == self.category and row.remaining > 0 and not row.reason then
            local count = Model.count(items.inventory, item.id)
            local needed = row.extra and row.remaining
                or math.min(row.remaining, math.max(0, row.target-count))
            local offer = self.offers[item.id]
            local other = item.rare and Model.other_bag(items, item.id)
            if needed == 0 then
                row.remaining = 0
            elseif other then
                row.reason = 'Rare item already in ' .. other .. '; move it to Inventory'
            elseif not offer then
                row.reason = 'not offered by this shop; check Rhapsodies unlocks'
            else
                local room = Model.capacity(items.inventory, item)
                local funds = math.max(0, items.gil-self.settings.gil_reserve)
                local quantity = math.min(needed, item.stack, room, math.floor(funds/offer.price))
                if quantity < 1 then
                    row.reason = room < 1 and 'Inventory full' or 'insufficient gil after reserve'
                else
                    self.pending = {row=row, quantity=quantity, before=count,
                        gil_before=items.gil, cost=offer.price*quantity,
                        slot=offer.slot, owner=self.owner, zone=self.zone,
                        deadline=self.api.now()+TIMEOUT, receipt=false}
                    self.phase = 'receipt'
                    self:send(0x083, {['Count']=quantity, ['Shop Slot']=offer.slot,
                        ['_unknown2']=0, ['_unknown3']=0, ['_unknown4']=0})
                    return
                end
            end
        end
    end
    self.phase, self.due = 'between', self.api.now()+STEP_DELAY
end

function Runtime:reconcile()
    local pending = self.pending
    if not pending or not self:context() then return end
    local items = self.api.items()
    if not Model.inventory_ready(items) then return end
    local count = Model.count(items.inventory, pending.row.item.id)
    if pending.receipt and count >= pending.before+pending.quantity
            and items.gil <= pending.gil_before-pending.cost then
        pending.row.remaining = pending.row.remaining-pending.quantity
        pending.row.bought = pending.row.bought+pending.quantity
        self.spent = self.spent+pending.cost
        self.pending = nil
        if pending.row.extra then
            self:say(('Bought %d %s; day order %d/%d, Inventory %d.'):format(pending.quantity,
                pending.row.item.name, pending.row.bought, pending.row.extra, count))
        else
            self:say(('Bought %d %s; Inventory %d/%d.'):format(pending.quantity,
                pending.row.item.name, count, pending.row.target))
        end
        if self.active then self.phase, self.due = 'buying', self.api.now()+STEP_DELAY end
    elseif self.active and self.api.now() >= pending.deadline then
        self:stop('Purchase confirmation timed out. Check inventory and gil before resolving.', false)
    end
end

function Runtime:tick()
    self:reconcile()
    if not self.active then return end
    if not self:context() then self:stop('Character or zone changed.', false); return end
    if not self:near_vendor() then self:stop('Curio Vendor Moogle is out of range.'); return end
    local player = self.api.player()
    if player.status ~= 0 and player.status ~= 4 then self:stop('Character is no longer idle.'); return end
    local now = self.api.now()
    if self.phase == 'opening' and now >= self.deadline then
        if self.open_attempt < OPEN_ATTEMPTS and player.status == 0
                and not self.api.info().menu_open and not self.pending then
            self:say(('No Curio menu yet; retrying interaction (%d/%d). No purchase submitted for this shop.'):format(
                self.open_attempt+1, OPEN_ATTEMPTS))
            self:open_vendor()
        else
            self:stop(('Vendor response timed out waiting for NPC menu after %d attempt(s) '
                .. '(NPC %d/index %d, zone %d). Close menus before restarting.'):format(
                self.open_attempt, self.npc.id, self.npc.index, self.zone))
        end
        return
    elseif self.phase == 'shop' and now >= self.deadline then
        self:stop('Vendor response timed out waiting for shop data (' .. self:shop_progress()
            .. '). No purchase was retried.'); return
    end
    if self.phase == 'select' and now >= self.due then
        self.phase, self.deadline = 'shop', now+TIMEOUT
        self:dialog(self.category, false)
        self.menu = nil -- final option ends this event; do not cancel a completed event
    elseif self.phase == 'shop' and self.shop_open and self.last_page
            and now-self.last_page >= SETTLE then
        self:freeze_shop()
    elseif (self.phase == 'buying' or self.phase == 'between') and now >= self.due then
        if player.status == 4 then
            self.idle_deadline = self.idle_deadline or (now+TIMEOUT)
            if now >= self.idle_deadline then self:stop('Waiting for the NPC event to close timed out.'); end
            return
        end
        self.idle_deadline = nil
        if self.phase == 'between' then self:next_category() else self:buy_next() end
    end
end

function Runtime:incoming(id, raw, injected, blocked)
    if injected then return end
    if id == 0x03F and self.pending and self:context() and not blocked then
        local receipt = Protocol.receipt(raw)
        if receipt and receipt.slot == self.pending.slot then
            if receipt.count == self.pending.quantity then
                self.pending.receipt = true
            else
                self:stop('Unexpected purchase quantity; inspect Inventory.', false)
            end
        end
    end
    if not self.active then return end
    if not self:context() then self:stop('Character or zone changed.', false); return end
    if id == 0x032 or id == 0x034 then
        local menu = Protocol.menu(id, raw)
        if not menu or menu.npc ~= self.npc.id or menu.index ~= self.npc.index
                or menu.zone ~= self.zone or menu.menu ~= MENU_ID then
            self:stop('Unexpected NPC menu; returning control to you.', false)
            return -- allow the native menu, including the locked-shop explanation
        end
        if blocked then self:stop('Another addon owns this NPC menu.', false); return end
        if self.phase ~= 'opening' then self:stop('Unexpected repeated menu.', false); return end
        self.menu, self.phase, self.due = menu, 'select', self.api.now()+STEP_DELAY
        return true
    elseif id == 0x03C or id == 0x03E then
        if self.phase ~= 'shop' and self.phase ~= 'buying' and self.phase ~= 'receipt' then
            self:stop('Unexpected shop session; returning control to you.', false); return
        end
        if blocked then self:stop('Another addon blocked the shop.', false); return end
        if id == 0x03E then
            local announced, err = Protocol.shop_open(raw)
            if not announced then self:stop(err, false); return end
            if self.shop_count ~= nil and self.shop_count ~= announced.count then
                self:stop('Shop item count changed during the session.', false); return
            end
            self.shop_open, self.shop_count = true, announced.count
            if announced.count == 0 then self.last_page = self.api.now() end
        else
            local page, err = Protocol.shop(raw)
            if not page then self:stop(err, false); return end
            local previous = self.pages[page.start]
            if previous and previous.payload == raw:sub(5) then return true end
            if self.shop_count ~= nil and page.start+#page.rows > self.shop_count then
                self:stop('Shop page exceeds its announced item count.', false); return
            end
            if previous or self.phase ~= 'shop' then
                self:stop('Shop changed after selection; no further purchases.', false); return
            end
            self.pages[page.start] = {page=page, payload=raw:sub(5)}
            self.last_page = self.api.now()
        end
        return true -- keep the native shop from capturing input during this run
    end
end

function Runtime:foreign_outgoing(id)
    if self.active and (id == 0x01A or id == 0x05B or id == 0x083
            or id == 0x084 or id == 0x085 or id == 0x036 or id == 0x029) then
        -- Let the operator/other addon take control; do not cancel their event.
        self:stop('Another interaction or inventory action took control.', false)
    end
end

function Runtime:resolve(confirmation)
    if self.active then self:say('Stop the run before resolving a purchase.'); return end
    if not self.pending then self:say('No unresolved purchase.'); return end
    if confirmation ~= 'confirm' or not self:context()
            or self.api.now() < self.pending.deadline then
        self:say('After the timeout, verify Inventory/gil and close menus, then use resolve confirm on this character in this zone.')
        return
    end
    local player, info = self.api.player(), self.api.info()
    if player.status ~= 0 or info.menu_open or not Model.inventory_ready(self.api.items()) then
        self:say('Close menus and wait for Inventory before resolving.'); return
    end
    self.pending = nil
    self:say('Operator verified the outcome. The next start will recount Inventory.')
end

return Runtime
