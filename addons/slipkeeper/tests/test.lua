-- Offline checks of slip data, the Porter Moogle conversation and the addon wiring, against a fake game.
local root = ...;
package.path = root .. '/?.lua;' .. package.path;
local passed = 0;
local function check(cond, what) assert(cond, what); passed = passed + 1; end

local core = require('core');
check(#core.slips == 21, 'slip count');
for i, slip in ipairs(core.slips) do check(slip.number == i and slip.id == 29311 + i and #slip.items <= 192, 'slip ' .. i); end

local function u(b, off, n)
    local v = 0;
    for i = n - 1, 0, -1 do v = v * 256 + b[off + i + 1]; end
    return v;
end

-- Two slips and some of their items.
local A, B = core.slips[9], core.slips[10];
local a1, a2, a3, b1 = A.items[1], A.items[2], A.items[9], B.items[3];

local function pack_bits(slip, set, length)
    local bytes = {};
    for i = 1, length do bytes[i] = 0; end
    for pos, id in ipairs(slip.items) do
        if (set[id]) then
            local i = math.floor((pos - 1) / 8) + 1;
            bytes[i] = bytes[i] + 2 ^ ((pos - 1) % 8);
        end
    end
    local out = {};
    for i = 1, length do out[i] = string.char(bytes[i]); end
    return table.concat(out);
end

-- A game with a Porter Moogle that behaves like the server script.
local function world()
    local w = { time = 0, mystatus = 0, inv = {}, said = {}, sent = {}, stored = { [A.id] = {}, [B.id] = {} },
                slot = 0, queue = {}, distance = 2, myzone = 280, silent = false,
                other = { [1] = {}, [5] = {} }, mh = false, sizes = { [0] = 80, [1] = 80, [5] = 80 } };
    function w.put(bag, id, extra)
        local item = w.give(id, extra);
        table.remove(w.inv);
        table.insert(w.other[bag], item);
        return item;
    end
    function w.give(id, extra)
        w.slot = w.slot + 1;
        local item = { index = w.slot, id = id, count = 1, flags = 0, extra = string.rep('\0', 24) };
        for k, v in pairs(extra or {}) do item[k] = v; end
        w.inv[#w.inv + 1] = item;
        return item;
    end
    local function take(id)
        for i, item in ipairs(w.inv) do
            if (item.id == id) then table.remove(w.inv, i); return; end
        end
    end
    local function packet(size, fields, text, at)
        local bytes = {};
        for i = 1, size do bytes[i] = '\0'; end
        for _, f in ipairs(fields) do
            bytes[f[1] + 1] = string.char(f[2] % 256);
            bytes[f[1] + 2] = string.char(math.floor(f[2] / 256));
        end
        for i = 1, #text do bytes[at + i] = text:sub(i, i); end
        return table.concat(bytes);
    end
    local function on_send(id, b)
        w.sent[#w.sent + 1] = { id = id, b = b };
        -- The server silently drops a packet of the wrong size (PacketSize in packet_system.cpp).
        local sizes = { [0x1A] = 0x0E, [0x36] = 0x20, [0x5B] = 0x0A };
        if (sizes[id] and (b[2] ~= sizes[id] or #b ~= sizes[id] * 2)) then return; end
        if (w.silent) then return; end
        if (id == 0x1A) then
            w.queue[#w.queue + 1] = { 0x34, packet(0x34, { { 0x28, w.target or 77 }, { 0x2C, 800 } }, '', 0) };
            w.mystatus = 4;
            return;
        end
        if (id == 0x5B and w.menu_is == 800) then
            local option = b[9] + b[10] * 256;
            w.mystatus = 0;
            w.menu_is = nil;
            if (option < 1000) then
                w.bought = math.floor(option / 16) + option % 16;
                if (not w.broke) then w.give(29311 + w.bought); end
            end
            return;
        end
        if (id == 0x29) then
            local from, to, index = b[9], b[10], b[11];
            local src = from == 0 and w.inv or w.other[from];
            local dst = to == 0 and w.inv or w.other[to];
            for i, item in ipairs(src) do
                if (item.index == index) then
                    table.remove(src, i);
                    w.slot = w.slot + 1;
                    item.index = w.slot;
                    dst[#dst + 1] = item;
                    break;
                end
            end
        elseif (id == 0x36) then
            local ids = {};
            for i = 1, u(b, 0x3C, 1) do
                local index = u(b, 0x30 + i - 1, 1);
                for _, item in ipairs(w.inv) do
                    if (item.index == index) then ids[#ids + 1] = item.id; end
                end
            end
            local slip = core.slips[ids[1] - 29311];
            if (#ids > 1) then
                for i = 2, #ids do w.stored[slip.id][ids[i]] = true; take(ids[i]); end
                w.queue[#w.queue + 1] = { 0x34, packet(0x34, { { 0x28, w.target or 77 }, { 0x2C, 801 } }, '', 0) };
            else
                w.open = slip;
                w.queue[#w.queue + 1] = { 0x34, packet(0x34, { { 0x28, w.target or 77 }, { 0x2C, 802 } },
                    pack_bits(slip, w.stored[slip.id], 24), 8) };
            end
            w.mystatus = 4;
        elseif (id == 0x5B and u(b, 0x0E, 1) == 1) then
            local option, n = u(b, 0x08, 2), 0;
            for _, item in ipairs(w.open.items) do
                if (w.stored[w.open.id][item]) then
                    if (n == option) then
                        w.stored[w.open.id][item] = nil;
                        w.give(item);
                        break;
                    end
                    n = n + 1;
                end
            end
            w.queue[#w.queue + 1] = { 0x5C, packet(0x24, { { 0x1C, w.open.id } },
                pack_bits(w.open, w.stored[w.open.id], 24), 4) };
        elseif (id == 0x5B) then
            w.mystatus = 0;
        end
    end
    function w.bags()
        local list = {};
        for i, item in ipairs(w.inv) do list[i] = item; end
        local out = { [0] = list, sizes = w.sizes };
        for c, items in pairs(w.other) do
            out[c] = {};
            for i, item in ipairs(items) do out[c][i] = item; end
        end
        return out;
    end
    w.engine = core.new({
        clock = function () return w.time; end,
        status = function () return w.mystatus; end,
        zone = function () return w.myzone; end,
        bags = w.bags,
        porter = function () return 77, 17924000, w.distance; end,
        mog_house = function () return w.mh; end,
        is_equipment = function (id) return not core.is_slip(id); end,
        send = on_send,
        say = function (t) w.said[#w.said + 1] = t; end,
        name = tostring,
    });
    function w.run(seconds)
        for _ = 1, (seconds or 60) * 10 do
            w.time = w.time + 0.1;
            while (#w.queue > 0) do
                local p = table.remove(w.queue, 1);
                w.engine.packet(p[1], p[2]);
            end
            w.engine.tick();
        end
    end
    function w.has(id)
        for _, item in ipairs(w.inv) do
            if (item.id == id) then return true; end
        end
        return false;
    end
    return w;
end

local function trades(w)
    local n = 0;
    for _, p in ipairs(w.sent) do if (p.id == 0x36) then n = n + 1; end end
    return n;
end

-- Store one item.
local w = world();
w.give(A.id); w.give(a1);
check(w.engine.start('store', { a1 }), 'store starts');
w.run();
check(not w.engine.busy() and w.stored[A.id][a1] and not w.has(a1) and w.mystatus == 0, 'stored and closed');
check(core.contents(w.bags(), w.engine.known)[A.id][a1], 'remembered while the client copy is old');
check(not core.can_store(w.bags(), w.engine.known, a1), 'not stored twice');
check(w.sent[1].b[1] == 0x36 and u(w.sent[1].b, 0x3C, 1) == 2 and u(w.sent[1].b, 4, 4) == 17924000, 'trade packet');
local close = w.sent[2].b;
check(close[1] == 0x5B and u(close, 0x10, 2) == 280 and u(close, 0x12, 2) == 801 and u(close, 0x0A, 2) == 0, 'store reply');

-- Retrieve it again, with another before it on the slip: the right one must come back.
w.stored[A.id][a2] = true; w.stored[A.id][a3] = true;
w.engine.known[A.id] = { [a1] = true, [a2] = true, [a3] = true };
check(w.engine.start('get', { a3, a2 }), 'get starts');
w.run();
check(w.has(a3) and w.has(a2) and not w.has(a1) and w.stored[A.id][a1] and w.mystatus == 0, 'right items');
check(trades(w) == 2, 'one trade for both items on a slip');
local last = w.sent[#w.sent].b;
check(u(last, 0x0A, 2) == 0x4000 and u(last, 0x12, 2) == 802, 'retrieve menu exit');
check(not core.contents(w.bags(), w.engine.known)[A.id][a2], 'no longer on the slip');

-- A list across two slips, stored in two trades and retrieved in two.
w = world();
w.give(A.id); w.give(B.id); w.give(a1); w.give(a2); w.give(b1);
w.engine.start('store', { a1, b1, a2 });
w.run();
check(trades(w) == 2 and w.stored[A.id][a1] and w.stored[A.id][a2] and w.stored[B.id][b1], 'two slips stored');
w.engine.start('get', { a1, b1, a2 });
w.run();
check(trades(w) == 4 and w.has(a1) and w.has(a2) and w.has(b1), 'two slips retrieved');

-- No more than seven items in a trade.
w = world();
w.give(A.id);
local many = {};
for i = 1, 9 do many[i] = A.items[i]; w.give(A.items[i]); end
w.engine.start('store', many);
w.run();
check(trades(w) == 2 and u(w.sent[1].b, 0x3C, 1) == 8 and #w.inv == 1, 'seven per trade');

-- Refusals.
w = world();
w.give(A.id); w.give(a1); w.give(a1, { augmented = true }); w.give(a2, { equipped = true });
check(not core.can_store(w.bags(), {}, a1), 'any augmented copy blocks the item');
check(not core.can_store(w.bags(), {}, a2), 'worn item');
check(not core.can_store(w.bags(), {}, b1), 'not held');
check(not w.engine.start('store', { a1, a2 }) and #w.sent == 0, 'nothing sent');
w.engine.known[A.id] = { [a2] = true };
check(not core.can_get(w.bags(), w.engine.known, a2), 'already own one');
check(not core.can_get(w.bags(), w.engine.known, a3), 'not on the slip');
w.give(B.id);
local moved = w.bags(); moved[5], moved[0] = { moved[0][4] }, {};
w.engine.known[A.id] = { [a3] = true };
check(not core.can_get(moved, w.engine.known, a3), 'slip must be in inventory');

w = world(); w.give(A.id); w.give(a1); w.distance = 20;
check(not w.engine.start('store', { a1 }), 'too far');
w.distance, w.myzone = 2, 100;
check(not w.engine.start('store', { a1 }), 'no moogle zone');

-- Silence: one trade, never repeated.
w = world(); w.give(A.id); w.give(a1); w.silent = true;
w.engine.start('store', { a1 });
w.run();
check(not w.engine.busy() and #w.sent == 1, 'gives up without resending');

-- A menu that will not close is tried a few times, then left.
w = world(); w.give(A.id); w.give(a1);
w.engine.start('store', { a1 });
w.engine.tick();
w.silent = true;
w.run();
check(not w.engine.busy() and #w.sent == 1 + core.CLOSE_TRIES, 'close retries are limited');

-- Stop during a retrieve closes the menu.
w = world(); w.give(A.id); w.stored[A.id] = { [a1] = true, [a2] = true }; w.engine.known[A.id] = { [a1] = true, [a2] = true };
w.engine.start('get', { a1, a2 });
w.engine.tick();
w.engine.packet(w.queue[1][1], w.queue[1][2]); w.queue = {};
w.engine.stop();
w.run();
check(not w.engine.busy() and w.mystatus == 0 and not w.has(a1), 'stopped and closed');

-- A slip and an item in the satchel are fetched, then stored.
w = world();
w.put(5, A.id); w.put(5, a1);
check(w.engine.start('store', { a1 }), 'store from satchel starts');
w.run();
check(w.stored[A.id][a1] and #w.inv == 1 and w.inv[1].id == A.id and #w.other[5] == 0, 'fetched and stored');
local mv = w.sent[1].b;
check(#mv == 12 and mv[1] == 0x29 and mv[2] == 6 and mv[5] == 1 and mv[9] == 5 and mv[10] == 0 and mv[12] == 0x52, 'move packet');

-- The slip is fetched to retrieve from it.
w = world();
w.put(5, A.id); w.stored[A.id][a1] = true; w.engine.known[A.id] = { [a1] = true };
w.other[5][1].extra = pack_bits(A, { [a1] = true }, 24);
w.engine.start('get', { a1 });
w.run();
check(w.has(a1) and w.has(A.id), 'slip fetched, item retrieved');

-- The Mog Safe only from the Mog House.
w = world();
w.put(1, A.id); w.give(a1);
check(not w.engine.start('store', { a1 }) and #w.sent == 0, 'safe out of reach');
w.engine.fetch({ a1 });
check(#w.sent == 0 and not w.engine.busy(), 'no move packet for an unreachable bag');
w.mh, w.myzone = true, 100;
check(w.engine.fetch({ a1 }), 'fetch in the Mog House, away from any moogle');
w.run();
check(w.has(A.id) and #w.other[1] == 0, 'slip fetched');

-- An augmented copy elsewhere is left alone; a plain one is taken.
w = world();
w.give(A.id); w.put(5, a1, { augmented = true });
local can, why = core.can_store(w.bags(), {}, a1, core.access(false));
check(not can and why:find('augment'), 'augmented in the satchel');
w.put(5, a1);
w.engine.start('store', { a1 });
w.run();
check(w.stored[A.id][a1] and #w.other[5] == 1 and w.other[5][1].augmented, 'augmented copy untouched');
w = world();
w.give(A.id); w.give(a1, { trial = true });
check(not core.can_store(w.bags(), {}, a1), 'trial item refused');

-- Putting things away, wardrobes and full bags.
w = world();
w.give(a1); w.give(A.id);
w.engine.move({ { id = a1, from = 0, to = 5 }, { id = A.id, from = 0, to = 5 } });
w.run();
check(#w.inv == 0 and #w.other[5] == 2, 'put away');
w.sizes[5] = 2; w.give(a2);
check(not core.can_move(w.bags(), w.inv[1], 0, 5, core.access(false), function () return true; end), 'full bag');
w.sizes[8] = 80;
check(not core.can_move(w.bags(), w.inv[1], 0, 8, core.access(false), function () return false; end), 'wardrobe');
w.sizes[0] = 1;
w.sizes[5] = 80;
check(not w.engine.start('store', { a1 }), 'no room to fetch');

-- A move that is not answered stops the job.
w = world(); w.put(5, A.id); w.give(a1); w.silent = true;
w.engine.start('store', { a1 });
w.run();
check(not w.engine.busy() and #w.sent == 1, 'gives up on a move');

-- The answer is recognised while something other than the moogle is targeted.
w = world(); w.target = 5;
w.give(A.id); w.give(a1);
w.engine.start('store', { a1 });
w.run();
check(w.stored[A.id][a1] and not w.engine.busy(), 'stored with another target');

-- Buying a slip: talk, pick, done. Numbers over 15 need the two-part option.
for _, number in ipairs({ 2, 15, 16, 21 }) do
    w = world(); w.menu_is = 800;
    check(w.engine.buy(29311 + number), 'buy starts');
    w.run();
    check(w.bought == number and w.has(29311 + number) and not w.engine.busy(), 'bought slip ' .. number);
    check(#w.sent == 2 and w.sent[1].b[1] == 0x1A, 'one talk and one reply');
end
w = world(); w.give(A.id);
check(not w.engine.buy(A.id) and #w.sent == 0, 'already owned');
w = world(); w.menu_is, w.broke = 800, true;
w.engine.buy(29313);
w.run();
check(not w.engine.busy() and #w.sent == 2, 'no slip arrives: gives up without buying again');

-- The addon and its window load and draw with a fake Ashita.
local events, clicked = {}, false;
local mt = { __index = function (t, k) return function () return true; end end };
local drawn, coloured, offered = {}, {}, {};
local imgui = setmetatable({
    InputText = function () return false; end,
    Button = function (label) return not label:find('slk_delete', 1, true); end,
    SmallButton = function (label)
        offered[label] = true;
        return not (label:find('slk_rm', 1, true) or label:find('slk_from', 1, true) or label:find('slk_to', 1, true));
    end,
    Text = function (text) drawn[text] = true; end,
    TextColored = function (_, text) coloured[text] = true; end,
}, mt);
package.loaded.imgui = imgui;
package.loaded.common = true;
package.loaded.icons = { draw = function () end };
package.loaded.chat = { header = function () return { append = function (_, m) return m; end }; end,
                        message = function (m) return m; end };
package.loaded.settings = { load = function (d) return d; end, save = function () end, register = function () end };
for _, n in ipairs({ 'ImGuiTableFlags_Borders', 'ImGuiTableFlags_RowBg', 'ImGuiCond_FirstUseEver' }) do _G[n] = 1; end
_G.T = function (t) return t; end
_G.addon = {};
_G.print = function () end
_G.ashita = { events = { register = function (name, _, fn) events[name] = fn; end } };
local items = { [1] = { Id = A.id, Index = 1, Count = 1, Flags = 0, Extra = pack_bits(A, { [a2] = true }, 24) },
                [2] = { Id = a1, Index = 2, Count = 1, Flags = 0, Extra = string.rep('\0', 24) },
                [3] = { Id = a3, Index = 3, Count = 1, Flags = 0, Extra = '\2\3' .. string.rep('\0', 22) } };
local memory = {
    GetInventory = function () return {
        GetEquippedItem = function () return nil; end,
        GetContainerCountMax = function (_, c) return (c == 0 or c == 5 or c == 8) and 80 or 0; end,
        GetContainerItem = function (_, c, i) return c == 0 and items[i] or nil; end } end,
    GetEntity = function () return {
        GetRawEntity = function (_, i) return i == 77 and {} or nil; end,
        GetName = function () return 'Porter Moogle'; end,
        GetServerId = function () return 17924000; end,
        GetDistance = function () return 4; end,
        GetStatus = function () return 0; end } end,
    GetParty = function () return {
        GetMemberTargetIndex = function () return 1; end,
        GetMemberZone = function () return 280; end,
        GetMemberIsActive = function () return 1; end } end,
    GetPlayer = function () return { GetMainJob = function () return 1; end } end,
};
local packets = {};
_G.AshitaCore = {
    GetMemoryManager = function () return memory; end,
    GetResourceManager = function () return { GetItemById = function (_, id) return { Name = { 'Item ' .. id } }; end } end,
    GetPacketManager = function () return { AddOutgoingPacket = function (_, id) packets[#packets + 1] = id; end } end,
};

dofile(root .. '/slipkeeper.lua');
local ui = require('ui');
-- Ashita's common library gives strings an `any` method.
function string.any(self, ...)
    for _, v in ipairs({ ... }) do if v == self then return true; end end
    return false;
end
local function command(text)
    local args = {};
    for word in text:gmatch('%S+') do args[#args + 1] = word; end
    events.command({ command = { args = function () return args; end } });
end
command('/slk');
check(ui.is_open[1], 'opens');
-- Every button reports a click, every tab is open.
ui.new_name[1] = 'Melee';
ui.search[1] = 'item ' .. tostring(a1):sub(1, 3);
for _ = 1, 3 do events.d3d_present(); end
check(packets[1] == 0x36, 'a click sends one trade');
check(ui.selected and ui.selected.name == 'Melee' and #ui.selected.items > 0, 'list made and filled from the buttons and search');
check(drawn['Item ' .. ui.selected.items[1]], 'list items are drawn');

check(coloured['augmented: storing would erase the augment'], 'augmented item listed as not storable');
ui.to = 5;
ui.show_missing[1], ui.all_slips[1] = true, true;
events.d3d_present();
check(drawn['Satchel has 80 free.'], 'move tab drawn');
check(offered['Wardrobe##slk_to8'] and not offered['Wardrobe##slk_slipto8'], 'no wardrobe for slips');
check(offered['* Satchel##slk_slipto5'] or offered['Satchel##slk_slipto5'], 'bags offered for slips');
check(drawn['Item ' .. A.items[5]], 'slip items that are not stored are listed');
command('/slk stop');
packets = {};
ui.is_open[1] = false;  -- so no button starts a job of its own
command('/slk put Melee satchel');
events.d3d_present();
check(packets[1] == 0x29, 'put command moves to the satchel');
command('/slk stop');
command('/slk fetch Melee');
command('/slk put Melee nowhere');

-- The buy button asks twice.
local buttons = {};
imgui.Button = function (label) buttons[label] = true; return label:find('slk_buy', 1, true) ~= nil; end
imgui.SmallButton = function () return false; end
ui.is_open[1], ui.slip = true, core.slips[2].id;
events.d3d_present();
events.d3d_present();
check(buttons['Buy slip 02 (1000 gil)##slk_buy'], 'buy offered for a missing slip');
check(buttons['Confirm: pay 1000 gil##slk_confirm'], 'buying asks a second time');

return passed;
