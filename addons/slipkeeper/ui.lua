-- The window. Draws only; actions go through the app table from slipkeeper.lua.
local imgui = require('imgui');
local core = require('core');
local icons = require('icons');

local ui = { is_open = { false }, selected = nil, slip = nil, search = { '' }, new_name = { '' },
    from = 0, to = 5, slips_to = 5, slip_items_only = { true },
    show_stored = { true }, show_missing = { false }, all_slips = { false } };

local GREEN  = { 0.45, 0.85, 0.45, 1.0 };
local YELLOW = { 0.95, 0.80, 0.30, 1.0 };
local BLUE   = { 0.45, 0.70, 1.00, 1.0 };
local RED    = { 0.95, 0.45, 0.45, 1.0 };
local GREY   = { 0.60, 0.60, 0.60, 1.0 };

local function wrapped(colour, text)
    imgui.PushTextWrapPos(0);
    imgui.TextColored(colour, text);
    imgui.PopTextWrapPos();
end

local function item_name(app, id)
    icons.draw(imgui, id, 16);
    imgui.Text(app.name(id));
end

-- The list that "+ list" adds to, if it still exists.
local function selected_list(app)
    for _, list in ipairs(app.lists()) do
        if (list == ui.selected) then return list; end
    end
    ui.selected = app.lists()[1];
    return ui.selected;
end

local function add_button(app, id, key)
    local list = selected_list(app);
    if (not list) then return; end
    if (app.in_list(list, id)) then
        imgui.TextColored(GREY, 'listed');
    elseif (imgui.SmallButton('+ list##' .. key .. id)) then
        app.add(list, id);
    end
end

local function action_button(app, kind, id, key)
    local can, why;
    if (kind == 'store') then can, why = app.can_store(id); else can, why = app.can_get(id); end
    if (can and not app.engine.busy()) then
        if (imgui.SmallButton((kind == 'store' and 'Store##' or 'Get##') .. key .. id)) then app.start(kind, { id }); end
    else
        imgui.TextColored(GREY, app.engine.busy() and 'working' or why);
    end
end

