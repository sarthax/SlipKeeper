addon.name    = 'slipkeeper';
addon.author  = 'sarthax';
addon.version = '0.4.1';
addon.desc    = 'Stores and retrieves storage slip items with the Porter Moogle and moves them between bags.';

require('common');
local chat = require('chat');
local settings = require('settings');
local core = require('core');
local ui = require('ui');

local options = settings.load(T{ lists = T{} });

local app = { log = {} };

-- The chat log does not keep addon lines, so they are also written to a file.
local log_path;
local function record(line)
    pcall(function ()
        log_path = log_path or ('%sconfig\\addons\\slipkeeper\\slipkeeper.log'):format(AshitaCore:GetInstallPath());
        local file = io.open(log_path, 'a');
        if (file) then
            file:write(os.date('%Y-%m-%d %H:%M:%S '), line, '\n');
            file:close();
        end
    end);
end

local function say(text)
    record(text);
    print(chat.header(addon.name):append(chat.message(text)));
    table.insert(app.log, 1, os.date('%H:%M:%S ') .. text);
    app.log[41] = nil;
end

local function memory() return AshitaCore:GetMemoryManager(); end
local function my_index() return memory():GetParty():GetMemberTargetIndex(0); end

function app.name(id)
    local item = AshitaCore:GetResourceManager():GetItemById(id);
    if (item and item.Name[1]) then return item.Name[1]; end
    return '#' .. tostring(id);
end

-- Mog House flag, the same scan as the Porter and GardenKeeper addons.
local zone_flags, zone_offset = 0, 0;
if (ashita.memory) then
    zone_flags = ashita.memory.find('FFXiMain.dll', 0,
        '8B8C24040100008B90????????0BD18990????????8B15????????8B82', 0, 0);
    if (zone_flags ~= 0) then
        zone_offset = ashita.memory.read_uint32(zone_flags + 0x09);
        zone_flags = zone_offset ~= 0 and ashita.memory.read_uint32(zone_flags + 0x17) or 0;
    end
end

local function in_mog_house()
    if (zone_flags == 0) then return false; end
    local pointer = ashita.memory.read_uint32(zone_flags);
    return pointer ~= 0 and bit.band(ashita.memory.read_uint32(pointer + zone_offset), 0x100) == 0x100;
end
app.in_mog_house = in_mog_house;

local function is_equipment(id)
    local item = AshitaCore:GetResourceManager():GetItemById(id);
    return item ~= nil and (item.Slots or 0) ~= 0;
end

local function equipped_slots()
    local inv, out = memory():GetInventory(), {};
    for slot = 0, 15 do
        local e = inv:GetEquippedItem(slot);
        if (e and e.Index % 256 ~= 0) then
            out[(math.floor(e.Index / 256) % 256) .. ':' .. (e.Index % 256)] = true;
        end
    end
    return out;
end

local function read_bags()
    local inv, worn, bags = memory():GetInventory(), equipped_slots(), { sizes = {} };
    for container in pairs(core.BAG_NAMES) do
        local list = {};
        for i = 1, inv:GetContainerCountMax(container) do
            local item = inv:GetContainerItem(container, i);
            if (item and item.Id ~= 0 and item.Id ~= 65535 and item.Count > 0) then
                -- Extra starting 2 or 3 is an augmented piece of equipment.
                local extra = item.Extra or '';
                local kind = extra:byte(1) or 0;
                -- A Magian trial is bit 0x40 of the second byte, with the trial number further on.
                local trial = kind ~= 1 and math.floor((extra:byte(2) or 0) / 64) % 2 == 1 and (extra:byte(11) or 0) ~= 0;
                list[#list + 1] = { index = item.Index, id = item.Id, count = item.Count, flags = item.Flags,
                    augmented = (kind == 2 or kind == 3), trial = trial, equipped = worn[container .. ':' .. item.Index] == true,
                    extra = item.Extra };
            end
        end
        bags[container] = list;
        bags.sizes[container] = inv:GetContainerCountMax(container);
    end
    return bags;
