--[[
A full page of ours: its title bar, and what it does on a turned screen.

The plugin's pages (the X-Ray's list, Book Hub, the chat history, the
managers, an entry's page) are KOReader's own list or text window over the
whole screen.

The title bar is the one KOReader gives its own full lists (History, the
contents, the bookmarks): the menu and the X large, with room around them that
takes a touch, and a second line under the title, empty where a page has
nothing to say there. A list of ours says `title_bar_fm_style = true` (the
name is KOReader's); a page that makes its bar itself asks barFields.

When the screen gets another shape KOReader tells every window, and its list
and its text window answer badly:

- its list starts over: the first page of its rows, the title it was made
  with, no way back, and the width and height it was handed when it opened;
- its text window does not answer at all, so its buttons can end up below the
  screen's edge.

A page of ours therefore hands its list no width and no height (KOReader's
default is the screen's, read again at every layout), and names one of the
functions below as its onScreenResize. What the reader was looking at stays:
the title, the rows, the way back.

A page that a reader turns their device for (the gallery's pictures) names
turnScreen as well: a device's own sensor asks the window on top alone.

A list can carry a paragraph under its title (describe): what the page is
about, in a sentence or two, on each of its pages.
]]

local Screen = require("device").screen

local FullPage = {}

--- What a title bar shows now. A page that changes its rows changes its title
--- in the bar alone, so the title it was made with is an old one.
--- @param bar table|nil A KOReader TitleBar
--- @return string|nil title, string|nil subtitle
function FullPage.shownTitle(bar)
    if type(bar) ~= "table" then return nil, nil end
    return bar.title_widget and bar.title_widget.text or bar.title,
        bar.subtitle_widget and bar.subtitle_widget.text or bar.subtitle
end

--- The bar of KOReader's own full lists for a page that is none and makes its
--- title bar itself (the gallery's pictures): what `title_bar_fm_style` gives a
--- list (KOReader's Menu:init), so that both look alike.
--- @param o table The fields of a KOReader TitleBar
--- @return table o, with the sizes and a second line
function FullPage.barFields(o)
    o.title_top_padding = Screen:scaleBySize(6)
    o.button_padding = Screen:scaleBySize(5)
    o.left_icon_size_ratio, o.right_icon_size_ratio = 1, 1
    o.subtitle = o.subtitle or ""
    return o
end

-- The paragraph of a page that has one, put into the title bar the list has
-- just made. The rows keep the height they have without it, so that this page's
-- are as high as every other page's: fewer of them stand on it.
local function layDescription(menu)
    local bar, row = menu.title_bar, menu.item_dimen.h
    bar:clear()
    -- (it stands in the empty second line's place, not under it)
    if bar.subtitle == "" then bar.subtitle = nil end
    bar.info_text = menu.described
    bar.info_text_face = require("ui/font"):getFace("xx_smallinfofont")
    bar.info_text_h_padding = require("ui/size").padding.fullscreen
    bar:init()
    menu:_recalculateDimen()
    -- (a KOReader before v2024.07 keeps the height to itself: list_rows.lua, perPage)
    local room = menu.available_height or menu.perpage * menu.item_dimen.h
    menu.items_per_page = math.max(1, math.floor(room / row))
    menu:_recalculateDimen()
end

--- A paragraph under the title of a page that is a KOReader list: set once the
--- list is made, set again when its words change.
--- @param menu table A KOReader Menu whose onScreenResize is the one below
--- @param text string|nil nil or "" = none (any more)
function FullPage.describe(menu, text)
    if text == "" then text = nil end
    if menu.described == text then return end
    menu.described = text
    -- (the number of rows was the paragraph's, which is gone)
    if not text then menu.items_per_page = nil end
    FullPage.onScreenResize(menu)
end

--- A page that is a KOReader list: handed to Menu:new as `onScreenResize`.
--- A page that counts its own rows (rows with a second line are taller) has a
--- `rows_for_height`: a function of the list giving how many it shows on the
--- height it has now, or nil where the list's own number holds.
--- @param menu table A KOReader Menu
function FullPage.onScreenResize(menu)
    local first, paths = menu:getFirstVisibleItemIndex(), menu.paths
    local title, subtitle = FullPage.shownTitle(menu.title_bar)
    menu.title, menu.subtitle = title or menu.title, subtitle or menu.subtitle
    -- (counted for the paragraph on the screen as it was)
    if menu.described then menu.items_per_page = nil end
    menu:init()
    menu.paths = paths
    if menu.described then
        layDescription(menu)
    elseif menu.rows_for_height then
        menu.items_per_page = menu:rows_for_height() or menu.items_per_page
        menu:_recalculateDimen()
    end
    menu.page = menu:getPageNumber(first)
    menu:updateItems(1, true)
end

--- A page that is a KOReader text window: handed to TextViewer:new as
--- `onScreenResize`. The window keeps the place in its text by itself.
--- @param viewer table A KOReader TextViewer over the whole screen
function FullPage.onTextScreenResize(viewer)
    viewer.width, viewer.height = Screen:getWidth(), Screen:getHeight()
    viewer:reinit()
end

--- The reader turned the device, and its own sensor says so (a Kobo, a
--- Kindle). KOReader hands that to the window on top and to nobody else, so
--- the page turns the screen itself, through the book or the file browser
--- underneath; then it and the windows under it are told of the new size, as
--- KOReader tells every window where the device turns its own screen
--- (Android). For a page that lays itself out in place (its onScreenResize);
--- the chat window, which is built again, has its own (B713).
--- @param page table the window on top
--- @param rotation number|nil KOReader's rotation mode
--- @return boolean true: the turn is dealt with
function FullPage.turnScreen(page, rotation)
    local ChatGPTViewer = require("koassistant.ui.chatgptviewer")
    local ui = ChatGPTViewer.liveUI()
    local app = ui and ui.view and ui.view.onSetRotationMode and ui.view or ui
    if rotation == nil or rotation == Screen:getRotationMode() or not (app and app.onSetRotationMode) then return true end
    local w, h = Screen:getWidth(), Screen:getHeight()
    local windows = ChatGPTViewer._windowsBelow(page, ui)
    app:onSetRotationMode(rotation)
    -- (a half turn: the same size, and KOReader draws everything again)
    if Screen:getWidth() == w and Screen:getHeight() == h then return true end
    local size = Screen:getSize()
    page:onScreenResize(size)
    for _idx, window in ipairs(windows) do
        window:handleEvent(require("ui/event"):new("ScreenResize", size))
    end
    return true
end

return FullPage
