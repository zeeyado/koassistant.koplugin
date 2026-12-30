--[[--
Group pages (G0, docs/group_hub_plan.md, 2026-09-06): full-screen singletons
in the Book Hub's shape, the two below and the list a series, an author or a
keyword is picked from (showValues, B105).

- The GROUP HUB: THE per-group screen — GroupsUI.showGroup opens it, so every
  entry point and every group flow's reopen lands here. Rows: the ACTION
  rows first (the group's X-Ray where its kind shares = series_page.lua, the
  kind-named Chat/Action row, Group Settings… = group_settings.lua, and on a
  group that keeps in step with something the row that says so, B105) so a long
  book list never pushes them onto the next page, then a dim
  hint and the members in order (tap = that book's Book Hub, hold = the move /
  open / remove dialog; the open book's row says "open", one that joined by
  itself since the last visit "new", one that is gone from the followed folder
  "not in the folder", each how far its X-Ray goes, and where some came from what
  the group follows and some were added by hand, the first carry its sign, B1200),
  and LAST the add rows (Add from history…, Add from files (a book or a
  folder)…, Add from a collection…, Add from series, author or keyword…). The
  title-bar hamburger is an anchored dropdown
  (round 7, the list's shape): the add flows again, Kind: X… (the stacked
  radio popup), Keep in sync…, Rename…, Delete group…. Subtitle = the members'
  authors, the kind and the count. Up-arrow = the Groups list.
- The GROUPS LIST: THE all-groups screen — GroupsUI.showManager opens it.
  Rows: a dim hint, every group with its kind's emoji and "Kind · N books"
  on the right (tap = its hub, hold = the group's management popup,
  GroupsUI.showGroupDialog with the move arrows), then New group…, New group
  from folder…, New group from collection…, New group from series, author or
  keyword…, and with a book open New group with this book… + the series
  suggestion. The title-bar hamburger is an
  anchored dropdown: the create rows again and "Sort groups…" — one-shot
  reorders of the stored list by name or by kind (groups stay movable by
  hand; sorting is an action, not a second state).

Both are strictly VIEWS: nothing generated, nothing stored. A group that follows
something is looked at once its page is on the screen (GroupSync.lookAt): the
hub looks at its own, the list at every one. A folder and a collection are names
to compare; the books that have to be asked what they say are asked behind the
page, and no further once it is closed.

Stacking rule: overlays (pickers, dialogs, the library input dialog, a
member's Book Hub, an X-Ray browser a fold opens, the hub over the list)
stack on top, and a page REBUILDS its rows on the repaint that reveals it
again (the Book Hub's paintTo hook + stale flag). The flows' reopen calls
(`GroupsUI.showGroup` / `GroupsUI.showManager`) mark the page stale instead
of reopening; entry points pass `front = true` for a fresh page on top.
Closing a page runs opts.on_close (the per-book screen's or Book Settings'
reopen), except when code closes it (a deleted group, the up-arrow, the
book-open ghost sweep in main.lua, which nils `_menu` / `_list_menu`).
]]

local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local FullPage = require("koassistant.ui.full_page")
local Screen = require("device").screen
local Constants = require("koassistant.core.constants")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")
local logger = require("koassistant.core.logger")

local GroupPage = {}

local function groups() return require("koassistant.books.book_groups") end
local function groupsUI() return require("koassistant.books.book_groups_ui") end
local function sync() return require("koassistant.books.group_sync") end

-- Conditional emoji: the Book Hub's rule (only with the icons setting on)
local function E(emoji, text, enable) return Constants.getEmojiText(emoji, text, enable) end

local function emojiSetting(plugin, given)
    if given ~= nil then return given end
    local f = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
    return f.enable_emoji_icons ~= false
end

-- One emoji per kind on the list (maintainer): a stack of books for a
-- series, an open folder for a project, the card box for a plain list
local function kindEmoji(kind)
    local BookGroups = groups()
    if kind == BookGroups.KIND_SERIES then return "\u{1F4DA}" end
    if kind == BookGroups.KIND_PROJECT then return "\u{1F4C2}" end
    return "\u{1F5C2}\u{FE0F}"
end

-- The title-bar hamburger's dropdown (round 7, both pages): under the icon,
-- sized to its rows, the one copy the Book Hub's menu uses too, with the
-- settings row last. rows = { { text, callback, enabled } }
local function anchoredMenu(menu, rows, plugin)
    return require("koassistant.ui.icon_menu").show(menu, rows, plugin)
end

-- "Series · 3 books": the hub's subtitle tail and the list rows' right column
local function kindCount(kind, n)
    local label = groupsUI().kindLabel(kind)
    if n == 1 then return T(_("%1 · 1 book"), label) end
    return T(_("%1 · %2 books"), label, n)
end

-- ---------------------------------------------------------------- page plumbing
-- Three singletons share it: slot "" = the hub (fields _menu/_ctx/…), slot
-- "_list" = the groups list (_list_menu/_list_ctx/…), slot "_values" = the
-- series, authors or keywords to pick from. The ghost sweep in main.lua closes
-- each by field name.
local function closePage(slot, opts)
    local menu = GroupPage[slot .. "_menu"]
    if not menu then return end
    GroupPage[slot .. "_silent"] = (opts and opts.silent) and true or nil
    UIManager:close(menu)
end

--- Open a page, or refresh the open one when it already shows `ctx.key`
--- (the flows' reopen; `ctx.front` forces a fresh page on top).
--- build(ctx) → { title, subtitle, items } or nil (gone).
--- extra: { hamburger = fn(ctx), on_return = fn(ctx) }
--- @return boolean a new page came up (false = the open one is refreshed)
local function openPage(slot, ctx, build, extra)
    local mk, ck, sk = slot .. "_menu", slot .. "_ctx", slot .. "_stale"
    local cur = GroupPage[ck]
    if GroupPage[mk] and cur and cur.key == ctx.key and not ctx.front then
        GroupPage[sk] = true
        UIManager:setDirty(GroupPage[mk], "ui")
        return false
    end
    closePage(slot, { silent = true })
    GroupPage[ck] = ctx
    GroupPage[sk] = nil
    local first = build(ctx)
    if not first then GroupPage[ck] = nil return false end
    extra = extra or {}
    local menu
    menu = Menu:new{
        title = first.title,
        subtitle = first.subtitle,
        item_table = first.items,
        is_borderless = true,
        is_popout = false,
        onScreenResize = FullPage.onScreenResize,
        title_bar_fm_style = true,
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        title_bar_left_icon = extra.hamburger and "appbar.menu" or nil,
        onLeftButtonTap = extra.hamburger and function() extra.hamburger(ctx, menu) end or nil,
        onReturn = extra.on_return and function() extra.on_return(ctx) end or nil,
        -- NOTE: no close_callback — Menu fires it after EVERY item tap (the
        -- Book Hub's trap); on_close rides onCloseWidget below
        onMenuSelect = function(_menu, item)
            if item and item.callback then
                GroupPage[sk] = true
                item.callback()
            end
            return true
        end,
        onMenuHold = function(_menu, item)
            if item and item.hold_callback then
                GroupPage[sk] = true
                item.hold_callback()
            end
            return true
        end,
    }
    GroupPage[mk] = menu
    if extra.on_return then
        -- The bottom-left return arrow shows with onReturn and enables with a
        -- non-empty path trace (the X-Ray browser's seed)
        table.insert(menu.paths, true)
        menu:updatePageInfo()
    end
    local orig_onCloseWidget = menu.onCloseWidget
    menu.onCloseWidget = function(menu_self)
        local mine = GroupPage[mk] == menu_self
        local silent = GroupPage[slot .. "_silent"]
        GroupPage[slot .. "_silent"] = nil
        local on_close = mine and GroupPage[ck] and GroupPage[ck].on_close or nil
        if mine then GroupPage[mk] = nil end
        -- The ghost sweep nils the menu before closing: ours too, silently
        if not GroupPage[mk] then GroupPage[ck] = nil end
        if orig_onCloseWidget then orig_onCloseWidget(menu_self) end
        if mine and not silent and on_close then on_close() end
    end
    -- Lazy in-place refresh: the first repaint after a row opened something
    -- (or a flow asked for a reopen) rebuilds rows + title bar from disk
    -- truth; itemnumber -1 keeps the page the reader was on
    local orig_paintTo = menu.paintTo
    menu.paintTo = function(menu_self, ...)
        if GroupPage[sk] and GroupPage[mk] == menu_self then
            GroupPage[sk] = nil
            local fresh = build(ctx)
            if fresh then
                menu_self:switchItemTable(fresh.title, fresh.items, -1, nil, fresh.subtitle)
            end
        end
        return orig_paintTo(menu_self, ...)
    end
    UIManager:show(menu)
    return true
end

-- Work for a page that is on the screen already: a task handed to nextTick
-- would run before the first paint.
local AFTER_PAINT_S = 0.1

-- Rebuild an open page's rows, when it is still the page `ctx` came up with
local function refreshPage(slot, ctx)
    if GroupPage[slot .. "_ctx"] ~= ctx or not GroupPage[slot .. "_menu"] then return end
    GroupPage[slot .. "_stale"] = true
    UIManager:setDirty(GroupPage[slot .. "_menu"], "ui")
end

-- A piece of work for each of `due`, one at a time with room for a touch
-- between two, as long as that page is open; then `done`. each(one, go_on)
-- calls go_on when it is through, at once or later
local function oneByOne(slot, ctx, due, each, done)
    local i = 0
    local function step()
        if GroupPage[slot .. "_ctx"] ~= ctx then return end
        i = i + 1
        if not due[i] then return done() end
        each(due[i], function() UIManager:scheduleIn(AFTER_PAINT_S, step) end)
    end
    if #due > 0 then UIManager:scheduleIn(AFTER_PAINT_S, step) end
end

-- ---------------------------------------------------------------- the hub
local function authorsLine(authors)
    if #authors == 0 then return nil end
    if #authors == 1 then return authors[1] end
    if #authors == 2 then return authors[1] .. ", " .. authors[2] end
    return T(_("%1, %2 +%3"), authors[1], authors[2], #authors - 2)
end

-- What a member's row says of its X-Ray, from the results' index (no file is
-- opened): nil without one, and until the index knows it (learnReaches)
local function xrayMark(path)
    local reach = require("koassistant.artifacts.action_cache").xrayReach(path)
    if not reach then return nil end
    if reach == true or reach >= 0.995 then return _("X-Ray") end
    return T(_("X-Ray %1"), math.floor(reach * 100 + 0.5) .. "%")
end

local function hubBuild(ctx)
    local BookGroups = groups()
    local GroupsUI = groupsUI()
    local group = BookGroups.byId(ctx.group_id)
    if not group then return nil end
    local items = {}
    local flow_opts = { plugin = ctx.plugin, ui = ctx.ui, on_close = ctx.on_close }
    local open_file = ctx.ui and ctx.ui.document and ctx.ui.document.file
    local em = ctx.enable_emoji
    local kind = BookGroups.kindOf(group)
    local function row(text, fn)
        items[#items + 1] = { text = text, callback = fn }
    end
    -- ACTION rows FIRST (round 9, maintainer): the group's X-Ray, the
    -- Chat/Action and the group settings sit above the members, in a
    -- predictable place a long book list can never push onto the next page.
    -- Everybody and everything in its books so far (B1056)
    local SeriesPage = require("koassistant.books.series_page")
    local xray_label = SeriesPage.rowLabel(group)
    if xray_label then
        row(E("\u{1F4E6}", xray_label, em), function()
            SeriesPage.show({ group_id = ctx.group_id, plugin = ctx.plugin, ui = ctx.ui, enable_emoji = em })
        end)
    end
    -- No AI merge row here (B768): the hub leads with what is free, and the
    -- paid merges stay inside an X-Ray's own "Link and merge…" group until
    -- their name links are measured.
    -- Item 48(a): the group as launch surface — library chat/actions with the
    -- members pre-selected. Named after the kind (maintainer, G0 round 3),
    -- in the Book Hub's "Book Chat/Action" shape with its 💬.
    if #group.books > 0 and ctx.plugin and ctx.plugin.openLibraryDialogForGroup then
        local chat_label = kind == BookGroups.KIND_PROJECT and _("Project Chat/Action…")
            or kind == BookGroups.KIND_SERIES and _("Series Chat/Action…")
            or _("Group Chat/Action…")
        row(E("\u{1F4AC}", chat_label, em),
            function() ctx.plugin:openLibraryDialogForGroup(ctx.group_id) end)
        -- The chats of all its books and the ones started here, with their
        -- search (B724). No number: the ones about several books would have to
        -- be read for it.
        row(E("\u{1F4DC}", _("Chat History…"), em),
            function() ctx.plugin:showChatHistoryForGroup(ctx.group_id) end)
    end
    -- G1: the settings the group sets for its members (docs/group_hub_plan.md §2.1)
    row(E("\u{2699}\u{FE0F}", require("koassistant.books.group_settings").rowLabel(ctx.group_id) .. "\u{2026}", em),
        function()
            require("koassistant.books.group_settings").show({
                group_id = ctx.group_id, plugin = ctx.plugin, ui = ctx.ui,
                on_close = function() GroupsUI.showGroup(ctx.group_id, flow_opts) end,
            })
        end)
    -- What the group keeps in step with (B105); a group that follows nothing
    -- finds it in the ☰ menu, like its kind
    local sources = BookGroups.sourcesOf(group)
    ctx.new_books = ctx.new_books or {}
    if #sources > 0 then
        local away = sync().awayCount(group)
        items[#items + 1] = {
            text = E(Constants.SIGNS.follows, #sources == 1 and sync().label(sources[1]) .. "\u{2026}"
                or GroupsUI.syncRowLabel(ctx.group_id), em),
            mandatory = away > 0 and (#sources == 1 and _("not there now") or T(_("%1 not there now"), away)) or nil,
            callback = function() GroupsUI.showSyncDialog(ctx.group_id, flow_opts) end,
        }
        for path in pairs(BookGroups.takeNew(ctx.group_id)) do ctx.new_books[path] = true end
    end
    -- Another series counts for books of this one (B419)
    local order_label = GroupsUI.orderRowLabel(group)
    if order_label then
        row(order_label, function() GroupsUI.showOrderDialog(ctx.group_id, flow_opts) end)
    end
    -- Help line above the members (maintainer): the hold gesture is the one
    -- thing a reader cannot see
    items[#items + 1] = {
        text = _("Tap a book for its hub. Hold it to move, open or remove it."),
        dim = true,
        callback = function() end,
    }
    -- Some of its books came from what it follows, some by hand (B1200)
    local came = BookGroups.fromSources(group)
    if came then
        items[#items + 1] = {
            text = T(_("%1 In sync. Books without it were added by hand."), Constants.SIGNS.follows),
            dim = true,
            callback = function() end,
        }
    end
    -- The later volumes the series holds back from the book this hub was
    -- opened for, or the open book (B591; the "→ Group" popup's rule, B418):
    -- their rows say so and ask before the member's Book Hub opens, since its
    -- rows open that volume's X-Ray and Recap. Nothing is held back when no
    -- book led here (the Groups list).
    local held = {}
    local from_file = ctx.file or open_file
    if from_file then
        local ok_held, set = pcall(require("koassistant.artifacts.action_cache").heldBackLaterFiles, from_file)
        if ok_held and type(set) == "table" then held = set end
    end
    local authors, seen = {}, {}
    local for_emoji = { enable_emoji = em, ui = ctx.ui,
        features = ctx.plugin and ctx.plugin.settings and ctx.plugin.settings:readSetting("features") }
    for i, path in ipairs(group.books) do
        local captured = path
        local raw_title, author = BookGroups.displayProps(captured, ctx.ui)
        if author then
            -- KOReader joins several authors with newlines; the first one names the book
            local first = author:match("^[^\n]+") or author
            if not seen[first] then
                seen[first] = true
                authors[#authors + 1] = first
            end
        end
        local title = raw_title
        local mark
        local missing = not BookGroups.fileExists(captured)
        local gone = not missing and sync().isGone(group, captured)
        if missing then
            title = title .. " " .. _("(missing)")
        elseif gone then
            mark = sync().goneMark(sources, captured)
        end
        if captured == open_file then mark = _("open")
        elseif ctx.new_books[captured] then mark = _("new") end
        -- (a missing book's X-Ray is gone with it, or cannot be read)
        local has = not missing and xrayMark(captured)
        if has then mark = mark and mark .. " \u{00B7} " .. has or has end
        -- (last: the signs stand in one column)
        if came and came[captured] and not gone then
            mark = mark and mark .. "  " .. Constants.SIGNS.follows or Constants.SIGNS.follows
        end
        if held[captured] then
            title = GroupsUI.laterLabel(title)
        end
        local function openHub()
            -- A member row opens the member's Book Hub; it stacks over this
            -- page, and its up-arrow comes back here
            require("koassistant.books.book_page").show({
                file = captured, plugin = ctx.plugin, ui = ctx.ui,
                title = raw_title, author = author, enable_emoji = em,
            })
        end
        items[#items + 1] = require("koassistant.books.book_settings").withTypeEmoji({
            text = i .. ". " .. title,
            mandatory = mark,
            callback = held[captured]
                and function() GroupsUI.confirmLaterVolume(raw_title, openHub) end
                or openHub,
            hold_callback = function()
                GroupsUI.showMoveDialog(ctx.group_id, captured, flow_opts)
            end,
        }, captured, for_emoji)
    end
    if #group.books == 0 then
        items[#items + 1] = {
            text = _("No books yet. Add some below."),
            dim = true,
            callback = function() end,
        }
    end
    -- The add rows LAST (round 8, maintainer): the hamburger has them too,
    -- and they must never push the action rows around
    -- B405: each row names its source (a reader after one book outside the
    -- history went through "Add books…", the long way)
    row(E("\u{2795}", _("Add from history…"), em),
        function() GroupsUI.addBooksFlow(ctx.group_id, flow_opts) end)
    row(E("\u{2795}", _("Add from files (a book or a folder)…"), em),
        function() GroupsUI.addFolderFlow(ctx.group_id, flow_opts) end)
    if GroupsUI.hasCollections() then
        row(E("\u{2795}", _("Add from a collection…"), em),
            function() GroupsUI.addCollectionFlow(ctx.group_id, flow_opts) end)
    end
    row(E("\u{2795}", _("Add from series, author or keyword…"), em),
        function() GroupsUI.addDetailsFlow(ctx.group_id, flow_opts) end)
    local subtitle = kindCount(kind, #group.books)
    local by = authorsLine(authors)
    if by then subtitle = by .. " \u{00B7} " .. subtitle end
    return { title = GroupsUI.displayName(group), subtitle = subtitle, items = items }
end

-- Title-bar hamburger (round 7, maintainer: the same setup as the list's):
-- an anchored dropdown with the add flows, then Kind: X… (the stacked radio
-- popup), Keep in sync…, Rename…, Delete group…. Flows land back here through
-- their default tail (GroupsUI.showGroup = this hub's refresh).
local function hubHamburger(ctx, menu)
    local BookGroups = groups()
    local GroupsUI = groupsUI()
    local group = BookGroups.byId(ctx.group_id)
    if not group then return end
    GroupPage._stale = true
    local flow_opts = { plugin = ctx.plugin, ui = ctx.ui, on_close = ctx.on_close }
    local rows = {
        { text = _("Add from history…"), callback = function() GroupsUI.addBooksFlow(ctx.group_id, flow_opts) end },
        { text = _("Add from files (a book or a folder)…"),
            callback = function() GroupsUI.addFolderFlow(ctx.group_id, flow_opts) end },
    }
    if GroupsUI.hasCollections() then
        rows[#rows + 1] = { text = _("Add from a collection…"),
            callback = function() GroupsUI.addCollectionFlow(ctx.group_id, flow_opts) end }
    end
    rows[#rows + 1] = { text = _("Add from series, author or keyword…"),
        callback = function() GroupsUI.addDetailsFlow(ctx.group_id, flow_opts) end }
    rows[#rows + 1] = { text = T(_("Kind: %1…"), GroupsUI.kindLabel(BookGroups.kindOf(group))),
        callback = function() GroupsUI.showKindDialog(ctx.group_id, flow_opts) end }
    rows[#rows + 1] = { text = GroupsUI.syncRowLabel(ctx.group_id),
        callback = function() GroupsUI.showSyncDialog(ctx.group_id, flow_opts) end }
    rows[#rows + 1] = { text = _("Rename…"),
        callback = function() GroupsUI.renameFlow(ctx.group_id, flow_opts) end }
    rows[#rows + 1] = { text = _("Delete group…"),
        callback = function() GroupsUI.deleteFlow(ctx.group_id, flow_opts) end }
    anchoredMenu(menu, rows, ctx.plugin)
end

--- Close the hub. opts.silent = do not run on_close (code-driven closes).
function GroupPage.close(opts) closePage("", opts) end

-- The hub of a group that follows something is on the screen: one look at
-- everything it follows, and the rows again when that changed what they say
local function lookAtOwn(ctx)
    if GroupPage._ctx ~= ctx then return end
    local BookGroups, GroupSync = groups(), sync()
    -- How many of its books the rows mark as gone, and how many as in sync
    local function marks()
        local group = BookGroups.byId(ctx.group_id)
        local came = 0
        for _path in pairs(BookGroups.fromSources(group) or {}) do came = came + 1 end
        return (group and #GroupSync.goneFrom(group) or 0) .. "/" .. came
    end
    local before = marks()
    GroupSync.lookAt(ctx.group_id, { plugin = ctx.plugin, ui = ctx.ui }, {
        still = function() return GroupPage._ctx == ctx end,
    }, function(joined)
        if #joined > 0 then
            UIManager:show(require("koassistant.ui.notice"):new{
                text = GroupSync.joinedText(ctx.group_id, joined),
            })
        end
        if #joined > 0 or marks() ~= before then refreshPage("", ctx) end
    end)
end

-- The hub is on the screen: the members of whose X-Ray the results' index
-- says nothing (it was written before it kept that) are looked at once, and
-- the rows again
local function learnReaches(ctx)
    local ActionCache = require("koassistant.artifacts.action_cache")
    local due = {}
    for _idx, path in ipairs(groups().byId(ctx.group_id).books) do
        if ActionCache.xrayReach(path) == nil and groups().fileExists(path) then due[#due + 1] = path end
    end
    oneByOne("", ctx, due, function(path, go_on)
        ActionCache.refreshIndex(path, { no_flush = true })
        go_on()
    end, function()
        G_reader_settings:flush()
        refreshPage("", ctx)
    end)
end

--- Show (or refresh) the hub for one group.
--- @param opts table { group_id (required), plugin, ui, on_close, front,
---   enable_emoji (nil = the icons setting), file (the book the hub is
---   opened for: a later volume of its series is held back, B591) }
function GroupPage.show(opts)
    local group_id = opts and opts.group_id
    if not group_id then return end
    if not groups().byId(group_id) then
        -- Gone (the delete flow's reopen lands here): drop the page and hand
        -- control back the way the old screen did
        local on_close = (GroupPage._ctx and GroupPage._ctx.on_close) or opts.on_close
        GroupPage.close({ silent = true })
        if on_close then on_close() end
        return
    end
    logger.dbg("KOAssistant GroupHub: show", group_id)
    -- (asked for from over the group's X-Ray: that page lies on the hub)
    require("koassistant.books.series_page").close()
    local page = {
        key = group_id, group_id = group_id, plugin = opts.plugin, ui = opts.ui,
        file = opts.file, on_close = opts.on_close, front = opts.front,
        enable_emoji = emojiSetting(opts.plugin, opts.enable_emoji),
    }
    local fresh = openPage("", page, hubBuild, {
        hamburger = hubHamburger,
        on_return = function(ctx)
            -- Up = the Groups list: refreshed underneath when the hub was
            -- opened from it, fresh otherwise (on_close stays unrun: this is
            -- navigation, not a close)
            GroupPage.close({ silent = true })
            GroupPage.showList({ plugin = ctx.plugin, ui = ctx.ui, enable_emoji = ctx.enable_emoji })
        end,
    })
    if not fresh then return end
    learnReaches(page)
    if groups().followOf(group_id) then
        UIManager:scheduleIn(AFTER_PAINT_S, function() lookAtOwn(page) end)
    end
end

-- ---------------------------------------------------------------- the list
local function listOpts(ctx)
    return { plugin = ctx.plugin, ui = ctx.ui, enable_emoji = ctx.enable_emoji }
end

-- Hold on a group row = the group's management popup with the move arrows
-- (GroupsUI.showGroupDialog); its flows refresh THIS list, since no hub is
-- open underneath
local function listHold(ctx, group_id)
    groupsUI().showGroupDialog(group_id, {
        plugin = ctx.plugin, ui = ctx.ui, arrows = true,
        after = function() GroupPage.showList(listOpts(ctx)) end,
    })
end

local function listHamburger(ctx, menu)
    local ButtonDialog = require("ui/widget/buttondialog")
    local GroupsUI = groupsUI()
    local flow_opts = { plugin = ctx.plugin, ui = ctx.ui }
    GroupPage._list_stale = true
    local rows = {
        { text = _("New group…"), callback = function() GroupsUI.newGroupFlow(flow_opts) end },
        { text = _("New group from folder…"),
            callback = function() GroupsUI.newGroupFromFolderFlow(flow_opts) end },
    }
    if GroupsUI.hasCollections() then
        rows[#rows + 1] = { text = _("New group from collection…"),
            callback = function() GroupsUI.newGroupFromCollectionFlow(flow_opts) end }
    end
    rows[#rows + 1] = { text = _("New group from series, author or keyword…"),
        callback = function() GroupsUI.newGroupFromDetailsFlow(flow_opts) end }
    local open_file = ctx.ui and ctx.ui.document and ctx.ui.document.file
    if open_file then
        rows[#rows + 1] = { text = _("New group with this book…"),
            callback = function() GroupsUI.newGroupWithBookFlow(open_file, flow_opts) end }
    end
    -- One-shot sorts (round 6: by name or by kind): each rewrites the stored
    -- order once; moving by hand goes on working afterwards. The picker's own
    -- line stands in for a confirm.
    rows[#rows + 1] = { text = _("Sort groups…"), enabled = #groups().all() > 1,
        callback = function()
            local sort_dialog
            local function by(mode, label)
                return {{ text = label, callback = function()
                    UIManager:close(sort_dialog)
                    groups().sortGroups(mode, GroupsUI.displayName)
                    GroupPage.showList(listOpts(ctx))
                end }}
            end
            sort_dialog = ButtonDialog:new{
                title = _("Sort groups") .. "\n" .. _("You can still move them by hand afterwards."),
                buttons = {
                    by("name", _("By name")),
                    by("kind", _("By kind, then name")),
                    {{ text = _("Cancel"), callback = function() UIManager:close(sort_dialog) end }},
                },
            }
            UIManager:show(sort_dialog)
        end }
    anchoredMenu(menu, rows, ctx.plugin)
end

local function listBuild(ctx)
    local BookGroups = groups()
    local GroupsUI = groupsUI()
    local items = {}
    local em = ctx.enable_emoji
    local list = BookGroups.all()
    if #list > 0 then
        items[#items + 1] = {
            text = _("Tap a group for its hub. Hold it to move, rename or delete it."),
            dim = true,
            callback = function() end,
        }
    end
    for _idx, group in ipairs(list) do
        local captured = group
        local kind = BookGroups.kindOf(captured)
        local new_books = BookGroups.newCount(captured)
        items[#items + 1] = {
            text = E(kindEmoji(kind), GroupsUI.displayName(captured), em),
            mandatory = kindCount(kind, #captured.books)
                .. (new_books > 0 and " \u{00B7} " .. T(_("%1 new"), new_books) or ""),
            callback = function()
                GroupsUI.showGroup(captured.id, { plugin = ctx.plugin, ui = ctx.ui,
                    front = true, enable_emoji = em })
            end,
            hold_callback = function() listHold(ctx, captured.id) end,
        }
    end
    if #list == 0 then
        items[#items + 1] = {
            text = _("No groups yet. A group is an ordered set of books: a series, an author, a project."),
            dim = true,
            callback = function() end,
        }
    end
    local flow_opts = { plugin = ctx.plugin, ui = ctx.ui }
    local function row(text, fn)
        items[#items + 1] = { text = text, callback = fn }
    end
    row(E("\u{2795}", _("New group…"), em), function() GroupsUI.newGroupFlow(flow_opts) end)
    row(E("\u{2795}", _("New group from folder…"), em),
        function() GroupsUI.newGroupFromFolderFlow(flow_opts) end)
    if GroupsUI.hasCollections() then
        row(E("\u{2795}", _("New group from collection…"), em),
            function() GroupsUI.newGroupFromCollectionFlow(flow_opts) end)
    end
    row(E("\u{2795}", _("New group from series, author or keyword…"), em),
        function() GroupsUI.newGroupFromDetailsFlow(flow_opts) end)
    local open_file = ctx.ui and ctx.ui.document and ctx.ui.document.file
    if open_file then
        row(E("\u{2795}", _("New group with this book…"), em),
            function() GroupsUI.newGroupWithBookFlow(open_file, flow_opts) end)
        -- P5 item 7: the open book's series tag, one tap to a group named
        -- after it (then the find-the-rest scan)
        local series_row = GroupsUI.seriesRowFor(open_file, flow_opts)
        if series_row then row(E("\u{2795}", series_row.text, em), series_row.callback) end
    end
    return { title = _("Groups"), items = items }
end

--- Close the list. opts.silent = do not run on_close.
function GroupPage.closeList(opts) closePage("_list", opts) end

-- The list is on the screen: every group that follows something is looked
-- at, one at a time with room for a touch between two, and the rows are built
-- again at the end when books joined. The ones whose books have to be asked
-- what they say come last: that can take minutes, the first time
local function lookAtAll(ctx)
    local due, slow = {}, {}
    for _idx, group in ipairs(groups().all()) do
        local list
        for _s, source in ipairs(groups().sourcesOf(group)) do
            list = (source.kind == "data" or list == slow) and slow or due
        end
        if list then table.insert(list, group.id) end
    end
    -- (a place several of them look in is listed once)
    local how = { listed = {}, still = function() return GroupPage._list_ctx == ctx end }
    local function look(list, done)
        local any = false
        if #list == 0 then return done() end
        oneByOne("_list", ctx, list, function(id, go_on)
            sync().lookAt(id, { plugin = ctx.plugin, ui = ctx.ui }, how, function(joined)
                if #joined > 0 then any = true end
                go_on()
            end)
        end, function()
            if any then refreshPage("_list", ctx) end
            done()
        end)
    end
    look(due, function() look(slow, function() end) end)
end

--- Show (or refresh) the Groups list.
--- @param opts table { plugin, ui, on_close, front, enable_emoji }
function GroupPage.showList(opts)
    opts = opts or {}
    logger.dbg("KOAssistant GroupHub: list")
    local page = {
        key = "list", plugin = opts.plugin, ui = opts.ui,
        on_close = opts.on_close, front = opts.front,
        enable_emoji = emojiSetting(opts.plugin, opts.enable_emoji),
    }
    if openPage("_list", page, listBuild, { hamburger = listHamburger }) then lookAtAll(page) end
end

-- ---------------------------------------------------------------- the values
-- What the books of a place name, as KOReader lists it for a collection: the
-- value and the number of its books. The ones a single book names stand last
local function valuesBuild(ctx)
    local paths, left = ctx.books()
    local values = require("koassistant.books.book_details").values(ctx.field, paths)
    local items, alone = {}, {}
    if left > 0 then
        items[1] = { text = T(_("%1 book(s) are not read yet. Tap to go on."), left), callback = ctx.on_more }
    end
    for _idx, entry in ipairs(values) do
        local captured = entry
        local several = #captured.paths > 1
        local count = several and T(_("%1 books"), #captured.paths) or nil
        -- Tapped, it leads to the group there is
        if groups().followerOf({ kind = "data", field = ctx.field, value = captured.value,
            path = ctx.place.path, name = ctx.place.name }) then
            count = count and T(_("%1 · has a group"), count) or _("has a group")
        end
        table.insert(several and items or alone, {
            text = captured.value,
            mandatory = count,
            callback = function() ctx.on_pick(captured.value, captured.paths) end,
        })
    end
    if #alone > 0 then
        items[#items + 1] = { text = _("In one book each"), bold = true, separator = true, callback = function() end }
        for _idx, item in ipairs(alone) do items[#items + 1] = item end
    end
    local name = ctx.field == "series" and _("Series") or ctx.field == "authors" and _("Authors") or _("Keywords")
    return {
        title = T(_("%1 (%2)"), name, #values),
        subtitle = require("koassistant.books.book_details_ui").placeLabel(ctx.place),
        items = items,
    }
end

--- The series, authors or keywords to pick one from (book_details_ui.lua asks
--- for it and stays under it).
--- @param opts table { plugin, ui, field, place = where they were looked for,
---   books = function -> paths, how many of them are not read yet, on_pick =
---   function(value, paths), on_more = function, reads the rest }
function GroupPage.showValues(opts)
    opts.key, opts.front = opts.field, true
    openPage("_values", opts, valuesBuild)
end

--- The rows again: more books were read.
function GroupPage.refreshValues() refreshPage("_values", GroupPage._values_ctx) end

--- Close it. opts.silent as for the hub.
function GroupPage.closeValues(opts) closePage("_values", opts) end

return GroupPage