end

-- The nearest Porter Moogle: entity index, server id and distance in yalms.
local function find_porter()
    local entity = memory():GetEntity();
    local function match(i) return entity:GetRawEntity(i) ~= nil and entity:GetName(i) == 'Porter Moogle'; end
    local index = app.porter_index;
    if (not index or not match(index)) then
        index = nil;
        -- A full search is only repeated once a second.
        if (os.clock() - (app.searched or -10) < 1) then return nil; end
        app.searched = os.clock();
        for i = 1, 0x8FF do
            if (match(i)) then index = i; break; end
        end
        app.porter_index = index;
    end
    if (index) then return index, entity:GetServerId(index), math.sqrt(entity:GetDistance(index)); end
end

local engine = core.new({
    clock = os.clock,
    status = function () return memory():GetEntity():GetStatus(my_index()); end,
    zone = function () return memory():GetParty():GetMemberZone(0); end,
    bags = read_bags,
    porter = find_porter,
    mog_house = in_mog_house,
    is_equipment = is_equipment,
    send = function (id, bytes) AshitaCore:GetPacketManager():AddOutgoingPacket(id, bytes); end,
    say = say,
    name = app.name,
});
app.engine = engine;

local cache = { at = -10 };

-- Bags and slip contents, read at most once a second.
function app.view()
    if (os.clock() - cache.at >= 1) then
        cache.at = os.clock();
        cache.bags = read_bags();
        cache.held = core.held_slips(cache.bags);
        cache.contents = core.contents(cache.bags, engine.known);
        cache.access = core.access(in_mog_house());
        cache.store, cache.get = {}, {};
    end
    return cache;
end

function app.refresh() cache.at = -10; end
function app.start(kind, ids) engine.start(kind, ids); app.refresh(); end
function app.buy(slip_id) engine.buy(slip_id); app.refresh(); end
-- The window asks this for every row on every frame, so each answer is kept until the next bag read.
local function answer(check, id)
    local v = app.view();
    local key = check == core.can_store and 'store' or 'get';
    local known = v[key][id];
    if (not known) then
        known = { check(v.bags, engine.known, id, v.access) };
        v[key][id] = known;
    end
    return known[1], known[2];
end
function app.can_store(id) return answer(core.can_store, id); end
function app.can_get(id) return answer(core.can_get, id); end
function app.can_move(item, from, to)
    local v = app.view();
    return core.can_move(v.bags, item, from, to, v.access, is_equipment);
end
function app.fetch(ids) engine.fetch(ids); app.refresh(); end
function app.move(moves) engine.move(moves); app.refresh(); end

