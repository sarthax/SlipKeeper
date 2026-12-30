-- Slip contents, what may be stored or retrieved, and the Porter Moogle conversation. Nothing here
-- touches the game directly: the `game` table from slipkeeper.lua does, so this can be tested.
-- The order of trade and event packets follows Porter by Thorny (MIT, see LICENSE-Porter).
local slips = require('slips');

local core = {};

core.BAG_NAMES = { [0] = 'Inventory', [1] = 'Mog Safe', [2] = 'Storage', [4] = 'Mog Locker', [5] = 'Satchel',
    [6] = 'Sack', [7] = 'Case', [8] = 'Wardrobe', [9] = 'Mog Safe 2', [10] = 'Wardrobe 2', [11] = 'Wardrobe 3',
    [12] = 'Wardrobe 4', [13] = 'Wardrobe 5', [14] = 'Wardrobe 6', [15] = 'Wardrobe 7', [16] = 'Wardrobe 8' };

core.RANGE = 6;       -- yalms
core.PER_TRADE = 7;   -- items with one slip; the server keeps no more
core.TIMEOUT = 8;     -- seconds to wait for an answer
core.PAUSE = 1.5;     -- seconds between trades
core.CLOSE_EVERY = 2;
core.CLOSE_TRIES = 4;
core.MOVE_PAUSE = 0.6;   -- seconds between moves
core.MOVE_TIMEOUT = 5;
core.MOG_HOUSE_BAGS = { [1] = true, [2] = true, [4] = true, [9] = true };
core.BAG_ORDER = { 0, 5, 6, 7, 1, 9, 2, 4, 8, 10, 11, 12, 13, 14, 15, 16 };
function core.is_wardrobe(c) return c == 8 or c >= 10; end

-- zone = { store menu, retrieve menu }
core.MENUS = {
    [26] = { 620, 621 }, [50] = { 958, 959 }, [53] = { 329, 330 }, [80] = { 660, 661 }, [87] = { 602, 603 },
    [94] = { 524, 525 }, [231] = { 873, 874 }, [235] = { 546, 547 }, [240] = { 869, 870 },
    [245] = { 10105, 10106 }, [247] = { 137, 138 }, [248] = { 1138, 1139 }, [249] = { 337, 338 },
    [250] = { 308, 309 }, [252] = { 245, 246 }, [256] = { 42, 43 }, [279] = { 12, 13 }, [280] = { 801, 802 },
    [298] = { 12, 13 },
};

local by_item, by_slip = {}, {};
for _, slip in ipairs(slips) do
    by_slip[slip.id] = slip;
    for bitpos, id in ipairs(slip.items) do
        if (id ~= 0 and not by_item[id]) then by_item[id] = { slip = slip, bit = bitpos }; end
    end
end
core.slips = slips;
function core.is_slip(id) return by_slip[id] ~= nil; end

-- The slip that takes an item and its position there.
function core.slip_of(id)
    local entry = by_item[id];
    if (entry) then return entry.slip, entry.bit; end
end

local function bit_set(bytes, pos, offset)
    local byte = bytes:byte(offset + math.floor((pos - 1) / 8) + 1) or 0;
    return math.floor(byte / 2 ^ ((pos - 1) % 8)) % 2 == 1;
end

-- { [item id] = true } for the items set in a bit field that starts `offset` bytes into `bytes`.
function core.read_bits(slip, bytes, offset)
    local out = {};
    for pos, id in ipairs(slip.items) do
        if (id ~= 0 and bit_set(bytes, pos, offset or 0)) then out[id] = true; end
    end
    return out;
end

-- Where each slip is. bags = { [container] = { { index, id, count, flags, extra, augmented, equipped } } }
function core.held_slips(bags)
    local out = {};
    for container = 0, 16 do
        for _, item in ipairs(bags[container] or {}) do
            if (by_slip[item.id] and (not out[item.id] or container == 0)) then
                out[item.id] = { container = container, item = item };
            end
        end
    end
    return out;
end

