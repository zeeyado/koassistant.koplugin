--[[--
Book groups manager UI (xray_ecosystem_plan.md item 46, ref #90).

Small ButtonDialog stack over koassistant_book_groups.lua:
- showManager: since G0 round 2 the GROUPS LIST page (koassistant/books/group_page.lua
  showList) whose rows call the create flows this file exports (newGroupFlow,
  newGroupFromFolderFlow, newGroupWithBookFlow, seriesRowFor); the old
  ButtonDialog manager is retired.
- showGroup: since G0 (2026-09-06, docs/group_hub_plan.md) the GROUP HUB —
  koassistant/books/group_page.lua, a full-screen Menu in the Book Hub's shape —
  whose rows call the flows this file exports (addBooksFlow, addFolderFlow,
  renameFlow, deleteFlow, showMoveDialog) and whose hamburger opens
  showGroupDialog, the group's management popup (also the Groups list's hold;
  G0 round 4). The old ButtonDialog screen is retired; every flow still ends
  with GroupsUI.showGroup, which refreshes the hub in place, or with the
  caller's own `opts.after` refresh (the list).
- showBookRow: the Book Settings entry — this book's memberships, join/create.
- showSyncDialog: what the group keeps in step with (a folder, a collection, or
  a series, an author or a keyword from the books' metadata, B105): the tick
  when a group is made from one, the hub's row, the ☰ menus. The look itself is
  koassistant/books/group_sync.lua, the picking of a series, an author or a
  keyword koassistant/books/book_details_ui.lua.

Entry points: main menu row (settings schema "book_groups"), Book Settings
row, and the cross-book merge picker footer.
]]

local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant.core.gettext")

local GroupsUI = {}

local function groups() return require("koassistant.books.book_groups") end
local function sync() return require("koassistant.books.group_sync") end
local function bookDetails() return require("koassistant.books.book_details") end
local function detailsUI() return require("koassistant.books.book_details_ui") end

--- Display name for a group (A3): "?" is the store's unnamed placeholder
--- (create("") — auto-named on first add), and it leaked as a bare "?" on
--- every surface that read `group.name` raw. EVERY surface naming a group
--- must route through this. Accepts a group table or a raw name string
--- (orderCandidates annotations carry the raw name).
function GroupsUI.displayName(g)
    local name = (type(g) == "table") and g.name or g
    if type(name) == "string" and name ~= "" and name ~= "?" then return name end
    return _("(unnamed)")
end
local displayName = GroupsUI.displayName

--- Book Settings row value: "None", "Name", or "Name +2".
function GroupsUI.rowLabel(path)
    local list = groups().groupsFor(path)
    if #list == 0 then return _("None") end
    local label = displayName(list[1])
    if #list > 1 then label = label .. " +" .. (#list - 1) end
    return label
end

-- Tick boxes under a dialog's text: KOReader's own, as its search box has
-- them. `ticks` = { { id, text, checked, unshown = what holds on a KOReader
-- whose dialog takes none }, ... }. Returns ticked(id), read when it is asked.
local function addTicks(dialog, ticks)
    local boxes, state = {}, {}
    for _idx, t in ipairs(ticks or {}) do
        if type(dialog.addWidget) == "function" then
            local box
            box = require("ui/widget/checkbutton"):new{
                text = t.text,
                checked = t.checked,
                parent = dialog,
                callback = function() end,
            }
            boxes[t.id] = box
            dialog:addWidget(box)
        else
            state[t.id] = t.unshown
        end
    end
    return function(id)
        if boxes[id] then return boxes[id].checked == true end
        return state[id] == true
    end
end

local function promptName(title, initial, on_done, on_cancel, popts)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog, ticked
    dialog = InputDialog:new{
        title = title,
        input = initial or "",
        description = popts and popts.description or nil,
        buttons = {{
            { text = _("Cancel"), id = "close",
                callback = function()
                    UIManager:close(dialog)
                    if on_cancel then on_cancel() end
                end },
            { text = _("Save"), is_enter_default = true,
                callback = function()
                    local name = dialog:getInputText()
                    UIManager:close(dialog)
                    if name and name ~= "" then
                        on_done(name, ticked)
                    elseif popts and popts.allow_empty then
                        -- Kenken QoL (#90): CJK typing is painful — an empty
                        -- name is allowed and auto-filled from the first book
                        on_done("", ticked)
                    elseif on_cancel then
                        on_cancel()
                    end
                end },
        }},
    }
    ticked = addTicks(dialog, popts and popts.ticks)
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- Short name for a group kind (round 30). Kept SHORT: three of these share
--- one row with a ●/○ marker each.
--- @param kind string
--- @return string
function GroupsUI.kindLabel(kind)
    local BookGroups = groups()
    if kind == BookGroups.KIND_PROJECT then return _("Project") end
    if kind == BookGroups.KIND_PLAIN then return _("Plain") end
    return _("Series")
end

--- What each kind actually DOES — the same sentence in the picker and under the
--- group title, so the choice is never a guess.
--- @param kind string
--- @return string
function GroupsUI.kindDescription(kind)
    local BookGroups = groups()
    -- B394 slice 1: each sentence true of what the code does. The project
    -- text used to say "nothing is carried forward automatically", while a
    -- project has seeded every member's carried list from every other member
    -- since 2026-09-02.
    if kind == BookGroups.KIND_PROJECT then
        return _("Books on one subject, in no order. What each book's X-Ray knows is carried into every other book on its own. Nothing is held back, except the later books of a series you are reading.")
    end
    if kind == BookGroups.KIND_PLAIN then
        return _("Just a list. The books share a hub, a group chat and group settings. Nothing is carried between their X-Rays; an AI merge between any two is still available.")
    end
    return _("Books in reading order, one continued story. What the earlier books' X-Rays know is carried into the later books on its own. A later book stays out of reach until the books before it are read.")
end

-- Kind step at creation (A3): every new group used to be silently a SERIES,
-- so the next X-Ray create offered sequence folds on e.g. an author
-- collection — token-spending wrong offers. One 3-button step right after
-- the name; tap-outside keeps the series default (what every pre-existing
-- group is), and the group screen shown next carries the full sentence plus
-- the kind switch, so a mis-pick is visible and fixable in place. `outside` =
-- the kind a tap outside stands for, where a series is not the likely one.
local function promptKind(on_done, outside)
    local ButtonDialog = require("ui/widget/buttondialog")
    local BookGroups = groups()
    local dialog
    local rows = {}
    for _idx, k in ipairs({ BookGroups.KIND_SERIES, BookGroups.KIND_PROJECT,
            BookGroups.KIND_PLAIN }) do
        local captured = k
        rows[#rows + 1] = {{
            text = GroupsUI.kindLabel(captured),
            callback = function()
                UIManager:close(dialog)
                on_done(captured)
            end,
        }}
    end
    dialog = ButtonDialog:new{
        title = _("What kind of group?") .. "\n"
            .. _("Series: reading order, one story. Earlier books' knowledge is carried forward.") .. "\n"
            .. _("Project: one subject, no order. Knowledge is carried between all the books.") .. "\n"
            .. _("Plain: just a list. Nothing is carried."),
        buttons = rows,
        tap_close_callback = function() on_done(outside or BookGroups.KIND_SERIES) end,
    }
    UIManager:show(dialog)
end

-- Shared creation tail: kind step, then create — the kind is asked BEFORE
-- the store write so a dismissed step still completes as a plain series
-- create rather than leaving a half-configured group behind a closed dialog.
local function createWithKind(name, after, outside)
    promptKind(function(kind)
        local BookGroups = groups()
        local group = BookGroups.create(name)
        if kind ~= BookGroups.KIND_SERIES then
            BookGroups.setKind(group.id, kind)
        end
        require("koassistant.core.logger").dbg("KOAssistant Groups: created",
            group.id, "kind=", tostring(kind))
        after(group)
    end, outside)
end

--- Any KOReader collection exists (the collection rows' gate). The
--- collection helpers live in koassistant/ui/book_picker.lua since round 7 —
--- the picker browses collections as a source, the flows below reuse its
--- pickCollection / collectionBooks.
function GroupsUI.hasCollections()
    return require("koassistant.ui.book_picker").hasCollections()
end

-- The suggest row (nil when there is nothing to suggest): the book's own
-- metadata names a series, and one tap starts the flow that finds the others
-- and makes the group. Not once a group has the series' name or keeps in step
-- with it: the join rows cover that case, a second suggest would only breed
-- duplicates. opts = { plugin, ui, done = where every way out leads };
-- host_close closes the dialog the row sits in.
local function seriesSuggestRow(path, host_close, opts)
    local BookGroups = groups()
    local series = bookDetails().quick(path, opts.ui).series
    local want = BookGroups.normalizeSeries(series)
    if not want then return nil end
    for _idx, g in ipairs(BookGroups.all()) do
        local follow = type(g.follow) == "table" and g.follow.field == "series" and g.follow.value
        if BookGroups.normalizeSeries(g.name) == want
            or follow and BookGroups.normalizeSeries(follow) == want then return nil end
    end
    return {
        text = T(_("New group from series \"%1\"…"), series),
        callback = function()
            host_close()
            GroupsUI.newGroupFromDetailsFlow(opts, { value = series, book = path })
        end,
    }
end

--- Self-refreshing member move dialog (kenken QoL, #90: 30-book reordering).
--- The arrow dialog PERSISTS across presses: each press moves the book,
--- refreshes the group list underneath, and re-shows this dialog with fresh
--- position and enabled state — press-press-press instead of
--- reopen-relocate-press. "Move to position…" jumps directly.
--- opts: same table showGroup received ({ plugin, ui, on_close }).
function GroupsUI.showMoveDialog(group_id, path, opts)
    require("koassistant.core.logger").dbg("KOAssistant Groups: move dialog", group_id, path)
    opts = opts or {}
    local ButtonDialog = require("ui/widget/buttondialog")
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    local i = group and BookGroups.positionOf(group, path)
    if not i then return end
    local n = #group.books
    -- One line's worth: ButtonDialog titles wrap, and a long book title used
    -- to push the buttons down the screen (G0 round 4)
    local title = BookGroups.shortName(BookGroups.displayTitle(path, opts.ui))
    local book_dialog
    -- G0: showGroup refreshes the hub underneath in place
    local function refreshBoth()
        UIManager:close(book_dialog)
        GroupsUI.showGroup(group_id, opts)
        GroupsUI.showMoveDialog(group_id, path, opts)
    end
    book_dialog = ButtonDialog:new{
        title = T(_("%1: position %2 of %3"), title, i, n),
        buttons = {
            {
                { text = "\u{2191}", enabled = i > 1, callback = function()
                    BookGroups.moveBook(group_id, path, -1)
                    refreshBoth()
                end },
                { text = "\u{2193}", enabled = i < n, callback = function()
                    BookGroups.moveBook(group_id, path, 1)
                    refreshBoth()
                end },
            },
            {{ text = _("Move to position…"), callback = function()
                UIManager:close(book_dialog)
                -- SpinWidget (kenken round 5): the KOReader number wheel —
                -- scroll to the slot (hold arrows jump by 5) or tap the value
                -- to type it; beats a bare input field on 30-book groups
                local SpinWidget = require("ui/widget/spinwidget")
                UIManager:show(SpinWidget:new{
                    title_text = T(_("Move \"%1\" to position"), title),
                    info_text = T(_("1-%1 (currently %2)"), n, i),
                    value = i,
                    value_min = 1,
                    value_max = n,
                    value_step = 1,
                    value_hold_step = 5,
                    ok_text = _("Move"),
                    ok_always_enabled = true,
                    callback = function(spin)
                        BookGroups.moveBookTo(group_id, path, spin.value)
                        GroupsUI.showGroup(group_id, opts)
                    end,
                    -- Every way out (Move, Cancel, a tap outside) comes back
                    -- to the move dialog: SpinWidget runs close_callback on
                    -- each close, after the Move callback (B360)
                    close_callback = function()
                        GroupsUI.showMoveDialog(group_id, path, opts)
                    end,
                })
            end }},
            -- Groups double as navigation: jump to the member you want to
            -- work on (device request 2026-08-05)
            {{ text = _("Open this book"), enabled = BookGroups.fileExists(path),
                callback = function()
                    UIManager:close(book_dialog)
                    -- The hub underneath is swept at book open (main.lua)
                    local ReaderUI = require("apps/reader/readerui")
                    if ReaderUI.instance and ReaderUI.instance.document
                        and ReaderUI.instance.document.file == path then
                        -- Already the open book — closing the dialogs reveals it;
                        -- showReader would reload the document from scratch
                        return
                    end
                    ReaderUI:showReader(path)
                end }},
            {{ text = _("Remove from group"), callback = function()
                UIManager:close(book_dialog)
                BookGroups.removeBook(group_id, path)
                -- Its folder still holds it (B105): say that it stays out
                local follow = BookGroups.followOf(group_id)
                if follow and follow.out and follow.out[path] then
                    UIManager:show(require("koassistant.ui.notice"):new{
                        text = _("Taken out. It does not join again by itself."),
                    })
                end
                GroupsUI.showGroup(group_id, opts)
            end }},
            {{ text = _("Done"), callback = function()
                UIManager:close(book_dialog)
            end }},
        },
        shrink_unneeded_width = true,
    }
    UIManager:show(book_dialog)
end

--- The group's management popup (G0 rounds 4+5, maintainer): the member move
--- dialog's shape AND width — narrow (shrink_unneeded_width), one button per
--- row, so the list behind stays readable while a group is moved. Title = the
--- name on one line. Rows: ↑/↓ when opened from the Groups list (opts.arrows),
--- "Kind: X…" → showKindDialog stacked on top, what it keeps in sync with →
--- showSyncDialog stacked too, Rename…, Delete group…, Done.
--- No position line, no "Move to position…" (a list of groups is short). A
--- change re-shows the popup ANCHORED at its own top-left (opts.at). Reached
--- by HOLD on a Groups list row and by the hub's title-bar hamburger.
--- opts: { plugin, ui, after (the host's refresh; nil = the hub's), on_close,
---   arrows, at (internal: the top-left to re-show at) }
function GroupsUI.showGroupDialog(group_id, opts)
    opts = opts or {}
    local ButtonDialog = require("ui/widget/buttondialog")
    local Geom = require("ui/geometry")
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    if not group then return end
    local name = BookGroups.shortName(displayName(group))
    local dialog
    local function refresh()
        if opts.after then opts.after() else GroupsUI.showGroup(group_id, opts) end
    end
    local function reshow()
        local d = dialog.movable and dialog.movable.dimen
        local at = d and { x = d.x, y = d.y } or opts.at
        UIManager:close(dialog)
        refresh()
        local again = {}
        for k, v in pairs(opts) do again[k] = v end
        again.at = at
        GroupsUI.showGroupDialog(group_id, again)
    end
    local function flow(fn)
        return function()
            UIManager:close(dialog)
            fn()
        end
    end
    local rows = {}
    if opts.arrows then
        local i, n = BookGroups.groupIndex(group_id)
        rows[#rows + 1] = {
            { text = "\u{2191}", enabled = i ~= nil and i > 1, callback = function()
                BookGroups.moveGroup(group_id, -1)
                reshow()
            end },
            { text = "\u{2193}", enabled = i ~= nil and i < n, callback = function()
                BookGroups.moveGroup(group_id, 1)
                reshow()
            end },
        }
    end
    rows[#rows + 1] = {{ text = T(_("Kind: %1…"), GroupsUI.kindLabel(BookGroups.kindOf(group))),
        callback = function()
            -- Stacked: this popup stays underneath and re-reads its row when
            -- the kind popup closes (Done or tap-outside)
            GroupsUI.showKindDialog(group_id, opts, reshow)
        end }}
    -- Stacked like the kind: its own popup goes back to this one's row
    rows[#rows + 1] = {{ text = GroupsUI.syncRowLabel(group_id),
        callback = function() GroupsUI.showSyncDialog(group_id, opts, reshow) end }}
    rows[#rows + 1] = {{ text = _("Group settings…"),
        callback = flow(function()
            require("koassistant.books.group_settings").show({
                group_id = group_id, plugin = opts.plugin, ui = opts.ui,
                on_close = refresh,
            })
        end) }}
    rows[#rows + 1] = {{ text = _("Rename…"),
        callback = flow(function() GroupsUI.renameFlow(group_id, opts) end) }}
    rows[#rows + 1] = {{ text = _("Delete group…"),
        callback = flow(function() GroupsUI.deleteFlow(group_id, opts) end) }}
    rows[#rows + 1] = {{ text = _("Done"), callback = function() UIManager:close(dialog) end }}
    local at = opts.at
    dialog = ButtonDialog:new{
        title = name,
        buttons = rows,
        shrink_unneeded_width = true,
        anchor = at and function() return Geom:new{ x = at.x, y = at.y, w = 0, h = 0 }, true end or nil,
    }
    UIManager:show(dialog)
end

--- The kind radio (round 5): the name and the CURRENT kind's description as
--- the title, the three kinds on one row (●/○), Done. A tap sets the kind at
--- once and re-shows this popup anchored at its own top-left, so the
--- description re-reads in place and a longer sentence grows downward
--- instead of re-centering the window. Default width (the row needs it; the
--- management popup underneath is what stays narrow). on_done runs when the
--- popup closes by Done or by a tap outside — the host popup re-reads its
--- "Kind: X…" row there.
function GroupsUI.showKindDialog(group_id, opts, on_done, at)
    opts = opts or {}
    local ButtonDialog = require("ui/widget/buttondialog")
    local Geom = require("ui/geometry")
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    if not group then return end
    local kind = BookGroups.kindOf(group)
    local name = BookGroups.shortName(displayName(group))
    local dialog
    local radio = {}
    for _idx, k in ipairs({ BookGroups.KIND_SERIES, BookGroups.KIND_PROJECT,
            BookGroups.KIND_PLAIN }) do
        local captured = k
        radio[#radio + 1] = {
            text = (captured == kind and "\u{25CF} " or "\u{25CB} ") .. GroupsUI.kindLabel(captured),
            callback = function()
                if captured == kind then return end
                local d = dialog.movable and dialog.movable.dimen
                local pos = d and { x = d.x, y = d.y } or at
                UIManager:close(dialog)
                BookGroups.setKind(group_id, captured)
                if opts.after then opts.after() else GroupsUI.showGroup(group_id, opts) end
                GroupsUI.showKindDialog(group_id, opts, on_done, pos)
            end,
        }
    end
    dialog = ButtonDialog:new{
        title = name .. "\n" .. GroupsUI.kindDescription(kind),
        buttons = {
            radio,
            {{ text = _("Done"), callback = function()
                UIManager:close(dialog)
                if on_done then on_done() end
            end }},
        },
        tap_close_callback = on_done,
        anchor = at and function() return Geom:new{ x = at.x, y = at.y, w = 0, h = 0 }, true end or nil,
    }
    UIManager:show(dialog)
end

--- KOReader's folder chooser: on_folder(path), or on_cancel() on any way out
--- without a pick. start = the folder it opens in, where that is there.
function GroupsUI.chooseFolder(on_folder, on_cancel, start)
    local PathChooser = require("ui/widget/pathchooser")
    local picked = false
    if start and require("libs/libkoreader-lfs").attributes(start, "mode") ~= "directory" then start = nil end
    UIManager:show(PathChooser:new{
        title = _("Select Folder"),
        path = start or G_reader_settings:readSetting("home_dir")
            or require("device").home_dir or require("datastorage"):getDataDir(),
        select_directory = true,
        select_file = false,
        onConfirm = function(folder)
            picked = true
            on_folder(folder)
        end,
        close_callback = function()
            if not picked then on_cancel() end
        end,
    })
end

-- ── What a group keeps in sync with (B105) ──────────────────────────────────

--- The row that opens it, in the ☰ menus and the management popup.
function GroupsUI.syncRowLabel(group_id)
    local follow = groups().followOf(group_id)
    if not follow then return _("Keep in sync…") end
    return T(_("In sync with: %1…"), sync().sourceName(follow, 24))
end

--- The tick that makes a group follow where its books come from.
--- @param source table { kind = "folder" | "collection" | "data", field }
function GroupsUI.syncTick(source, checked)
    local text = _("Keep in sync with this folder: new books join by themselves")
    if source.kind == "collection" then
        text = _("Keep in sync with this collection: new books join by themselves")
    elseif source.field == "series" then
        text = _("Keep in sync with this series: new volumes join by themselves")
    elseif source.field == "authors" then
        text = _("Keep in sync with this author: new books join by themselves")
    elseif source.field then
        text = _("Keep in sync with this keyword: new books join by themselves")
    end
    return { id = "sync", text = text, checked = checked, unshown = false }
end

local function notify(text)
    UIManager:show(require("koassistant.ui.notice"):new{ text = text })
end

-- One look at what the group follows, a word when books joined, then after(the
-- state it found). Over at once, but where books have to be asked what they say:
-- then behind a message. listed = the places read a moment ago (GroupSync.read).
local function lookAndSay(group_id, opts, after, listed)
    detailsUI().wait(function(how, over)
        how.listed = listed
        sync().lookAt(group_id, { plugin = opts.plugin, ui = opts.ui }, how, over)
    end, function(joined, state)
        if #joined > 0 then notify(sync().joinedText(group_id, joined)) end
        after(state)
    end)
end

-- From here on the group follows `source`, and what it lacks joins; then after().
local function followNow(group_id, source, opts, after, listed)
    local BookGroups = groups()
    if not BookGroups.setFollow(group_id, source) then return after() end
    local group = BookGroups.byId(group_id)
    if group.name == "?" or group.name == "" then
        BookGroups.rename(group_id, sync().sourceName(group.follow, 60))
    end
    lookAndSay(group_id, opts, after, listed)
end

-- "Keep in sync with this one?": what joins now, by number, and for a folder
-- whether its subfolders count. on_set() once the group follows it,
-- on_cancel() on every other way out. known = { paths, listed } for a series,
-- an author or a keyword: its books were found already (DetailsUI.pick).
local function askFollow(group_id, source, opts, on_set, on_cancel, known)
    local BookGroups, GroupSync = groups(), sync()
    local ButtonDialog = require("ui/widget/buttondialog")
    local group = BookGroups.byId(group_id)
    if not group then return on_cancel() end
    local is_folder = source.kind == "folder"
    local here = { kind = source.kind, path = source.path, name = source.name }
    local whole = { kind = source.kind, path = source.path, name = source.name, subfolders = is_folder or nil }
    local top, deeper, new_top, new_deeper = 0, 0, 0, 0
    for _idx, p in ipairs(known and known.paths or GroupSync.list(whole) or {}) do
        local new = BookGroups.positionOf(group, p) and 0 or 1
        if not is_folder or BookGroups.sourceHolds(here, p) then
            top, new_top = top + 1, new_top + new
        else
            deeper, new_deeper = deeper + 1, new_deeper + new
        end
    end
    local text
    if top + deeper == 0 then
        text = _("There are no books in it yet. They join as they come.")
    elseif new_top + new_deeper == 0 then
        text = _("All its books are in this group already.")
    elseif new_deeper > 0 then
        text = T(_("%1 book(s) in it and %2 in its subfolders are not in this group yet. They join now, at the end of the list."),
            new_top, new_deeper)
    elseif source.field == "series" then
        text = T(_("%1 book(s) of it are not in this group yet. They join now, each at the place its number gives it."), new_top)
    elseif known then
        text = T(_("%1 book(s) that name it are not in this group yet. They join now, at the end of the list."), new_top)
    else
        text = T(_("%1 book(s) in it are not in this group yet. They join now, at the end of the list."), new_top)
    end
    local title = _("Keep this group in sync with the folder \"%1\"?")
    if source.kind == "collection" then
        title = _("Keep this group in sync with the collection \"%1\"?")
    elseif known then
        title = source.field == "series" and _("Keep this group in sync with the series \"%1\"?")
            or source.field == "authors" and _("Keep this group in sync with the author \"%1\"?")
            or _("Keep this group in sync with the keyword \"%1\"?")
    end
    local ask, ticked
    ask = ButtonDialog:new{
        title = T(title, GroupSync.sourceName(source)) .. "\n" .. text,
        buttons = {
            {{ text = _("Keep in sync"), callback = function()
                local subfolders = is_folder and (deeper == 0 or ticked("subfolders")) or nil
                UIManager:close(ask)
                followNow(group_id, { kind = source.kind, field = source.field, value = source.value,
                    path = source.path, name = source.name, subfolders = subfolders },
                    opts, on_set, known and known.listed)
            end }},
            {{ text = _("Cancel"), callback = function()
                UIManager:close(ask)
                on_cancel()
            end }},
        },
        tap_close_callback = on_cancel,
    }
    ticked = addTicks(ask, deeper > 0
        and { { id = "subfolders", text = _("Subfolders too"), checked = true, unshown = true } } or nil)
    UIManager:show(ask)
end

-- `folder` was picked for a group whose folder is not there any more. When its
-- books lie in the picked one under their old names, the folder was renamed or
-- moved outside KOReader: said and asked, and then everything the plugin keeps
-- by path follows, as after a move made in KOReader (no book twice, the order
-- kept), and moved() runs. No sign of it, or a No, = other().
local function askMoved(group_id, folder, opts, moved, other, on_cancel)
    local GroupSync = sync()
    local before = groups().followOf(group_id)
    local there, had = 0, 0
    if before and before.path and GroupSync.isAway(before) then
        there, had = GroupSync.movedCount(groups().byId(group_id), before.path, folder)
    end
    if there == 0 then return other() end
    local ask
    ask = require("ui/widget/buttondialog"):new{
        title = T(_("%1 of the %2 books from \"%3\" are in this folder under the same names. Was the folder renamed or moved?"),
            there, had, GroupSync.placeName(before)),
        buttons = {
            {{ text = _("Yes, the books keep their places"), callback = function()
                UIManager:close(ask)
                local plugin = opts.plugin
                local _count, changed = require("koassistant.storage.storage_registry").followFolderMove(
                    before.path, folder, plugin and plugin.settings)
                if changed and plugin.updateConfigFromSettings then plugin:updateConfigFromSettings() end
                lookAndSay(group_id, opts, moved)
            end }},
            {{ text = _("No, it is another folder"), callback = function()
                UIManager:close(ask)
                other()
            end }},
            {{ text = _("Cancel"), callback = function()
                UIManager:close(ask)
                on_cancel()
            end }},
        },
        tap_close_callback = on_cancel,
    }
    UIManager:show(ask)
end

--- Pick the folder a group follows. on_set() once it does, on_cancel() on every
--- other way out.
function GroupsUI.followFolderFlow(group_id, opts, on_set, on_cancel)
    GroupsUI.chooseFolder(function(folder)
        folder = require("ffi/util").realpath(folder) or folder
        local function follow()
            askFollow(group_id, { kind = "folder", path = folder }, opts, on_set, on_cancel)
        end
        local before = groups().followOf(group_id)
        if not before or before.kind ~= "folder" then return follow() end
        askMoved(group_id, folder, opts, on_set, follow, on_cancel)
    end, on_cancel)
end

--- Pick the KOReader collection a group follows (on_set, on_cancel: as above).
function GroupsUI.followCollectionFlow(group_id, opts, on_set, on_cancel)
    require("koassistant.ui.book_picker").pickCollection(function(name)
        askFollow(group_id, { kind = "collection", name = name }, opts, on_set, on_cancel)
    end, on_cancel)
end

--- Pick the series, the author or the keyword a group follows (on_set,
--- on_cancel: as above).
function GroupsUI.followDetailsFlow(group_id, opts, on_set, on_cancel)
    local follow = groups().followOf(group_id)
    detailsUI().pick({
        plugin = opts.plugin, ui = opts.ui,
        title = _("Keep in sync with a series, an author or a keyword") .. "\n"
            .. _("Pick one from the metadata of your books. The books that name it join this group."),
        place = follow and follow.kind == "data" and follow or nil,
        on_pick = function(source, paths, finish, listed)
            askFollow(group_id, source, opts, function()
                finish()
                on_set()
            end, function() end, { paths = paths, listed = listed })
        end,
        back = on_cancel,
    })
end

--- What a group keeps in sync with: a folder, a KOReader collection, or a
--- series, an author or a keyword to pick while it follows none; else where its
--- books come from and what can be changed about it. A tap acts at once and the
--- popup comes back with what changed. on_done runs when it closes (nil = the
--- group's hub is refreshed). opts as showGroupDialog takes them.
function GroupsUI.showSyncDialog(group_id, opts, on_done)
    opts = opts or {}
    local ButtonDialog = require("ui/widget/buttondialog")
    local BookGroups, GroupSync = groups(), sync()
    if not BookGroups.byId(group_id) then return end
    -- What the last look found; none in this session yet = look now
    local follow = BookGroups.followOf(group_id)
    local state = follow and GroupSync.stateOf(group_id)
    if follow and GroupSync.isAway(follow) then
        state = "away"
    elseif follow and follow.kind == "data" then
        -- (its books have to be asked what they say: the hub's page does that)
        if state == "away" then state = nil end
    elseif follow and (state == nil or state == "away") then
        lookAndSay(group_id, opts, function(now) state = now end)
        follow = BookGroups.followOf(group_id)
    end
    local group = BookGroups.byId(group_id)
    local dialog
    local function refresh()
        if opts.after then opts.after() else GroupsUI.showGroup(group_id, opts) end
    end
    local function again()
        refresh()
        GroupsUI.showSyncDialog(group_id, opts, on_done)
    end
    local function done()
        if on_done then on_done() else refresh() end
    end
    local rows = {}
    -- `look`: what the group follows changed, so it is looked at before the
    -- popup comes back
    local function row(text, fn, look)
        rows[#rows + 1] = {{ text = text, callback = function()
            UIManager:close(dialog)
            fn()
            if look then
                lookAndSay(group_id, opts, again)
            elseif look == false then
                again()
            end
        end }}
    end
    local function onOff(on) return on and _("On") or _("Off") end
    local title
    if not follow then
        title = BookGroups.shortName(displayName(group)) .. "\n"
            .. _("Pick a folder, a collection, or a series, an author or a keyword from the metadata of your books: its books join this group, and the ones that come later join by themselves.")
        row(_("Choose a folder…"), function() GroupsUI.followFolderFlow(group_id, opts, done, again) end)
        if GroupsUI.hasCollections() then
            row(_("Choose a collection…"), function() GroupsUI.followCollectionFlow(group_id, opts, done, again) end)
        end
        row(_("Choose a series, author or keyword…"), function() GroupsUI.followDetailsFlow(group_id, opts, done, again) end)
    else
        local is_folder, by_word = follow.kind == "folder", follow.kind == "data"
        local name = GroupSync.sourceName(follow)
        if by_word then
            title = GroupSync.label(follow) .. "\n"
            if state == "away" then
                title = title .. T(_("Its books are looked for in \"%1\", which is not there now. If its card is out, nothing changes until it is back. Otherwise pick another place below."),
                    GroupSync.placeName(follow))
            elseif follow.field == "series" then
                title = title .. _("New volumes join at the place their number gives them. A book you take out of the group stays out.")
            else
                title = title .. _("New books join at the end of the list. A book you take out of the group stays out.")
            end
        elseif state == "away" and is_folder then
            title = T(_("The folder \"%1\" is not there now."), name) .. "\n"
                .. _("If its card is out, nothing changes until it is back. If it was renamed or moved, pick it again below: the books keep their places.")
        elseif state == "away" then
            title = T(_("There is no collection \"%1\" any more."), name) .. "\n"
                .. _("The books stay in the group. Pick another one below, or stop.")
        else
            title = GroupSync.label(follow) .. "\n"
                .. _("New books in it join at the end of the list. A book you take out of the group stays out.")
        end
        local note = require("koassistant.books.group_settings").joinNote(group_id)
        if note ~= "" and state ~= "away" then title = title .. " " .. note end
        if is_folder and state ~= "away" then
            row(T(_("Subfolders too: %1"), onOff(follow.subfolders)), function()
                BookGroups.setFollow(group_id, { kind = "folder", path = follow.path,
                    subfolders = not follow.subfolders })
            end, true)
        end
        if by_word then
            rows[#rows + 1] = { detailsUI().placeButton({
                plugin = opts.plugin, place = follow, dialog = function() return dialog end,
            }, function(place)
                UIManager:close(dialog)
                local function look()
                    BookGroups.setFollow(group_id, { kind = "data", field = follow.field, value = follow.value,
                        path = place.path, name = place.name })
                    lookAndSay(group_id, opts, again)
                end
                if not place.path then return look() end
                askMoved(group_id, place.path, opts, again, look, again)
            end) }
        end
        -- (nothing to take while the group sets nothing)
        if follow.settings == false or next(BookGroups.settingsOf(group_id)) ~= nil then
            row(T(_("New books take the group's settings: %1"), onOff(follow.settings ~= false)), function()
                BookGroups.setFollowSettings(group_id, follow.settings == false)
            end, false)
        end
        local gone = state == "here" and BookGroups.goneFromSource(group) or {}
        if #gone > 0 then
            row(T(_("Take out the %1 book(s) that are gone…"), #gone), function()
                local text = T(by_word
                    and _("Take the %1 book(s) that are gone, or whose metadata no longer names \"%2\", out of this group? What you saved for them stays with them.")
                    or _("Take the %1 book(s) that are no longer in \"%2\" out of this group? What you saved for them stays with them."),
                    #gone, name)
                if BookGroups.sharesKnowledge(group) then
                    text = text .. "\n" .. _("The other books' X-Rays drop the entries they carried from them.")
                end
                UIManager:show(require("ui/widget/confirmbox"):new{
                    text = text,
                    ok_text = _("Take out"),
                    ok_callback = function()
                        BookGroups.removeBooks(group_id, gone)
                        again()
                    end,
                    cancel_callback = again,
                })
            end)
        end
        local taken = 0
        for _p in pairs(follow.out or {}) do taken = taken + 1 end
        if taken > 0 and state ~= "away" then
            row(T(_("Bring back the %1 book(s) you took out"), taken), function()
                BookGroups.letBackIn(group_id)
            end, true)
        end
        row(is_folder and _("Another folder…") or _("A folder instead…"),
            function() GroupsUI.followFolderFlow(group_id, opts, done, again) end)
        if GroupsUI.hasCollections() then
            row(follow.kind == "collection" and _("Another collection…") or _("A collection instead…"),
                function() GroupsUI.followCollectionFlow(group_id, opts, done, again) end)
        end
        row(by_word and _("Another series, author or keyword…") or _("A series, author or keyword instead…"),
            function() GroupsUI.followDetailsFlow(group_id, opts, done, again) end)
        row(_("Stop keeping in sync"), function()
            BookGroups.setFollow(group_id, nil)
            notify(_("The books stay in the group. New ones no longer join by themselves."))
            done()
        end)
    end
    rows[#rows + 1] = {{ text = _("Done"), callback = function()
        UIManager:close(dialog)
        done()
    end }}
    dialog = ButtonDialog:new{
        title = title,
        buttons = rows,
        tap_close_callback = done,
    }
    UIManager:show(dialog)
end

--- The group flows (G0, 2026-09-06 — docs/group_hub_plan.md): the old
--- per-group ButtonDialog's actions, factored out so the Group Hub's rows run
--- the SAME code. Each ends where the old dialog's did — with
--- `GroupsUI.showGroup(group_id, opts)`, which now refreshes the hub in place
--- (or hands control back through opts.on_close once the group is gone).
--- opts: { plugin, ui, on_close } as showGroup receives them. G0 round 3:
--- rename / kind / delete also run from the Groups LIST's hold dialog, where
--- no hub is open — those callers pass `opts.after` (the list's refresh) and
--- the flow ends there instead.

-- Round 29: the picker hands back a SET (hash keyed by path), so a plain
-- pairs() loop added books in ARBITRARY order — for a 30-volume folder the
-- reading order came out scrambled, which is the one thing a series group
-- must get right. Adds now go in natural filename order (vol 2 before vol
-- 10) and always APPEND, never splice: a hand-tuned order survives, and
-- one move fixes a stray.
-- Shared tail for every add path: name an unnamed group after its first
-- book (kenken QoL #90 — CJK typing is painful in KOReader), report, reopen.
-- `added` = the paths that joined (G1: the join ask needs them, not a count)
local function addedDone(group_id, opts, added)
    local BookGroups = groups()
    local g = BookGroups.byId(group_id)
    if g and (g.name == "?" or g.name == "") and g.books[1] then
        BookGroups.rename(group_id, BookGroups.displayTitle(g.books[1], opts.ui))
    end
    if added and #added > 0 then
        UIManager:show(require("koassistant.ui.notice"):new{
            text = T(_("Added %1 book(s)."), #added),
        })
    end
    GroupsUI.showGroup(group_id, opts)
    -- G1 (Q-A, "ask on add"): a group that sets values asks once per batch
    if added and #added > 0 then
        require("koassistant.books.group_settings").offerJoin(group_id, added,
            { plugin = opts.plugin, ui = opts.ui },
            function() GroupsUI.showGroup(group_id, opts) end)
    end
end
local function addSelected(group_id, opts, selected_files, after_add)
    local BookPicker = require("koassistant.ui.book_picker")
    local BookGroups = groups()
    local added = BookGroups.addBooks(group_id, BookPicker.orderedSelection(selected_files))
    if after_add then after_add() end
    addedDone(group_id, opts, added)
end

-- "Keep in sync" in the question before a folder or a collection is added to
-- a group that follows nothing yet (B105); ticked while the group is empty,
-- since then it is being made from it. Returns keepInSync(paths), for after
-- the books are in: what was listed and not chosen counts as taken out.
local function offerSyncTick(dialog, group_id, source)
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    if not group or BookGroups.followOf(group_id) then return function() end end
    local ticked = addTicks(dialog, { GroupsUI.syncTick(source, #group.books == 0) })
    return function(paths)
        if not ticked("sync") then return end
        BookGroups.setFollow(group_id, source)
        BookGroups.leaveOut(group_id, paths)
    end
end

-- B407: every picker a hub's add row opens stays on that row's source
-- (fixed_source). "Add from history…" used to open a picker whose menu also
-- browsed folders and collections, so the row's name was untrue and the two
-- rows under it were the same thing twice.
function GroupsUI.addBooksFlow(group_id, opts)
    local BookPicker = require("koassistant.ui.book_picker")
    BookPicker:show({
        fixed_source = true,
        on_confirm = function(selected_files) addSelected(group_id, opts, selected_files) end,
        on_close = function() GroupsUI.showGroup(group_id, opts) end,
    })
end

-- Kenken (#90): "designate a folder as a group" without ticking every box.
-- Round 29 second pass (maintainer: adding a library SCAN folder shows no
-- list, why does this?): because a scan folder stores the FOLDER PATH and
-- re-resolves it per request, while a group stores MEMBER PATHS and must
-- enumerate. So enumerate silently: chooser → one confirm naming the count
-- → done. No list. The confirm stays because this appends to a possibly
-- hand-ordered group and a mis-tapped folder could add hundreds of books;
-- curated picking is what "Add from history…" above is for.
-- The group follows the folder afterwards when the tick in that question
-- says so (B105).
-- B405: the same chooser adds ONE book. A book that is not in the history
-- took nine taps through "Add books…" (the picker, its menu, the folder, a
-- tick, the menu again, confirm); here it is the browse and two taps.
function GroupsUI.addFolderFlow(group_id, opts)
    local BookGroups = groups()
    local PathChooser = require("ui/widget/pathchooser")
    local Device = require("device")
    local DataStorage = require("datastorage")
    local picked = false
    UIManager:show(PathChooser:new{
        title = _("Tap a book, or long-press a folder for all its books"),
        path = G_reader_settings:readSetting("home_dir")
            or Device.home_dir or DataStorage:getDataDir(),
        select_directory = true,
        select_file = true,
        file_filter = function(filename)
            return require("document/documentregistry"):hasProvider(filename)
        end,
        -- KOReader's chooser answers only a long-press on a file; a tap asks
        -- its "Choose this file?" here too
        onMenuSelect = function(chooser, item)
            if item and item.is_file then return chooser:onMenuHold(item) end
            return PathChooser.onMenuSelect(chooser, item)
        end,
        onConfirm = function(folder)
            picked = true
            if require("libs/libkoreader-lfs").attributes(folder, "mode") == "file" then
                local added = {}
                if BookGroups.addBook(group_id, folder) then
                    added[1] = folder
                else
                    UIManager:show(require("koassistant.ui.notice"):new{
                        text = _("That book is already in this group."),
                    })
                end
                addedDone(group_id, opts, added)
                return
            end
            local BookPicker = require("koassistant.ui.book_picker")
            local paths, err = BookPicker.listFolderBooks(folder)
            if not paths or #paths == 0 then
                UIManager:show(require("ui/widget/infomessage"):new{
                    text = err or T(_("No books found in:\n%1"), folder),
                    timeout = 3,
                })
                GroupsUI.showGroup(group_id, opts)
                return
            end
            -- Three ways out, because "all of them" is the common case
            -- but not the only one: add everything, open the picker with
            -- everything already ticked so a few can be dropped, or back
            -- out. The picker arm is why BookPicker keeps `select_all`.
            local ButtonDialog = require("ui/widget/buttondialog")
            local ask, keepInSync
            ask = ButtonDialog:new{
                title = T(_("Add %1 book(s) from \"%2\" to this group, in filename order?"),
                    #paths, folder:match("([^/]+)/?$") or folder),
                buttons = {
                    {{ text = T(_("Add all (%1)"), #paths), callback = function()
                        UIManager:close(ask)
                        local added = BookGroups.addBooks(group_id, paths)
                        keepInSync(paths)
                        addedDone(group_id, opts, added)
                    end }},
                    {{ text = _("Choose which…"), callback = function()
                        UIManager:close(ask)
                        BookPicker:show({
                            initial_source = folder,
                            select_all = true,
                            fixed_source = true,
                            on_confirm = function(selected_files)
                                addSelected(group_id, opts, selected_files, function() keepInSync(paths) end)
                            end,
                            on_close = function() GroupsUI.showGroup(group_id, opts) end,
                        })
                    end }},
                    {{ text = _("Cancel"), callback = function()
                        UIManager:close(ask)
                        GroupsUI.showGroup(group_id, opts)
                    end }},
                },
            }
            keepInSync = offerSyncTick(ask, group_id, { kind = "folder", path = folder, subfolders = true })
            UIManager:show(ask)
        end,
        close_callback = function()
            if not picked then GroupsUI.showGroup(group_id, opts) end
        end,
    })
end

-- Round 6: a collection as the source — the folder flow's shape, in the
-- COLLECTION's order; round 7: "Choose which…" opens the picker on the
-- collection source with everything ticked, like the folder arm
function GroupsUI.addCollectionFlow(group_id, opts)
    local BookGroups = groups()
    local BookPicker = require("koassistant.ui.book_picker")
    BookPicker.pickCollection(function(name, label, paths)
        if #paths == 0 then
            UIManager:show(require("ui/widget/infomessage"):new{
                text = T(_("No books in the collection \"%1\"."), label),
                timeout = 3,
            })
            GroupsUI.showGroup(group_id, opts)
            return
        end
        local ButtonDialog = require("ui/widget/buttondialog")
        local ask, keepInSync
        ask = ButtonDialog:new{
            title = T(_("Add %1 book(s) from the collection \"%2\" to this group, in the collection's order?"),
                #paths, label),
            buttons = {
                {{ text = T(_("Add all (%1)"), #paths), callback = function()
                    UIManager:close(ask)
                    local added = BookGroups.addBooks(group_id, paths)
                    keepInSync(paths)
                    addedDone(group_id, opts, added)
                end }},
                {{ text = _("Choose which…"), callback = function()
                    UIManager:close(ask)
                    BookPicker:show({
                        initial_source = BookPicker.COLLECTION_PREFIX .. name,
                        select_all = true,
                        fixed_source = true,
                        on_confirm = function(selected_files)
                            addSelected(group_id, opts, selected_files, function() keepInSync(paths) end)
                        end,
                        on_close = function() GroupsUI.showGroup(group_id, opts) end,
                    })
                end }},
                {{ text = _("Cancel"), callback = function()
                    UIManager:close(ask)
                    GroupsUI.showGroup(group_id, opts)
                end }},
            },
        }
        keepInSync = offerSyncTick(ask, group_id, { kind = "collection", name = name })
        UIManager:show(ask)
    end, function() GroupsUI.showGroup(group_id, opts) end)
end

-- Where a flow lands: the hub's in-place refresh, or the caller's own
-- refresh (the Groups list) when it passed one
local function flowDone(group_id, opts)
    if opts and opts.after then opts.after() return end
    GroupsUI.showGroup(group_id, opts)
end

function GroupsUI.renameFlow(group_id, opts)
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    if not group then return end
    -- Prefill skips the "?" placeholder — nothing worth editing in it
    promptName(_("Rename group"), group.name ~= "?" and group.name or "",
        function(name)
            BookGroups.rename(group_id, name)
            flowDone(group_id, opts)
        end, function() flowDone(group_id, opts) end)
end

function GroupsUI.deleteFlow(group_id, opts)
    local ButtonDialog = require("ui/widget/buttondialog")
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    if not group then return end
    local confirm
    -- B536: a series or a project carried entries between its books, and
    -- those follow the group
    local title = BookGroups.sharesKnowledge(group)
        and T(_("Delete the group \"%1\"?\nThe books and their artifacts stay. Their X-Rays drop the entries they carried from each other; what an AI merge added stays."), displayName(group))
        or T(_("Delete the group \"%1\"?\nBooks and their artifacts are not touched. Only the grouping is removed."), displayName(group))
    confirm = ButtonDialog:new{
        title = title,
        buttons = {
            {{ text = _("Delete"), callback = function()
                UIManager:close(confirm)
                BookGroups.remove(group_id)
                -- The hub finds the group gone and hands control back
                -- (on_close); the list just refreshes
                flowDone(group_id, opts)
            end }},
            {{ text = _("Cancel"), callback = function()
                UIManager:close(confirm)
            end }},
        },
    }
    UIManager:show(confirm)
end

--- One of several groups: on_pick(group). A single one is no question.
function GroupsUI.chooseGroup(list, on_pick)
    if #list == 1 then return on_pick(list[1]) end
    local dialog
    local rows = {}
    for _idx, group in ipairs(list) do
        local captured = group
        rows[#rows + 1] = {{
            text = T(_("%1 (%2 books)"), displayName(captured), #captured.books),
            align = "left",
            callback = function()
                UIManager:close(dialog)
                on_pick(captured)
            end,
        }}
    end
    rows[#rows + 1] = {{ text = _("Cancel"), callback = function() UIManager:close(dialog) end }}
    dialog = require("ui/widget/buttondialog"):new{ title = _("Which group?"), buttons = rows }
    UIManager:show(dialog)
end

-- A book of two series goes by the order of the one that stands higher in the
-- Groups list (BookGroups.seriesOf, B419). The lower one says so in its hub.

--- The hub's row for it, or nil when this group's order counts for all of its
--- books.
--- @param group table
--- @return string|nil
function GroupsUI.orderRowLabel(group)
    local above = groups().seriesAbove(group)
    if #above == 0 then return nil end
    if #above > 1 then return _("X-Rays go by the order of other series…") end
    return T(_("X-Rays go by the order of \"%1\"…"), groups().shortName(displayName(above[1].group), 24))
end

--- What that means, and the way to turn it round.
--- @param opts table the hub's: { plugin, ui, on_close }
function GroupsUI.showOrderDialog(group_id, opts)
    local BookGroups = groups()
    local group = BookGroups.byId(group_id)
    local above = group and BookGroups.seriesAbove(group) or {}
    if #above == 0 then return end
    local dialog
    local names, count, top = {}, 0, nil
    for i, row in ipairs(above) do
        names[i] = "\"" .. displayName(row.group) .. "\""
        count = count + row.count
        local at = BookGroups.groupIndex(row.group.id)
        top = math.min(top or at, at)
    end
    local rows = { {{ text = _("Go by this order instead"), callback = function()
        UIManager:close(dialog)
        BookGroups.moveGroupTo(group_id, top)
        GroupsUI.showGroup(group_id, opts)
        notify(T(_("X-Rays now go by the order of \"%1\"."), displayName(group)))
    end }} }
    for i, row in ipairs(above) do
        rows[#rows + 1] = {{ text = T(_("Open %1"), names[i]), callback = function()
            UIManager:close(dialog)
            GroupsUI.showGroup(row.group.id, { plugin = opts.plugin, ui = opts.ui, on_close = opts.on_close, front = true })
        end }}
    end
    rows[#rows + 1] = {{ text = _("Close"), callback = function() UIManager:close(dialog) end }}
    dialog = require("ui/widget/buttondialog"):new{
        title = T(_("%1 book(s) here are also in %2, which stands higher in the Groups list."),
                count, table.concat(names, ", "))
            .. "\n\n" .. _("Two series can tell their books in two orders, so the higher one counts: what is carried into a book, and which later books wait, go by it."),
        buttons = rows,
    }
    UIManager:show(dialog)
end

--- Per-group screen = the Group Hub (G0, 2026-09-06): every entry point and
--- every flow's reopen lands here. opts: { plugin, ui, on_close, front } —
--- front = a fresh page on top (entry points); without it an open hub for
--- this group just refreshes in place (the reopen pattern the flows keep).
function GroupsUI.showGroup(group_id, opts)
    opts = opts or {}
    require("koassistant.books.group_page").show({
        group_id = group_id, plugin = opts.plugin, ui = opts.ui, file = opts.file,
        on_close = opts.on_close, front = opts.front,
    })
end

--- A later volume the series holds back from a book (G2; B418, B591): the
--- words beside its row and the confirm before it opens, ONE copy for the
--- "→ Group" popup, the Group Hub's member rows and the browser's lines.
function GroupsUI.laterLabel(title)
    return T(_("%1 (later in the series)"), title)
end

--- @param raw_title string the volume's title, undecorated
--- @param on_open function runs on "Open it"
--- @param include boolean|nil the book is not opened, it joins what a page
---   shows (the series' X-Ray)
function GroupsUI.confirmLaterVolume(raw_title, on_open, include)
    local text = include
        and _("%1 comes later in the series and can reveal what happens in the books before it. Include it anyway?")
        or _("%1 comes later in the series and can reveal what happens in the books before it. Open it anyway?")
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = T(text, raw_title),
        ok_text = include and _("Include it") or _("Open it"),
        ok_callback = on_open,
    })
end

--- The create flows (G0 round 2, 2026-09-06): the old Groups ButtonDialog's
--- actions, factored out so the Groups list page's rows run the SAME code.
--- Each ends where the old dialog's did — with `GroupsUI.showManager(opts)`
--- (now the list's in-place refresh) or with the new group's hub on top.
--- opts: { plugin, ui, on_close }.

function GroupsUI.newGroupFlow(opts)
    promptName(_("New group"), nil, function(name)
        createWithKind(name, function(group)
            GroupsUI.showGroup(group.id, {
                plugin = opts.plugin, ui = opts.ui,
                on_close = function() GroupsUI.showManager(opts) end,
            })
        end)
    end, function() GroupsUI.showManager(opts) end)
end

-- Kenken (#90) round 29 second pass: a folder becomes a group in one go —
-- chooser → name prompt (folder name prefilled, count in the description)
-- → create → every book joins in filename order; curation is what the hub's
-- rows are for. Ticked as shipped: the group follows the folder afterwards
-- (B105), its subfolders too.
function GroupsUI.newGroupFromFolderFlow(opts)
    GroupsUI.chooseFolder(function(folder) GroupsUI.newGroupFromFolder(folder, opts) end,
        function() GroupsUI.showManager(opts) end)
end

--- The same for a folder at hand (openFolder). opts as the create flows take
--- them; opts.done = where every way out leads instead of the Groups list.
function GroupsUI.newGroupFromFolder(folder, opts)
    local BookGroups = groups()
    folder = require("ffi/util").realpath(folder) or folder
    local function back()
        if opts.done then opts.done() else GroupsUI.showManager(opts) end
    end
    local paths, err = require("koassistant.ui.book_picker").listFolderBooks(folder)
    if not paths or #paths == 0 then
        UIManager:show(require("ui/widget/infomessage"):new{
            text = err or T(_("No books found in:\n%1"), folder),
            timeout = 3,
        })
        back()
        return
    end
    -- The folder's own books, and how many more lie in its subfolders
    local top = {}
    for _idx, p in ipairs(paths) do
        if BookGroups.sourceHolds({ kind = "folder", path = folder }, p) then top[#top + 1] = p end
    end
    local deeper = #paths - #top
    local ticks = { GroupsUI.syncTick({ kind = "folder" }, true) }
    if deeper > 0 then
        table.insert(ticks, 1, { id = "subfolders", text = _("Subfolders too"), checked = true, unshown = true })
    end
    promptName(_("New group"), folder:match("([^/]+)/?$") or "", function(name, ticked)
        local whole = deeper == 0 or ticked("subfolders")
        local follow = ticked("sync")
        createWithKind(name, function(group)
            local added = BookGroups.addBooks(group.id, whole and paths or top)
            if follow then
                BookGroups.setFollow(group.id, { kind = "folder", path = folder, subfolders = whole })
            end
            notify(T(_("Added %1 book(s), in filename order."), #added))
            GroupsUI.showGroup(group.id, { plugin = opts.plugin, ui = opts.ui, on_close = back })
        end)
    end, back, {
        description = deeper > 0
            and T(_("%1 book(s) in the folder and %2 in its subfolders. They are added in filename order."), #top, deeper)
            or T(_("%1 book(s) from the folder will be added, in filename order."), #paths),
        ticks = ticks,
    })
end

--- What the file browser's long press on a folder offers (B105): the hub of
--- the group that follows this folder, or a new group made from it.
function GroupsUI.folderRowLabel(folder)
    return #groups().followersOf(folder) > 0 and _("Group Hub") or _("New group from folder…")
end

--- ... and what a tap on it does. opts: { plugin, ui }
function GroupsUI.openFolder(folder, opts)
    local list = groups().followersOf(folder)
    if #list == 0 then
        GroupsUI.newGroupFromFolder(folder, { plugin = opts.plugin, ui = opts.ui, done = function() end })
        return
    end
    GroupsUI.chooseGroup(list, function(group)
        GroupsUI.showGroup(group.id, { plugin = opts.plugin, ui = opts.ui, front = true })
    end)
end

-- Round 6: the folder flow's shape over a collection — name prefilled with
-- the collection's, all its books join in the collection's order, and the
-- group follows it afterwards unless the tick is taken out
function GroupsUI.newGroupFromCollectionFlow(opts)
    require("koassistant.ui.book_picker").pickCollection(function(coll_name, label, paths)
        if #paths == 0 then
            UIManager:show(require("ui/widget/infomessage"):new{
                text = T(_("No books in the collection \"%1\"."), label),
                timeout = 3,
            })
            GroupsUI.showManager(opts)
            return
        end
        local source = { kind = "collection", name = coll_name }
        promptName(_("New group"), label,
            function(name, ticked)
                local follow = ticked("sync")
                createWithKind(name, function(group)
                    local added = groups().addBooks(group.id, paths)
                    if follow then groups().setFollow(group.id, source) end
                    notify(T(_("Added %1 book(s), in the collection's order."), #added))
                    GroupsUI.showGroup(group.id, {
                        plugin = opts.plugin, ui = opts.ui,
                        on_close = function() GroupsUI.showManager(opts) end,
                    })
                end)
            end, function() GroupsUI.showManager(opts) end,
            { description = T(_("%1 book(s) from the collection will be added, in its order."), #paths),
                ticks = { GroupsUI.syncTick(source, true) } })
    end, function() GroupsUI.showManager(opts) end)
end

--- A group made from a series, an author or a keyword of the books' metadata
--- (B105): picked from the list of what there is (book_details_ui.lua), then the
--- name, and its books join, a series' in the order of their numbers. Ticked as
--- shipped: the group follows it afterwards. A pick that has a group already
--- leads to that group.
--- @param opts table as the create flows take them; opts.done = where every way
---   out leads instead of the Groups list
--- @param known table|nil { value = the series, book = the book that names it }
function GroupsUI.newGroupFromDetailsFlow(opts, known)
    local BookGroups, BookDetails, DetailsUI = groups(), bookDetails(), detailsUI()
    local realpath = require("ffi/util").realpath
    local function back()
        if opts.done then opts.done() else GroupsUI.showManager(opts) end
    end
    local function show(group_id)
        GroupsUI.showGroup(group_id, { plugin = opts.plugin, ui = opts.ui, on_close = back })
    end
    DetailsUI.pick({
        plugin = opts.plugin, ui = opts.ui,
        title = known and T(_("New group from series \"%1\""), known.value) .. "\n"
                .. _("Its other books are found by their metadata.")
            or _("New group from series, author or keyword") .. "\n"
                .. _("Pick one from the metadata of your books. The books that name it join the group."),
        place = DetailsUI.startPlace(known and known.book),
        value = known and known.value,
        on_pick = function(source, paths, finish)
            local there = BookGroups.followerOf(source)
            if there then
                finish()
                return show(there.id)
            end
            -- The book it started from, when it lies in another place
            local book = known and known.book
            for _idx, p in ipairs(paths) do
                if book and (p == book or p == realpath(book)) then book = nil end
            end
            if book then
                table.insert(paths, BookDetails.placeFor(paths, BookDetails.quick(book, opts.ui)) or #paths + 1, book)
            end
            local is_series = source.field == "series"
            promptName(_("New group"), source.value, function(name, ticked)
                local follow = ticked("sync")
                local function made(group)
                    local added = BookGroups.addBooks(group.id, paths)
                    if follow then BookGroups.setFollow(group.id, source) end
                    notify(T(is_series and _("Added %1 book(s), in the order of their numbers.")
                        or _("Added %1 book(s)."), #added))
                    finish()
                    show(group.id)
                end
                -- (a series says itself what kind of group it is)
                if is_series then return made(BookGroups.create(name)) end
                createWithKind(name, made, BookGroups.KIND_PLAIN)
            end, nil, {
                description = T(is_series and _("%1 book(s) of this series will be added, in the order of their numbers.")
                    or source.field == "authors" and _("%1 book(s) by this author will be added.")
                    or _("%1 book(s) with this keyword will be added."), #paths),
                ticks = { GroupsUI.syncTick(source, true) },
            })
        end,
        back = back,
    })
end

-- Main-menu parity with Book Settings (kenken round 5): seed a group from
-- the OPEN book — title prefilled, book added on create
function GroupsUI.newGroupWithBookFlow(path, opts)
    local BookGroups = groups()
    promptName(_("New group"), BookGroups.displayTitle(path, opts.ui), function(name)
        createWithKind(name, function(group)
            groups().addBook(group.id, path)
            GroupsUI.showGroup(group.id, {
                plugin = opts.plugin, ui = opts.ui,
                on_close = function() GroupsUI.showManager(opts) end,
            })
        end)
    end, function() GroupsUI.showManager(opts) end)
end

--- The series-suggestion row for a book, as { text, callback } or nil
--- (P5 item 7), for a page that stays open underneath the flow.
function GroupsUI.seriesRowFor(path, opts)
    return seriesSuggestRow(path, function() end,
        { plugin = opts.plugin, ui = opts.ui, done = function() GroupsUI.showManager(opts) end })
end

--- Top-level manager = the Groups list page (G0 round 2): every entry point
--- and every create flow's reopen lands here. opts: { plugin, ui, on_close,
--- front } — front = a fresh page on top; without it an open list just
--- refreshes in place.
function GroupsUI.showManager(opts)
    opts = opts or {}
    require("koassistant.books.group_page").showList({
        plugin = opts.plugin, ui = opts.ui, on_close = opts.on_close, front = opts.front,
    })
end

--- Book Settings entry for one book. opts: { plugin, ui, on_close }
function GroupsUI.showBookRow(path, opts)
    opts = opts or {}
    local ButtonDialog = require("ui/widget/buttondialog")
    local BookGroups = groups()
    local memberships = BookGroups.groupsFor(path)
    local dialog
    local function reopen()
        UIManager:close(dialog)
        GroupsUI.showBookRow(path, opts)
    end
    local rows = {}
    for _idx, group in ipairs(memberships) do
        local captured = group
        local pos = BookGroups.positionOf(captured, path)
        rows[#rows + 1] = {{
            -- Round 30: only a SERIES has a book number — saying "book 2 of 5"
            -- about a project or a plain list asserts an order that does not exist
            text = BookGroups.isOrdered(captured)
                and T(_("In %1 (book %2 of %3)"), displayName(captured), pos, #captured.books)
                or T(_("In %1 (%2 books)"), displayName(captured), #captured.books),
            align = "left",
            callback = function()
                UIManager:close(dialog)
                GroupsUI.showGroup(captured.id, {
                    plugin = opts.plugin, ui = opts.ui, front = true,
                    on_close = reopen,
                })
            end,
        }}
    end
    -- Join an existing group this book isn't in yet
    local joinable = {}
    for _idx, group in ipairs(BookGroups.all()) do
        if not BookGroups.positionOf(group, path) then
            joinable[#joinable + 1] = group
        end
    end
    for _idx, group in ipairs(joinable) do
        local captured = group
        rows[#rows + 1] = {{
            text = T(_("Add to %1"), displayName(captured)),
            align = "left",
            callback = function()
                BookGroups.addBook(captured.id, path)
                -- G1 (Q-A): a group that sets values asks before the book follows
                -- them; its done callback reopens this popup once (a bare reopen
                -- here as well stacked two copies, sweep 2026-11-06)
                require("koassistant.books.group_settings").offerJoin(captured.id, { path },
                    { plugin = opts.plugin, ui = opts.ui }, reopen)
            end,
        }}
    end
    rows[#rows + 1] = {{
        text = _("New group with this book…"),
        callback = function()
            UIManager:close(dialog)
            -- Kenken QoL (#90): prefill with this book's title — deleting a
            -- few characters beats typing CJK on an e-reader keyboard
            promptName(_("New group"), BookGroups.displayTitle(path, opts.ui), function(name)
                createWithKind(name, function(group)
                    groups().addBook(group.id, path)
                    GroupsUI.showBookRow(path, opts)
                end)
            end, function() GroupsUI.showBookRow(path, opts) end)
        end,
    }}
    -- P5 item 7: series suggest for THIS book (Book Settings / Book Hub entry)
    local series_row = seriesSuggestRow(path,
        function() UIManager:close(dialog) end,
        { plugin = opts.plugin, ui = opts.ui, done = reopen })
    if series_row then rows[#rows + 1] = { series_row } end
    rows[#rows + 1] = {{
        text = _("Back"),
        callback = function()
            UIManager:close(dialog)
            if opts.on_close then opts.on_close() end
        end,
    }}
    dialog = ButtonDialog:new{
        title = T(_("Groups: %1"), BookGroups.displayTitle(path, opts.ui)),
        buttons = rows,
        -- A tap outside is Back (B360)
        tap_close_callback = function()
            if opts.on_close then opts.on_close() end
        end,
    }
    UIManager:show(dialog)
end

return GroupsUI