local function table_begin(id, columns)
    if (not imgui.BeginTable(id, #columns, bit.bor(ImGuiTableFlags_Borders, ImGuiTableFlags_RowBg))) then return false; end
    for _, c in ipairs(columns) do imgui.TableSetupColumn(c); end
    imgui.TableHeadersRow();
    return true;
end

local function row() imgui.TableNextRow(); imgui.TableNextColumn(); end

-- A row of buttons to pick a bag, offering those in reach. Slips are not equipment, so they cannot
-- go in a wardrobe.
local function bag_picker(app, label, current, key, no_wardrobes)
    local view, n = app.view(), 0;
    imgui.Text(label);
    for _, c in ipairs(core.BAG_ORDER) do
        if (view.access[c] and (view.bags.sizes[c] or 0) > 0 and not (no_wardrobes and core.is_wardrobe(c))) then
            if (n % 5 ~= 0 or n == 0) then imgui.SameLine(); end
            n = n + 1;
            if (imgui.SmallButton(('%s%s##%s%d'):format(c == current and '* ' or '', core.BAG_NAMES[c], key, c))) then
                current = c;
            end
        end
    end
    return current;
end

-- Everything you have that a slip takes: what can be stored, then what cannot and why.
local function store_tab(app)
    local view, ready, refused, seen = app.view(), {}, {}, {};
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(view.bags[c] or {}) do
            if (core.slip_of(item.id) and core.harm(item)) then
                refused[#refused + 1] = { id = item.id, where = core.BAG_NAMES[c], why = core.harm(item), harm = true };
            end
        end
    end
    for _, c in ipairs(core.BAG_ORDER) do
        for _, item in ipairs(view.bags[c] or {}) do
            local id = item.id;
            if (core.slip_of(id) and not seen[id] and not core.harm(item)) then
                seen[id] = true;
                local can, why = app.can_store(id);
                local where = table.concat(core.whereis(view.bags, id), ', ');
                if (can) then ready[#ready + 1] = { id = id, where = where };
                else refused[#refused + 1] = { id = id, where = where, why = why }; end
            end
        end
    end
    if (#ready == 0) then wrapped(GREY, 'Nothing here can be stored right now.');
    elseif (table_begin('slk_store', { 'Item', 'In', 'Slip', 'Store', 'List' })) then
        for _, e in ipairs(ready) do
            row(); item_name(app, e.id);
            imgui.TableNextColumn(); imgui.Text(e.where);
            imgui.TableNextColumn(); imgui.Text(('%02d'):format(core.slip_of(e.id).number));
            imgui.TableNextColumn(); action_button(app, 'store', e.id, 'slk_st');
            imgui.TableNextColumn(); add_button(app, e.id, 'slk_st');
        end
        imgui.EndTable();
    end
    if (#refused == 0) then return; end
    imgui.Separator();
    imgui.TextColored(YELLOW, 'Cannot be stored');
    if (table_begin('slk_refused', { 'Item', 'In', 'Why' })) then
        for _, e in ipairs(refused) do
            row(); item_name(app, e.id);
            imgui.TableNextColumn(); imgui.Text(e.where);
            imgui.TableNextColumn(); imgui.TextColored(e.harm and RED or GREY, e.why);
        end
        imgui.EndTable();
    end
end

-- Move things between bags.
local function move_tab(app)
    local view = app.view();
    ui.from = bag_picker(app, 'From', ui.from, 'slk_from');
    ui.to = bag_picker(app, 'To  ', ui.to, 'slk_to');
    imgui.Checkbox('Only slips and slip items##slk_only', ui.slip_items_only);
    if (not view.access[ui.from]) then ui.from = 0; end
    if (ui.from == ui.to) then wrapped(GREY, 'Pick two different bags.'); return; end
    if (not view.access[ui.to]) then wrapped(YELLOW, 'That bag is out of reach.'); return; end
    local shown, ids = {}, {};
    for _, item in ipairs(view.bags[ui.from] or {}) do
        if (not ui.slip_items_only[1] or core.slip_of(item.id) or core.is_slip(item.id)) then
            shown[#shown + 1] = item;
            ids[#ids + 1] = item.id;
        end
    end
    imgui.Text(('%s has %d free.'):format(core.BAG_NAMES[ui.to], core.free_slots(view.bags, ui.to)));
    if (#shown == 0) then wrapped(GREY, 'Nothing to move.'); return; end
    if (not app.engine.busy() and imgui.Button('Move all shown##slk_moveall')) then app.put(ids, ui.to, ui.from); end
    if (table_begin('slk_move', { 'Item', 'Move' })) then
        for _, item in ipairs(shown) do
            row(); item_name(app, item.id);
            imgui.TableNextColumn();
            local can, why = app.can_move(item, ui.from, ui.to);
            if (app.engine.busy()) then imgui.TextColored(GREY, 'working');
            elseif (not can) then imgui.TextColored(GREY, why);
            elseif (imgui.SmallButton(('Move##slk_mv%d'):format(item.index))) then
                app.move({ { id = item.id, from = ui.from, to = ui.to } });
            end
        end
        imgui.EndTable();
    end
end

local function count(set)
    local n = 0;
    for _ in pairs(set or {}) do n = n + 1; end
    return n;
end

-- Where a listed item is now.
local function status_of(app, id)
    local view = app.view();
    local places = core.whereis(view.bags, id);
    if (#places > 0) then return GREEN, table.concat(places, ', '); end
    local slip = core.slip_of(id);
    if (slip and (view.contents[slip.id] or {})[id]) then return BLUE, ('on slip %02d'):format(slip.number); end
    return GREY, slip and ('not found (slip %02d)'):format(slip.number) or 'not found';
end

-- The names a slip takes, in slip order.
local function takes(app, slip)
    local out = {};
    for _, id in ipairs(slip.items) do
        if (id ~= 0 and app.name(id):sub(1, 1) ~= '#') then out[#out + 1] = id; end
    end
    return out;
end

-- A slip: what it takes, what is on it and what is missing.
local function slips_tab(app)
    local view, mine = app.view(), {};
    imgui.Checkbox('Stored##slk_stored', ui.show_stored);
    imgui.SameLine();
    imgui.Checkbox('Not stored##slk_missing', ui.show_missing);
    imgui.SameLine();
    imgui.Checkbox('Slips I do not have##slk_allslips', ui.all_slips);
    for _, slip in ipairs(core.slips) do
        if (view.held[slip.id] or ui.all_slips[1]) then mine[#mine + 1] = slip; end
    end
    if (#mine == 0) then wrapped(GREY, 'You have no storage slips.'); return; end
    local shown;
    for _, slip in ipairs(mine) do
        if (ui.slip == slip.id) then shown = slip; end
    end
    shown = shown or mine[1];
    for i, slip in ipairs(mine) do
        if ((i - 1) % 4 ~= 0) then imgui.SameLine(); end
        if (imgui.Button(('%sSlip %02d (%d/%d)##slk_slip%d'):format(slip == shown and '* ' or '', slip.number,
                count(view.contents[slip.id]), #takes(app, slip), slip.number))) then
            ui.slip = slip.id;
        end
    end
    local where = view.held[shown.id] and view.held[shown.id].container;
    if (not where) then
        wrapped(GREY, ('You do not have slip %02d.'):format(shown.number));
        -- Spending gil takes a second click.
        if (app.engine.busy()) then ui.buying = nil;
        elseif (ui.buying ~= shown.id) then
            if (imgui.Button(('Buy slip %02d (%d gil)##slk_buy'):format(shown.number, core.PRICE))) then
                ui.buying = shown.id;
            end
        else
            if (imgui.Button(('Confirm: pay %d gil##slk_confirm'):format(core.PRICE))) then
                ui.buying = nil;
                app.buy(shown.id);
            end
            imgui.SameLine();
            if (imgui.Button('Cancel##slk_cancel')) then ui.buying = nil; end
        end
    elseif (where ~= 0) then
        wrapped(YELLOW, ('This slip is in your %s%s'):format(core.BAG_NAMES[where],
            view.access[where] and '. Get fetches it for you.' or '; go to your Mog House to fetch it.'));
        if (view.access[where] and not app.engine.busy() and imgui.Button('Fetch slip##slk_fetchslip')) then
            app.move({ { id = shown.id, from = where, to = 0 } });
        end
    end
    local held = {};
    for _, slip in ipairs(mine) do
        if (view.held[slip.id] and view.held[slip.id].container == 0) then held[#held + 1] = slip.id; end
    end
    if (#held > 0) then
        ui.slips_to = bag_picker(app, 'Put slips away in', ui.slips_to, 'slk_slipto', true);
        if (ui.slips_to ~= 0 and view.access[ui.slips_to] and not app.engine.busy()
                and imgui.Button(('Put away %d slip(s)##slk_putslips'):format(#held))) then
            app.put(held, ui.slips_to, 0);
        end
    end
    imgui.Separator();
    local on, rows = view.contents[shown.id] or {}, {};
    for _, id in ipairs(takes(app, shown)) do
        if ((on[id] and ui.show_stored[1]) or (not on[id] and ui.show_missing[1])) then rows[#rows + 1] = id; end
    end
    if (#rows == 0) then wrapped(GREY, 'Nothing to show. Tick Stored or Not stored.'); return; end
    if (table_begin('slk_slipitems', { 'Item', 'Where', 'Action', 'List' })) then
        for _, id in ipairs(rows) do
            row(); item_name(app, id);
            imgui.TableNextColumn();
            local places = core.whereis(view.bags, id);
            if (on[id]) then imgui.TextColored(BLUE, 'stored');
            else imgui.TextColored(status_of(app, id)); end
            imgui.TableNextColumn();
            if (on[id]) then action_button(app, 'get', id, 'slk_on');
            elseif (#places > 0) then action_button(app, 'store', id, 'slk_on'); end
            imgui.TableNextColumn(); add_button(app, id, 'slk_on');
        end
        imgui.EndTable();
    end
end

local function search_box(app, list)
    imgui.InputText('Add by name##slk_search', ui.search, 48);
    local text = (ui.search[1] or ''):lower();
    if (#text < 3) then return; end
    local shown = 0;
    for _, entry in ipairs(app.catalog()) do
        if (entry.lower:find(text, 1, true) and not app.in_list(list, entry.id)) then
            if (imgui.SmallButton('Add##slk_found' .. entry.id)) then app.add(list, entry.id); end
            imgui.SameLine();
            item_name(app, entry.id);
            shown = shown + 1;
            if (shown >= 12) then wrapped(GREY, 'More match; type more of the name.'); break; end
        end
    end
    if (shown == 0) then wrapped(GREY, 'No match that is not already in the list.'); end
end

local function lists_tab(app)
    imgui.InputText('##slk_newname', ui.new_name, 32);
    imgui.SameLine();
    if (imgui.Button('New list##slk_new')) then
        local list = app.new_list(ui.new_name[1]);
        if (list) then ui.selected, ui.new_name[1] = list, ''; end
    end
    local list = selected_list(app);
    if (not list) then wrapped(GREY, 'No lists yet. A list can hold items from any number of slips.'); return; end
    for i, other in ipairs(app.lists()) do
        if ((i - 1) % 4 ~= 0) then imgui.SameLine(); end
        if (imgui.Button(('%s%s (%d)##slk_list%d'):format(other == list and '* ' or '', other.name, #other.items, i))) then
            ui.selected = other;
        end
    end
    imgui.Separator();
    if (#list.items > 0) then
        if (imgui.Button('Get all##slk_getall')) then app.start('get', list.items); end
        imgui.SameLine();
        if (imgui.Button('Store all##slk_storeall')) then app.start('store', list.items); end
        imgui.SameLine();
        if (imgui.Button('Fetch all##slk_fetchall')) then app.fetch(list.items); end
        imgui.SameLine();
    end
    if (imgui.Button('Delete list##slk_delete')) then app.delete_list(list); return; end
    if (#list.items > 0) then
        ui.to = bag_picker(app, 'Put list away in', ui.to, 'slk_listto');
        if (ui.to ~= 0 and app.view().access[ui.to] and imgui.Button('Put away##slk_putlist')) then
            app.put(list.items, ui.to, 0);
        end
    end
    if (#list.items > 0 and table_begin('slk_listitems', { 'Item', 'Where', 'Retrieve', 'Store', '' })) then
        for _, id in ipairs(list.items) do
            row(); item_name(app, id);
            imgui.TableNextColumn(); imgui.TextColored(status_of(app, id));
            imgui.TableNextColumn(); action_button(app, 'get', id, 'slk_lg');
            imgui.TableNextColumn(); action_button(app, 'store', id, 'slk_ls');
            imgui.TableNextColumn();
            if (imgui.SmallButton('Remove##slk_rm' .. id)) then app.remove(list, id); end
        end
        imgui.EndTable();
    end
    search_box(app, list);
end

local TABS = { { 'Store', store_tab }, { 'Slips', slips_tab }, { 'Lists', lists_tab }, { 'Move', move_tab } };

function ui.render(app)
    if (not ui.is_open[1]) then return; end
    imgui.SetNextWindowSize({ 620, 460 }, ImGuiCond_FirstUseEver);
    if (imgui.Begin('SlipKeeper##slk', ui.is_open)) then
        local text, near = app.moogle_text();
        imgui.TextColored(near and GREEN or YELLOW, text);
        if (app.view().access[1]) then imgui.TextColored(GREEN, 'Mog House: Safe, Storage and Locker are in reach.');
        else imgui.TextColored(GREY, 'Not in your Mog House: Safe, Storage and Locker are out of reach.'); end
        local doing = app.engine.describe();
        if (doing) then
            imgui.TextColored(BLUE, doing);
            imgui.SameLine();
            if (imgui.SmallButton('Stop##slk_stop')) then app.engine.stop(); end
        elseif (app.log[1]) then
            wrapped(GREY, app.log[1]);
        end
        local list = selected_list(app);
        if (list) then imgui.TextColored(GREY, '"+ list" adds to: ' .. list.name); end
        if (imgui.BeginTabBar('slk_tabs')) then
            for _, tab in ipairs(TABS) do
                if (imgui.BeginTabItem(tab[1])) then
                    tab[2](app);
                    imgui.EndTabItem();
                end
            end
            imgui.EndTabBar();
        end
    end
    imgui.End();
end

return ui;
