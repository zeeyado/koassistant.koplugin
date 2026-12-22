--[[
A full page of ours on a turned screen.

The plugin's pages (the X-Ray's list, Book Hub, the chat history, the
managers, an entry's page) are KOReader's own list or text window over the
whole screen. When the screen gets another shape KOReader tells every window,
and those two answer badly:

- its list starts over: the first page of its rows, the title it was made
  with, no way back, and the width and height it was handed when it opened;
- its text window does not answer at all, so its buttons can end up below the
  screen's edge.

A page of ours therefore hands its list no width and no height (KOReader's
default is the screen's, read again at every layout), and names one of the
functions below as its onScreenResize. What the reader was looking at stays:
the title, the rows, the way back.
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

--- A page that is a KOReader list: handed to Menu:new as `onScreenResize`.
--- A page that counts its own rows (rows with a second line are taller) has a
--- `rows_for_height`: a function of the list giving how many it shows on the
--- height it has now, or nil where the list's own number holds.
--- @param menu table A KOReader Menu
function FullPage.onScreenResize(menu)
    local first, paths = menu:getFirstVisibleItemIndex(), menu.paths
    local title, subtitle = FullPage.shownTitle(menu.title_bar)
    menu.title, menu.subtitle = title or menu.title, subtitle or menu.subtitle
    menu:init()
    menu.paths = paths
    if menu.rows_for_height then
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

return FullPage
