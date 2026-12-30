# Setup, Gestures and Panels

The Setup Wizard, a checklist for your first ten minutes, the panels (Quick Settings, Quick Actions and your own), gestures, and the bypass modes that run an action with no menu at all. If KOAssistant is not installed yet, start with [Getting Started](Getting-Started).

## Setup Wizard

The wizard has two faces, chosen the first time you open KOAssistant (its menu, a panel, a page or one of its actions, by a gesture too) after installing or updating it:

**On a fresh install**, a welcome with seven short questions. What is set now, or what is recommended, is marked from the start; a tap marks another answer and saves nothing yet. **Next** saves what is marked and goes on, **Skip** goes on without saving, and **Back** (or your device's Back key) brings the question before, with your answer marked. The bars at the top of each window show how far along you are, and a grey line at the end of a question says where its setting is changed later:

1. **AI provider**: mark the one that should answer you and tap **Next**: the next window takes its API key and says where to get one. The ten common ones are listed (Ollama among them: it needs no key, and **Set its address…** is there for one on a computer in your network); **Other providers…** has every other built-in one and the ones you added. The button **From a file…** beside the key spares typing a long key: it reads it from a text file you copied over from a computer ([Getting Started](Getting-Started#option-a-in-settings)). After it, **Test Model** checks with a few small requests that it works, if you like. Signing in with the OpenAI subscription instead goes on with the setup once the sign-in is done (Cancel comes back to the list). Keys that already stand in `apikeys.lua` answer this question. The provider in use (Anthropic until you pick another) stays if it has a key there. If it has none, the one that has a key takes its place, and with keys for several the wizard asks which one should answer. **Skip** leaves nothing working until a key is added in **Settings → Model & Keys → Providers & Keys**.
2. **Privacy**: the three presets of [Privacy and Data](Privacy-and-Data): **Default (Ask)**, **Allow everything** or **Block everything**. After Block everything a window says what still goes with a request.
3. **Language**: tick every language you use; the one KOReader itself is in is ticked from the start. **Answer Language** under the list names the one the AI answers in: with more than one ticked, a tap on it goes to the next of them ([Languages](Languages)).
4. **Long press on a word**: what it brings up, in the names the settings have. **KOReader's Dictionary Window (default)** is what comes up until you say otherwise; if you have set KOReader to do something else at a long press, the answer names that ("As set in KOReader: …"). **KOReader's Dictionary in the Minimal Popup** shows the same definitions [beside the word](Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup). **Dictionary Bypass** runs an action on the word at once, with one request to your provider for each word ([Dictionary bypass](Dictionary-and-Translation#dictionary-bypass)): Quick Define, or one you pick behind **Another action for the bypass…**. The first two send nothing to an AI. An answer you cannot have yet is left out, and the window says what it needs: a dictionary in KOReader, or a provider. With neither, the wizard does not ask. For later: **Dictionary Bypass** in **Settings → Dictionary**, and **Show KOReader's Dictionary in the Minimal Popup** on its page **KOReader's Dictionary**.
5. **Open it with a gesture**: KOAssistant comes with two panels, **Quick Actions** (while you read) and **Quick Settings** (in the file browser). **Tap bottom-right corner for both (recommended)** is ticked from the start when that corner is free; under it, a row per panel names its gesture, and a tap on the row picks another one ([The wizard's gesture step](#the-wizards-gesture-step)). You can rearrange both panels, and make [panels of your own](#a-panel-of-your-own), each with its gesture.
6. **Automatic backup**: whether KOAssistant backs up your settings, chats, X-Rays, saved results and notebooks by itself: **Weekly (recommended)**, which is marked from the start, **Daily**, **Monthly** or **No automatic backup**. Nothing is backed up by itself until you have said so here or in the settings. The first backup is created right away, while you go on with the setup. The last three are kept on this device, without your API keys. For later: **Settings → Backup, Sync & Reset → Automatic Backup** ([Automatic backup](Backups-and-Updates#automatic-backup)).
7. **Icons**: KOAssistant marks its menus, buttons and panels with small icons. **Show icons** is marked from the start, and **Next** turns them on at once; **No icons** leaves them out, and is remembered. They need an emoji font, and KOReader comes without one: if yours has none, Show icons installs the one KOAssistant brings (860 KB), and no restart is needed (a few icons are a little smaller until KOReader's next start). Only where your own **Additional UI fallback fonts** leave no room for it does KOReader have to restart (**Restart now** or **Restart later**; on Android and on a Mac you do it yourself): then, with the first thing of KOAssistant you open, the wizard shows the icons once more and asks whether you see them. **Settings → Menus & Buttons → Emoji & Icons → Emoji Font** does the same at any time.

When there is a KOAssistant backup on the device, the first window offers **Restore the backup…** or **Set up fresh**. The last window lists what each question is set to now and says what to try first. **Open Quick Settings** there opens the panel where the provider, the model and the switches are changed later, and **More choices…** opens every topic, also the two the welcome leaves out because they are about buttons and windows you have not met yet:

- **Selection menu**: text you select inside a KOAssistant window opens a small menu (Copy, Dictionary, Wikipedia, Translate and your quick actions). **In KOReader's windows too (recommended)** gives the same menu to KOReader's own dictionary window, text viewers and footnote popups, so you can translate or explain a few words of a definition or a footnote right there; KOReader otherwise looks a selection up or copies it at once. **Only in KOAssistant's windows** keeps KOReader's own, and is how it is until you say otherwise (**Settings → Text Selection → Text Selection in Windows → Selection Menu in KOReader's Windows** for later).
- **Button marks**: KOAssistant's buttons sit beside KOReader's own in the highlight menu, the dictionary window and the file browser's long-press menu. A (KOA) mark at the end of a name tells them apart; as shipped it is only on the buttons whose name KOReader has too, such as Translate and Dictionary, or could have, such as Book Settings. **Only names KOReader has too**, **Every button** (which helps when several plugins add buttons there) or **No mark** sets all three places at once (for later: **(KOA) Mark** on the page of each menu under **Settings → Menus & Buttons**).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard-word.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard-word.png" width="360" alt="A question of the Setup Wizard: what a long press on a word should bring up, with three answers, the one in use now marked, and Back, Skip and Next under them"></a><br>
<sub>KOAssistant 0.27.0</sub>

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard-icons.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard-icons.png" width="360" alt="The last question of the Setup Wizard: a line of small icons, the answers Show icons, which is marked, and No icons, and Back, Skip and Next under them"></a><br>
<sub>KOAssistant 0.27.0</sub>

**After an update**, an update check: a note names what changed or was added since your last check, with **Check now** and **Later**. It covers every release in between, so updating past a release loses none of its questions. Check now asks only about those, each with the answer in use marked (or the recommended one, where you have not chosen yet), plus anything not set up yet, which the note lists too, as "not set" (a provider, say, or the Button marks question while none of its three rows holds a choice of yours, which after the update to v0.26.0 is everyone who had left the mark on every button). The question about the icons comes once, **No icons** is remembered, and with the icons on and their font there it does not come at all. Since v0.26.0: **Selection menu** (whether KOAssistant's selection menu also opens in KOReader's own windows). Since v0.27.0: **Long press on a word** (KOReader's dictionary can show in the Minimal Popup, beside the word), unless you use that popup already, KOReader has no dictionary, or a long-press on a word runs an action; **Quick Settings**, if you had arranged that panel before the update (your own tiles were kept, and the question is whether they stay, **Keep mine**, or the panel's new, shorter set takes their place, **Use the new tiles**); and **Automatic backup** (KOAssistant can back up your data once a week). The update itself turns no backup on. Each check comes once; Later never asks again, and **Settings → Setup Wizard** asks any of its questions any time.

**Settings → Setup Wizard** lists the topics (AI provider, Privacy, Language, Long press on a word, Selection menu, Button marks, Gestures, Automatic backup, Icons; Quick Settings too, while it has the tiles you arranged before v0.27.0) with what each is set to; a tap asks that question again, with what is set now marked and **Cancel** and **Save** under it. **Run everything** asks all of them. AI provider names what is connected: mark another one to add it, or to have it answer you. A **Quick: Fresh start** reset (**Settings → Backup, Sync & Reset → Reset Settings...**) keeps your API keys, your subscription sign-in and your languages. When it is done it offers every topic again, with what was kept marked (**Later** leaves it to **Run everything**). Everything the wizard sets can be changed later in Settings.

## Getting Started Checklist

After the wizard, complete these steps for the best experience:

- [ ] **Decide what you share:** your highlights, notes, notebook, book text, library scan and reading statistics are on Ask by default, so you can simply answer when an action asks; **Settings → Privacy & Data** sets a kind to Allow or Never for all books. See [Privacy and Data](Privacy-and-Data).
- [ ] **Set up gestures** (if you skipped the wizard). See [Gestures](#gestures).
- [ ] **Explore the highlight menu:** 11 buttons are included by default: the model button, then Translate, Explain, Quick Explain, Simplify, Quick Define, Dictionary, Summarize, Look up in X-Ray, Generate Image and Chat/Action. Look up in X-Ray shows only when the book has an X-Ray. Add more (ELI5, Elaborate, Connect, Fact Check, AI Wiki, Counterpoint and others) in **Settings → Actions & Prompts → Manage Actions** (hold an action, then **In menus → Highlight menu**), or in **Settings → Menus & Buttons → Highlight Menu → Highlight Menu Buttons**. See [Actions and Menus](Actions-and-Menus).
- [ ] **Try Dictionary Bypass** (one of the wizard's answers for a long press on a word): single-word selections go straight to the AI dictionary (**D.Bypass** on [Quick Settings](#quick-settings)). See [Bypass Modes](#bypass-modes).
- [ ] **Try Highlight Bypass:** multi-word selections trigger an instant translation (**H.Bypass** on Quick Settings).
- [ ] **Make Quick Settings your own:** it comes with more tiles than you may need. Hold one, then **Move** or **Remove from Panel**. See [Arranging a panel](#arranging-a-panel).
- [ ] **Set your languages** (if you skipped the wizard): KOAssistant detects your KOReader UI language, but you can add more languages or change your answer language in **Settings → Language**. See [Languages](Languages).
- [ ] **Give what you use most a gesture:** any tile of a panel, an action or a setting (hold it, then **Gesture…**). See [Gestures for actions](#gestures-for-actions) and [A gesture for a tile](#a-gesture-for-a-tile).
- [ ] **Pin actions to the file browser:** add book actions you use often to the file browser's long-press menu (Manage Actions → hold the action → **In menus → File browser**).
- [ ] **Long-press any button:** an action in a menu, a tile of a panel, a chip under the box where you type. A small window says what it does and has what you can change there. An action's has buttons that run it once another way (Quick answer, another model, no reasoning, with or without web search), its settings, **Move**, **Remove** and **Edit…**. See [Actions and Menus](Actions-and-Menus#a-long-press-on-an-action).
- [ ] **Try Generate Image:** turn a highlighted passage into an AI-generated illustration (highlight menu → Generate Image), or type what to draw in a chat window and tap Generate Image there (either way it needs an OpenAI, xAI, Gemini, OpenRouter or Replicate key, which the first tap lets you add, or another provider of yours that makes images (Z.AI, a server of your own) picked for images). See [Image Generation](Image-Generation).

> **Tip:** edit a built-in action to always use the provider and model of your choice, whatever your main settings say. Dictionary actions, for example, benefit from a lighter model for speed. See [Actions and Menus](Actions-and-Menus).

## Quick Panels

KOAssistant comes with two panels: **Quick Settings**, for what you change, and **Quick Actions**, for what you do with the book you are reading. Each is a set of tiles, two to a row, and you decide what stands on it: a setting can stand on Quick Actions, an action on Quick Settings, and what KOReader itself can do (night mode, the table of contents) on both ([Arranging a panel](#arranging-a-panel)). While a book is open, each has a tile that switches to the other. You can make more of them: [A panel of your own](#a-panel-of-your-own).

The words on a tile say what a tap on it does:

- **Web Search: On** is a name with On or Off: a tap turns it over.
- **Reasoning: Default** is a name with another value: a tap opens the list of its values. With emoji icons on, the model, the provider and the behavior stand there without their name.
- **Browse…** is a name that ends with dots: a tap opens a small window, another panel or the Settings.
- **This Book's Chats** is a name alone: a tap opens the page or the chat, or runs the action.

A long press on any tile opens one window with everything about it: what it does, its other settings, its gesture, and the rows that move it or take it off the panel ([A long press on a tile](#a-long-press-on-a-tile)).

A tile that needs an open book shows only while one is open.

Give each a gesture for one-tap access (**Gesture…** behind its gear, or [Gestures](#gestures)), or add them to a KOReader QuickMenu alongside other actions ([Build a KOReader QuickMenu](#build-a-koreader-quickmenu)). Without a gesture, both are the first rows of the KOAssistant menu (Tools → KOAssistant): Quick Settings, and Quick Actions while reading.

### Quick Settings

Assign **KOAssistant: Quick Settings** to a gesture for one-tap access to the settings you change most. It comes with more tiles than you may need: hold one to move it or to take it off, and **Add a Tile…** behind the gear brings it back ([Arranging a panel](#arranging-a-panel)).

A gesture works on the reading screen and in the file browser. A full page of KOAssistant's covers both (the Book Hub, a Group Hub and the Groups list, the X-Ray browser, Chat History, the notebooks list, the artifact browser, the picture gallery), so each such page's ☰ menu ends with a **Quick Settings** row that opens the panel over the page.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/quick-settings-panel.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/quick-settings-panel.png" width="360" alt="Quick Settings in the file browser"></a><br>
<sub>KOAssistant 0.26.0</sub>

- **Model:** the model that answers you, by its name. The list it opens begins with **Provider: … ▾**, for the models of another provider.
- **Reasoning:** how long the model thinks before it answers. A tap opens two tabs: **Global** has Default, Off where possible, Low, Medium, High and Max, which every model follows as far as it can, and **For this model** has the choices of the model you use. It opens on the one that counts now ([Reasoning](Reasoning-Web-Search-and-Text-Search#reasoning)).
- **Behavior and Domain:** the style of the answers, and the field of knowledge the AI answers from, such as history or medicine. The Domain tile lists your domains, for this book or for all books; a long press on it also has the book's [Type](Types-of-Text) and its Background.
- **Web Search:** turn AI web search on or off. For one chat alone there is the Chat/Action window's Web chip. Marked "N/A" when the active provider can't search.
- **Text Search:** whether the AI can search the text you are reading and read what it needs (on as shipped). Marked "N/A" when your model can't do it. See [Text Search](Reasoning-Web-Search-and-Text-Search#text-search).
- **Quick Answer:** turn Quick Answer on or off by default, so new chats start with the ⚡ Quick chip on. The highlight menu can have the same switch, next to the model ([The Quick Answer button](Actions-and-Menus#the-quick-answer-button)).
- **Spoiler Protection:** whether the AI keeps back what comes after your page ([Spoiler Protection](Spoiler-Protection)).
- **Minimal Popup:** turn the small popup beside your text on or off ([Minimal Popup](Chat-Windows#minimal-popup)).
- **Language:** the language the AI answers in. A tap lists your languages, and the first row, **Your Languages**, adds others. Long-press it for all three languages in one window (answers, translations, dictionary), for **Answer in the Book's Language** and for this book's own languages ([Languages](Languages#the-ais-languages)).
- **Dictionary and Translate:** the language words are explained in and the one Translate writes in. A tap lists the languages; a sign after the language says which other one it follows ([Languages](Languages#translation-and-dictionary-languages)). Long-press either for its other settings.
- **D.Bypass and H.Bypass:** the two [bypasses](#bypass-modes), each turned on and off with one tap: a single word, or a longer selection, then runs an action at once. Hold one to pick the action.
- **Text Selection…:** what happens when you select text. It opens one window with both bypasses and their actions, the long press on the picture of a page, and short selections as a word ([Text Selection](#text-selection)).
- **Privacy & Data:** the Privacy & Data screen (Book Settings → Privacy & Data). It opens on the open book's tab, or on the values for all books when no book is open. See [Privacy and Data](Privacy-and-Data#per-book-values).
- **General Chat/Action:** start a context-free conversation or run a general action.
- **Continue Last Chat:** go on with your last chat, about any book or none. A long press picks which chat that is: the one you had open last, or the one saved last ([Continuing your last chat](Conversations-Notebooks-and-Export#continuing-your-last-chat)).
- **Library Chat/Action:** run library actions on books you select from your reading history.
- **Browse…:** the lists of what you have saved: **Chat History** (the chats of all books), **Notebooks**, **Artifacts**, **Generated Images** and **Groups**.
- **More Settings…:** open the full settings menu.

While a book is open there is one more tile: **Quick Actions…** switches to the Quick Actions panel.

While something runs in the background or waits to be opened, a **Background tasks (N)** tile is there too, in the reader and in the file browser: it opens the list of those tasks ([Background tasks](Chat-Windows#background-tasks)).

With a book open, a tile shows what counts for that book. A value of the book's own is marked "(book)", one it has from its group or its folder "(group)" or "(folder)". Spoiler Protection also says when the text's Type decides, or that the book is finished ("(Type: Paper)", "(book finished)").

A tap on a switch turns over what you see: this book's own value where the tile says "(book)", else the one for all books. Where the group, the folder, the Type or the finished book decides, a tap opens the tile's window instead, which says where the value comes from and has the choices. A list opens on this book's values where the book has its own.

The panel's gear icon adds tiles, arranges them and gives the panel a gesture: [Arranging a panel](#arranging-a-panel). What stands behind one of these tiles can have a tile of its own there too: **Provider**, **[Type](Types-of-Text)** (what the text is, behind **Domain**), **Chat History**, **Notebooks**, **Artifacts**, **Generated Images** and **Groups**. **Manage Actions** can stand there as well.

### Quick Actions

Assign **KOAssistant: Quick Actions** to a gesture for fast access to what you do with a book or document while you read it.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/quick-actions-panel.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/quick-actions-panel.png" width="360" alt="Quick Actions while reading a book of a group"></a><br>
<sub>KOAssistant 0.26.0</sub>

- **Default actions:** X-Ray, Recap, Document Summary, Main Points, Analyze Notes, Extract Key Insights, Key Arguments, Discussion Questions, Quiz, Suggest from Library.
- **View Artifacts:** appears when the book has any artifacts. It opens a picker that shows each cached artifact with its progress and age (for example "X-Ray (100%, 3d ago)"). The picker gathers the fourteen per-action artifacts (X-Ray, X-Ray (Simple), Summary, Analysis, Recap, About, Notes Analysis, Main Points, Key Arguments, Counterarguments, Discussion Questions, Quiz, Key Insights, Reading Guide) plus any section-scoped groups, AI Wiki entries, any pinned artifacts, a **Generated Images** entry (the book's image gallery) and an **X-Ray Versions** entry (the X-Ray's earlier versions) when those exist. See [Artifacts and Caching](Artifacts-and-Caching).
- **KOAssistant's functions:** Translate Page, [Select from Page Image](Select-from-Page-Image), Book Chat/Action, This Book's Last Chat, General Chat/Action, This Book's Chats (this and the last chat are gray while the book has no saved chats), Notebook, View Artifacts, Background tasks (while something runs in the background or waits to be opened: [Background tasks](Chat-Windows#background-tasks)), Group Hub (when the book is in a group), Book Hub, Book Settings, Quick Settings.

### Arranging a panel

Tap a panel's **gear icon**, at the top left:

- **Add a Tile…** asks what the tile should be, then opens a list. A tap puts a tile on the panel, as its last one, and ticks it; another tap takes it off again. The list stays open, so you can pick several.
  - **Setting…**: the settings people change most. The last row, **Any Other Setting…**, leads through the pages of the Settings menu: every switch, list and number there can be a tile. On the panel, a tap flips a switch and opens a list or a number.
  - **Action…**: every action that is turned on and works on the open book or without a book, your own included. Actions on selected text stand in the [highlight menu](Actions-and-Menus#the-highlight-menus-buttons), those on several books behind **Library Chat/Action**.
  - **KOAssistant Function…**: what else KOAssistant can open or do: the Book Hub, the Book Settings, the notebooks, the artifacts, the chats, Translate Page, Sync Now and the others.
  - **KOReader Function…**: night mode, the table of contents, a bookmark, the font size, and what your other plugins can do ([below](#koreaders-own-functions-on-a-panel)).
  - **Another Panel…**: a tile that opens another panel.
  - **Separator**: a double line that sets groups of tiles apart. Tap the tile that should stand under it, then **Done**.
- **Arrange Tiles…** lists the panel's tiles. Tap one to take it out, tap it again to put it back; hold one for the arrows, **To the Top** and **To the End**. The list's ☰ menu has **Reset to defaults**: the tiles the panel came with, in their order.
- **Align Left** puts the words at the left of the tiles, or back in the middle. Quick Settings starts at the left, Quick Actions in the middle.
- **Gesture…** shows the gestures that open the panel: take one away, or add one for the reader or the file browser ([The gesture picker](#the-gesture-picker)). It works at once.
- **All Panels…** is the page with every panel, how many tiles each has and its gestures: tap one to open it, hold it for the rows above. **New Panel…** makes another one. **Settings → Menus & Buttons → All Panels…** opens the same page.
- **How to Use This Panel** says all this in a few sentences.

You can also move a tile right on the panel: hold it, tap **Move**, then tap the place it should have. The panel shows it there at once, and you can tap on until it stands right. **Done** keeps it, **Cancel** leaves the panel as it was, **To the End** puts it last. **Remove from Panel**, beside **Move**, takes the tile off.

An action's own page has the panels too: hold the action in Manage Actions, then **In menus** and the panel's name ([An action's page](Actions-and-Menus#an-actions-page)).

### A panel of your own

Make a panel for what you need together: the switches you change in the evening, all you do with a paper, your chats, the settings of your languages.

1. Open **All Panels…** (behind the gear of any panel, or in **Settings → Menus & Buttons**) and tap **New Panel…**.
2. Give it a name. Left empty, it is called "Panel 1"; **Rename…** changes it later.
3. The next page has the rest. **Settings**, **Actions**, **KOAssistant's Functions**, **KOReader's Functions** and **Other Panels** each open [that list](#arranging-a-panel), and say how many you have selected. **Gesture** picks the gesture that opens the panel ([The gesture picker](#the-gesture-picker)), for the reader if a book is open, else for the file browser.
4. Tap **Done**, and the panel opens. More tiles can be added at any time, and the gesture can wait: a panel without one opens from **All Panels…**, or from a tile on another panel (**Add a Tile… → Another Panel…**).

It works like the other two, in a book and in the file browser: the same gear, the same long press on every tile, and the tiles that need an open book are left out when there is none. Behind its gear are two more rows, **Rename…** and **Delete Panel…**. Deleting a panel frees its gestures; what its tiles change or open stays as it is.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/own-panel.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/own-panel.png" width="300" alt="A panel called Evening Reading over a page of a book: the model, Spoiler Protection, Web Search and Minimal Popup, then Recap, X-Ray, Translate Page, Book Chat/Action, Book Hub and Notebook, and KOReader's Table of contents and Toggle night mode"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/all-panels.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/all-panels.png" width="300" alt="The page Panels: New Panel…, then Quick Settings, Quick Actions and Evening Reading, each with its gesture and how many tiles it has"></a><br>
<sub>KOAssistant 0.27.0</sub>

An update can bring new tiles to Quick Settings and Quick Actions, never to a panel you made, and it takes no tile off a panel you have arranged. Your panels are part of a [backup](Backups-and-Updates).

### KOReader's own functions on a panel

**Add a Tile… → KOReader Function…** lists what KOReader can do, and what your other plugins can do: night mode, the frontlight, the table of contents, a bookmark, the font size, the reading statistics, the vocabulary builder, a profile. It is the list of KOReader's Gesture manager, in the same sections.

- **A tap** on the tile closes the panel, and KOReader does it.
- **Some have a value.** The list then asks for it: "on" or "off" for **Set night mode**, a number for **Font size**. The tile says which ("Font size: 24"), and a tap sets just that. One function can have several tiles, each with its own value. To change it, hold the tile and tap **Another Value…**.
- **A tile shows where its function works:** some only in an EPUB, some only in a PDF, **Folder up** only in the file browser. A plugin that is turned off takes its tiles away, and brings them back when it is turned on.
- **Over a full page of KOAssistant's**, such as the Book Hub or Chat History, KOReader does none of this. Tap one there and a line asks you to close the page first.
- **A gesture** for one of them is set in KOReader's Gesture manager.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/koreader-functions.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/koreader-functions.png" width="300" alt="KOReader's Functions for Evening Reading: the sections General, Device, Screen and lights, File browser, Reader, Reflowable documents and Fixed layout documents, each with the first functions in it"></a><br>
<sub>KOAssistant 0.27.0</sub>

### A long press on a tile

Long-press a tile, on any panel, and a window opens over the panel: the tile's name, one sentence that says what it does, what you can change there, **Move** and **Remove from Panel** ([above](#arranging-a-panel)), **Gesture…** ([below](#a-gesture-for-a-tile)) and **All Settings…**, the way to its page in Settings. **Close** goes back to the panel, which shows what you changed.

Where a book can have a value of its own, the window begins with two tabs, **For this book** and **Global** (while a book is open), and comes up on the one that counts now. What you pick under For this book counts for this book alone, and **Follow global** goes back to the value for all books. A black line ends what belongs to the tabs: the rows under it are the same for every book.

What a tap on the tile lists is in the window too, mostly behind its first row ("Reasoning: Default ▾").

| Tile | What its window has |
|---|---|
| **Provider** | The provider, the page of the one you use (its key, its models), and **Providers & Keys**, the page with all of them |
| **Model** | The model, the provider, the reasoning, **About This Model…** ([its page](Providers-and-Models#about-this-model)), **Test Model** and **Providers & Keys** |
| **Behavior** | The behavior, and **Manage Behaviors…** |
| **Domain, Type** | For this book or for all: the domain and the [Type](Types-of-Text); for this book also its Background |
| **Reasoning** | The reasoning, for all models or for the one in use, and **Other Models…** |
| **Web Search** | For this book or for all: On or Off, and the Search Depth |
| **Text Search** | For this book or for all: On or Off, the Search Depth, and which texts are read whole |
| **Quick Answer** | For this book or for all: On or Off; **What It Turns Off…** |
| **Spoiler Protection** | For this book or for all: On or Off |
| **Minimal Popup** | When it is used (Off, When it fits, Always), its shape, its font size, the actions that use it, KOReader's dictionary in it |
| **Text Selection** | Dictionary Bypass and Highlight Bypass, each with its action; KOReader's own Long-press on text; Read Pages as Images, short selections as a word |
| **H.Bypass, D.Bypass** | On or Off, and the action it runs |
| **Language** | The languages of the answers, the translations and the dictionary, **Answer in the Book's Language**, this book's own languages |
| **Translate** | Who translates (AI model or Google Translate), the language, this book's own languages, Show KOReader's Translate in KOAssistant, the text around the selection, saving translations as notes |
| **Dictionary** | The language, this book's own languages, the bypass and its action, short selections as a word, KOReader's dictionary in the Minimal Popup, the context, saving answers as notes |
| **Privacy & Data** | The preset, and the providers you trust |
| **Browse** | The five lists. Long-press one for its own window, with **Add to Quick Settings** (or the panel you are on) and **Gesture…** |
| **Chat History** (of all books) | **This Book's Chats**, **General Chats**, **Starred Chats** |
| **Notebooks, Artifacts, Groups** | This book's own notebook, artifacts or group; **Generated Images**; **New Group…** |
| **This Book's Chats** | **Chat History**, the chats of all books |
| **Continue Last Chat** | Which chat that is: **Last opened** or **Last saved**; and **This Book's Last Chat** |
| **This Book's Last Chat** | **This Book's Chats** and **Continue Last Chat** |
| **More Settings…** | **Search Settings…** |
| **Translate Page** | Who translates, and the language |
| **Select from Page Image** | Whether a long-press on this book's page picks from it too (**Read pages as images**), and which model gets what you pick ([its settings](Select-from-Page-Image#its-settings)) |
| **Group Hub** | **Group Settings…** |
| **Book Settings** | This book's Type, domain, Background, spoiler protection and languages; **All Settings…** opens the Book Settings |
| Any other setting | On or Off, or its value |
| One of [KOReader's own](#koreaders-own-functions-on-a-panel) | **Another Value…**, where it has a value |

The other tiles say what they open. An action has the window every action's button has: ways to run it once with a change, its settings, and **Edit…** for its page ([A long press on an action](Actions-and-Menus#a-long-press-on-an-action)).

A row that ends with ▾ opens a list; hold a row to read more about that setting. The windows of Minimal Popup, Translate and Dictionary also open from the [Minimal Popup](Chat-Windows#minimal-popup) itself: long-press its **+**, or tap the menu sign that sits there when there is nothing to keep, then **Minimal Popup Settings…**, **Translate Settings…** or **Dictionary Settings…**.

### A gesture for a tile

Hold a tile, tap **Gesture…** and pick one: from then on the gesture does what a tap on the tile does, with no panel on the screen. A switch turns over and a short line says what it is now ("Web Search: On"), a list opens, a chat or a page opens, an action runs. The window then names the gesture under the tile's sentence.

The gesture stays when you take the tile off the panel. [The Gestures screen](#the-gestures-screen) lists every tile that has one. One of KOReader's own functions has no **Gesture…** here: KOReader's Gesture manager gives it one.

## Gestures

### The wizard's gesture step

The Setup Wizard's question **Open it with a gesture** shows the two panels with the gesture each has, Quick Actions in the reader and Quick Settings in the file browser, and lets you pick any KOReader gesture for either ([The gesture picker](#the-gesture-picker)). When the bottom-right corner is free in both modes, **Tap bottom-right corner for both (recommended)** stands above them; it is ticked from the start as long as neither panel has a gesture, and a tap takes the tick away. **Next** assigns what you see there, and nothing is assigned before it. After an update the same question shows what you have.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard-gesture-question.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard-gesture-question.png" width="360" alt="A question of the Setup Wizard: the tap on the bottom-right corner is ticked for both panels, under it each panel with its gesture, then Back, Skip and Next"></a><br>
<sub>KOAssistant 0.27.0</sub>

### Manual Setup

The same gesture, in two contexts:

1. **In the file browser:** go to KOReader's gear menu → Taps and gestures → Gesture manager, pick a gesture (for example tap bottom-right corner) and select **KOAssistant: Quick Settings**.
2. **In the reader** (open any book or document): go to KOReader's gear menu → Taps and gestures → Gesture manager, pick the **same gesture** and select **KOAssistant: Quick Actions**.

Now the same tap gives you Quick Settings in the file browser and Quick Actions while reading.

> **Important: KOReader has two separate gesture configurations.**
>
> - **File browser gestures:** set them from the file browser (KOReader's gear menu → Taps and gestures → Gesture manager).
> - **Reader gestures:** set them while a book or document is open (same path).
> - KOAssistant's own [Gestures screen](#the-gestures-screen) shows the gestures of both and can assign either.
>
> Set up gestures in **both places** if you want access from both. Reader-only actions (such as Quick Actions, Translate Page and Book Chat/Action) appear grayed out if you try to add them to file browser gestures; this is expected. General actions (such as Quick Settings and Chat History) work in both contexts and can be added to either or both.

### The Gestures Screen

**Settings → Menus & Buttons → Gestures** is a page with everything in KOAssistant that a gesture can open, run or turn over, and the gestures each has now, whether they were set there or in KOReader's gesture manager. It has these headings:

- **Panels:** Quick Settings, Quick Actions and the ones you made.
- **KOAssistant's Functions** and **Settings:** the ones that are always in KOReader's own list ([Available Gesture Actions](#available-gesture-actions)), and every other tile you gave a gesture.
- **Actions:** those that have a gesture, and those ticked for **KOReader's gesture list** on their page (**In menus**).
- **No Longer There:** a gesture whose panel or action is gone, shown as "Something that no longer exists". Deleting an action or a panel of yours takes its gestures with it, so this is for the rest: after a reset, for instance.

Tap a row for its window: a **Remove** row for each gesture it has, and **Add a gesture (reader)…** and **Add a gesture (file browser)…** for the places it works in, which open the gesture picker. **Gesture…** in a panel's gear and in the long press of a tile, and **Gesture** on an action's page, open the same window. Changes apply at once while KOReader's gesture plugin is loaded; otherwise they take effect after a restart, and the page says so. The page's ☰ leads to **All Panels…**.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/shortcuts-screen.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/shortcuts-screen.png" width="360" alt="The Gestures screen: the panels with their gestures, then the chats and pages"></a><br>
<sub>KOAssistant 0.26.0</sub>

### The gesture picker

The picker lists KOReader's gesture sections with their free counts: Tap corner, Long-press on corner, One-finger swipe (the edge swipes and the short diagonal swipe), Double tap, Two-finger tap corner, Two-finger swipe, Spread and pinch, Two-finger rotation, and Multiswipes (offered while KOReader's multiswipes are on). A section lists its gestures; one in use shows what holds it ("Tap top-left corner: Toggle frontlight") and can still be picked: a confirm names the replacement, and the gesture then does only this (KOReader's own gesture manager can stack several actions on one gesture; the picker gives a gesture one). A gesture that already opens this action reads "(this one)" and offers to remove it. Three of the corner gestures work in a book only (a tap on either top corner, a long-press on the top-left one), since the file browser has its own icons there: for the file browser they are greyed out. The corner long-presses carry a note while KOReader's "Ignore long-press on corners" setting is on.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/shortcut-slot-picker.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/shortcut-slot-picker.png" width="360" alt="The gesture picker for Quick Settings: each kind of gesture with how many are free"></a><br>
<sub>KOAssistant 0.26.0</sub>

### Build a KOReader QuickMenu

For full customization, assign several KOAssistant actions to one gesture and turn on KOReader's **Show as QuickMenu** for that gesture: you get a selection menu with any actions you want, in any order, mixed with actions that are not KOAssistant's:

- Chat History, Continue Last Chat, General Chat/Action, Book Chat/Action
- Toggle Dictionary Bypass, Toggle Highlight Bypass
- Translate Page, Settings, and so on

KOAssistant's own panels, [yours](#a-panel-of-your-own) included, can hold all of these, [KOReader's own functions](#koreaders-own-functions-on-a-panel) with them. They show two tiles to a row, each setting with its value, and every tile has a long press. KOReader's QuickMenu shows one button per row. A panel can stand in a QuickMenu too.

### Direct Gesture Assignments

You can also give single things their own gestures for instant one-tap access (hold its tile on a panel, then **Gesture…**, or use **Settings → Menus & Buttons → Gestures**):

- **Translate Page** on a multiswipe, for instant page translation
- **Toggle Dictionary Bypass** on a corner tap, if you switch modes often
- **Continue Last Chat** or **This Book's Last Chat**, to resume conversations quickly

### Available Gesture Actions

**Reader only** (need an open book; grayed out in the file browser's gesture settings):

- **KOAssistant: Quick Actions:** the reading actions panel
- **KOAssistant: Book Chat/Action:** start a chat about the current book or run a book action
- **KOAssistant: Book Hub:** the book's own page, with all its artifacts, chats, notebook, group and book settings
- **KOAssistant: Translate Page:** translate the page you see; see [Dictionary and Translation](Dictionary-and-Translation#translate-page)
- **KOAssistant: Select from Page Image:** tap a word, a diagram or a table, or mark any part of the page, and run an action on an image of it; see [Select from Page Image](Select-from-Page-Image)

**General** (available in both the file browser's and the reader's gesture settings):

- **KOAssistant: Chat History:** the saved chats of the open book; those of all books when it has none, or when no book is open
- **KOAssistant: Continue Last Saved Chat:** go on with the chat saved last
- **KOAssistant: Continue Last Chat:** go on with the chat you had open last, or the one saved last: whichever you picked for [Continue Last Chat](Conversations-Notebooks-and-Export#continuing-your-last-chat)
- **KOAssistant: Settings:** open the main settings menu
- **KOAssistant: General Chat/Action:** start a new general conversation or run a general action
- **KOAssistant: Quick Settings:** the two-column settings panel
- **KOAssistant: Library Chat/Action:** pick books from your reading history for library actions
- **KOAssistant: Toggle Dictionary Bypass:** turn dictionary bypass on or off
- **KOAssistant: Toggle Highlight Bypass:** turn highlight bypass on or off
- **KOAssistant: Sync Now:** sync your chats and saved results with your other devices; see [Sync Between Devices](Sync-Between-Devices#sync-now-on-a-panel-or-a-gesture)

- **KOAssistant: and the name of a panel you made:** opens it

**Any other tile** of a panel is in the list once it has a gesture ([A gesture for a tile](#a-gesture-for-a-tile)).

**Actions:** any book or general action can be added ([Gestures for actions](#gestures-for-actions)). Book actions are reader only; general actions are available in both contexts. That includes artifact actions (X-Ray, Recap, Document Summary and others), utility actions and your own custom actions. **News Update** is in the list by default.

### Gestures for actions

Any **book** or **general** action can have a gesture, built in or your own.

- **From its button or its page:** long-press the button, wherever it stands, and tap **Gesture…**, or hold the action in **Settings → Actions & Prompts → Manage Actions** and tap **Gesture**. Then **Add a gesture (reader)…** or **Add a gesture (file browser)…**, and pick one ([The gesture picker](#the-gesture-picker)). Both name the gesture from then on; there you take it away again or add another.
- **On a panel:** hold its tile and tap **Gesture…**, for the same window.

A gesture works at once.

**In KOReader's own list:** a QuickMenu, a profile or a key picks from KOReader's list of what a gesture can do (KOReader's gear menu → Taps and gestures → Gesture manager). An action that has a gesture is in that list. For any other, tap **In menus** on its page, tick **KOReader's gesture list** and restart KOReader.

Actions in KOReader's list show a `[gesture]` indicator in the Manage Actions list.

**Where gestures appear:**

- **Book actions:** reader gestures only (they need an open book; grayed out in the file browser)
- **General actions:** both contexts (add them to reader and/or file browser gestures)

**Why only book and general actions?** Highlight actions need selected text, so a gesture cannot start them.

**Note:** the tick needs a restart because KOReader's list is filled when it starts. To keep the ticked actions out of that list, turn off **Settings → Advanced → Show Actions in KOReader's Gesture List** (also needs a restart). An action that has a gesture stays in it, or its gesture would do nothing. The panels, chats and pages listed above are not affected by this switch.

## Bypass Modes

Bypass modes let you skip the menus and run an AI action at once.

### Text Selection

The **Text Selection…** tile of [Quick Settings](#quick-settings) opens one window with all that decides what happens when you select text. The sentence at its top says what KOReader does by itself: as it comes, its dictionary for a single word and its highlight menu for more. A bypass that is on runs its action instead.

- **Dictionary Bypass:** on or off, for a single word. Beside it stands the action it runs ([Dictionary Bypass](#dictionary-bypass)).
- **Highlight Bypass:** the same for a longer selection ([Highlight Bypass](#highlight-bypass)).
- **Long-press on text:** KOReader's own setting, with KOReader's own choices: what it does with the text you select while no bypass is on. **Ask with popup dialog**, the default, opens its highlight menu; with **Translate** or **Highlight**, KOReader does that at once. A pick here is the pick in KOReader's menu too (its gear menu → Taps and gestures → Long-press on text).
- **Read Pages as Images:** whether a long press picks from the image of a page, for one that has no text, and Translate Page sends it ([Select from Page Image](Select-from-Page-Image#a-long-press-on-the-page)).
- **Look Up Short Selections:** up to how many selected words are still looked up like one.

An action you pick stays picked while its bypass is off. The window has no settings of its own: it shows the same ones as **Settings → Text Selection** and **Settings → Dictionary**. If you gave KOReader's long-press another action, the sentence at the top names it.

Where that action is **Do nothing**, no text can be selected and no bypass runs. The sentence says so, and the tile of a bypass that is on reads **On (not running)**. Turning a bypass on then offers to change KOReader's action ([Troubleshooting](Troubleshooting#bypass-or-highlight-menu-actions-do-not-appear)).

To have KOReader's definitions in a small popup beside the word instead of its dictionary window, long-press the **Dictionary** or the **Minimal Popup** tile ([KOReader's dictionary in the Minimal Popup](Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup)).

To turn a bypass on and off with one tap, use its own tile on Quick Settings, **D.Bypass** or **H.Bypass**, or give it a gesture ([Gesture Toggles](#gesture-toggles)).

### Highlight Bypass

Skip the highlight menu when you select text. Useful when you always want the same action (for example translation).

1. Select text by long-pressing and dragging.
2. Instead of the highlight menu, the AI action runs immediately.
3. The response appears in the action's own view: translations land in the minimal popup next to your selection (a long one scrolls there, and a tap opens Translate View), and most other actions use the full chat viewer. See [Chat Windows](Chat-Windows).

Turn it on with **H.Bypass** on [Quick Settings](#quick-settings), or in **Settings → Text Selection → Highlight Bypass**.

It takes over whatever KOReader does with selected text: its highlight menu under the default long-press action (**Ask with popup dialog**), or the action you chose there, such as Highlight, Translate or Wikipedia (**Settings → Text Selection → Long-press on text**, or KOReader's gear menu → Taps and gestures → Long-press on text). The bypass does not change that setting. Turn the bypass off and KOReader does its own thing again, so if you like KOReader to highlight on a long-press and only sometimes want translations, the **H.Bypass** tile or a gesture for the bypass is all you need ([Gesture Toggles](#gesture-toggles)). Only under **Do nothing**, where no long-press starts a selection, the bypass cannot run: turning it on then shows a notice with one button that sets KOReader's action to Ask with popup dialog (**Change It**) and one that leaves it (**Leave It**).

The bypass steps aside in four cases:

- the book has an X-Ray and your selection is exactly an entry's name, or one of its other names: that entry opens instead (**Settings → X-Ray → Underlined Names & Cards → Open X-Ray Entry on Text Selection**; see [Using X-Ray](Using-X-Ray));
- the selection is short and **Settings → Text Selection → Look Up Short Selections** counts it as a word (off by default): it is looked up like a single word, in KOReader's dictionary or by the dictionary bypass's action ([Dictionary and Translation](Dictionary-and-Translation#dictionary-bypass));
- a very long press at the end of the selection: KOReader's normal highlight menu opens;
- the bypass action is Look up in X-Ray and the book has no X-Ray: the normal highlight menu opens.

### Dictionary Bypass

Selecting a word skips KOReader's dictionary window and runs your chosen AI action instead. Turn it on with **D.Bypass** on [Quick Settings](#quick-settings), or in **Settings → Dictionary → Dictionary Bypass**. It is documented with the rest of the dictionary features in [Dictionary and Translation](Dictionary-and-Translation).

### Choosing the Bypass Action

Both bypass modes let you choose which action runs:

| Bypass mode | Action it starts with | Where to configure |
|-------------|----------------|--------------------|
| Dictionary | Quick Define | **Settings → Dictionary → Dictionary Bypass** |
| Highlight | Translate | **Settings → Text Selection → Highlight Bypass** |

The row shows the current pick (for example "Dictionary Bypass: Quick Define"), and the box before the name whether the bypass is on: tap the box to turn it on or off, the name to pick another action. You can select any highlight-context action, built-in or custom, as a bypass action. **Chat/Action**, at the top of the list, runs none by itself: it opens the [Chat/Action window](Contexts-and-Chat#the-chataction-window) on what you selected, to type a question or pick an action there. The [Text Selection](#text-selection) window picks it too, and so does holding an **H.Bypass** or **D.Bypass** tile. **Recommended:** set the dictionary bypass to Quick Define or a custom lightweight action for faster responses.

### Gesture Toggles

Turn a bypass mode on or off without entering settings, by assigning these to gestures:

- **KOAssistant: Toggle Dictionary Bypass**
- **KOAssistant: Toggle Highlight Bypass**

Toggling shows a brief notification confirming the new state.

> **Quick reference: bypass mode use cases**
>
> - **Dictionary Bypass:** language learners who want instant definitions
> - **Highlight Bypass:** quick translations or instant explanations
> - **Translate Page:** academic reading, foreign-language texts
>
> Both bypass modes can be toggled from gestures for quick on and off switching, and Translate Page has a gesture of its own.

## KOReader Tips

Two things on KOReader's side that make KOAssistant work better. Have another tip? See [Contributing](Contributing).

### Long-Press Interval

A **shorter long-press interval** makes text selection easier. Go to KOReader's gear menu → Taps and gestures → Gesture intervals → **Long-press interval** and reduce it (KOReader's default is 500 ms). Highlighting text for KOAssistant becomes much more responsive. Selecting text inside KOAssistant's own windows is covered in [Chat Windows](Chat-Windows).

### Document Metadata

**Good metadata improves AI responses.** Use Calibre, Zotero or similar tools to make sure titles, authors and identifiers are correct; a DOI tells KOAssistant that a text is a paper, which actions then treat as research, and an ISBN that it is a book ([Types of Text](Types-of-Text)). The AI uses this metadata for context in book chats and book actions, and in highlight actions when **Title and author** is ticked for the action. A title, author or series edited in KOReader's own **Book information** screen counts as the real one everywhere KOAssistant shows or sends it (artifact and notebook lists, book pickers, groups, the library scan, chat history), and editing it refreshes that book's entry right away.

## What Next

After the basic setup, these pages show what else KOAssistant can do. For tips on getting better answers (models, behavior styles, domains), see [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains).

- [Contexts and Chat](Contexts-and-Chat): the chips row under the input field (Domain, Web, Text, Quick, Scope, Attach, Spoiler) sets up one chat, and a long press opens the per-book or global default behind a chip; the ⚡ Quick chip gets a fast, brief reply.
- [Chat Windows](Chat-Windows): the answers of Translate, Quick Define, Quick Explain and Simplify land in a small Minimal Popup at your selection; tap it to expand.
- [Using X-Ray](Using-X-Ray): a browsable guide to the book, with section X-Rays, AI Wiki, checkpoints and versions; names are underlined as you read, and a tap opens a short card.
- [Spoiler Protection](Spoiler-Protection): on by default; replies and the X-Ray stay within your position.
- [Reading Analysis Actions](Reading-Analysis-Actions): recaps, summaries and a comprehension quiz, which can also be offered when you finish a chapter (off by default).
- [Types of Text](Types-of-Text): tell KOAssistant that a text is a paper, an article, a manual or a textbook.
- [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search): per-model reasoning, web search and how deep it goes, and Text Search: the AI searches the text you are reading.
- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): one page for everything about a book, and per-book overrides for nearly everything.
- [Book Groups and Series](Book-Groups-and-Series): a series or a project as a named list of books (a series in reading order) whose X-Rays share what they know.
- [Actions and Menus](Actions-and-Menus): create your own actions and choose where they appear.
- [Dictionary and Translation](Dictionary-and-Translation): AI word lookups when you select a single word, and translation.
- [Conversations, Notebooks and Export](Conversations-Notebooks-and-Export): saved chats, and per-book markdown notebooks with Obsidian vault support.
- [Image Generation](Image-Generation), [Languages](Languages) and [Backups and Updates](Backups-and-Updates).

## Related

- [Getting Started](Getting-Started): install, API key and your first action.
- [Actions and Menus](Actions-and-Menus): what the menus and panels offer, the long-press menu, and adding actions to them.
- [Dictionary and Translation](Dictionary-and-Translation): dictionary bypass and Translate Page in detail.
- [Chat Windows](Chat-Windows): where answers appear, the Minimal Popup, and text selection inside KOAssistant's windows.
- [Settings Reference](Settings-Reference): every settings row in menu order.