-- What is on every slip you hold: the client's copy, corrected by what has been seen since you
-- zoned in (`known[slip id][item id]` = true or false), because the server does not send changes.
function core.contents(bags, known)
    local out = {};
    for slip_id, held in pairs(core.held_slips(bags)) do
        local set = core.read_bits(by_slip[slip_id], held.item.extra or '', 0);
        for id, there in pairs((known or {})[slip_id] or {}) do set[id] = there or nil; end
        out[slip_id] = set;
    end
    return out;
end

-- The containers holding an item, and whether it is in the inventory.
function core.whereis(bags, id)
    local names, inventory = {}, false;
    for container = 0, 16 do
        for _, item in ipairs(bags[container] or {}) do
            if (item.id == id) then
                names[#names + 1] = core.BAG_NAMES[container];
                inventory = inventory or container == 0;
                break;
            end
        end
    end
    return names, inventory;
end

local function size_of(bags, c)
    if (bags.sizes) then return bags.sizes[c] or 0; end
    return bags.capacity or 80;
end

local function free_slots(bags, c)
    c = c or 0;
    return size_of(bags, c) - #(bags[c] or {});
end
core.free_slots = free_slots;

-- The bags that can be reached from here.
function core.access(mog_house)
    local out = {};
    for c in pairs(core.BAG_NAMES) do
        if (mog_house or not core.MOG_HOUSE_BAGS[c]) then out[c] = true; end
    end
    return out;
end

-- Why storing this copy would destroy something, or nil.
function core.harm(item)
    if (item.augmented) then return 'augmented: storing would erase the augment'; end
    if (item.trial) then return 'on a Magian trial: storing would lose it'; end
end

local function unreachable(c, what)
    return ('%s is in your %s%s'):format(what, core.BAG_NAMES[c],
        core.MOG_HOUSE_BAGS[c] and '; go to your Mog House' or '');
end

-- The move that brings slip `slip` to the inventory: false if it is there, nil and why if it cannot.
local function slip_move(bags, slip, access)
    local held = core.held_slips(bags)[slip.id];
    if (not held) then return nil, ('you have no slip %02d'):format(slip.number); end
    if (held.container == 0) then return false; end
    local what = ('slip %02d'):format(slip.number);
    if (not access) then
        return nil, ('move %s from %s to inventory'):format(what, core.BAG_NAMES[held.container]);
    end
    if (not access[held.container]) then return nil, unreachable(held.container, what); end
    return { id = slip.id, from = held.container, to = 0 };
end

--[[ Whether `id` can be stored: the copy to trade, nil, its slip and the moves needed first; or nil
     and why not. Without `access` (the bags in reach) everything must already be in the inventory. ]]
function core.can_store(bags, known, id, access)
    local slip = core.slip_of(id);
    if (not slip) then return nil, 'no slip takes it'; end
    local pick;
    for _, item in ipairs(bags[0] or {}) do
        if (item.id == id) then
            -- The server removes the first copy it finds, which need not be the one traded.
            if (core.harm(item)) then return nil, core.harm(item); end
            if (item.equipped or item.flags ~= 0) then return nil, 'worn or in use'; end
            pick = pick or item;
        end
    end
    local moves = {};
    if (not pick) then
        local why = 'not in your inventory';
        for _, c in ipairs(core.BAG_ORDER) do
            for _, item in ipairs(c ~= 0 and bags[c] or {}) do
                if (item.id == id and not pick) then
                    if (core.harm(item)) then why = core.harm(item);
                    elseif (item.equipped or item.flags ~= 0) then why = 'worn or in use';
                    elseif (access and access[c]) then
                        pick = item;
                        moves[1] = { id = id, from = c, to = 0 };
                    else why = unreachable(c, 'it'); end
                end
            end
        end
        if (not pick) then return nil, why; end
    end
    local move, why = slip_move(bags, slip, access);
    if (move == nil) then return nil, why; end
    if (core.contents(bags, known)[slip.id][id]) then return nil, ('slip %02d already has one'):format(slip.number); end
    if (move) then table.insert(moves, 1, move); end
    if (#moves > free_slots(bags)) then return nil, 'your inventory is full'; end
    return pick, nil, slip, moves;
end

-- Whether `id` can be taken off its slip, in the same terms as can_store.
function core.can_get(bags, known, id, access)
    local slip = core.slip_of(id);
    if (not slip) then return nil, 'no slip takes it'; end
    local held = core.held_slips(bags)[slip.id];
    if (not held) then return nil, ('you have no slip %02d'):format(slip.number); end
    if (not core.contents(bags, known)[slip.id][id]) then return nil, 'not on the slip'; end
    local move, why = slip_move(bags, slip, access);
    if (move == nil) then return nil, why; end
    if (#core.whereis(bags, id) > 0) then return nil, 'you already have one'; end
    if (free_slots(bags) <= (move and 1 or 0)) then return nil, 'your inventory is full'; end
    return held.item, nil, slip, { move or nil };
end

-- Whether a copy of an item may be moved between two bags.
function core.can_move(bags, item, from, to, access, is_equipment)
    if (from == to) then return false, 'already there'; end
    if (not access[from]) then return false, unreachable(from, 'it'); end
    if (not access[to]) then return false, core.BAG_NAMES[to] .. ' is out of reach; go to your Mog House'; end
    if (item.equipped or item.flags ~= 0) then return false, 'worn or in use'; end
    if (core.is_wardrobe(to) and is_equipment and not is_equipment(item.id)) then
        return false, 'a wardrobe only holds equipment';
    end
    if (free_slots(bags, to) <= 0) then return false, core.BAG_NAMES[to] .. ' is full'; end
    return true;
end

--[[ The moves that gather listed items, and the slips needed to store or retrieve them, in the
     inventory. ]]
function core.plan_fetch(bags, known, ids, access)
    local moves, asked, skipped = {}, {}, {};
    local contents = core.contents(bags, known);
    local function add(id, from)
        if (not asked[id]) then
            asked[id] = true;
            moves[#moves + 1] = { id = id, from = from, to = 0 };
        end
    end
    for _, id in ipairs(ids) do
        local slip = core.slip_of(id);
        local inventory, found = false, nil;
        for _, c in ipairs(core.BAG_ORDER) do
            for _, item in ipairs(bags[c] or {}) do
                if (item.id == id) then
                    if (c == 0) then inventory = true;
                    elseif (not found and access[c] and not item.equipped and item.flags == 0) then found = c; end
                end
            end
        end
        if (not inventory and found) then add(id, found); end
        if (slip and (inventory or found or (contents[slip.id] or {})[id])) then
            local move, why = slip_move(bags, slip, access);
            if (move) then add(move.id, move.from);
            elseif (move == nil) then skipped[id] = why; end
        elseif (not inventory and not found) then
            local places = core.whereis(bags, id);
            skipped[id] = places[1] and ('it is in your ' .. places[1] .. ', out of reach') or 'you do not have it';
        end
    end
    return moves, skipped;
end

core.PRICE = 1000;  -- gil for a slip

-- The moogle's talk menu, which sells slips; nil where it does not.
function core.talk_menu(zone)
    if (zone == 279 or zone == 298 or not core.MENUS[zone]) then return nil; end
    return core.MENUS[zone][1] - 1;
end

-- The reply that buys slip `number`. The server adds the option's two halves (high * 16 + low) to
-- get the slip number.
function core.buy_option(number)
    if (number < 16) then return number; end
    return (number - 15) * 16 + 15;
end

-- Outgoing 0x01A (talk to an NPC). The server drops it unless it is exactly 28 bytes.
function core.talk_packet(npc_id, npc_index)
    local b = {};
    for i = 1, 28 do b[i] = 0; end
    b[1], b[2] = 0x1A, 14;
    for i = 0, 3 do b[5 + i] = math.floor(npc_id / 256 ^ i) % 256; end
    b[9], b[10] = npc_index % 256, math.floor(npc_index / 256);
    return b;
end

-- Outgoing 0x029 (move an item). Slot 0x52 lets the server pick one.
function core.move_packet(count, from, to, index)
    local b = {};
    for i = 1, 12 do b[i] = 0; end
    b[1], b[2] = 0x29, 6;
    b[5], b[6], b[7], b[8] = count % 256, math.floor(count / 256), 0, 0;
    b[9], b[10], b[11], b[12] = from, to, index, 0x52;
    return b;
end

local function put(b, off, value, size)
    for i = 0, size - 1 do
        b[off + i + 1] = value % 256;
        value = math.floor(value / 256);
    end
end

local function blank(size, id)
    local b = {};
    for i = 1, size do b[i] = 0; end
    b[1], b[2] = id, size / 2;
    return b;
end

-- Outgoing 0x036 (trade to NPC). The slip goes first.
function core.trade_packet(npc_id, npc_index, items)
    local b = blank(64, 0x36);
    put(b, 0x04, npc_id, 4);
    for i, item in ipairs(items) do
        put(b, 0x08 + (i - 1) * 4, 1, 4);
        put(b, 0x30 + i - 1, item.index, 1);
    end
    put(b, 0x3A, npc_index, 2);
    put(b, 0x3C, #items, 1);
    return b;
end

-- Outgoing 0x05B (event reply). `more` keeps the menu open (asking for one item).
function core.event_packet(npc_id, npc_index, zone, menu, option, flags, more)
    local b = blank(20, 0x5B);
    put(b, 0x04, npc_id, 4);
    put(b, 0x08, option, 2);
    put(b, 0x0A, flags, 2);
    put(b, 0x0C, npc_index, 2);
    put(b, 0x0E, more and 1 or 0, 1);
    put(b, 0x10, zone, 2);
    put(b, 0x12, menu, 2);
    return b;
end

local function u16(data, off)
    local a, b = data:byte(off + 1, off + 2);
    return (a or 0) + (b or 0) * 256;
end

--[[ One job at a time: store or get a set of item ids, one slip per trade.
     A job first makes its moves between bags, then its trades.
     game: clock() status() zone() bags() porter() -> index, server id, distance;
           mog_house() is_equipment(item id) send(id, bytes) say(text) name(item id) ]]
function core.new(game)
    local self = { known = {}, job = nil };

    local function learn(slip_id, id, there)
        self.known[slip_id] = self.known[slip_id] or {};
        self.known[slip_id][id] = there;
    end

    local function finish(why)
        local job = self.job;
        if (not job) then return; end
        self.job = nil;
        if (job.kind == 'buy') then
            game.say(why and ('Slip %02d not bought: %s.'):format(job.slip.number, why)
                or ('Bought slip %02d.'):format(job.slip.number));
            return;
        end
        local verb = ({ store = 'Stored', get = 'Retrieved', move = 'Moved' })[job.kind];
        game.say(('%s %d item(s)%s'):format(verb, job.done, why and ('. Stopped: ' .. why) or '.'));
    end

    function self.busy() return self.job ~= nil; end

    function self.describe()
        local job = self.job;
        if (not job) then return nil; end
        if (job.kind == 'buy') then return ('Buying slip %02d'):format(job.slip.number); end
        if (#job.moves > 0) then return ('Moving: %d to go'):format(#job.moves); end
        return ('%s: %d to go'):format(job.kind == 'store' and 'Storing' or 'Retrieving', #job.left);
    end

    local function access() return core.access(game.mog_house()); end

    local function begin(kind, left, moves)
        self.job = { kind = kind, left = left, moves = moves, done = 0, state = 'ready', at = game.clock() };
        return true;
    end

    local function idle()
        if (self.job) then game.say('Still working. Press Stop first.'); return false; end
        if (game.status() == 4) then game.say('You are busy.'); return false; end
        return true;
    end

    -- Store or get `ids`, fetching slips and items from the bags in reach first.
    function self.start(kind, ids)
        if (not idle()) then return false; end
        local bags, reach, left, moves, seen, fetching = game.bags(), access(), {}, {}, {}, {};
        local check = kind == 'store' and core.can_store or core.can_get;
        local room = free_slots(bags);
        for _, id in ipairs(ids) do
            if (not seen[id]) then
                seen[id] = true;
                local item, why, _, need = check(bags, self.known, id, reach);
                local new = {};
                for _, move in ipairs(need or {}) do
                    if (not fetching[move.id]) then new[#new + 1] = move; end
                end
                -- Fetched things, and retrieved items, each take an inventory slot.
                if (item and #new + (kind == 'get' and 1 or 0) > room) then
                    item, why = nil, 'your inventory is full';
                end
                if (item) then
                    left[#left + 1] = id;
                    room = room - #new - (kind == 'get' and 1 or 0);
                    for _, move in ipairs(new) do
                        fetching[move.id] = true;
                        moves[#moves + 1] = move;
                    end
                else
                    game.say(('Skipping %s: %s.'):format(game.name(id), why));
                end
            end
        end
        if (#left == 0) then game.say('Nothing to do.'); return false; end
        if (not core.MENUS[game.zone()]) then game.say('There is no Porter Moogle in this zone.'); return false; end
        local index, _, distance = game.porter();
        if (not index or distance > core.RANGE) then game.say('Walk up to a Porter Moogle first.'); return false; end
        if (game.status() ~= 0) then game.say('You are busy.'); return false; end
        return begin(kind, left, moves);
    end

    -- Move items between bags: { { id = , from = , to = } }.
    function self.move(moves)
        if (not idle()) then return false; end
        if (#moves == 0) then game.say('Nothing to move.'); return false; end
        return begin('move', {}, moves);
    end

    -- Bring listed items and the slips for them into the inventory.
    function self.fetch(ids)
        if (not idle()) then return false; end
        local moves, skipped = core.plan_fetch(game.bags(), self.known, ids, access());
        for _, id in ipairs(ids) do
            if (skipped[id]) then game.say(('Cannot fetch for %s: %s.'):format(game.name(id), skipped[id])); end
        end
        return self.move(moves);
    end

    -- Buy a slip you do not have from the moogle.
    function self.buy(slip_id)
        if (not idle()) then return false; end
        local slip;
        for _, s in ipairs(slips) do
            if (s.id == slip_id) then slip = s; end
        end
        local bags, zone = game.bags(), game.zone();
        if (not slip) then return false; end
        if (core.held_slips(bags)[slip.id]) then game.say('You already have that slip.'); return false; end
        if (free_slots(bags) <= 0) then game.say('Your inventory is full.'); return false; end
        if (not core.talk_menu(zone)) then game.say('No slips are sold in this zone.'); return false; end
        local index, npc, distance = game.porter();
        if (not index or distance > core.RANGE) then game.say('Walk up to a Porter Moogle first.'); return false; end
        if (game.status() ~= 0) then game.say('You are busy.'); return false; end
        self.job = { kind = 'buy', slip = slip, left = {}, moves = {}, done = 0, state = 'talking',
            zone = zone, npc = npc, npc_index = index, at = game.clock() };
        game.say(('Buying slip %02d for %d gil.'):format(slip.number, core.PRICE));
        game.send(0x1A, core.talk_packet(npc, index));
        return true;
    end

    -- Stop after closing whatever is open.
    function self.stop()
        local job = self.job;
        if (not job) then return; end
        if (job.state == 'ready' or job.state == 'moving' or job.state == 'trading' or job.state == 'talking') then finish('you pressed Stop');
        else job.stopping = true; end
    end

    function self.zoned()
        self.known = {};
        finish('you changed zone');
    end

    local function drop(job, id)
        for i, v in ipairs(job.left) do
            if (v == id) then table.remove(job.left, i); return; end
        end
    end

    local function count(list, id)
        local n = 0;
        for _, item in ipairs(list or {}) do
            if (item.id == id) then n = n + 1; end
        end
        return n;
    end

    local function move_next(job)
        local move = job.moves[1];
        local bags, reach = game.bags(), access();
        local pick, why = nil, 'it is no longer there';
        for _, item in ipairs(bags[move.from] or {}) do
            if (item.id == move.id and not pick) then
                -- A copy fetched to be stored must be one that storing cannot harm.
                if (job.kind == 'store' and core.harm(item)) then
                    why = core.harm(item);
                else
                    local ok, reason = core.can_move(bags, item, move.from, move.to, reach, game.is_equipment);
                    if (ok) then pick = item; else why = reason; end
                end
            end
        end
        if (not pick) then
            game.say(('Cannot move %s: %s.'):format(game.name(move.id), why));
            table.remove(job.moves, 1);
            return;
        end
        job.moving = { id = move.id, from = move.from, to = move.to, index = pick.index,
            had = count(bags[move.to], move.id) };
        job.state, job.at = 'moving', game.clock();
        game.send(0x29, core.move_packet(pick.count, move.from, move.to, pick.index));
    end

    local function moved(job)
        local bags, m = game.bags(), job.moving;
        for _, item in ipairs(bags[m.from] or {}) do
            if (item.index == m.index and item.id == m.id) then return false; end
        end
        return count(bags[m.to], m.id) > m.had;
    end

    -- The next trade: one slip and up to seven of its items.
    local function trade(job)
        local bags = game.bags();
        local check = job.kind == 'store' and core.can_store or core.can_get;
        local batch, items, slip = {}, {}, nil;
        local i = 1;
        while (i <= #job.left) do
            local id = job.left[i];
            local item, why, on = check(bags, self.known, id);
            if (not item) then
                game.say(('Skipping %s: %s.'):format(game.name(id), why));
                table.remove(job.left, i);
            else
                slip = slip or on;
                if (on == slip and #batch < (job.kind == 'store' and core.PER_TRADE or 80)) then
                    batch[#batch + 1] = id;
                    if (job.kind == 'store') then items[#items + 1] = item; end
                end
                i = i + 1;
            end
        end
        if (not slip) then finish(); return; end
        local index, npc, distance = game.porter();
        if (not index or distance > core.RANGE) then finish('the Porter Moogle is out of range'); return; end
        if (game.status() ~= 0) then finish('you are busy'); return; end
        table.insert(items, 1, core.held_slips(bags)[slip.id].item);
        job.slip, job.batch, job.npc, job.npc_index = slip, batch, npc, index;
        job.zone = game.zone();
        job.state, job.at = 'trading', game.clock();
        game.say(('%s %s with slip %02d.'):format(job.kind == 'store' and 'Storing' or 'Asking for',
            #batch == 1 and game.name(batch[1]) or (#batch .. ' items'), slip.number));
        game.send(0x36, core.trade_packet(npc, index, items));
    end

    local function close(job)
        job.state, job.tries, job.at = 'closing', 0, -100;
    end

    -- Returns true when the packet is ours and the game should not see it.
    function self.packet(id, data)
        local job = self.job;
        if (not job) then return false; end
        if (id == 0x34 and job.state == 'talking') then
            local menu = u16(data, 0x2C);
            if (menu ~= core.talk_menu(job.zone)) then
                if (u16(data, 0x28) == job.npc_index) then
                    finish(('the moogle answered with menu %d'):format(menu));
                end
                return false;
            end
            job.menu, job.state, job.at = menu, 'opening', game.clock();
            return true;
        end
        if (id == 0x34 and job.state == 'trading') then
            -- The index at 0x28 is whatever you have targeted, not always the moogle, so the menu
            -- number is what identifies the answer.
            local menu = u16(data, 0x2C);
            local expected = menu == core.MENUS[job.zone][job.kind == 'store' and 1 or 2];
            if (not expected and u16(data, 0x28) ~= job.npc_index) then return false; end
            if (not expected) then
                -- Something else, such as "already stored": let the game show it.
                finish(('the moogle answered with menu %d'):format(menu));
                return false;
            end
            job.menu = menu;
            if (job.kind == 'get') then
                job.on = core.read_bits(job.slip, data, 8);
                for _, item in ipairs(job.slip.items) do
                    if (item ~= 0) then learn(job.slip.id, item, job.on[item] == true); end
                end
            end
            job.state, job.at = 'opening', game.clock();
            return true;
        end
        if (id == 0x5C and job.kind == 'get' and job.on and u16(data, 0x1C) == job.slip.id) then
            job.on = core.read_bits(job.slip, data, 4);
        end
        return false;
    end

    local function request(job)
        local want;
        for _, id in ipairs(job.batch) do
            if (job.on[id]) then want = id; break; end
        end
        if (not want or job.stopping) then close(job); return; end
        -- The option is the item's place among those still on the slip.
        local option = 0;
        for _, id in ipairs(job.slip.items) do
            if (id == want) then break; end
            if (job.on[id]) then option = option + 1; end
        end
        job.want, job.state, job.at = want, 'receiving', game.clock();
        game.send(0x5B, core.event_packet(job.npc, job.npc_index, job.zone, job.menu, option, 0, true));
    end

    function self.tick()
        local job = self.job;
        if (not job) then return; end
        local now = game.clock();
        if (job.state == 'ready') then
            if (#job.moves > 0) then
                if (now - job.at >= (job.has_moved and core.MOVE_PAUSE or 0)) then
                    job.has_moved = true;
                    move_next(job);
                end
            elseif (job.kind == 'move') then
                finish();
            elseif (now - job.at >= (job.traded and core.PAUSE or 0)) then
                job.traded = true;
                trade(job);
            end
        elseif (job.state == 'moving') then
            if (moved(job)) then
                if (job.kind == 'move') then job.done = job.done + 1; end
                game.say(('Moved %s to %s.'):format(game.name(job.moving.id), core.BAG_NAMES[job.moving.to]));
                table.remove(job.moves, 1);
                job.state, job.at = 'ready', now;
            elseif (now - job.at > core.MOVE_TIMEOUT) then
                finish(game.name(job.moving.id) .. ' did not move');
            end
        elseif (job.state == 'talking') then
            if (now - job.at > core.TIMEOUT) then finish('the moogle did not answer'); end
        elseif (job.state == 'buying') then
            if (game.status() ~= 4 and core.held_slips(game.bags())[job.slip.id]) then
                finish();
            elseif (now - job.at > core.TIMEOUT) then
                finish(game.status() == 4 and 'the menu would not close; zone or relog to clear it'
                    or 'it did not arrive; you need 1000 gil and a free slot');
            elseif (game.status() == 4 and now - job.sent >= core.CLOSE_EVERY) then
                -- 0x4000 only closes the menu, so this can never buy twice.
                job.sent = now;
                game.send(0x5B, core.event_packet(job.npc, job.npc_index, job.zone, job.menu, 0x4000, 0, false));
            end
        elseif (job.state == 'trading') then
            if (now - job.at > core.TIMEOUT) then finish('the moogle did not answer'); end
        elseif (job.state == 'opening') then
            if (game.status() == 4) then
                if (job.kind == 'get') then request(job);
                elseif (job.kind == 'buy') then
                    job.state, job.at, job.sent = 'buying', now, now;
                    game.send(0x5B, core.event_packet(job.npc, job.npc_index, job.zone, job.menu,
                        job.stopping and 0x4000 or core.buy_option(job.slip.number), 0, false));
                    if (job.stopping) then finish('you pressed Stop'); end
                else close(job); end
            elseif (now - job.at > core.TIMEOUT) then
                finish('the menu did not open');
            end
        elseif (job.state == 'receiving') then
            local _, got = core.whereis(game.bags(), job.want);
            if (got) then
                learn(job.slip.id, job.want, false);
                job.on[job.want] = nil;
                drop(job, job.want);
                job.done = job.done + 1;
                game.say('Retrieved ' .. game.name(job.want) .. '.');
                request(job);
            elseif (now - job.at > core.TIMEOUT) then
                job.failed = game.name(job.want) .. ' did not arrive';
                close(job);
            end
        elseif (job.state == 'closing') then
            if (game.status() ~= 4) then
                if (job.kind == 'store') then
                    local bags = game.bags();
                    for _, id in ipairs(job.batch) do
                        local _, still = core.whereis(bags, id);
                        if (still) then
                            job.failed = game.name(id) .. ' is still in your inventory';
                        else
                            learn(job.slip.id, id, true);
                            job.done = job.done + 1;
                        end
                        drop(job, id);
                    end
                end
                if (job.failed) then finish(job.failed);
                elseif (job.stopping) then finish('you pressed Stop');
                elseif (#job.left == 0) then finish();
                else job.state, job.at, job.on = 'ready', now, nil; end
            elseif (now - job.at >= core.CLOSE_EVERY) then
                if (job.tries >= core.CLOSE_TRIES) then
                    finish('the menu would not close; zone or relog to clear it');
                    return;
                end
                job.tries, job.at = job.tries + 1, now;
                game.send(0x5B, core.event_packet(job.npc, job.npc_index, job.zone, job.menu, 0,
                    job.kind == 'get' and 0x4000 or 0, false));
            end
        end
    end

    return self;
end

return core;