-- Move every copy of the listed items found in `from` (all bags in reach if nil) to `to`.
function app.put(ids, to, from)
    app.refresh();
    local v, moves, wanted = app.view(), {}, {};
    for _, id in ipairs(ids) do wanted[id] = true; end
    local room = core.free_slots(v.bags, to);
    for _, c in ipairs(core.BAG_ORDER) do
        if (not from or c == from) then
            for _, item in ipairs(v.bags[c] or {}) do
                if (wanted[item.id] and c ~= to and #moves < room and app.can_move(item, c, to)) then
                    moves[#moves + 1] = { id = item.id, from = c, to = to };
                end
            end
        end
    end
    app.move(moves);
end

function app.bag_named(name)
    name = name:lower():gsub('%s', '');
    for c, bag in pairs(core.BAG_NAMES) do
        if (bag:lower():gsub('%s', '') == name) then return c; end
    end
end

function app.moogle_text()
    if (not core.MENUS[memory():GetParty():GetMemberZone(0)]) then return 'No Porter Moogle in this zone.', false; end
    local index, _, distance = find_porter();
    if (not index) then return 'Porter Moogle not found.', false; end
    return ('Porter Moogle %.1f yalms away.'):format(distance), distance <= core.RANGE;
end

-- Every item a slip takes that has a name, for the search box.
function app.catalog()
    if (not app.names) then
        app.names = {};
        for _, slip in ipairs(core.slips) do
            for _, id in ipairs(slip.items) do
                local name = app.name(id);
                if (id ~= 0 and name:sub(1, 1) ~= '#') then
                    app.names[#app.names + 1] = { id = id, name = name, lower = name:lower() };
                end
            end
        end
    end
    return app.names;
end

-- Saved lists: { { name = text, items = { ids } } }, per character.
function app.lists() return options.lists; end

function app.find_list(name)
    name = name:lower();
    for i, list in ipairs(options.lists) do
        if (list.name:lower() == name) then return list, i; end
    end
end

function app.new_list(name)
    name = (name or ''):match('^%s*(.-)%s*$');
    if (name == '') then say('Type a name for the list.'); return nil; end
    local list = app.find_list(name);
    if (not list) then
        list = T{ name = name, items = T{} };
        options.lists[#options.lists + 1] = list;
        settings.save();
    end
    return list;
end

function app.delete_list(list)
    for i, other in ipairs(options.lists) do
        if (other == list) then table.remove(options.lists, i); break; end
    end
    settings.save();
end

function app.in_list(list, id)
    for i, v in ipairs(list.items) do
        if (v == id) then return i; end
    end
end

function app.add(list, id)
    if (app.in_list(list, id)) then return; end
    list.items[#list.items + 1] = id;
    settings.save();
end

function app.remove(list, id)
    local i = app.in_list(list, id);
    if (i) then table.remove(list.items, i); settings.save(); end
end

ashita.events.register('command', 'command_cb', function (e)
    local args = e.command:args();
    if (#args == 0 or not args[1]:any('/slk', '/slipkeeper')) then return; end
    e.blocked = true;
    local cmd = (args[2] or 'ui'):lower();
    if (cmd == 'ui') then
        ui.is_open[1] = not ui.is_open[1];
    elseif (cmd == 'stop') then
        engine.stop();
    elseif (cmd == 'get' or cmd == 'store' or cmd == 'fetch' or cmd == 'put') then
        -- "put" ends with the bag: /slk put melee gear sack
        local last = #args;
        local bag = cmd == 'put' and app.bag_named(args[last] or '');
        if (cmd == 'put') then last = last - 1; end
        local name = table.concat(args, ' ', 3, last);
        local list = app.find_list(name);
        if (cmd == 'put' and not bag) then say('/slk put <list> <bag>, such as: /slk put melee sack');
        elseif (not list) then say(('No list called "%s".'):format(name));
        elseif (cmd == 'fetch') then app.fetch(list.items);
        elseif (cmd == 'put') then app.put(list.items, bag, 0);
        else app.start(cmd, list.items); end
    else
        say('/slk | get|store|fetch <list> | put <list> <bag> | stop');
    end
end);

ashita.events.register('packet_in', 'packet_in_cb', function (e)
    if (e.id == 0x000A) then
        engine.zoned();
        app.porter_index = nil;
        app.refresh();
    else
        local hide = engine.packet(e.id, e.data);
        if (hide) then e.blocked = true; end
        if (engine.busy() and (e.id == 0x32 or e.id == 0x34)) then
            local at = e.id == 0x34 and 0x2C or 0x0C;
            record(('menu packet 0x%02X, menu %d, %s'):format(e.id,
                e.data:byte(at + 1) + e.data:byte(at + 2) * 256, hide and 'hidden' or 'shown'));
        end
    end
end);

ashita.events.register('d3d_present', 'present_cb', function ()
    if (memory():GetParty():GetMemberIsActive(0) == 0 or memory():GetPlayer():GetMainJob() == 0) then return; end
    if (engine.busy()) then
        engine.tick();
        app.refresh();
    end
    ui.render(app);
end);

settings.register('settings', 'slipkeeper_settings', function (s)
    if (s) then
        options = s;
        ui.selected = nil;
        app.refresh();
    end
end);

ashita.events.register('unload', 'unload_cb', function ()
    settings.save();
end);

ashita.events.register('load', 'load_cb', function ()
    say('Loaded. /slk opens the window.');
end);
