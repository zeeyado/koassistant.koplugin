# Chat Windows

Every answer opens in a window where you read it, reply, copy or save it, and change how it looks. This page covers the chat window's buttons and long-presses, replying, streaming, sending a wait to the background, the Minimal Popup for short answers, the view modes, window size, selecting text inside a window, and the Sources and Reasoning viewers.

## Kinds of window

- **Chat window**: chats and most actions. Its buttons are described [below](#the-chat-window).
- **Dictionary windows** (the compact popup and the full-size window), with button rows of their own, and the **translate window**, with one row and the rest under **More…**: both are described on [Dictionary and Translation](Dictionary-and-Translation). Their **→ Chat** button opens the answer in a full chat window.
- **Artifact windows**: summaries, analyses, a book's About, AI Wiki entries, pinned answers, X-Ray versions and the like. They have one row of buttons too, with the rest under **More…**: what each does is on [Artifacts and Caching](Artifacts-and-Caching#the-artifact-window).
- **Minimal Popup**: a small popup for short answers, with no buttons ([below](#minimal-popup)). KOReader's own dictionary can show there too, with a row of buttons if you turn one on ([A row of buttons](Dictionary-and-Translation#a-row-of-buttons)).
- **An X-Ray's pages** (an entry, Current State, an entry's History): they fill the screen and have buttons of their own, and their text is drawn as in a chat window, with the same gear: [Entry pages](Using-X-Ray#entry-pages).

The chat, dictionary, translate and artifact windows share the gear menu, the switch between Markdown and Plain Text (the **MD ON / TXT ON** button of a dictionary window; **View** in the gear menu of the other three, which can have the button on their row too), the long-press on **×** and text selection. All of them but the compact dictionary popup follow the window size setting.

## The chat window

The title bar has the gear icon on the left ([the gear menu](#the-gear-menu)) and **×** on the right, which closes the window. One row of buttons sits under the answer: **Reply**, then an icon each for **Copy** (two sheets), **Save to Note** (a pencil), **Notebook** (an open book), the first and the last page (two arrows), **More…** (three dots) and, in the bottom right corner, **Close** (an X). Hold an icon and it says its name, or opens its choices where it has some. **More…** opens a menu with whatever else you can do with the answer; how the window looks, and which buttons it has, is in its gear menu. Which buttons stand on the row, in which order, and whether they show icons or words, is yours to choose ([Your own row](#your-own-row)).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/chat-window.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/chat-window.png" width="360" alt="The chat window with a finished answer and one row of buttons: Reply, then icons for Copy, Save to Note, Notebook, the first page, the last page and More…"></a><br>
<sub>KOAssistant 0.27.0</sub>

| Button | Tap | Long-press |
|---|---|---|
| **Reply** | Opens the Reply box ([Replying](#replying)) | |
| **Copy** | Copies the chat in the form set by **Settings → Chat & Export Settings → Content Format → Copy Content** | What to copy this time, or always ([below](#this-time-or-always)) |
| **Save to Note** | Saves the answer at once as a KOReader note attached to your highlight. Highlight chats only; see [Contexts and Chat](Contexts-and-Chat#save-to-note) | What to put in the note this time, or always ([below](#this-time-or-always)); **Edit before saving…** opens the note editor first |
| **Notebook** | **Add Chat to Notebook**, **Add (choose format)...**, and once the book has a notebook, **View Notebook** and **Edit Notebook**; then what is added from now on, and **Notebook Settings…** ([below](#this-time-or-always)). Grayed out in general and library chats | Same as tap |
| **⇱**, **⇲** | To the first page, to the last page | Says which is which |
| **More…** | A menu that hangs from the button: what else you can do with the answer (the next table) | The list that picks the row ([Your own row](#your-own-row)) |
| **Close** | Closes the window, as the **×** at the top and the Back key do | Closes everything |

Nothing on the screen shows that **Copy** and **Save to Note** have choices behind a long press, so the first three times the notice says it: "Copied. Hold the button for more choices."

Under **More…** as shipped:

| Row of More… | Tap | Long-press |
|---|---|---|
| **Pin / ★** | **Pin Last Response as Artifact** (or **Unpin from Artifacts**) and **Star Conversation** (or **Unstar Conversation**) | A one-line hint |
| **# Tags** | Add or manage this chat's tags | A one-line hint |
| **Save** / **Autosaved** | Saves the chat. Reads **Autosaved**, grayed out, when auto-save already keeps it | |
| **Export** | Writes the chat to a file ([Copy and export](#copy-and-export)) | What to export this time, or always ([below](#this-time-or-always)) |
| **Show Picture** | The picture this chat is about, or the ones you attached, on the whole screen ([Select from Page](Select-from-Page#the-picture-in-a-saved-chat)). The row is there only when the chat has one | |
| **Show Reasoning**, **Show Sources** | The model's reasoning, and the web sources and lookups in the text ([Show Sources and Show Reasoning](#show-sources-and-show-reasoning)). Each row is there only when the chat has something to show | |
| **Back to Popup** | Closes the window and shows the answer in the [Minimal Popup](#minimal-popup) again, where it stood. The row is there only in a window you opened by a tap in the popup | A one-line hint |

A menu that one of these buttons opens (the Pin and Star rows, what to copy, the Notebook rows) hangs from its button, or from **More…** while the button is under it. On the row these buttons show the icon they have in the menu, or, with [Button Icons](#your-own-row) off, short words: **Pin / ★** (📌 / ⭐ with emoji icons), **#** (🏷️ #), **Picture**, **Reasoning**, **Sources** and **→ Popup**. The last four are grayed out while there is nothing for them to show.

### This time, or always

Long-press **Copy**, **Save to Note** or **Export** and a list opens at the button. Its first rows are for this time: what to take now (the whole chat, the last response, and so on). The one with a tick is what a tap takes.

Under the double line stand two rows that last:

- **Always: …** is what a tap takes from now on. Tap it, pick another, and the list shows again with the tick moved. The window you are in follows it at once. It is the same setting as in Settings (Copy Content, Note Content, Export Content), so either place shows what the other picked.
- **Chat & Export Settings…** opens the settings these buttons follow, over the window: Markdown or plain text, and the folder an export goes to. In the translate window the row is **Translate Settings…**, in a dictionary window **Dictionary Settings…**: those windows have choices of their own.

The menu of **Notebook** ends the same way: **Content Format** (what **Add Chat to Notebook** adds from now on) and **Notebook Settings…**. With a choice on **Ask every time**, a tap opens the same list.

### Your own row

The gear menu's **Chat Window Buttons…**, a long-press on **More…**, or **Settings → Menus & Buttons → Chat Window Buttons** opens the list of every button the chat window has. Tap a button to put it on the row or to take it off; long-press one that is on the row to move it. What is not ticked is a row of **More…**. The view switch (**MD ON** / **TXT ON**) and **Hide Quote** can stand on the row as well; they are rows of the gear menu whether they do or not.

- **How many fit:** the row holds as many buttons as fit at a size you can read: about ten icons on most e-readers, or six or seven buttons with words, and more on a wide screen. A ticked button that has no room says so in the list ("no room: under More…") and stays under More… until you take another button off the row.
- **More… and Close:** More… cannot be taken off, since it holds what is not on the row, but you can move it. Where it would hold a single button, that button stands in its place. Close can be taken off: the **×** at the top closes the window too.
- **Button Rows**, at the foot of the list and under **Settings → Menus & Buttons**: **One** (as shipped) or **Two**. With Two, and a list you have not arranged yourself, the window has two rows much like those of earlier versions: Reply, Copy, Save to Note, Notebook, Pin / ★ and #, then MD ON, Hide Quote, ⇱, ⇲, More… and Close.
- **Button Icons**, beside Button Rows (on as shipped): icons in place of words. The buttons are equally wide then, whatever your language. **Reply** has both, its icon and its word, and a button that has no icon (MD ON, → Chat) keeps its words. More… and the list show each icon beside its name. Turn it off to have words. The window [an answer arrives in](#streaming) has words either way.
- **Reset to defaults** is in the list's ☰ menu, which also leads to the other lists of actions and buttons. The setup is one for all chats, and a change made from a chat window shows in that window as soon as the list closes.
- **Artifact windows** and the **translate window** each have a list of their own that works the same way: **Artifact Window Buttons** ([the artifact window](Artifacts-and-Caching#the-artifact-window)) and **Translate Window Buttons** ([the translate window](Dictionary-and-Translation#the-translate-window)). **Button Rows** and **Button Icons** count for all three. A generated image on the whole screen has a list too, **Image Window Buttons** ([The gallery](Image-Generation#the-gallery)), and so has KOReader's dictionary in the Minimal Popup, **Minimal Popup Buttons** ([A row of buttons](Dictionary-and-Translation#a-row-of-buttons)): always one row there, with icons where you have them on.

Saving, tags, pinning and starring are explained on [Conversations, Notebooks and Export](Conversations-Notebooks-and-Export).

**Hold to close everything:** a long press on the title bar's **×** in any KOAssistant window, or on **Close** where a window has that button, closes that window, any dictionary windows under it, and the highlight menu, taking you straight back to the page in one gesture.

**Other ways to close a window:** **×** in the title bar, a tap outside the window, the Back key, or any multiswipe.

**Moving around:** swipe left or right on the text to turn its pages; on a computer the mouse wheel does it too. A swipe up or down on the text refreshes the whole screen (handy against e-ink ghosting).

**Links:** in Markdown view, tapping a link (plain web addresses become links too) opens KOReader's external link dialog: Copy, Show QR code, Open in browser, and any registered plugin actions (e.g., Add to Wallabag). When no book is open, a basic version of the dialog is shown: Copy and Show QR code, plus Add to Wallabag when that plugin is installed and Open in browser when the device can open links.

## The gear menu

Tap the gear icon in the title bar:

- **The chat's model**, first: 🤖 and its name (or "Model: …" without emoji icons), in a chat window that has a **Reply** button. It names the model your next reply goes to. Tap it for your [favorite models](Providers-and-Models#favorite-models), your recent picks and **More models…**, under two tabs:
  - **For this chat** (the tab it opens on): a pick is this chat's model from then on, for the next reply and the later ones, and a chat you resume keeps it. Your own model, the one new chats and actions use, stays as it is, and the gear's row then reads "(this chat)". **Follow global** takes the chat's own model away again.
  - **Global:** a pick is your model for everything from now on, as the model button and Quick Settings change it, and this chat follows it.

  See [Replying](#replying) for what happens when the pick is another provider's model. Once two models have answered in the chat, each answer ends with the name of the one that wrote it ([the links at an answer's end](#show-sources-and-show-reasoning)).
- **AI response language**, under the model, when Your Languages holds two or more (not in Translate and dictionary chats, which name their own language): the language the chat is answered in. Tap it for **Follow** and each of Your Languages; a pick is this chat's language for its next replies and the later ones, a chat you resume keeps it, and the row then reads "(this chat)". See [Languages](Languages#a-chats-own-language).
- **Quick Settings**: the [Quick Settings panel](Setup-Gestures-and-Panels#quick-settings) over the window. A model you change there while it was opened from a chat becomes that chat's model too. Windows with no Reply button (dictionary, translate and artifact windows) have this row without the model and language rows.
- **Font Size**: 12 to 32 (default 20). It sizes the Markdown view (Plain Text uses a fixed size), the text of the streaming window, and an X-Ray's pages in both views.
- **Alignment** (Markdown view; Plain Text starts every paragraph at its own side): cycles **Auto → Left → Justify → Right**. Auto, the default, follows each paragraph's own direction (left for LTR, right for RTL) instead of forcing one side, so RTL answers align right; Left and Right put every paragraph on that side, right-to-left ones included.
- **Reset to Defaults**: font size 20 and Auto alignment.
- **View: Markdown** / **View: Plain Text**: switches this window between the two ([view modes](#markdown-and-plain-text)). Long-press it for the **Display** menu: the default view mode and other display options. In a dictionary window it is a button.
- **Hide Quote** / **Show Quote**: hides or shows your highlighted text in this chat; grayed out when there is none. Long-press it for the quote defaults of new chats ([Quotes](#quotes)). In the translate window the row is **Show Original** / **Hide Original**.
- **Window Size**: Standard or Expanded, the same setting as Display Settings ([Window size and rotation](#window-size-and-rotation)). Not offered on compact dictionary popups.
- **Show Excerpt** (dictionary windows only): the same setting as **Settings → Dictionary Settings → Show Excerpt**; see [Dictionary and Translation](Dictionary-and-Translation).
- **Chat Window Buttons…**, **Artifact Window Buttons…** or **Translate Window Buttons…**: the list that picks this window's row of buttons ([Your own row](#your-own-row)). Not in dictionary windows, whose rows are fixed.
- **Export**, **Show Reasoning** and **Show Sources**, in dictionary windows: see [Copy and export](#copy-and-export) and [Show Sources and Show Reasoning](#show-sources-and-show-reasoning). The chat window and the translate window have the three as buttons, under **More…** as shipped.
- **Show Debug** / **Hide Debug**: shows what was sent to the AI in this window and its replies only; the **Settings → Advanced → Show Debug in Chat** setting stays as it is. See [Advanced Configuration and Development](Advanced-Configuration-and-Development).

Font size and alignment **persist across opens**, artifact and X-Ray windows included, so you only set them once. The alignment also counts in the [Minimal Popup](#minimal-popup), for KOReader's own dictionary entries shown there too, and in the X-Ray's card. The gear of an artifact window has no Export, Show Reasoning or Show Sources: **Export** is under its **More…**.

## Replying

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/conversation.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/conversation.gif" width="360" alt="A question about a selected passage is answered with a list of two readings; Reply is tapped, a second question typed, and its answer arrives in the same chat"></a><br>
<sub>KOAssistant 0.27.0</sub>

**Reply** opens a box over the window. Above its **Close** and **Send** buttons sits a row of chips for this chat:

- **Web** (🌐 with emoji icons): web search for your next replies, on or off. It reads **Web N/A** when your provider or model cannot search; tap it to see which providers can.
- **Text** (🔍): [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) for your next replies: the AI can search the text and read what it needs. Only in chats about the open book. It reads **Text ON** or **Text OFF**, and **Text N/A** when your provider or model cannot search, when the book's text is set to Never, when the book's pages are pictures, while book text is attached to the reply, and in X-Ray chats; tap it for the reason. As shipped it is on, with [two exceptions](Reasoning-Web-Search-and-Text-Search#turning-text-search-on-or-off); with the book's text on Ask you are asked when the AI first wants to look something up (below).
- **Quick** (⚡): the speed parts of the Quick Answer preset for your next replies (the model, reasoning, web search and Text Search; the shorter-answer instruction stays as the chat started). It reads **Quick ON** or **Quick** (⚡ ON or ⚡ OFF with emoji icons). What it turns off reads **Web OFF\*** or **Text OFF\***: the [asterisk](Contexts-and-Chat#quick-answer-and-its-preset) says that Quick is the reason. Turn Quick off, and Web and Text are back to what this chat had, also when it began with Quick on or was opened again from the history.
- **Attach** (📎): stages text of the open book (**Book text…**, see below), a notebook, entries of the book's X-Ray, an artifact, a chat, a file, a note or a picture from the page ([Select from Page](Select-from-Page#a-picture-in-a-chat)) to go with your next reply; the label shows the count.

A tap changes this chat only, without touching your saved settings, and keeps your draft. A long press opens the same windows as the input dialog's chips: the defaults behind Web and Text, for this book or for all books, the one behind ⚡ with **What It Turns Off…**, and what is staged behind Attach. A default you pick there counts in this chat too, at once; looking and closing changes nothing. What each chip does is on [Contexts and Chat](Contexts-and-Chat).

**The order is yours.** The chips stand in the order of your toolbar, the row in the window where you start a chat, and **Send** is on the side it has there: at the right as shipped, at the left once you move it into the first half of that row. **Move** in a chip's long press moves it, and **Toolbar Buttons…** in the Reply box's gear opens the whole list ([Your own toolbar](Contexts-and-Chat#your-own-toolbar)); your draft is kept.

**Change the model before you reply:** the Reply box has a gear of its own with the chat window's first rows, **the chat's model**, its **AI response language** (when the chat window has it) and **Quick Settings** ([the gear menu](#the-gear-menu)), then **Toolbar Buttons…**. A pick there keeps what you have typed; a model is this chat's or your model for everything by the tab you pick it on, a language this chat's. Or type your message and long-press **Send** for your model buttons, **No reasoning** and **More models…**: that pick applies to this reply and the rest of the chat, and a chat you resume later keeps it. Favorite models are explained on [Providers and Models](Providers-and-Models).

**You are asked before the AI reads anything of the book.** With **Text** on and the book's text on Ask, your message or reply goes out at once. When the AI wants to look something up, a question stands over the answer's window and names the provider: "the passages it looks up in this book". **Allow once** holds for this chat until you close it, **Allow for this book** keeps your answer. **Continue without** lets it answer this message from what it knows, **Not for this book** does so for the whole book, and **Cancel** stops the answer; what you typed is kept. A message that needs nothing from the book asks nothing. When you tap **Background** before it has asked, it asks then. (With a provider that [searches before it answers](Reasoning-Web-Search-and-Text-Search#the-search-in-detail), Send asks.)

**To send the text itself with a reply,** tap **Attach**, then **Book text…**, and pick **Full document**, **Up to current position**, a chapter, a section or the page: the list of the [Scope chip](Contexts-and-Chat#session-controls-chips). The reply then does not search the text. It works in every chat while a book is open, one that is about something else included. The text stays in the chat: the AI has it for your next questions, and each later reply sends it again with the rest of the chat.

**A reply to another provider asks first.** When the model you picked belongs to another provider than the one that has answered this chat so far, and the chat was given something of yours that is set to Ask (the book's text, your highlights, the text around a selection), KOAssistant asks before the reply goes out, naming the new provider. **Cancel** sends nothing and keeps your typed reply in the box. Something set to Never for that provider is not sent there: you can continue without the chat's stored context, or cancel. A model of the same provider never asks. The first reply in a chat reopened from Chat History is asked the same way when it goes to another provider than the one that answered the chat when it was saved (Continue Chat itself asks nothing: opening a chat sends nothing). When the chat belongs to another book than the one on screen, the question says which book its answers are for. See [Privacy and Data](Privacy-and-Data#where-it-is-asked).

### Reply drafts

The Reply box keeps what you type for as long as the chat window stays open. You can:

- close the box (Close, or a tap outside it) and reopen it later: your draft is still there
- switch between the answer and the box while composing, or toggle a chip
- copy text from the AI's response and paste it into your reply, or quote it with **Add to reply** ([Selecting text](#selecting-text-in-a-window))
- rotate the device

The draft is cleared when you send the message or start a new chat. Closing the chat window drops it.

**When a reply fails, or you cancel it,** what you typed is back in the Reply box, with what you attached: tap **Reply** to change it or send it again. The message that says why stays until you tap it, and a rate limit, an overloaded model or an account out of credits comes with **Try again**, which sends the same reply once more. If the reply used web search or Text Search, a rate limit also offers to try again without them, for that reply only. A limit for one minute that is met in the middle of a text search is [waited for once](Reasoning-Web-Search-and-Text-Search#what-you-see-of-a-text-search) instead.

## Streaming

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/answer-arriving.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/answer-arriving.png" width="360" alt="An answer while it arrives: the title says AI is responding, and under the text stand Stop, Background, Answer now, Auto ↓ OFF and two arrows"></a><br>
<sub>KOAssistant 0.27.0</sub>

With streaming on (the default), responses appear in real time as the AI generates them. It works with all providers that support streaming. The window's title names the action being run, or reads "AI is responding" for a question you typed. From the first words until the answer is complete, dots move after the title: with the page standing still under your eyes, they are the sign that the rest is still arriving.

**Buttons:**

- **Stop** ends the answer where it is. The words that have arrived stay, a line under them says that you stopped it, and your next question goes out with them. The **X** in the title bar (and the Back key) cancels instead: nothing of the answer is kept. **Stop** cancels too while no word of the answer has come, and where half an answer is of no use: an X-Ray, a quiz, an AI merge, or a summary that is made on the way to another action.
- **Background**: the window closes, the answer goes on arriving behind the page, and you are told when it is ready ([Background tasks](#background-tasks)). A reply's window takes its chat's window with it. A dictionary window has no such button, and where the AI [searches the text before it answers](Reasoning-Web-Search-and-Text-Search#the-search-in-detail) it comes with the answer itself.
- **Answer now**: for when the AI thinks or searches longer than you want to wait. The same question goes to the same model once more, to be answered at once: without a web search, and without thinking, or with as little as the model can do. It counts for this answer only, so the chat's next reply thinks and searches as you have set it; [Quick](Contexts-and-Chat#quick-answer-and-its-preset) is the setting that stays. The button is gray while the words of the answer arrive (**Stop** ends those). While the AI [searches the text](Reasoning-Web-Search-and-Text-Search#what-you-see-of-a-text-search) it ends the search, and the answer is written from what was found by then. It is there for questions you type and for the actions, when there is something to leave out. Two kinds of action go without it: those whose result is saved with the book (an X-Ray, a summary), and those that are there to search the web (Fact Check, Current Context, News Update, Reviews).
- **Auto ↓ OFF** / **Auto ↓ ON** (auto-scroll): the button says what the window does now. Tap it to make the window follow the arriving text for this response, or to stop it.
- **△** / **▽** scroll the text.

**How the text moves:**

- **From the first page** (default): the answer fills the first page and stays there while the rest arrives, so you read at your own pace. Turn the pages as you read (a swipe, the page buttons or keys, the scroll controls) and the page you are on stays put. The scroll bar and **▽** show that there is more below.
- **Auto-scroll** (off by default: **Auto-scroll Streaming** in the settings below, or the window's **Auto ↓** button for one response): the window follows new text as it appears. It pauses when you swipe, use page buttons, or tap the scroll controls: the first step up stops the page where it is (the next one scrolls back), a step down pauses it only when the view actually moves, and dragging pauses it where you let go. Tap **Auto ↓ OFF** to follow again. An X-Ray build is always followed: its text is data nobody reads, and the movement shows that the build is running.
- **Page-based scroll** (default): in the plain text view, while the window follows, text fills the current page top-down, then advances to a blank page when full, minimizing full-screen e-ink refreshes. Turn it off for continuous bottom-scrolling.
- **Keep your place** (default): when the answer is complete, the finished chat opens on the page you are on (in Markdown the page holding your line; in Plain Text your line starts the view). If you never left the first page, it opens on the reply's first page.
- **Markdown while streaming** (default): the answer is shown rendered as it streams, bold, headings, lists and every script in its own face, instead of plain text swapped for the rendered view at the end. It is drawn at the plain view's pace (the Display Refresh Interval below) where the device keeps up, and less often on a slow device or as the answer grows, since each time the whole answer is laid out again. A phrase is bold from its first letter, a link shows its words while its address arrives, and a table grows one whole row at a time. With Auto-scroll on it shows the last page, and a pause keeps your page while the rest arrives. When the answer is complete, the chat window takes the stream window's place in the same frame and with the text at the same place, so the first page you are reading does not move. It applies to an answer that will be shown in Markdown: a chat you switched with MD ON, else your View Mode, and in a dictionary window your Text Mode for Dictionary. An X-Ray build streams as plain text, since its answer is data, and hidden streams such as quizzes are never rendered: tap **Show** and their text arrives as plain text. The rendered window pages like a chat window (a swipe, a tap on the page's left or right half, the arrow buttons or page keys); dragging does not scroll it. Turn it off under **Settings → Chat & Export Settings → Streaming → Markdown While Streaming**: the window then streams plain text and the rendered view appears when the answer is complete.

**While the model reasons**, the window shows its thinking where the provider sends it, or how much it has thought so far, on the newest Claude models ([which models send what](Reasoning-Web-Search-and-Text-Search#what-each-model-can-do)). The thinking stands under the heading **Thinking:**, set in and in italics, so that you do not take it for the answer; in the plain text view all of the text is in italics until the answer starts. The answer's first words take its place. When the model thinks again later, between two searches or after its first words, that shows under what is there, and goes with the next words. **Show Reasoning** keeps all of it.

While [spoiler protection](Spoiler-Protection#the-models-thinking) is on for the book, the window says only "Thinking ...": on its way to a careful answer a model can write down the very thing it must not tell you. A line under it says so; tap it to see the thinking of this answer all the same.

**While the AI searches the web**, the window shows "Searching the web..." and then each query, with a "Found:" line naming the sites that turn up (🔍 and 🔗 prefixes with Emoji Menu Icons). Any prose the AI writes before searching stays visible, followed by an inline *[Searched the web]* marker, so you can see where the search happened.

**While the AI searches the text you are reading** ([Text Search](Reasoning-Web-Search-and-Text-Search#text-search)), the window shows "Searching the text:" with a line for each lookup: the words it looked for and on which pages they stand, or the pages it read. The answer then takes their place. Words it wrote before a search stay, followed by *[Searched the text]*.

**Hidden output:** a quiz streams behind "Generating quiz" so its answers stay hidden, and an AI merge behind "AI merge in progress". Tap **Show** to watch the text arrive.

**When an answer breaks off**, because the connection is lost or the provider stops with an error of its own, what had arrived stays: the window opens with it, and a line under it says that the response was interrupted, and by what. Ask for the rest in a reply (the AI sees what it had already written), or send your question again. A half answer, one you ended with **Stop** included, is never saved as a book's result, such as a Recap or an X-Ray: a notice says so, and an earlier one stays.

**With streaming off**, a small window names the provider and model (and says "Reasoning enabled" when it is) until the answer arrives. It has **Stop**, **Background** ([Background tasks](#background-tasks)) and **Answer now**. A dictionary lookup, or an answer for the [Minimal Popup](#minimal-popup), shows a notice instead: tap it to cancel; a page button does nothing meanwhile.

**Settings → Chat & Export Settings → Streaming**:

- **Enable Streaming**, **Keep Reading Position** and **Page-based Scroll (e-ink)** (on) and **Auto-scroll Streaming** (off): the behavior above.
- **Large Stream Dialog** (on): the streaming window takes the size of a chat window. Off, it is a smaller window you can move.
- **Stream Poll Interval (ms)**: how often to check for new stream data (default 125 ms, range 25 to 1000). Lower values are snappier but use more battery.
- **Display Refresh Interval (ms)**: how often to refresh the display during streaming (default 250 ms, range 100 to 500). Higher values improve performance on slower devices.
- **Markdown While Streaming** (on): the rendered view while streaming, described above. Grayed out while Plain Text is your default view mode.

Dictionary and translate lookups have their own switches (**Settings → Dictionary Settings → Enable Streaming**, **Settings → Translate Settings → Enable Streaming**), and [Minimal Popup](#minimal-popup) answers never stream.

**If streaming does not look good on your e-ink screen**, these switches (all under **Settings → Chat & Export Settings → Streaming**) change it:

- *The text arrives in big steps:* lower **Display Refresh Interval (ms)** to 100 or 150 for more, smaller steps. Raise it if the device feels busy while an answer streams.
- *Parts of the answer shift as they complete* (a table when a wider row arrives, a formula when it closes): turn **Markdown While Streaming** off. The window then streams plain text and the rendered view appears when the answer is complete.
- *Too much movement:* leave **Auto-scroll Streaming** off (the default) to read from the first page while the rest arrives, or turn **Enable Streaming** off to get the answer in one piece.

## Background tasks

Some waits are long enough to go on reading. A waiting window that offers it has a **Background** button beside **Stop**: tap it and the window closes, the work goes on, and you are told when the result is ready. These windows have the button:

- the one of a picture being made ([Image Generation](Image-Generation#generating-an-image));
- **Building the X-Ray**, the window of an X-Ray build you started ([Using X-Ray](Using-X-Ray#checkpoints));
- the window you wait in for an answer: in a chat (a question you type, an action about a passage, a translation, every reply), or one that is saved with the book, what **View Artifacts** lists ([Artifacts and Caching](Artifacts-and-Caching)): a recap, a summary, an analysis, a quiz, an X-Ray, an action of your own that saves its result. That is the [streaming](#streaming) window, or with streaming off a small window that takes the place of the "Loading..." box, with **Stop** and **Background**.

Dictionary lookups and the short answers of the [Minimal Popup](#minimal-popup) have no Background button: they are there in seconds.

**Without a window at all:** two popups have a second button that starts the work in the background.

- The popup in which you pick an action's scope and source ([Source selection](Contexts-and-Chat#source-selection)) has **Run in background** beside **Run**.
- The popup you start a picture from ([Image Generation](Image-Generation#generating-an-image)) has **Generate in background** beside **Generate**, and **Illustrate in background** beside **Illustrate** for an X-Ray entry.

Each asks what the button beside it asks (whether the book's text may be sent, whether to go past what you have read, whether to replace an earlier result). Then the page is yours again, and the run is in the list below from its start. With **Generate summary** as an action's source, the summary is written first and you wait for it in its window; after that the action goes on in the background. The same holds for **Search the text** as the source where the search [comes before the answer](Reasoning-Web-Search-and-Text-Search#the-search-in-detail); as a rule it runs in the background with the rest.

**A chat's answer:**

- **A reply takes its chat with it.** Tap **Background** in the window a reply is waited for in, and the chat's window closes too: the page is yours. **View** brings the whole chat back at the new answer.
- **It is saved as every chat is** ([Auto-save](Conversations-Notebooks-and-Export#auto-save)). With **Auto-save All Chats** off, the answer to a new question waits in the list below without being saved, and it is gone when KOReader closes. To keep it, open it and save it (**Save** is under **More…** unless you put it on the row).
- **One reply at a time.** While a chat's answer is on its way, or waits to be opened, the chat takes no other reply: open it from the list to go on.
- **When a reply fails, or you stop it,** the chat stays in the list as "No answer". Open it and your question is in the Reply box, ready to change or send again.
- **It keeps to its own book.** You can open another book in the meantime. The chat is saved with the book it is about, and a reply you type there sends nothing of the book on screen.

**When the result is ready**, you are told in one of two ways:

- **Ask**: a question names the result. **View** opens it, **Later** keeps it for you (a tap outside the question does the same), and **Only notify from now on** keeps it and switches to the notice below.
- **Notify**: one line at the top of the page, and the result waits under Background tasks.

A picture, a saved answer and a chat's answer ask unless you change it; an X-Ray notifies, since a build may end long after you started it. Nothing opens by itself over your page. Each kind has its own row under **Settings → Chat & Export Settings → Background Tasks** (**Pictures**, **X-Ray**, **Artifacts**, **Chats**), and a long-press on the **Background** button of a window, or on **Run in background** or **Generate in background**, shows the same two choices for that kind.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/background-ready.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/background-ready.png" width="300" alt="The question when a result is ready: Recap is ready, the book's title under it, then Only notify from now on, Later and View"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/background-tasks.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/background-tasks.png" width="300" alt="The list Background tasks: a recap with View, a picture and a chat with Stop, then Remove finished from the list and how you are told for each kind"></a><br>
<sub>KOAssistant 0.27.0</sub>

**The list.** While something runs in the background or waits to be opened, the Quick Actions panel and the Quick Settings panel show a **Background tasks (N)** row ([Quick Panels](Setup-Gestures-and-Panels#quick-panels)); Quick Settings also opens in the file browser, so the list is there after you close the book. It holds:

- A row for each task: its name, and one button. **Stop** while it is on its way (it asks first, since the provider may still charge for what was stopped), **View** once it is ready, **Resume** when it waits for Wi-Fi (below). Tap the name for the task's own page: its whole description, the step it is at and how long it has been running.
- **An X-Ray you started behind the page** (a build in checkpoints, one request in the background, **Update in background**) is in the list from its start to its end, under its book's name. A build's name brings its window back, **Stop** cancels (the checkpoints already built are kept), and the finished X-Ray waits there with **View**. Automatic X-Ray updates are not listed: they stay silent unless **Notify on Background Activity** is on.
- **A saved answer** is named by its action and its book ("Recap: " and the book's title; a section's result names the section first). Ready, it waits with **View** (a quiz with **Start**) and opens the way it does from View Artifacts, also after you closed its book or opened another one.
- **A chat** is named by your question ("Chat: " and its first words), or by the action and the passage it is about ("Explain in Context: ").
- **Remove finished from the list**, when something is ready: the list forgets the finished ones. Their results stay where they are saved (a picture in the gallery, an X-Ray or another saved answer with its book, a chat in Chat History). A chat that is not saved is gone then.
- Under the line, **Pictures when ready**, **X-Ray when ready**, **Artifacts when ready** and **Chats when ready**, for the kinds the list holds: the settings above.

The row leaves the panels when the list is empty. A result you open at its own place (a picture from the gallery, an X-Ray from any of its doors, a saved answer from View Artifacts, a chat from Chat History) leaves the list too, and so does one you delete there. Deleting a chat whose answer is still on its way stops the request.

**Good to know:**

- **Four at once.** Up to four tasks can be on their way in the background: pictures, saved answers and chats together. On a device that is short of memory it can be three or two. When there is no room, a message says so: the run stays in its window, and one you wanted to start in the background from its popup is not started (the popup stays open, and the button beside it starts the run in a window). An X-Ray build is not counted: there is only ever one.
- **Not the same thing twice.** While an answer is on its way in the background, starting the same action for the same book again says that it is already being made and names the list. Another action, or the same one for another book or for another part of this one, starts as usual.
- **Closing the book.** A saved answer or a chat's answer goes on, and is saved with its book. The book's own X-Ray stops when its book is closed, as it does when it is built behind the page, and one line says so.
- **The automatic X-Ray waits** while a request is on its way in the background, as it does while an answer arrives in a window. An X-Ray build or update you start yourself at that moment says that a request is still on its way.
- **If one fails**, the usual message appears, starting with which task it was. A saved answer that fails, is cut off before its end or cannot be saved leaves the list with one message that says why; nothing of a cut-off answer is kept, and you start the action again from where you started it. A picture the provider refuses asks what it always asks ([When a picture is refused](Image-Generation#when-a-picture-is-refused)), and a further try from there waits in its window again.
- **Nothing is asked in the background.** What a request may send is asked before its waiting window opens, or before it starts in the background.
- **The list lasts as long as KOReader runs.** A finished result is already saved, a chat only if chats are saved by themselves (above). A task still on its way when KOReader closes is lost.
- **A device that sleeps.** While a task is on its way, KOAssistant holds off the sleep that KOReader starts by itself when nothing was touched for a while ([Troubleshooting](Troubleshooting#the-e-reader-goes-to-sleep-in-the-middle-of-a-long-run)); the power button and the cover still put the device to sleep. On an e-reader that turns Wi-Fi off for its sleep, a request on its way can never finish. A task in the background is stopped then and sent again when Wi-Fi is back; in between its row starts with "Waiting for Wi-Fi". KOReader turns Wi-Fi back on after a sleep only when its own **Restore Wi-Fi connection on resume** is on, so the row has a **Resume** button: it connects and sends the task at once. A provider may charge for every send, so a task is sent again by itself only once: stopped by a sleep a second time, its row starts with "Stopped by sleep" and it waits for your **Resume**, and a message says so. A run you are waiting for in its own window is not sent again by itself. An X-Ray build keeps its own rule ([When a build stops](Using-X-Ray#when-a-build-stops)): it waits for the connection as often as it must and goes on from the step it was at, and **Resume** on its row brings the connection up and sends that step now.
- **A reader that stops a few seconds after the last touch** (some Android e-readers): a task in the background goes on at your next page turn ([A wait stops until you touch the screen](Troubleshooting#a-wait-stops-until-you-touch-the-screen)).

## Minimal Popup

An answer can skip the full-screen window entirely. With the minimal popup on (it is, by default), answers from its registered actions land in a small popup with no button row instead of opening their usual window.

- **Which actions:** Translate, Quick Define, Quick Explain and Simplify by default, and Read as Text for a part of the page you picked with [Select from Page](Select-from-Page). Pick the set under **Settings → Minimal Popup** (its **Actions Using Minimal Popup** row). Any highlight action that answers with text can join.
- **When** (the **Minimal Popup View** row): **Always** (the default) shows every answer in the popup (it is up to about half the screen tall), and a long one scrolls there: swipe up or down, or use the page-turn keys. A popup that scrolls stays **beside the text you selected, not over it**: it is as tall as the room above or below the selection allows, so the original stays in view while you read the answer (only where neither side leaves room for about four lines does it cover the selection). **When it fits** uses the popup only when the whole answer fits in it; longer answers open the usual window directly. **Off** disables the feature. (When it fits was the default until v0.26. The update moved everyone to Always once; pick When it fits again if you prefer it, and it stays.)
- **Where** (the **Popup Style** row): **Floating box** (the default) sits right at your selection (on the page of an EPUB or a PDF, and at text you selected inside a window; at the part of the page you picked with [Select from Page](Select-from-Page)) and is as wide as KOReader's own dictionary window, a little narrower than the chat window a tap opens. A short answer gets a smaller box, only as wide as its text and centered under the words it is about. **Footnote panel** sits at the bottom of the screen from edge to edge, like KOReader's footnote popups.
- **What it shows:** the answer the way the window it opens would show it. In the Markdown view that is bold, italics, lists, each script in its own face and each paragraph in its own direction; with your view on Plain Text it is the plain text ([Markdown and plain text](#markdown-and-plain-text)).
- **The selected text stays marked** while the answer is on its way and while the popup is open, and for half a second after you close it, so that your eye finds the place. Once you save the answer the passage is a highlight, and the mark makes way for it.
- **Text selected inside a window:** select a few words in a chat window, in the popup itself or, with Enhance text selection on, in KOReader's text viewers, its dictionary window and its footnote popups, and tap **Translate** or one of your quick actions (or select a single word with the dictionary bypass on). When that action is one of the popup's, the answer comes in the popup **beside the words you selected, in that window**, and they stay marked until the popup closes. This popup has no **+**: its answer is about a piece of another answer, not about a passage of the book ([Selecting text in a window](#selecting-text-in-a-window)). The menu sign sits in that corner instead.
- **Its menu:** every small popup has one, behind the sign in its bottom corner. Where that is a **+** (or the tick), long-press it. Where there is nothing to keep, the **menu sign** (three bars) sits there: tap it. That is so for a saved answer (where a tap anywhere in the popup opens the menu too), an answer about text in a window or about a picture in an EPUB, and an [X-Ray card](Using-X-Ray#entity-cards) shown as a floating popup. The menu is laid out the same way everywhere. At the top stands what you can do with this answer. In the middle are the popup's switches: **Floating box** or **Footnote panel**, **Popup font size**, and for a new answer **Auto-save … answers**. A tap on one changes the popup at once and the menu stays open, so a second tap in the same place takes it back. At the bottom are the doors to the rest of the settings. A tap outside closes the menu and leaves the popup.
- **Its own font size:** the popup uses the chat window's Font Size unless you give it one of its own, in that menu or in **Settings → Minimal Popup → Popup Font Size**. The chat window keeps its own size.
- **Its settings, from the popup itself:** the menu ends with **Minimal Popup Settings…**. It opens the panel you get by holding the Minimal Popup tile of Quick Settings, over the popup. Close the panel and the answer is there again as the settings are by then (another shape, another size). If you switched the popup off for that answer there (the view to Off, or its action taken off the list), the answer opens in its usual window instead. A saved answer always comes back in the popup: the view is about new answers. **All Settings…** in the panel closes the popup, as a tap outside does, and opens Settings → Minimal Popup. Before it stands the door to the settings of what the popup shows, when it has settings of its own: **Translate Settings…** for a translation, **Dictionary Settings…** for a dictionary-style answer (Quick Define, for one) and for KOReader's own dictionary. Each opens the panel of its Quick Settings tile in the same way.
- **Tap to expand:** tapping the popup opens the answer in the action's usual window (the translate window for Translate, the compact dictionary window for Quick Define, the chat window for Quick Explain and Simplify), where replies and all the usual buttons live.
- **And back:** in that window **More… → Back to Popup** (in a dictionary window the row is in the gear menu) closes it and shows the popup again, at the place it had. What you did in the window holds there: Plain Text, another font size, an answer you saved to a note, which arrives ticked. Another tap opens the window again at the page you had turned to. After a reply there is no popup to go back to. If you go back and forth a lot, put **→ Popup** on the window's row ([Your own row](#your-own-row)).
- **Keep the answer:** a small **+** sits inside the popup's bottom corner. Tap it and the answer is saved as a note on the text you selected, or on what you picked from the page ([Select from Page](Select-from-Page#keeping-what-you-picked)), exactly as [Save to Note](Contexts-and-Chat#save-to-note) saves it; the **+** turns into a tick. The sign is small, but the corner around it counts as the sign, about a fingertip wide (9 mm) on any screen, a phone's too. Tap the tick to take that answer back out. Long-press it for the popup's menu (above): **Save to Note…** lists what can go in the note, for this time or for good ([This time, or always](#this-time-or-always)), **Edit before saving…** opens the note editor first, and with **Auto-save … answers** on, every answer of this action is kept by itself and arrives already ticked ([saving answers automatically](Contexts-and-Chat#saving-answers-automatically)). When the answer is about a single word, the same menu has **Open KOReader's dictionary**: KOReader's own dictionary window for that word, over the popup ([Dictionary and Translation](Dictionary-and-Translation#dictionary-bypass)). For a dictionary answer about a word it also has **Add to vocabulary builder** ([Vocabulary builder](Dictionary-and-Translation#vocabulary-builder)). After a translation by Google Translate it has **Translate again with AI**: the same text by your AI model ([Dictionary and Translation](Dictionary-and-Translation#translate-with-google-instead-of-ai)). It takes no room from the answer, and it shows only when the answer belongs to a passage of the open book; elsewhere the menu sign has its place.
- **A saved answer, again:** tap the highlighted passage later and the popup shows its note, beside the passage. In the corner sits a menu sign (three bars) where a new answer has its **+**: tap it, or anywhere in the popup, for its menu (**Edit note**, **Delete note**, the highlight's menu, KOReader's own note window, where the answer came from, and under them the popup's switches and settings). Every saved answer opens this way, whatever action made it and whether or not the popup is on for new answers, also after you have edited the note; a long note gets a taller popup, beside the passage where there is room, and scrolls. Switch it off with **Settings → Saved Answers & Anki → Show Saved Answers in the Minimal Popup** ([details](Contexts-and-Chat#tapping-a-highlight-that-has-a-saved-answer)).
- **Select a word:** a single word selected in the popup is looked up, and a longer selection or a longer press opens the selection popup (Copy, Dictionary, Translate and the rest), as in any KOAssistant window ([Selecting text in a window](#selecting-text-in-a-window)). The popup stays underneath.
- **Move it:** long-press the box where there is no text, and drag: on its edge (a little outside the border counts too), or on the white after a short line or under the text. The box goes as far as your finger. A long-press on a word still selects, as above. A long-press on white that you lift without dragging puts the box back where it first appeared; once more there and the box turns see-through, so you can read the page under it, and solid again at the next. Nothing else moves it: a swipe scrolls a long answer, and a swipe sideways or a drag without the long-press does nothing. The footnote panel does not move.
- **Dismiss:** tap outside the popup, or press Back. The footnote panel also closes on a swipe down above it. The page-turn keys never close the popup: they scroll a long answer, and at its end they do nothing.
- **No streaming:** these requests skip the streaming window. A small notice in the corner ("Translating…", or the action's name) keeps the page visible while the request runs; a tap, a swipe or the Back key cancels it, and a page button does nothing. Replies in the expanded window follow your streaming setting again.
- It applies only to actions run on a highlight, and never to full-page translation.
- The popup stands aside for an action you run from the buttons of KOReader's dictionary window: that answer is about the word in the book, which the window covers, so it opens in its usual window. Text you select inside the dictionary window gets the popup beside it, as in any window.
- A Quick Settings tile (**Minimal Popup: On** / **Off**) toggles the whole feature and remembers whether you had Always or When it fits. Hold the tile for the view, the style, the popup's font size and the actions that use it; **All Settings…** there opens Settings → Minimal Popup. The same panel opens from the popup's own menu (**Minimal Popup Settings…**, above).
- **Saved answers** open in the popup too, whatever the view above says, unless you turn **Show Saved Answers in the Minimal Popup** off (Settings → Minimal Popup, or Saved Answers & Anki: the same switch).
- **KOReader's own dictionary** can show here too: with **Show KOReader's Dictionary in the Minimal Popup** on (Settings → Minimal Popup, or Dictionary Settings: the same switch; off by default), a word you select shows the definitions of your KOReader dictionaries in the popup in place of KOReader's dictionary window, with a small line at the bottom to turn from one dictionary to the next (arrows, a count and the dictionary's name) and, if you turn it on, a row of buttons. No AI is used ([Dictionary and Translation](Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup)).

## Markdown and plain text

KOAssistant offers two view modes for displaying AI responses.

**Markdown view** (default)

- Full formatting: bold, italic, headers, lists, task lists (`- [ ]` and `- [x]` drawn as ☐ and ☑), code blocks, tables
- A numbered list keeps the numbers the answer wrote: items with blank lines between them count on (1, 2, 3), and a list that goes on after a paragraph, a quote, a table or bullets, or that starts past 1, is shown with the answer's own numbers
- A message you typed with line breaks in it shows each line as a paragraph of its own (Plain Text shows the lines as typed)
- Best for most users with Latin scripts

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/answer-table.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/answer-table.gif" width="360" alt="A question asks for a table; the table fills row by row as the answer arrives, and the finished answer is turned by a page"></a><br>
<sub>KOAssistant 0.27.0</sub>

**Plain Text view**

- Uses KOReader's interface fonts, which fall back letter by letter (Noto faces for Arabic, Devanagari and Bengali, FreeSans for Hebrew, and emoji once the emoji font is installed)
- Thai and the other scripts the Markdown view has no face of its own for read better here; Arabic and Hebrew read well in both views. Emoji need the installed emoji font here ([Troubleshooting](Troubleshooting#emoji-font-setup)); the Markdown view draws them on its own
- Markdown is stripped to keep the text readable (**Settings → Display Settings → Rendering → Plain Text Options → Apply Markdown Stripping**, on by default; turn it off to see the raw markdown):
  - Headers → hierarchical symbols (`▉ **H1**`, `◤ **H2**`, `◆ **H3**`)
  - **Bold** → renders as actual bold
  - *Italics* (asterisks) → preserved as `*text*` for prose readability
  - _Italics_ (underscores) → bold (for dictionary part of speech)
  - Lists → bullet points (•); task items → ☐ and ☑
  - Code → `'quoted'`
  - Line spacing tuned to match the visual density of the Markdown view
- **BiDi support**: a line that mixes right-to-left and Latin words is laid out by the rule of the Markdown view (below): an English definition that opens with an Arabic headword stays left-to-right, an Arabic sentence with an English name in it stays right-to-left. RTL-only headers align naturally to the right

**How to switch:**

- **This chat**: the gear menu's **View: Markdown** (the row then reads **View: Plain Text**); in a dictionary window, and in any window whose row has it, the **MD ON / TXT ON** button. The window stays at the text you were reading, and the choice stays with the chat: replies, closing it and reopening it keep it.
- **Your default**: **Settings → Display Settings → Rendering → View Mode**, or long-press the switch (the button, or its row in the gear menu) and tap **Default view mode**. Every chat you have not switched follows it.

Long-pressing the switch opens the **Display** menu: **Default view mode**, **Latest reply on new page**, **Font Size**, **Alignment** and **Strip markdown in text mode**, the same settings as in the gear menu and Display Settings.

**If text does not render correctly in the Markdown view**, switch to Plain Text: the Markdown renderer draws each script in its own face (Arabic, Persian and Urdu in the right-to-left font; Hebrew, Devanagari and emoji in fixed faces) and a letter none of those cover in a fallback face, while Plain Text uses KOReader's interface fonts letter by letter. See [Troubleshooting](Troubleshooting).

**Math formulas:** in Markdown view, LaTeX math in responses (`$...$`, `$$...$$`, `\(...\)`, `\[...\]`) is shown as readable formulas: Greek letters and operators as real symbols, superscripts and subscripts, vector arrows and hats, roots, fractions as `a/b`, and `$$` blocks on their own centered line. This is display-only: saved chats, copies, exports and notebook entries keep the original LaTeX, which apps like Obsidian render fully. Plain Text view shows the LaTeX as written. Toggle it under **Settings → Display Settings → Rendering → Render Math Formulas** (on by default; grayed out while Plain Text is your default). True typesetting (stacked fractions, matrices) is not possible in the window's renderer; those flatten to `a/b` and `(a, b; c, d)`.

**Right-to-left text in the Markdown view.** Every paragraph, heading, list item, quote and table cell is laid out in its own direction. In a line that mixes directions the word under your finger is the word that is selected or looked up, and a drag takes the words between the two in reading order. A bracket or a comma typed against an Arabic word belongs to that word, as a full stop belongs to the word before it, and is drawn on the far side of the phrase: in `(مضاف إليه, complement)` a finger on إليه takes `إليه,` and marks that word and its comma, not the word beside it. A pair of brackets stays in one piece with the words it belongs to: the year after an Arabic title in an English line stands behind the title, and the `(ML)` after `Machine Learning` in an Arabic line stays with those two words. A block that begins in the language direction of the message it belongs to keeps that direction (in an English answer, a line such as **Synonyms:** followed by Arabic words stays left-to-right; in an Arabic answer, a line that opens in Arabic and lists Latin terms stays right-to-left); any other block goes by the majority of its words (the first word when they tie). So a chat that mixes directions reads right block by block: an Arabic answer with a Latin name in it, an English answer quoting Arabic, an earlier right-to-left reply above a later English one. Arabic, Persian, Urdu, Syriac and the other right-to-left scripts all count. A right-to-left quote mirrors its border, and the Left and Right alignments keep their side for both directions. A table takes its direction by the same rule as a paragraph. A right-to-left table is laid out right-to-left as a whole: its first column on the right and each cell's text at the right of its cell, while every cell keeps the direction of its own words (an English cell in an Arabic table keeps its full stop at its end); a table with an Arabic column in an English answer keeps its order. A table too wide for the screen is shown as lines of header and value, which a right-to-left table writes right-to-left with its rule on the right. Left-to-right lists are real lists (nested ones indented); a list with a right-to-left item is shown as marked lines, since the renderer draws no markers for a right-to-left list. Arabic, Persian and Urdu letters are drawn in **Noto Naskh Arabic**, the face KOReader gives Arabic books, bold included, wherever they appear: a whole paragraph, or a word quoted inside an English sentence. Hebrew and Devanagari take the faces KOReader's own interface uses for them, and emoji are drawn with the plugin's bundled emoji font, no install needed. The **Right-to-left text font** row below picks another Arabic face. A dictionary window that shows the book's sentence above the answer judges the answer by its own words: an English definition under an Arabic sentence stays left-to-right, even where it opens with the Arabic headword.

**Right-to-left text** (under **Settings → Display Settings → Rendering** unless a row names another screen):

- **Right-to-left text font** (Noto Naskh Arabic): the font of Arabic, Persian and Urdu letters in the Markdown view, wherever they appear, and in the X-Ray card's footnote panel. **Noto Sans Arabic UI** is the face of KOReader's own text windows; any font KOReader knows can be picked, each row drawn in its own face (a font you copy into KOReader's fonts folder appears after a restart); **None** keeps the window's fallback font for those letters. Hebrew and Devanagari have their own fixed faces; Bengali keeps the window's fallback font. Grayed out while Plain Text is your default.
- **Text Mode for Dictionary** (off; under **Settings → Dictionary Settings**): dictionary windows always use Plain Text, whatever your view mode.

A chat whose view you switched keeps that choice across replies, a reopen and a rotation; no window switches to Plain Text on its own.

The languages themselves are set on [Languages](Languages).

**Where a chat opens** (also under **Settings → Display Settings → Rendering**):

- **Latest Reply on New Page** (on): opens the newest reply on a fresh page. Your question and the KOAssistant label stay on the page before, and the page you land on starts with the reply's first line, the first answer of a chat included (step back one page for the question). An answer with nothing above it, such as an action's, has no label: the window starts with the answer. A chat that opens at the top instead (Open Chats at Latest Exchange off, the Chat button of a dictionary or translate window) keeps the label with its reply: after a long question the two start a fresh page together, after a short one the reply stays under it. Markdown chats get a real page break (older exchanges stay compact; the break moves forward with each reply and never touches saves or exports); Plain Text chats align the view so the reply's first line starts the screen. Chat window only.
- **Open Chats at Latest Exchange** (on): when you open a saved chat, it jumps to the newest reply instead of the top. Replies always land on the newest reply regardless. Independent of Latest Reply on New Page, which changes the page layout rather than the starting point.

## Quotes

In a highlight chat the window shows the text you highlighted above the conversation. A highlight of several paragraphs is quoted with its paragraphs apart.

- The gear menu's **Hide Quote** (then **Show Quote**) hides or shows it in this chat (useful for long selections). It can be a button of the row too ([Your own row](#your-own-row)).
- Long-press it for **Quote display (new chats)**: **Hide quotes by default**, and **Auto-hide long quotes** (used only while the first is off).
- The same defaults live under **Settings → Display Settings → Highlights**: **Hide Highlighted Text** (off), **Hide Long Highlights** (on) and **Long Highlight Threshold** (default 280), the length above which a quote counts as long.
- The translate window has its own **Show Original** / **Hide Original** button; see [Dictionary and Translation](Dictionary-and-Translation).

## Window size and rotation

**Window Size** (**Settings → Display Settings → Window Size**, also on each window's gear menu) sets how much of the screen chat, artifact, translate, dictionary and quiz windows take:

- **Standard** (default): 95% of the screen.
- **Expanded**: only a hairline around them, keeping KOReader's status bar visible while a book is open. It fits more text but leaves less room to tap outside.

Changed from the gear menu, it redraws the window you are in where it can, at the text you were reading, and KOAssistant's windows under it; otherwise it applies from the next window, and the notice says so. The streaming window follows it while Large Stream Dialog is on.

Some windows size themselves to their text:

- **Translate and artifact windows** fit their text as laid out, up to the full height, without a band of empty space at the bottom.
- **The compact dictionary popup** opens at 60% of the screen height and grows to fit a long answer, up to 80%. Window Size leaves it alone, so there is always room to tap outside it.

**Rotation:** KOAssistant's windows follow the screen when you turn your device. Chat and artifact windows are laid out again and keep your place (they show the text you were reading) and their view mode, the chat window your reply draft too; a compact popup stays compact, fitted to its text again. The chat's input box, the reply box, Save Chat and New Tag stay open, on top, with what you typed. The full-screen pages (an X-Ray's lists and entries, Book Hub, Group Hub, the lists of artifacts, chats, notebooks and pictures, the managers) fill the turned screen too, with the same rows, title and way back. Two windows wait: turned while an answer streams, the stream window keeps its shape until the answer ends (the chat window that follows fits the screen), and the minimal popup stays where it was (a tap outside closes it).

## Selecting text in a window

Text selection works the same in every KOAssistant window: chat, artifact, X-Ray browser, quiz, compact, dictionary and translate windows, and the [Minimal Popup](#minimal-popup).

| Selection | Short hold | Long hold |
|---|---|---|
| **1 word** | Dictionary lookup | Selection popup |
| **2+ words** | Selection popup | Selection popup |

**A single word** opens KOReader's built-in offline dictionary, or your KOAssistant dictionary action when the dictionary bypass is on ([Dictionary and Translation](Dictionary-and-Translation)), in artifact windows too. With **Settings → Highlight Settings → Short Selections as a Word** raised, a selection of up to that many words counts as a word here as well. A word that is a name in the X-Ray of the window's book opens its X-Ray entry instead ([Using X-Ray](Using-X-Ray#matching-selections)); long-press it and pick **Dictionary** to look it up all the same. The current window stays open underneath: the dictionary popup opens on top, and you return to your window when you close it. **Long-pressing** a single word shows the selection popup instead, giving access to Copy, Translate and the rest. A run of more than four Chinese, Japanese or Korean characters counts as a selection, not a word, since such text has no spaces.

A long hold is about three times KOReader's long-press interval: 1.5 seconds with KOReader's default of 500 ms. The interval is set in **KOReader's gear menu → Taps and gestures → Gesture intervals → Long-press interval**.

**The selection popup** (two columns; tap outside it to dismiss):

| Button | Action |
|---|---|
| **Select**, **Select all** | Make the selection longer than one hold can: see [Select and Select all](#select-and-select-all) below. The first row of the popup |
| **Copy** | Copy to clipboard |
| **Save Selection to Note** | Save the selected words alone as the note of the passage or word the answer is about (a card often wants three words of a definition, not the whole entry). Shown in a chat, dictionary or translate window, and in the Minimal Popup, when the answer belongs to a selection in an open book; with Enhance text selection on, also in KOReader's dictionary popup for a word looked up in a book ([keeping a definition](Dictionary-and-Translation#keeping-a-definition-from-koreaders-dictionary)) |
| **Dictionary** | The dictionary, as for a single selected word: KOReader's offline dictionary, or your dictionary action when the bypass is on (a short answer then comes in the [Minimal Popup](#minimal-popup), beside the selected text). Never the X-Ray entry, also for a word that is an X-Ray name |
| **Wikipedia** | KOReader's Wikipedia lookup (when the reader offers it) |
| **Look up in X-Ray** | Search the book's X-Ray for the selected text. Shown when the window's book has an X-Ray. The only entity lookup available from a chat opened out of the file browser, and the only one that handles multi-word names |
| **Translate** | Translate via KOAssistant's Translate action, with your settings as they are when you tap (the popup's view, Translate With, your provider), whatever the chat was opened with and whatever model you picked for that chat. While Translate is one of the [Minimal Popup](#minimal-popup)'s actions the translation comes in the popup, beside the selected text. Nothing of it is kept on the passage of the book the window is about |
| **Your quick actions** (Quick Define, Quick Explain and Simplify by default) | Run that action on the selected words, with your settings as they are when you tap. The action is given what it is given for a selection in the book, taken from the window's text instead of the page: see [What an action is given in a window](#what-an-action-is-given-in-a-window) below. The window's book is named as it is for a passage of the book (a general chat's window names none), and nothing is kept on the book's passage. Where the [Minimal Popup](#minimal-popup) is on for the action, the answer comes in the popup beside the selected text, and the window you selected in stays open under it. Which actions are listed, and in which order, is set under **Settings → Menus & Buttons → Selection Menu Actions** (Translate and the Minimal Popup's actions until you change it; the list can follow your highlight menu instead, or be one of its own); an action named like another row carries the (KOA) mark |
| **Chat/Action** | Open the input window on the selected words, to type a question or tap an action, as the button of the same name does for a selection in the book: see [Chat/Action on selected words](#chataction-on-selected-words) below. Its row can be turned off or moved in **Selection Menu Actions** |
| **Add to Notebook** | Append the text with a timestamp to the book's notebook (created if needed). Book chats only, not general or library chats |
| **Add to reply** | Quote the selected text into your reply draft and open the Reply box. Full chat windows only (not the Minimal Popup, which has no Reply box) |

- **The words as written:** what you select is handed on as the window's own text writes it, not as the screen drew it. A formatted window (a footnote popup, an HTML dictionary entry, the Markdown view) draws a word broken at a line's end with a hyphen and can draw a word with a typographic apostrophe in two pieces ("master’ s"); Copy, Translate, the quick actions, Save Selection to Note and Chat/Action get the whole word ("master’s"), and a selection over two paragraphs keeps its line break. The same holds for a part of a definition saved in one step ([Keeping a definition](Dictionary-and-Translation#keeping-a-definition-from-koreaders-dictionary)).
- **Highlight clearing**: the selection's highlight clears automatically after any action or when you dismiss the popup. When the answer comes in the Minimal Popup, the selection stays marked until that popup closes.
- **Chaining lookups**: look up a word, see an unfamiliar word in the AI response, select it to look that up too. The window stays open underneath throughout.
- **Whose book:** an answer about text you select inside a window belongs to that window's book, whatever book is open. Select text in a chat, an X-Ray page or a saved result of another book (opened from the Book Hub or Chat History, say) and the request uses that book's own settings (its languages, its Background, its domain), a question about what may be sent is asked about that book and answered for it (**Allow for this book** is that book's), and a chat it saves is saved with that book, also when no book is open. A window opened from there (the answer's own window, KOReader's dictionary for a word you selected) follows the same book. Text selected in a general chat is saved with the general chats and takes no book's settings. A window KOReader opens over the book you are reading (its dictionary, a footnote) belongs to that book. KOReader's own windows opened from another book's window follow that book too, and so does whatever is opened from those in turn: a Wikipedia article, a dictionary window or a text viewer opened from another book's chat, X-Ray page or saved result is that book's, and one opened from a general chat belongs to no book.
- Selection, Copy and Export also work inside the **Show Sources** and **Show Reasoning** viewers, so you can pull a cited URL or a reasoning excerpt straight out of them.

### Select and Select all

One hold selects what is on the screen of a window. The popup's first row makes a selection longer:

- **Select** is KOReader's own way from the book's page: the popup closes, your selection stays, you scroll the window (a swipe or a page key) and select a word where the selection should end; a single word is enough. The popup opens again on everything from your first selection to that word, across the window's pages. It works backwards too (select a word before your first selection).
- **Again and again:** tap **Select** in that popup to go on. Every Select keeps everything selected so far, so a third hold still starts at your first words.
- **What you see meanwhile:** the selection stays marked wherever it is on screen, also while you scroll and come back, and while your finger rests on the next word everything from the selection to that word is marked.
- **Select all** opens the popup again on the window's whole text, so Copy, Translate, a quick action, Chat/Action or Add to Notebook act on all of it.

Both are there in every window with a selection popup: a chat window, the Minimal Popup, an X-Ray page, an X-Ray card shown as a floating popup, and, with Enhance text selection on, KOReader's dictionary and Wikipedia window, its text viewers and footnote popups. What is selected is the window's own text, paragraph breaks included.

### What an action is given in a window

An action run on words you selected in a window is given what it is given for a selection in the book, with the window's text in the page's place:

| Action | From the window's text |
|---|---|
| One that answers about the words: **Quick Explain**, **Simplify**, **Explain**, **ELI5**, most of your own | The window's book by title and author, as for a passage of the book; a sentence that says where you selected the words (in a footnote, in a looked-up entry, in an answer); and as much of the window's text as **Text Sent Along from a Window** says, your selection marked in it: the whole text when it is short, else the paragraph, unless you changed it |
| A [dictionary action](Dictionary-and-Translation#dictionary-actions): **Quick Define**, **Dictionary**, **Deep Analysis**, and yours with that tick | The sentence the words stand in, as **Settings → Dictionary Settings → Context Mode** says (Sentence by default; None sends the words alone) |
| **Translate** | Nothing, the words alone, unless **Settings → Translate Settings → Include Surrounding Context** is on. Then the window's text goes along after the words, as much as **Text Sent Along from a Window** says (the sentence at least), for the AI to translate by and not to translate. Google Translate is never given it |

- **The same rule as in the book.** There the text around a selection goes along as **Settings → Highlight Settings → Surrounding Context** says; in a window **Settings → Menus & Buttons → Text Sent Along from a Window** takes its place, since a footnote or an entry is short enough to go whole. An action you set never to take the text around a selection takes none of the window's text, and one set always to take it takes the sentence at least. The dictionary actions go by their own setting in both places.
- **Asked at the tap, where it needs your yes.** A window's text that was made from something of yours which is still on Ask (an X-Ray entry built from the book's text, say) is asked for when you tap the action: **Allow once**, **Allow for this book**, or **Continue without** to send your words alone. A footnote follows "the text around what you tap" (Allow by default); a looked-up entry and a Wikipedia article need no question, and neither does a chat's own text when the action goes to the AI provider that answered that chat (it already has it; another provider is asked).
- The same holds for an action you tap inside the Chat/Action window below, where the **Ctx** chip says how much goes along for that chat.
- **A single word gets its sentence too.** With the dictionary bypass on, a word you select in a window is looked up with the sentence it stands in, cut from that window's text, as a word of the book gets the one around it on the page; and so is a word looked up from a window in KOReader's dictionary window, when you tap one of KOAssistant's buttons there. Where the window holds the word more than once, the sentence is the one your finger was on.
- **Long-press a row** of the selection menu for [the action's window](Actions-and-Menus#a-long-press-on-an-action): what it does, the ways to run it once another way (Translate with Google for this once, another model), **Move** and **Remove from Menu**. The selection menu stays open under it.
- **The window's book is named, and no other.** An action that names the book for a passage of it names it here too, as a question you type in the Chat/Action window does: title and author, as **Book info** says (None: nothing names it). It is the book the window belongs to (see **Whose book** above), which need not be the one that is open; a general chat's window names none. Your reading position, and what Spoiler Protection says about it, is that book's as well: an action on words of a chat about another book is never told where you are in the open one.

### Chat/Action on selected words

**Chat/Action**, the last action row of the selection popup, starts a chat about the words you selected in a window: a footnote popup, a dictionary or Wikipedia window, a chat, a saved result, an X-Ray entry's page or its card, or a text viewer. It is the same door as **Chat/Action** in the book's highlight menu. (**Chat about this**, without the slash, is the button of an X-Ray entry's page and of a saved result: a chat about the whole of it.)

- **What opens:** the input window. Type a question and tap **Send**, or tap one of the actions listed (the X-Ray Chat list: Explain, Elaborate, ELI5, Fact Check and Connect by default; the gear's **Choose and Sort Actions…** changes it).
- **What the request says:** a short note on where the words were selected, so an AI answer or a looked-up entry is not taken for the book's own text, and a request to use that as background and not to talk about it. It names what the window shows where that is known: the X-Ray card that opens over the page is an X-Ray entry, not a footnote, although it is drawn like one, and the note says what an X-Ray is (a reader's guide an AI wrote from the book). KOReader's lookup window is named in general terms ("a lookup popup: the entry for ... in <the source's title>"), since a dictionary source can just as well hold a commentary or a translation: the title says which.
- **Context:** the window's own text goes along, with your selection marked in it: all of it when it is short, else the paragraph around the words. Short is up to 8,000 characters for a looked-up entry, an article's text as shown, an answer or an X-Ray entry, and up to 2,000 for a footnote: a footnote is the book's own text, and no more than a page of that goes along unless you choose it. A paragraph longer than 2,000 characters (a long footnote with no paragraph break) is cut around your selection, at sentence ends. The **Ctx** chip changes that for this chat: the whole text, the paragraph, the sentence, or nothing; the row marked is what goes along. The whole text is always one of the choices; for a long text its row says how many characters go along ("Whole footnote (2,421 characters)"). From an X-Ray card the whole text is the whole entry, not only the sentence the card shows. **Settings → Menus & Buttons → Text Sent Along from a Window** sets what a new chat starts with and what a quick action takes; a **long-press on the Ctx chip** opens that setting's choices right there (tap = this chat, hold = from now on, as on the other chips).
- **Nothing is asked to open it, or to pick in the chip.** A window's text that was made from something of yours which is still on Ask (an X-Ray entry built from the book's text, say) is asked for when you tap **Send** or run an action, as the text around a selection on a page is: **Allow once**, **Allow for this book**, or **Continue without** to send your words alone; **Cancel** keeps what you typed ([Privacy and Data](Privacy-and-Data#where-it-is-asked)). Set to Never, it stays out and the chip reads **Ctx off**. A footnote is the book's own text around what you tapped and follows that setting (Allow by default); a looked-up entry and a Wikipedia article need no question.
- **Where it is saved:** with the book the window belongs to (see **Whose book** above), marked with the kind of window it came from. Chat History shows that before the title: "Footnote · ...", "Lookup · ...", "Wikipedia · ...", "Chat · ...", "Saved result · ...", "X-Ray · ...". Words selected on an X-Ray entry's page or on its card start an X-Ray chat about that entry, counted on the X-Ray's **X-Ray chats** row.
- An answer of such a chat is not kept on a passage of the book (there is none), so its window has no Save to Note; Copy and the notebook remain.

**The whole of a looked-up entry:** KOReader's dictionary and Wikipedia window have a **Chat (KOA)** button among KOAssistant's buttons; on a full-page Wikipedia article it stands between **Save as EPUB** and **Close**. It opens the same input window on everything the window shows (the entry, the article's text), with no context chip, since there is nothing more to take along. It is a member of the Dictionary Popup's list like the actions: **Settings → Menus & Buttons → Dictionary Popup Actions** moves or removes it. A footnote popup and a text viewer have no button row: use **Select all**, then **Chat/Action**.

**In KOReader's own windows:** turn on **Settings → Menus & Buttons → Enhance text selection** (under "Text selection in viewers") to bring the same behavior to the three kinds of KOReader window in which text can be selected: dictionary popups and Wikipedia results, the bookmark viewer and any other KOReader text viewer, and footnote popups (a book's own footnotes, and popups other plugins show the same way). Same rules: single word → dictionary, long-press single word or multi-word → selection popup. Words in a line that mixes directions are picked there as described under [Markdown and plain text](#markdown-and-plain-text). Off by default: KOReader then looks a selection up, or copies it, at once. A change applies to the next window you open. The same switch is the Text selection topic of the [Setup Wizard](Setup-Gestures-and-Panels#setup-wizard), which an update asks about once.

## Show Sources and Show Reasoning

**The links at an answer's end.** Under an answer that used reasoning, web search or Text Search (an action run with **Search the text** too) stands a line of links to what it was made with, for example *Reasoning · Sources (4) · Text search (3)*. Tap one and you see it for that answer alone; **More…** has the same for the whole chat.

- **Reasoning** opens what the model thought. With OpenAI, which keeps that to itself, the link names the effort that was asked for ("Reasoning (high)"). For a book with [spoiler protection](Spoiler-Protection#the-models-thinking) on it reads **Reasoning (may contain spoilers)**.
- **Sources** opens the web pages, the number says how many. It reads **Web search** when the provider named none.
- **Text search** opens the lookups in the book's text, or **Whole text** when a short text was sent in one piece.
- **The model that wrote the answer** comes first in the line once more than one model has answered in the chat: "*claude-opus-5-6 · Reasoning*". It is a name, not a link, and every answer of such a chat has it, whatever else it came with.
- **Where a link cannot be tapped** (in Plain Text, on a device without a touch screen, or with KOReader's **Tap to follow links** off) the line says where the same things are: "[Reasoning · Sources (4): under More…]", or "in the gear's menu" in a dictionary window. Dictionary windows leave reasoning out of the line (Show Reasoning still has it).
- **Artifact windows** show no such line: **More… → About this result…** says it ([the artifact window](Artifacts-and-Caching#the-artifact-window)). Copies, exports, notes and saved chats never hold it.
- **Each link has its own switch**, all on by default: **Settings → Advanced → Reasoning → Show Link Under Answers**, **Settings → Advanced → Web Search → Show Link Under Answers** and **Settings → Advanced → Text Search → Show Link Under Answers**.

**Show Sources** (under **More…** in the chat window and the translate window once the chat used web search or Text Search; in a dictionary window a row of the gear menu, grayed out until then) opens **Sources & Lookups**, which lists for each response:

- the **web search queries** the AI ran and the **web sources** it consulted, page titles linked to their URLs (tap one for the link dialog). Gemini's Google redirect links show as titles only. When a provider reports no sources, the viewer says so ("Web search was used, but this provider/response did not report sources.").
- the **lookups in the text** the AI made ("Lookups in the text: 3"), a line for each: what it looked for, in how many places that stands and on which pages, and the pages it read.

The sources persist with the chat. Pre-search prose is preserved behind an inline *[Searched the web]* marker rather than being discarded.

**Show Reasoning** (under **More…** in the chat window and the translate window once the chat has reasoning; in a dictionary window a row of the gear menu, grayed out until then) opens **AI Reasoning**: the model's reasoning for each response, in italics as the streaming window shows it. For a book with [spoiler protection](Spoiler-Protection#the-models-thinking) on, the row reads **Show Reasoning (may contain spoilers)**. OpenAI does not expose reasoning content, so its entries only say that reasoning was requested (and at what effort). Chats from older versions may say reasoning was used but its content was not captured.

Both windows support text selection and have an artifact window's row: **Copy**, **⇱**, **⇲** and **Export** (a `.txt` file in a folder you pick); the switch between Markdown and Plain Text is in their gear menu. How reasoning, web search and Text Search work is on [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).

## Copy and export

- **Copy** (chat window) copies the chat in the form set by **Settings → Chat & Export Settings → Content Format → Copy Content**; long-press it to choose for this time, or for good ([This time, or always](#this-time-or-always)). Dictionary and translate windows follow their own Copy Content rows.
- **Export** (under **More…** in the chat window and the translate window, in the gear menu of a dictionary window) writes the chat to a file: the content **Export Content** names, as Markdown or plain text per **Export Style** (both under **Settings → Chat & Export Settings → Content Format**), into the folder set by **Settings → Chat & Export Settings → Save Location**. Long-press it to choose the content as for Copy. It writes a file only; use Copy for the clipboard. The copy-or-save chooser belongs to the Chat History browser.
- **Artifact windows** have **Copy** on their row and **Export** under **More…**; both add a header with the artifact's details, and Export asks for a folder.
- **The Sources and Reasoning windows** export a `.txt` file to a folder you pick.

Formats, file names and folders are explained on [Conversations, Notebooks and Export](Conversations-Notebooks-and-Export).

## Display settings

**Settings → Display Settings** holds the window options explained above: **Rendering** ([Markdown and plain text](#markdown-and-plain-text)), **Highlights** ([Quotes](#quotes)) and **Window Size** ([Window size and rotation](#window-size-and-rotation)). The rest:

- **Emoji**: three switches, all off by default.
  - **Emoji Menu Icons**: emoji icons in the plugin's menus and buttons. The settings menu (💬 Chat & Export Settings, 🤖 the model row, 📖 Reading & Library, 🔒 Privacy & Data and others); chat history (💬 general, 📚 library and 📖 book entries, 🏷️ on tags); the notebook browser (📓) and the artifact browser (📖); the X-Ray browser's categories (👥 Characters, 🌍 Locations, 💭 Themes, 📖 Lexicon, 📅 Timeline, 📍 Current State or Current Position, 🏁 Conclusion and more), which is where the icons help most; the chat window where its buttons have words (🏷️ Tag, 📌 / ⭐ Pin / Star) and the Reply box chips (🌐 Web, 🔍 Text, ⚡ Quick, 📎 Attach); and the streaming window (🔍 Searching the web, 🔗 Found). Translate, the two bypasses, Continue Last Chat and the buttons that swap Quick Settings for Quick Actions and back, for which no emoji fits, have one of KOReader's own icons in the same place.
  - **Emoji Panel Icons**: icons on the tiles of the panels (🤖 Model, 🎭 Behavior, 🌍 Languages and so on).
  - **Emoji Action Indicators**: marks after action names showing what a tap on the action will use (📄 the book's text, 🔍 a search of the text, 🌐 web search and the rest), crossed out where the action needs something it cannot have now; the legend is on [Privacy and Data](Privacy-and-Data#seeing-what-an-action-uses). Independent of Emoji Menu Icons: you can enable either or both.
  - All three need an emoji font, which KOReader does not ship. If icons appear as question marks or blank squares, your device has no compatible emoji font; see [Troubleshooting](Troubleshooting).
- **Plugin UI Language**: the language of the plugin's menus and dialogs, not of AI responses: Match KOReader (default), English, or one of 26 translations. Requires a restart. See [Languages](Languages).

Every row with its default is listed on [Settings Reference](Settings-Reference).

## A window about another book

A Book Hub, a group's page and the artifact browser can open chats and artifacts of a book other than the one you have open. Such a window belongs to that book:

- A chat started there uses that book's title, AI title, settings and saved reading position, and it is saved with that book. With **Settings → Privacy & Data → Book info** set to "Title, author & position", it includes that book's saved reading position. Text Search stays off in such a chat, since it can only search the open book.
- An artifact made from such a chat (X-Ray (Simple), for example) is saved with that book, not among the open book's artifacts.
- A window showing another book's artifact deletes, regenerates and chats about that book. Regenerating rebuilds that book's artifact and never overwrites the open book's copy.

How chats are framed is on [Contexts and Chat](Contexts-and-Chat); artifacts are on [Artifacts and Caching](Artifacts-and-Caching).

## Related

- [Contexts and Chat](Contexts-and-Chat): how a chat starts, the input dialog and its chips.
- [Conversations, Notebooks and Export](Conversations-Notebooks-and-Export): saving, chat history, export formats, notebooks, tags, pins and stars.
- [Dictionary and Translation](Dictionary-and-Translation): the dictionary and translate windows and their buttons.
- [Artifacts and Caching](Artifacts-and-Caching): artifact windows and the View / Update / Redo popup.
- [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search): what feeds Show Reasoning and Show Sources.
- [Image Generation](Image-Generation): the pictures whose waiting window has the Background button.
- [Settings Reference](Settings-Reference): every Display Settings and Streaming row with its default.
