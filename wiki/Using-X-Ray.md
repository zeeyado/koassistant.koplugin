# Using X-Ray

X-Ray builds a browsable guide to the book you are reading: its people, places, ideas and terms (and the story arc, if you want it), each with a description, its other names and its connections, written from the book's own text up to where you are. Use it to check who someone is without spoilers, to see where a name appears, and to look things up while you read.

## Quick start

1. Allow the book's text when X-Ray asks (the question names the amount; **Allow for this book** keeps your answer). Settings → Privacy & Data → Book text sets it for all books.
2. Open a book and tap **X-Ray** in the Quick Actions panel (or use a gesture you assigned, or **Show More Actions…** in the book's Chat/Action window).
3. In the X-Ray popup, tap **Build X-Ray…**, check how far it goes and how it is built, and tap **Build**. The AI needs a moment, longer for long books.
4. Browse the result, or just read on: names the X-Ray knows get a dotted underline on the page, and a tap on one opens a short card.

The X-Ray is saved with the book. Build it once, then update it as you read further: an update sends only the text you have read since.

## Before you start

**The book's text is required.** X-Ray reads the book's text and nothing else: not your highlights, not your notes. It asks for it the first time; with the text set to Never it is refused, with a button to the screen that holds the value, or use X-Ray (Simple). If you set the text to Never after building an X-Ray, a tap on X-Ray still opens it (looking at it sends nothing); updating or rebuilding it is refused.

| Action | What it reads | Privacy setting |
|---|---|---|
| X-Ray | The book text up to your position (or the whole book, if you pick it) | Book text (required; asked the first time). Your matching highlights are listed on entry pages whatever their value, matched on your device; nothing extra is sent |
| X-Ray (Simple) | The AI's training knowledge of the book, and your reading progress | Reading position (on by default), for the reading progress only |

**X-Ray does not send your highlights.** The browser matches your highlights on the device and lists them on each entry page. They leave the device only if you then chat about that entry: on Ask that chat asks first, under Never they stay out, and only a provider your highlights value allows receives them. See [Privacy and Data](Privacy-and-Data).

**Building needs the book open.** X-Ray reads the live document, so it is not among the file browser's actions. An X-Ray you built can still be opened from the file browser: long-press the book → **Book Hub** (its X-Ray, chats, notebook and settings in one place) or **View Artifacts**.

## X-Ray and X-Ray (Simple)

**X-Ray (Simple)** is a separate action: a prose overview (Characters, Themes, Setting, Key Terms, Where Things Stand) from the AI's training knowledge, with no text extraction. It uses your reading progress for spoiler gating. It is saved as its own artifact, so both can exist for the same book. Every run is fresh (no incremental updates); when your position advances, its popup offers an update, which regenerates at the new position. It is not in the Quick Actions panel by default (add it with the panel's gear, **Add a Tile…**, if you want it one tap away), and since it needs no open document it is a button in the Chat/Action window of a book that is not open (a long-press in the file browser). It is best for well-known books when you don't want to send the book's text; for obscure works or research papers the results are limited, since the AI may not recognize the title.

The rest of this page is about X-Ray.

## Building an X-Ray

### The X-Ray popup

Once a book has an X-Ray, a tap on **X-Ray** opens the X-Ray itself: in the Quick Actions panel, in a Chat/Action window and from a gesture. Everything else is in its [☰ menu](#the-browser-menu). A book with no X-Ray gets the X-Ray popup, where you build one.

For the popup of a book that has an X-Ray, long-press **X-Ray** and tap **Open the X-Ray popup…**. If you want it at every tap, set **X-Ray Button Opens** to **The popup**, under **Lists & Entry Pages…** in the [X-Ray Settings window](#the-x-ray-settings-window), which the same long press opens (**X-Ray Settings…**). The popup leads with **View X-Ray** and puts the rest below:

| Row | What it does |
|---|---|
| **View X-Ray** (coverage, age) | Opens the X-Ray browser. "auto" in the brackets means automatic building made the last change |
| **View earlier version (N%)** | Only when your X-Ray is ahead of your position, as on a re-read: opens the latest version at or before your position (see [Versions](#versions)) |
| **Update X-Ray (to N%)** | A paid update to exactly your position, in one request. Its confirm also offers **Update in background (keep reading)** |
| **Switch to version at N%, instant** | Switches to a [checkpoint](#checkpoints) that is already built, for free |
| **Resume building checkpoints (from N%)…** or **Resume automatic building (paused: …)…** | Continues a build that stopped (see [When a build stops](#when-a-build-stops)) |
| **Update to…** and **Rebuild…** | Open the [form](#the-build-form) to take the X-Ray further, or to build it again from the beginning |
| **Section X-Rays…** | View, build and merge [section X-Rays](#section-x-rays) |
| **Versions (N)…** | The free switches between checkpoints, and **All versions (N)…** |
| **Link and merge…** | When the book is in a group or has section X-Rays: the entries from other books, the AI merges, and **Find duplicates…** |
| A line about spoiler protection | While protection is on: says that the X-Ray follows your position (or that it covers the whole book, or reaches past your position); tap it for this book's spoiler setting |
| **X-Ray Settings…** | The [X-Ray Settings window](#the-x-ray-settings-window): which version this book's X-Ray shows, spoiler protection, Automatic X-Ray, and every other X-Ray setting on four pages |

Rows with nothing to offer are left out, and a group holding a single row shows that row directly. While a build or a background update runs, its progress row (tap to cancel) takes the update row's place, and a checkpoint build has **Show build progress…** under it, which brings the build's window back. The title adds your position and what is waiting ("You're at 34%. The next checkpoint (40%) is built. The X-Ray switches to it when you reach it."), and "The last automatic update failed" with the reason after a background update failed. The popup redraws itself while it is open.

Without an X-Ray, the popup shows **Build X-Ray…**, **Import a story guide…** (for the open book, once turned on in Settings → Advanced: [Story guides from BookOrbit](#story-guides-from-bookorbit)), the Section X-Rays group, a Versions group when earlier versions or checkpoints exist, and **X-Ray Settings…**.

### The X-Ray Settings window

**X-Ray Settings…** is a row of the X-Ray browser's ☰ menu on every page, of the gear menu on an entry's page, of the X-Ray popup, and of the window a long press on **X-Ray** opens. **X-Ray** in [Book Settings](Book-Settings-and-Book-Hub) leads to it too. It is one window everywhere, and it starts with what the book's X-Ray does now:

- **X-Ray Shows: …** for this book: which built version you see as checkpoints are built, **The newest version** or **Up to my position** ([Checkpoints](#checkpoints)). While spoiler protection is on the row reads **Up to my position (protected)**: protection decides, and your own pick is kept for when it is off.
- **Spoiler Protection: …** ([Spoiler Protection](Spoiler-Protection)).
- **Automatic X-Ray: …** ([Automatic X-Ray](#automatic-x-ray)).

Then come the pages of Settings → X-Ray, each with **Back** at its foot:

- **New X-Rays…**: what a new X-Ray contains ([What an X-Ray tracks](#what-an-x-ray-tracks)), and this book's **Instructions** ([Your own instructions](#your-own-instructions)).
- **Building & Updates…**: this book's **Checkpoint Spacing** and **Build Up To** (how far the automatic build goes), whether checkpoints end with a chapter, how many earlier versions are kept, and whether you are told of each background update.
- **Underlined Names & Cards…**: the [settings for underlined names and cards](#settings-for-underlined-names-and-cards).
- **Lists & Entry Pages…**: **X-Ray Button Opens** (what a tap on X-Ray opens once the book has one: **The X-Ray** itself, as shipped, or **The popup**; [The X-Ray popup](#the-x-ray-popup)), how the browser's lists look, entries from other books, and what an entry's page shows.

A row shows the value that counts for the book. **(book)**, **(group)** or **(folder)** behind it says that the value is the book's own, or comes from its group or folder; with nothing behind it, it is the one for all books. Tap a row for its choices: under **For this book** they count for this book alone, under **Global** for all books. A setting that no book can have of its own says **(all books)** in its title. Long-press a row to read what it does.

**All Settings…** opens Settings → X-Ray. With no book open, the window shows the values for all books.

### The build form

**Build X-Ray…** (and **Update to…** or **Rebuild…** on a book that has an X-Ray) opens one form. Pick how far the X-Ray should cover and how to build it.

**Coverage:**

- **Whole book** (the default).
- **Up to my position (N%)**.
- **To the end of a section…**: pick a chapter or part from the table of contents. In a book that has none the row is **Up to a page…** and asks for the page. Its one-request build always runs in the background.

**Build:**

- **In one request now**: one request, shown as it streams in. Large for long books, with no spoiler-safe versions in between. The window it arrives in has a **Background** button: tap it and the X-Ray goes on behind the page as a row under [Background tasks](Chat-Windows#background-tasks), and you are told when it is ready; it stops if you close the book.
- **In one request, in background**: the same single request in the background. It is a row under [Background tasks](Chat-Windows#background-tasks) while it runs, you are told there when it is ready, and the book must stay open.
- **In N checkpoints, now**: a set of [checkpoints](#checkpoints), built one after the other in small requests. You can watch, or start it behind the page and read on ([While it builds](#checkpoints)).
- **In checkpoints, as I read (automatic)**: turns [Automatic X-Ray](#automatic-x-ray) on for this book, which builds the checkpoints as you read. Offered for the whole book and for a section end; "up to my position" is a snapshot, built now.

Gray text under the picks says in two or three sentences what the chosen build gives; when the pick replaces an X-Ray that is there, it ends with what happens to that one (it stays until the new one is there). Under either checkpoint row a line of its own says what you will be shown: both rows build the same versions, and the book's [spoiler protection](Spoiler-Protection) decides which one you see. With protection on, each checkpoint appears when you reach it; with protection off for the book, the newest checkpoint is shown as soon as it is built, even ahead of you (unless **X-Ray Shows** is on **Up to my position** for the book). Tap that line to change the book's spoiler protection from there. A gray line **⚠ Fast model…** appears under it when the model the X-Ray runs on is its provider's fast one and you pick checkpoints or Deep depth: tap it for what that means (see [Which way to build](#checkpoints)). The form starts on the whole book. For a long book (four or more checkpoints) it also starts on checkpoints: **In checkpoints, as I read** while spoiler protection is on, **In N checkpoints, now** otherwise. Shorter books start on one request.

Below the picks sit the settings for a new X-Ray: a **Preset** button and beside it **Instructions**, for what you want done your way ([Your own instructions](#your-own-instructions)), then four buttons that each name a setting and show its pick, two to a row: **Spacing: every 10% ▾**, **Categories: 4 of 5 ▾**, **Depth: Standard ▾** and **Type: Automatic ▾**. Each opens its picker, and a pick made here is saved for this book. Spacing applies to checkpoint builds. Preset, categories, depth and type apply when the pick starts a new X-Ray or rebuilds one; on a plain update they are grayed and show what the X-Ray was built with, because an update keeps them. Your instructions count for an update too. [What an X-Ray tracks](#what-an-x-ray-tracks) explains each one.

Finish with **Build** (it reads **Update** or **Rebuild** when that is what the pick does). On a small or landscape screen the form scrolls between its title and the **Cancel** / **Build** row, which stay in view.

**Update or rebuild.** On a book that has an X-Ray, **Update to…** takes it further from what it covers, and **Rebuild…** opens the same form to build it again from the beginning. A rebuild works like a new X-Ray, and the X-Ray you have stays until the new one is there (in checkpoints, the first of them), so a rebuild cancelled or failed before then changes nothing. The X-Ray from before is then kept as an earlier version under **All versions**, and the checkpoints built for it are deleted. When the X-Ray already covers the whole book, or was built in a way that cannot be updated (as a whole document, from AI knowledge, or in an older format), the popup shows a single **Rebuild X-Ray…** row instead.

**Another model, once.** Long-press the X-Ray button to run it once with another model (see [Actions and Menus](Actions-and-Menus)). The pick carries through the popup to a one-request build, an update or a section X-Ray you start there; checkpoint builds and Automatic X-Ray keep your default model.

### Two tracks: incremental and complete

A new X-Ray is built on one of two tracks.

- **Incremental** (the default). Spoiler-free: it reads the text only up to your position, and ends with a **Current State** (fiction) or **Current Position** (nonfiction) section: active conflicts, open questions, momentum. It updates as you read further: only the new text is sent, and the AI's additions are merged into the existing X-Ray. An update writes less than a new X-Ray does, so it is faster and cheaper. **Update to…** → **Whole book** takes it to the end of the book with the same spoiler-free prompt. Once it reaches the end (the last checkpoint, an update to 100%, or an X-Ray built with your position on the last page), that section becomes a **Conclusion**, as on the complete track. It is the only track with [checkpoints](#checkpoints) and [Automatic X-Ray](#automatic-x-ray).
- **Complete** (the whole book in one pass). Holistic: it reads the whole document at once, and ends with a **Conclusion** section (resolutions and themes for fiction; key findings and implications for nonfiction). It is always built fresh: no updates, no merging. Best for articles, research papers, short works, or finished books where spoiler-free scoping isn't needed. Build it with **Build X-Ray…** → **Whole book** → **In one request now**. **In one request, in background** on the same coverage builds the incremental track at full coverage instead.

Both tracks use the same browser, the same structure for the categories they share and the same privacy gates; only that final section differs, and only while an incremental X-Ray is short of the end (an X-Ray built without [Current State](#current-state) has none). An X-Ray is never converted from one track to the other. To switch, rebuild it with the other pick (**Rebuild…**, or **Rebuild X-Ray…** on a complete X-Ray): the new one replaces it once it is there, and the old one is kept as an earlier version. Deleting the X-Ray and building a new one works too.

**Spoiler safety.** The incremental track sends text only up to your position (`{book_text_section}`); the whole-book one-request build sends the full document (`{full_document_section}`). Marking a book finished in KOReader stands [spoiler protection](Spoiler-Protection) down for that book (which checkpoint you see and the reminders in a chat stop following your position), but it does not change text extraction: an incremental X-Ray still reads up to your actual page, not 100%, so you can jump back into a finished book and get an X-Ray up to that point. For a full analysis of a finished book, build the complete track: **Whole book** → **In one request now** (from **Rebuild…** if the book already has an X-Ray). For a spoiler-free custom action, use `{book_text_section}` instead of `{full_document_section}` (see [Template Variables](Template-Variables)).

## What an X-Ray tracks

Four settings shape a new X-Ray: its **categories**, whether it keeps **Current State**, its **depth** and the text's **type**. **Presets** set the first three in one tap. They apply when an X-Ray or a section X-Ray is built and when an X-Ray is rebuilt; checkpoints and updates keep what the X-Ray was built with. What none of them covers goes into [your own instructions](#your-own-instructions), which every update reads as well.

### Categories

The categories picker has one checkbox per category, plus **Current State**. Each checkbox becomes the matching category of the X-Ray's type:

| Checkbox | Fiction | Nonfiction |
|---|---|---|
| People & characters | Cast | Key Figures |
| Places | World | Locations |
| Themes & ideas | Ideas | Core Concepts and Key Points |
| Terms & vocabulary | Lexicon | Terminology |
| Timeline & development | Story Arc | Key Developments |

The default is everything except the timeline (People, Places, Ideas, Terms). The timeline is the single heaviest block of an X-Ray, so leaving it out is much cheaper on a long novel. At least one category must stay checked. A button or row that shows this setting lists what is ticked (**Categories: People, Timeline**), or counts it where room is short (**Categories: 4 of 5**); it never shows a preset's name. The ready-made combinations are the [presets](#presets).

### Current State

The picker's last checkbox, **Current State**, is the section that says where things stand: Current State in fiction, Current Position in nonfiction, or the Conclusion once an X-Ray covers the whole book. It is on by default. Every update rewrites it, so an X-Ray built without it has shorter updates, and an update that finds nothing new in its text leaves the X-Ray as it is. An existing X-Ray keeps what it was built with.

### Depth

- **Light**: one line per entry, only recurring figures and turning points. About half the cost.
- **Standard** (the default): a few sentences per entry, everything the reader meets.
- **Deep**: longer entries, every figure and development, richer connections.

### Type

What an X-Ray holds goes by what the text is, its [Type](Types-of-Text):

- **Automatic** (as shipped), **Book** and a word of your own: the AI decides whether the work is fiction or nonfiction. It judges the work itself (a title and author it knows, otherwise the main text), never an editor's or translator's introduction, a chronology, or other front matter by someone other than the author.
- **Fiction**: characters, places, the story. **Nonfiction**, and with it **Academic book**, **Textbook**, **Article** and **Manual**: people, concepts, the argument. Only that schema is sent, so the request is smaller.
- **Paper**: concepts, methods, findings, cited works. This one comes only when you pick **Paper** (for the text, its group, its folder or everything), never by itself ([The X-Ray for papers](Types-of-Text#the-x-ray-for-papers)). It always has its own full set; the categories, the depth and Current State shape fiction and nonfiction X-Rays.

New X-Rays also see the table of contents of the text they receive. A very small model can still be misled when the first checkpoint ends inside an introduction: set the book's Type to Fiction or Nonfiction and rebuild. Picking a Type that asks for another kind than the book's X-Ray offers that rebuild (**Rebuild…** or **Not now**). Updates always keep the kind an X-Ray has.

### Presets

| Preset | Tracks | Current State | Depth |
|---|---|---|---|
| **Who's who** | the cast alone, one line each (the shortest and cheapest) | off | Light |
| **Characters only** | the cast alone, a few sentences each | off | Standard |
| **Characters and story** | the cast and the story arc | on | Standard |
| **Reference** (the default) | people, places, ideas and terms | on | Standard |
| **Everything** | all five categories, the story arc included (the largest) | on | Standard |
| **Light companion** | people and places, one line each | off | Light |
| **Deep study** | all five categories | on | Deep |

A preset is only a shortcut, and nothing remembers which one you picked: change any of its three settings on its own and the preset row reads **Custom**. Presets leave checkpoint spacing alone.

### Your own instructions

Write down what a book's X-Ray should do your way: names in another script, one spelling out of several, who gets an entry of their own and who doesn't. For example:

- "Add each person's name in Arabic script as another name."
- "Several people have the same name: give each an entry of their own."
- "Leave out titles like Mr. and Mrs."

The box opens from the **Instructions** button on the build form, beside Preset, and from **New X-Rays…** in the [X-Ray Settings window](#the-x-ray-settings-window) (**Instructions**). A group and a folder can hold instructions for their books. Only the first 2,000 characters are sent; save an empty box to take the instructions away.

The AI reads them at every build and every update of the book's X-Ray, in checkpoints and for [section X-Rays](#section-x-rays) too. So a change counts from the next one on, and nothing is sent just because you saved them.

**For the entries that are there already.** An update brings them what you asked for as well. In our tests a middle and a strong model did it for every entry in the very next update; a small, fast model did it for about a third of them, and the box says so in a gray line when the X-Ray would run on one. A [research paper's X-Ray](#updating-by-hand), one that tracks the timeline alone, and one whose update prompt you changed yourself are updated in another way: there your instructions reach what an update writes, and a rebuild brings them to every entry.

A name you gave an entry yourself stays yours. **Info** in the ☰ menu shows the instructions the X-Ray's last build or update read. [X-Ray (Simple)](#x-ray-and-x-ray-simple) and AI merges do not read them.

### Where to set them

- **On the build form**: the Preset, Instructions, Categories, Depth and Type buttons. The pickers open on this book's setting, with a Global tab beside it; instructions are always a book's, a group's or a folder's.
- **For one book**: **New X-Rays…** in the [X-Ray Settings window](#the-x-ray-settings-window) (**Preset**, **Categories**, **Depth**, **Type**, **Instructions**; the type is the **Type** of Book Settings' first page).
- **For a group's books**: Group Settings → X-Ray; see [Book Groups and Series](Book-Groups-and-Series).
- **For the books in a folder**: Folder Settings → X-Ray; see [Folder Settings](Book-Settings-and-Book-Hub#folder-settings).
- **For all books**: Settings → X-Ray → New X-Rays, rows **Preset**, **Categories**, **Depth** and **Type** (the last is the one of Settings → AI Answers).

A book follows its group's value only once that value is applied to it (the group's **Apply** confirm when the value is set, the same question when the book joins the group, or a **Follow group** row in a picker); otherwise it follows its folder's value, if the folder sets one, or the global default, until it picks its own. [Book Settings and Book Hub](Book-Settings-and-Book-Hub) explains how.

## Browsing the X-Ray

An X-Ray opens in a browsable category menu, not as a plain document. Each category shows its count:

- **Fiction**: Cast, World, Ideas, Lexicon, Story Arc, then Current State (or Conclusion).
- **Nonfiction**: Key Figures, Locations, Core Concepts, Key Points (what the author holds, and what each point rests on), Terminology, Key Developments (in a life or a history what happened and what it led to, in an argument the steps of its case), then Current Position (or Conclusion).
- **A paper** (see [The X-Ray for papers](Types-of-Text#the-x-ray-for-papers)): Key Concepts, Foundations, Methodology, Findings, Referenced Works, Technical Terms, Figures & Data, then Current Position (or Conclusion).

Current State and Current Position appear on an X-Ray that stops short of the end, Conclusion on one that covers the whole book, however it was built. An X-Ray that reached 100% before v0.25.0 keeps its Current State or Current Position until it is rebuilt. The menu lists what this X-Ray has: a category it was built without gets no row. Below the categories:

- **From earlier books** (in a series; **From the group** in a project, **From other books** for a book in both): entries from the group's other books that this book has not reached yet. See [Series and book groups](#series-and-book-groups).
- **Mentions**: the entries a chapter mentions.
- **Search X-Ray**.
- **Full View**: the whole X-Ray as one document in [an artifact window](Artifacts-and-Caching#the-artifact-window), with **Export** and **Delete** under **More…**.
- **X-Ray chats**: the chats you started from this book's entries, with their count. A section X-Ray's own browser has the row too, so a book that has only section X-Rays still has a way to them; the list is the book's, whichever X-Ray an entry was opened from. In Chat History the same chats carry **X-Ray ·** before their title.
- The book's other saved results: a single one under its own name, several under **Other Artifacts…**.

If your device has emoji fonts, Settings → Menus & Buttons → Emoji & Icons → Emoji Menu Icons adds an icon to each category. The ☰ menu holds the version rows, the merges and more; see [The browser menu](#the-browser-menu).

Tap a category for its entries. Each row has the entry's name in bold, a person's or a work's role beside it, and the start of its description on a second line. An entry carried from another book ends with that book (**Book 2** in a series, its title otherwise). When a description opens with the entry's own name, the line starts after the name and is marked **…**, because the name stands right above it. Settings → X-Ray → Lists & Entry Pages → Entry Lists picks how these lists look: **Roomy** (the default: the name written larger, one line of description and space around each entry), **Two lines** (more of each description, fewer entries on a page), **Compact** (the name at the list's size and the most described entries on a page) or **Names only** (one line per entry, with the role at the end of the row). Search results, the lists **Look up in X-Ray** opens and the list you pick from when you link a name from another book use the same rows and follow the same setting.

**Story Arc and Key Developments open as a page to read.** Every event stands there whole under its chapter, with what it means in small letters below it, and the names in every event lead to their entries ([Entry pages](#entry-pages)); **←** on such an entry's page brings you back to where you were. Along the bottom are **← X-Ray** (the first page), **⇱** and **⇲** (to the start and to the latest events at the end: a long book's page has many screens), **As a list** and **Chat about this**: a chat about the whole part, with all its events as context, asked for at Send as an entry's text is. **As a list** shows the events as rows: the chapter in bold and the event in two lines under it, whatever Entry Lists is set to. Tap a row for that event's own page.

**Long-press an entry's row** for its menu without opening its page: everything the entry's page offers as buttons or under its **More…** except **→ Group**, by its full name (**Mentions by Chapter**, **AI Wiki**, **Chat about this**, **List connections (N)…** and the rest; [Entry pages](#entry-pages)). The menu opens in the middle of the screen, titled with the entry's name, and what you open from it returns to the list you were on, not to the entry's page: **Names and matching…** stays over the list while you add a name or change how one is matched. Only a change to the entry itself (a new main name, a merge, a link) shows the changed entry's page afterwards, as it does from that page. Every list of this book's own entries has it: a category, Mentions and search results. Entries from other books do not.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-browser.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-browser.png" width="300" alt="An X-Ray's first page: the categories with their counts, then Current State, Mentions, Search X-Ray and Full View"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-entry-list.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-entry-list.png" width="300" alt="A category's entries: each name in bold, its role beside it, the start of its description below"></a><br>
<sub>KOAssistant 0.26.0</sub>

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-browse.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-browse.gif" width="360" alt="The X-Ray opened from Quick Actions: its categories, its people, and one person's page"></a><br>
<sub>KOAssistant 0.27.0</sub>

The browsable menu was first inspired by the [X-Ray Plugin for KOReader by 0zd3m1r](https://github.com/0zd3m1r/koreader-xray-plugin). Chapter distribution, linkable connections and local lookup were informed by [Dynamic X-Ray by smartscripts-nl](https://github.com/smartscripts-nl/dynamic-xray), a comprehensive manual X-Ray system with curated character databases, live page markers and a custom histogram widget. KOAssistant differs by building the X-Ray with AI instead of curating it by hand, and by using menus instead of custom widgets, but Dynamic X-Ray showed the value of per-entry chapter tracking and cross-reference linking.

### Entry pages

Tap an entry for its page. It fills the screen: the entry's name as the heading; under it, in small letters, what it is (a person's role, an event's chapter) and the other names the AI found (a nickname, a formal name, a title; shown for every category); then its description, and its buttons along the bottom. The title bar says where you are in the list you came from (**Cast · 3 of 14**). A page key, or a tap on the right half of the text, turns the page of a long entry, and at its end goes on to the next entry; a page key back, or a tap on the left half, does the same the other way.

The page is drawn as your [chat windows](Chat-Windows#markdown-and-plain-text) are: the same view (Markdown or Plain Text), the same fonts, text size and alignment. Its gear icon has **Font Size** and **Alignment**, which count for the chat windows too, and above them **X-Ray Settings…** ([the window](#the-x-ray-settings-window)), what the page shows (**Entry Page Buttons…** and **Entry Page Connections**, below) and **Quick Settings**. The page of an entry from another book, Current State and the History below are drawn the same way.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-entry.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-entry.png" width="360" alt="An entry's page: the name as its heading, the role and the other names in small letters, the description, then its buttons (Connections, Mentions, History, Chat about this) over the way back, the arrows and More…"></a><br>
<sub>KOAssistant 0.26.0</sub>

**Who it is, then what happened.** The text opens with one sentence that says who or what this is, and it stays there as the book goes on: a death, a journey or a quarrel does not take its place. After the sentence comes the description. What later updates bring stands below, under the heading **Added later**, each piece of news a short line of its own that opens, in bold, with the place in the book it comes from: "**45%:** She takes over the ferry." Once a few have gathered, the AI writes the entry again with the news in it, and the lines go. (What each part of the book brought stays readable in the [History](#an-entrys-history).) This is how an X-Ray reads that grows with your reading. One you began before KOAssistant 0.27.0 joins at its next update: its texts stay as they are, and people you meet again get the sentence that says who they are in front of theirs. A complete X-Ray and a section's are written once, as one text; a research paper's goes on in the older way ([Updating by hand](#updating-by-hand)).

**When somebody changes for good,** the update that tells it writes the first sentence anew, and with it the few words beside the name: when they go over to another side or faith, take or lose an office, marry into another family, or turn out to be somebody else. In nonfiction those few words say what somebody is (an office, a trade, a family tie); in a story they are one fixed word, such as Supporting or Antagonist. How well this works depends on the model: a provider's middle and large models notice nearly everybody who changes, its small ones only some. Whoever they miss gets the new sentence and the new words when the entry is next written again.

**Names in the text lead to their entries.** Where the text of the page names another entry (a person, a place, a term), the name gets the dotted underline names have in the book, the first time it comes up (on a page of events in every event). Tap it and that entry's [card](#cards) opens over the page, the same card an underlined name in the book opens: who it is, without leaving the page you are reading. A tap beside the card closes it; a tap on it opens the entry's own page, whose **←** brings you back to where you were in the text. With **Open Entries As** set to **The entry's page**, the page opens at once. Names match as they do in the book, with the names you added or switched off in **Names and matching…**, and a person counts by the first or the last name alone too ("Anna" where the X-Ray lists Anna Reed; in nonfiction by the last name only, and in German text by neither). A name that several entries have is a link as well, and its card shows everybody who has it, as a tap on that name in the book does ([Cards](#cards)); only a first name that two people share stays plain text. Somebody the X-Ray knows only from [an earlier book](Book-Groups-and-Series#the-page-of-an-entry-from-another-book) is a link too, and the card says which book. The [cards](#cards) and all the other pages have the links as well: Current State, a version in the History (its names lead to the entries as they are now), the page of an entry from another book, and an entry in another book's own X-Ray, whose names lead to that book's entries. The Plain Text view has none, and nothing has them while KOReader's own **Tap to follow links** is off (KOReader's gear menu → Taps and gestures → Links).

Under the description, **First appears** and **Last seen** name the chapter and page where the book first writes the entry's name and where it last does, as far as you have read (with spoiler protection off, or in a finished book, the second line reads **Last appears** and counts the whole book). The two lines come from the book's name index, not from the AI, so they cost nothing and are exact; they show once the index holds the entry's names (the underlines keep it up to date in the background; with the underlines off, Mentions by Chapter and Mentions read the book for it, the first time you open one of them). They are on the page only: **Chat about this** does not send them.

Along the bottom are two rows of buttons:

- **Your buttons.** As shipped: **Connections (N)**, **Mentions** ([Mentions by Chapter](#mentions-by-chapter)), **History** (in a book with checkpoints; below) and **Chat about this**. You choose which buttons stand here, and in which order (below). A button with nothing for this entry (no connections, no highlights, no pictures) keeps its place, greyed out.
- **The fixed row.** **←** with the name of where it leads (the category, or the entry you came from), the two arrows that step through the list you came from, and **More…**: everything that is not a button on the page.

Entries of Story Arc, Key Developments, Key Points, Findings and Figures & Data, and the status entry, have no Mentions or AI Wiki. The status entry (Current State, Current Position or the Conclusion) is no entry among entries: its page has **History** and **Chat about this**, keeps no greyed-out place for buttons it can never use, and shows **More…** only when you have taken one of the two off the page. Its conflicts and open questions stand there as lists, each under its own heading.

**An event's page** says who is in it: a line **In this event:** with their names, each a link to its entry where the X-Ray has one. So it has no **Connections** button and no name buttons. It has no **History** either (an event is written once and does not change), and of the buttons you chose it shows those that do something for an event.

**Connections (N)** opens the entries this one is connected with as a list over the page: each name with what connects the two under it (the entry's own first line when the AI gave no reason). First come the entries this one names. Under **Entries that name this one** follow the ones that name it without being named back (a first build, and an X-Ray begun before 0.27.0, often has a connection in one of the two entries only; a later update writes it into both, each with its own word, such as "father" on one page and "daughter" on the other), each with the connection in that entry's own words, such as "Name (her uncle)". Two people are also connected when the opening sentence of one names the other, even where the AI gave no connection (in an X-Ray begun before 0.27.0, from its next update on). The number on the button counts both groups; an event of the story arc that names somebody is not counted. Tap a row for that entry's page; its **←** button is named after the entry you came from and returns to it. Long-press a row to read the whole line as the AI wrote it. A tap beside the list closes it. Connections between people and across categories (places to people, themes to people, and so on) are both listed. They are matched across all categories by any of an entry's names or a part of one, and an entry connected several times is listed once.

**History** shows what each checkpoint added to the entry, on one page: [An entry's history](#an-entrys-history), below.

**Choosing the buttons.** The gear menu's **Entry Page Buttons…** lists every button the page can have: Connections, Mentions, History, Chat about this, AI Wiki, Illustrate, Pictures, Your highlights and → Group. Tap one to put it on the page or to take it off; long-press one that is on the page to move it. More than four make two rows, and what is not ticked stays under More…. The setup is one for all books, and the list is also in Settings → X-Ray → Lists & Entry Pages → Entry Page Buttons.

**A button for each connection.** The gear menu's **Entry Page Connections** set to **Also a button for each, by name** draws the connected entries as buttons under yours, each opening its entry. Settings → X-Ray → Lists & Entry Pages → Entry Page Connections → Connection Buttons per Entry caps how many boxes they may take (default 9, range 0-30): past the cap the last box becomes **All connections (N)…**, which opens the list.

**More…** holds whichever of these are not buttons on the page:

- **AI Wiki** (**View AI Wiki** once one is written), described below.
- **History…** (when the book has checkpoints): what each checkpoint added to the entry ([An entry's history](#an-entrys-history)).
- **Your highlights (N)…**: the passages you highlighted that mention this entry, while the book is open. Matched on your device whatever your highlights value, and not sent anywhere.
- **Illustrate…**: a picture of this entry, drawn from its description: a popup with a note for this picture and the image settings, then **Illustrate**, or **Illustrate in background** to go on reading meanwhile. On the X-Ray the book shows, not on an earlier version of it; see [Image Generation](Image-Generation#illustrate-from-x-ray).
- **Pictures (N)…**: beside Illustrate…, when pictures show this entry (drawn from it, or from a passage that names it): the gallery opened on them; see [Image Generation](Image-Generation#the-gallery).
- **→ Group**, when the book is in a group: the same entry in the group's other books.
- Under the **Edit this entry** divider: **Names and matching…**, **Look in pictures…** for a person, **Merge with another entry…**, and **Link with an entry of another book…** in a book group. See [Managing entries](#managing-entries). An entry whose page has a line from another book also has **Not the same as in another book…**, for when that line is about somebody else ([Taking two apart](Book-Groups-and-Series#taking-two-apart)). An entry you added from another book (**Add as a new entry**) also has **Move back to entries from other books** (see [Book Groups and Series](Book-Groups-and-Series)). What is not looked for in the book's text (an event, an argument, a finding) has **Rename…** in place of Names and matching…, and an event of Story Arc or Key Developments has that row alone: it is nobody's name, so there is nothing to merge, to link or to look for in another book.

In a book group, the page ends with what the group's other books have on the entry, one block for each book under **In other books of the group**: the line that came along from that book or, where there is none, the start of that book's own entry. It is for reading only, and a later volume appears only once every book before it is read or has spoiler protection off.

### An entry's history

**History** on an entry's page shows what each checkpoint added to the entry, on one page: who this was when it first came up, then what every later part of the book brought, each under its place in the book. In a book with [checkpoints](#checkpoints) it is one of the page's buttons as shipped. It is also in the menu of the entry's row in a list. (Events have none.)

- **Only what is new.** The first text stands there whole. After that come the news of each part ("**45%:** She takes over the ferry."), a new description of who this is (**Now described as:**), and new names (**Other names:**). A part that brought nothing is left out, and the last line says how far that holds (**Nothing new since then, up to 60%.**).
- **Nothing is sent to the AI.** KOAssistant compares the versions of the entry that are already on your device. Where the AI wrote a text again in other words, a sentence can say something a second time.
- **Version by version** shows the whole entry as it read at each checkpoint, one at a time. It opens on the entry as your X-Ray shows it now, under a heading that says how far into the book that version reaches: **Up to 40%** (with the chapter it ends with, when the checkpoint sits at a chapter's end), **Introduction** for the first, spoiler-free version, **Whole book** for the last. **◀ Earlier** and **Later ▶** step to the version before and the one after, and each says where it leads. Checkpoints through which the entry did not change are shown as one, marked **Unchanged since 20%**. Every part of the entry counts: its role, its other names, a place's significance, a term's definition. **What changed** leads back to the first page.
- **Spoiler protection.** What lies past your position is left out until you tap **Later (asks first) ▶** and say yes, once for the window. It is marked ⚠. In Version by version the first one past your position asks in the same way.
- **This book's own.** What earlier books of a group say about the entry is left out.

**Current State** has a History too: where things stood at each checkpoint, ending with the Conclusion once a version covers the whole book.

### Mentions by Chapter

**Mentions by Chapter** on an entry page (or in the menu of its row) shows the book's whole table of contents as a tree, with a mention count and a comparison bar at every level. Parent rows expand and collapse, and the current chapter is bold. Settings → X-Ray → Lists & Entry Pages → Mentions by Chapter Rows sets the density: Compact (20 rows per page, the default) or KOReader's own table of contents settings (its items per page and font size).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-chapter-appearances.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-chapter-appearances.png" width="360" alt="Mentions by Chapter: mentions per chapter with comparison bars, the chapters past the reader's place dimmed"></a><br>
<sub>KOAssistant 0.26.0</sub>

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-chapters.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-chapters.gif" width="360" alt="From a name in the text to its card and its page, then the chapters it appears in, its mentions in one chapter, and one of them on its page in the book"></a><br>
<sub>From a name in the text to every place it is mentioned. KOAssistant 0.27.0</sub>

- **Counting.** Every match of one of the entry's names is collected, overlapping matches are merged, and the unique matches counted, as KOReader's text search does. A match inside another entry's longer name counts only for that longer entry, so where the text has an entry's full name, it does not also count for an entry named by the surname alone (Mentions and the underlines follow the same rule). Names match as whole words: Chinese, Japanese, Korean and Thai names match inside words, and Arabic names match with or without vowel marks, at the start of a word or after the prefixes a word carries (such as و, ب or the article).
- **Spoiler gating.** While spoiler protection is on, chapters beyond the greater of your X-Ray's coverage and your position are dimmed: tap one to reveal it (after a spoiler warning), or **Reveal all chapters** for all of them. The chapter that crosses your position counts only up to it. A complete X-Ray shows every chapter with no gating.
- **Reading the mentions.** Tap a chapter with mentions for its mention list: one row per occurrence, with the sentence around it. Tap a row to jump there in the book, inside KOReader's own text search (its highlighting and next / previous; its magnifier opens the search box on the entry's name; in a PDF it searches for the name you tapped alone). A floating **← X-Ray** button in the page's top corner brings you back to your position and the view you came from. **All mentions** opens the entry's mentions in the whole book (**All mentions (up to p. N)** while chapters are dimmed).
- **Chapters** come from the table of contents, with page ranges for books without one.
- **The name index.** Counts come from the book's name index: where each X-Ray name appears, found once in the background (a few seconds for a novel, up to a minute or two for a collected works on an e-reader) and kept next to the book, so the tree and the whole-book Mentions open at once afterwards. New names are found on their own, and a font or margin change indexes the book again for the new layout. The four most recent layouts are kept, so switching between portrait and landscape, or reading the book on another device whose sidecar folder is synced, does not index it again each time. If you open Mentions by Chapter before the index is ready, it finds the names right then, with a message you can tap to cancel. A section X-Ray opens on its own pages at once and reads the rest of the book the first time you reveal beyond them. A PDF or a DjVu has the index too, for its one layout: the book is read for it once. What such a book prints around its text on page after page (a chapter's title, the author's name, an address up the margin) does not count as a mention.

### Mentions

**Mentions** (on the category menu) lists the entries that a part of the book mentions, with comparison bars, counts and category tags. It opens on the chapter you are in (the whole section for a section X-Ray, the whole book for a book marked Finished). The picker at the top changes the scope: any chapter or part (a KOReader-style tree, the current chapter bold), **Whole book (up to p. N)** (from page 1 up to the greater of your coverage and your position), or **Whole book**, which reveals the whole book behind one confirmation. While spoiler protection is on, chapters beyond the greater of your coverage and your position are dimmed (tap to reveal), and a chapter that crosses your position is clipped at it ("up to p. N"). A complete X-Ray shows every chapter with no gating. Books without a table of contents fall back to page-range chunks. Story Arc, Key Developments, Arguments, Findings and Figures & Data are left out, since their descriptive names produce misleading matches. While entries from other books are listed in their categories too (the default), those a part mentions follow under their own header, **From earlier books** (**From the group** in a project, **From other books** for a book in both). Mentions uses the same matching as Mentions by Chapter and the underlines, and needs the book open.

### Search X-Ray

**Search X-Ray** finds any entry across all categories by one of its names or its description. When the book has more than one X-Ray, a row at the bottom extends the search: **Search this book's section X-Rays (N)** from the main X-Ray, **Search the main X-Ray** or **Search the main X-Ray and other sections (N)** from inside a section. Results are grouped by X-Ray. In a book group, the other books' hits are in the same list, under **From *Title***. **Add "…" as another name…** sits at the top of the results (see [Look up in X-Ray](#look-up-in-x-ray)).

Each result is a row like a category page's: the name, a role beside it, and a line of description underneath, with the entry's category at the end of the row (for an entry from another book, that book instead: **Book 2**). An entry found by a word of its description is tagged **(desc.)**, and its line starts at the sentence that holds the word (a few words before the word when the sentence is long). One found by another of its names is tagged **(other name)**. With Entry Lists on **Names only**, a result is its name with the category in the right column.

### Chat about an entry

**Chat about this** on an entry page, or in the menu of its row, starts a chat with the entry as context, for follow-up questions. (Words you select on the page, or on the entry's card over the book's page, have a **Chat/Action** row in the selection menu: an X-Ray chat about the entry with those words as its subject. The entry's text goes along as context, asked for at Send while the book's text is on Ask, and the same holds for a quick action run on those words: [Chat Windows](Chat-Windows#chataction-on-selected-words).) The entry goes with a note that says what an X-Ray is (a reader's guide an AI wrote from the book's text: analysis, not text from the book) and asks the AI to use that as background and not to talk about it. The chat opens with a short set of actions (Explain, Elaborate, ELI5, Fact Check and Connect by default); change them with the gear icon → **Choose and Sort Actions…**. Actions that read around a selection in the book (Explain in Context, Analyze in Context) are not offered, since an entry is not text from the book. The entry's text follows what the X-Ray was built from, and your highlights that mention the entry ride along where highlights may go. A line that another book of the group gave to the entry stays out while that book's text is set to Never (the page still shows it). Nothing is asked to open the chat: the question for what is still on Ask comes when you tap **Send** or one of the actions (**Cancel** keeps what you typed), and a kind the X-Ray was built from that is set to Never is refused there. The chat is saved with the book the X-Ray belongs to, even when another book is open, and the **X-Ray chats** row of the category menu lists these chats.

### Several entries in any chat

To ask about two or three people at once, or to give a chat about the book what the X-Ray knows about somebody, attach their entries: in the window of a chat about the book or a passage, or in the Reply box, tap **Attach**, then **X-Ray entries…**.

- The list has the entries that your words or the highlighted passage name on top, under **Suggested**, then every other entry under its category. Entries [carried](#series-and-book-groups) from earlier books come after the book's own, each with its book ("Innkeeper · Book 2"). Tap an entry to tick or clear it, up to ten, and close the list to keep it.
- Together they are one thing attached. **X-Ray entries…** again opens the list with your picks on top, to change them.
- What goes along is what each entry's page says, under a line that says what an X-Ray is, and nothing else of the X-Ray. For the whole X-Ray, a section X-Ray or another book's, use **Attach → Artifact…**.
- Attaching asks nothing. They follow what the X-Ray was built from: with the book's text on Ask, the question comes when you send, and names them; under Never the list does not open. What comes from an earlier book follows that book too: with its text on Never its entries are not in the list, and what it added to an entry of this book stays out.
- A picture you start in that window takes them as its own entries ([Image Generation](Image-Generation#with-something-attached)).

### AI Wiki

**AI Wiki** on an entry page or in the menu of its row (the same categories as Mentions by Chapter) writes a Wikipedia-style article about the entry from the AI's own knowledge. Only the entry's name goes as the subject, with its X-Ray description as context to tell it apart, so a bare first name is understood as this book's figure without the description steering the article. Since the entry comes from the X-Ray, the article asks first for what the X-Ray was built from, as a chat about the entry does, and the saved article carries the same record. Articles are saved per entry and category with the book's other results; the button then reads **View AI Wiki**, also after an update has given the entry another name, and its window has **Regenerate** and, under **More…**, **Export** and **Delete**. AI Wiki articles also appear in the Artifact Browser, and deleting the main X-Ray deletes them. An article made in a [version](#versions) ahead of your position is not saved, so that the entry in your own X-Ray never shows it: its title says "not saved", and it is there until you close that version. An article that was cut off before its end is not saved either: its title says the same, a short notice says why, and the article you had stays. When the request fails, a message says why and stays until you tap it, over the page, the list or the article you started from.

### Selecting text in the browser

Text on an entry page can be selected, as in every KOAssistant window ([Selecting text in a window](Chat-Windows#selecting-text-in-a-window)). A single word opens the dictionary, or the entry of that name when the word is another entry's name; anything else (a longer press on one word included) opens the selection popup, with Copy, Dictionary, Wikipedia, Translate, Look up in X-Ray, your quick actions, Chat/Action and Add to Notebook.

### The browser menu

The X-Ray browser's ☰ menu holds:

- The popup's update and version rows: **Update X-Ray (to N%)**, **Switch to version at N%, instant**, **Switch to complete version (100%), instant**, **Switch back to your position (N%), instant**, **Switch to version at N% (ahead), instant** (see [Checkpoints](#checkpoints)).
- While something is built, the popup's rows for it, first in the menu: the progress row of a checkpoint build or of a background update (tap to cancel), and **Show build progress…** under a checkpoint build's. After a build that stopped: **Resume building checkpoints (from N%)…** or **Resume automatic building (paused: …)…** (see [When a build stops](#when-a-build-stops)). A cancel leaves the browser open; Resume closes it, as **Update to…** and **Rebuild…** do, and the build goes on behind the page.
- **Update to…** and **Rebuild…** (or **Rebuild X-Ray…**), except while a checkpoint build runs.
- **Section X-Rays (N)…**: the popup's group for [section X-Rays](#section-x-rays): the section you are reading in, the list of all of them, and building a new one. A section opened from here takes this X-Ray's place.
- **View earlier version (N%)**, when the X-Ray is ahead of your position, as on a re-read (see [Versions](#versions)).
- **Delete X-Ray** (see [Versions](#versions) for what happens to the earlier ones).
- **All versions (N)…**.
- **Link and merge…**: the same group as in the X-Ray popup, here whether or not the book is in a group.
- **→ Group**, in a book group: the group's books; tap one to switch to its X-Ray, at the same entry when it has one.
- **Info**: model, progress, date, type, what it was built with (the preset, or Custom with its categories, depth and Current State; [your instructions](#your-own-instructions), as its last build or update read them), source, whether reasoning or web search was used, the X-Rays merged into it (sections, and the other books of an AI merge), how many checkpoints exist and how far they go, and whether the X-Ray you see is one of them. For the open book it ends with what the popup's title says: your position, the checkpoint that comes next, and a background update that failed.
- **Open Book**, when the X-Ray was opened from the file browser.
- Under a double line, the settings. **Entries from Other Books: …**, when the book has any: whether they are in the lists too. **Entry Lists: …**, on a category's page (Cast, World, Ideas and the others, but not on a list of events, which has a look of its own): how the lists show their entries; the page is drawn again at once in the look you pick. **X-Ray Settings…**: the [X-Ray Settings window](#the-x-ray-settings-window). **Quick Settings**, last: the [panel](Setup-Gestures-and-Panels#quick-settings), over the browser.

For a book that is not open (its X-Ray opened from the Book Hub, the file browser or View Artifacts) the rows that need the book's text or your position in it are left out: the update rows, the rows of a build, **Update to…** and **Rebuild…**. **Switch to complete version (100%), instant**, **All versions (N)…** and the section X-Rays the book has are offered there too.

A version you are viewing gets **Switch to or delete this version…** and **Other versions…** instead. A section X-Ray's menu has **Delete Section X-Ray** and **Info**.

### Managing entries

- **Names and matching…**: every name the entry goes by, one row each, saying what it is (the main name, a name from the AI, the AI's own name after you renamed the entry, a name you typed or added) and how it is matched in the book text: capitals only (automatic), any case (automatic), capitals only, any case, or not matched (a name with no capital in it says matched). Tap a row for that name. How it is matched is one choice, the one in force marked ●, the others ○; a tap on another one applies it at once, and the list stays open with the mark moved:
  - **Automatic** (it says what it decides now: capitals only or any case);
  - **Capitals only** (with the name's own example, for instance Capitals only ("the Drowned", not "the drowned"));
  - **Any case** ("the Drowned" and "the drowned");
  - **Not matched** (no underline, count or lookup).
  A name with no capital in it is only Matched or Not matched, and a name you added has no Not matched (you delete it instead). Below the choices: **Rename…** for the main name, **Make it the main name** for another, and **Delete** for a name of your own. **Back** returns to the list of names.
  **Capitals only** matches the name only where the book writes it with its capitals: a faction named "The Drowned" is then found in "the Drowned" and "THE DROWNED" but not in "the drowned trees". The first word of a longer name may be either case (mid-sentence the book writes "the Drowned"), and only the first letter of each word counts. It applies to the underlines, the counts in Mentions by Chapter and Mentions, a selection that opens the entry, Look up in X-Ray, and KOReader's search after you tap a mention (its next and previous stop where the counts do).
  Capitals are decided **automatically**, from how the book writes each name, until you choose. Once KOAssistant has read the book for its names (the name index behind the underlines and Mentions by Chapter, built in the background), a name the book writes both ways is matched with capitals only when the capitalized way is no stray: at least three times with its capitals mid-sentence (a sentence start or a heading in capitals proves nothing), at least once without them, and with them at least a quarter of the time. The row then says "capitals only (automatic)". A name the book shows with its capitals only once or twice keeps any case: one or two capitals could be a heading or a title. Most names are never written in lowercase and stay as they are, and so does a name the book mostly writes in lowercase. Entries from other books follow the rule too, and so do [names from later pages](#names-from-later-pages), known only from the next checkpoint (judged from that checkpoint). A name's choices say what the rule saw: how many of its counted uses have its capitals, or that the book's names are not indexed yet. Until the name index has the book, the automatic rule decides nothing. Choosing Capitals only or Any case keeps the automatic rule off that name until you choose Automatic again.
  A name that is not matched gives no underline, no count in Mentions by Chapter and Mentions, and no direct hit when you select it or look it up; the entry keeps it (the main name stays its title) and the AI still knows it. That is how a name that is also an everyday phrase stops underlining ordinary sentences. A name the AI gave is never deleted, only renamed away or set to not matched. **Add a name…** adds another spelling, transliteration or nickname. **Reset to the AI's names** gives the entry its AI name back and clears what you changed, the capitals choices included (back to automatic). Your names and choices are saved per book and stay with the entry when an update or a rebuild gives it another name ("The Grey Grafter" becomes "Gil Rook"): the main name you gave it stays its title and the AI's new name joins the list, the names you added are still there, and what you set to not matched, to capitals only or to any case still is. After a rename the old name stays matched, as one row on the same screen.
- **Look in pictures…** (a person's entry): how this person looks in every picture of the book, in your own words: typed, or drafted by AI on a tap and changed before it is kept. With a look kept, the row says where you kept it ("kept at 28%"). An X-Ray update or rebuild never changes it. See [Image Generation](Image-Generation#a-persons-look-in-every-picture).
- **Merge with another entry…**: pick the entry that is the same person or thing; the choices are those of the duplicate review below.
- **Find duplicates…** (in **Link and merge…**) looks for two entries of this X-Ray that are one person or thing, without asking the AI. For each pair: **Merge: keep "…"** (the other name joins its other names, and the other entry's connections come along), **Merge, keep both texts**, **AI merge: combined description, keep "…"** (one request; an answer that was cut off changes nothing), or **Not the same** (remembered for the book, also when an update gives one of the two another name, and undone under **Pairs marked not the same (N)…**). **Merge two entries manually…** lets you pick a pair yourself. A name that more than three other entries have in theirs (a title, a place in many names) suggests nothing, and neither do two entries whose names overlap when the X-Ray says how they are related (a father and his son): merge such a pair by hand if they are one after all. The X-Ray stays open under the review and shows each merge.
- **Two entries of one name.** A father and his son, or two people called Anna, can each have an entry. The review does not offer the two as duplicates once an update has told them apart, and a rename, a merge or a reset changes the one whose page you opened. Tap their name in the book and the [card](#cards) shows both: tap the one you mean. **Rename…** one of them to tell them apart in the lists.
- After an update or a switch to another version that you start yourself, the X-Ray may ask once whether to review the new possible duplicates (**Review** or **Not now**). **Review** opens with those alone, and **All possible duplicates (N)…** under them lists every one. Each pair is asked about only once, and never while a checkpoint build runs: the build asks when it finishes.
- Renames, links and merges also reach the checkpoints already built, so switching to one later keeps your change.

## Underlined names and cards while you read

This is on by default, and it is the part most people miss. All of it runs on your device, with no AI call. It works in EPUBs, and in PDFs and DjVu files that have text.

### Underlined names

Words on the page that match one of an X-Ray entry's names get a discreet dotted gray underline, drawn shortly after the page settles. A typeset apostrophe or hyphen in the book matches the plain one in a name (King's Landing is found as King’s Landing), here and in the counts and lookups. Only the pages around you are read, so it costs the same on any size of book. A change to the X-Ray shows on the page you are on at once, with no page turn: a name you add, rename, set to capitals only or to not matched, an entry merged or deleted, a switch to another version. Tap an underlined name to open its entry (real links in the text still win). Names known only from a checkpoint built ahead of you are underlined with short dashes instead, so a new name is recognizable before you reach it (see [Names from later pages](#names-from-later-pages)).

**In every view.** An EPUB has its underlines in KOReader's page view and in its continuous view; a PDF or a DjVu one page at a time, scrolling, zoomed in, and with KOReader's reflow, which lays the text out anew. While you scroll, every page on the screen has its lines, they move with the text, and the page that comes next has them already; a place you jump to gets them a moment after you stop. What a PDF prints at the top or foot of page after page, a chapter's title for example, is not underlined once the [name index](#mentions-by-chapter) knows the book, some seconds after you first open it with an X-Ray. A scan has no text, so nothing is underlined there.

**Underline Names** (Settings → X-Ray → Underlined Names & Cards) sets whether names are underlined, and how often: once per page, only after 10 unseen pages (the default), only after 25 unseen pages, the first mention only, or every mention. The choices with unseen pages and the first mention read the book's name index; until it is ready, a name is underlined once per page. **Names to Underline** sets which entries have their names underlined: all of them, people only, or people and places. In a book group the underlines also cover the names of this book's entries from other books and those in the group's other X-Rays (in a series, the earlier volumes, and a later one only once every book before it is read or has spoiler protection off), drawn the same dotted way, since that content is already behind you.

### Cards

An exact hit (tapping an underlined name in the book or [on an entry's page](#entry-pages), or selecting text that matches an entry) opens a compact card first: the name and its category, who somebody is (a short role beside the category, a longer one, such as whose son or whose teacher, on a line of its own under the name), the entry's first sentence, and in a small line who the entry is connected with. A tap on the card opens the entry's page; a tap outside closes it. The card can be a **footnote panel** at the bottom of the screen (like KOReader's footnote popups, following the book's margins and font size) or a **floating popup** next to the tapped word, or the entry's page can open directly, with no card (**Open Entries As**). Either one is aligned as your [chat windows](Chat-Windows#the-gear-menu) are: each line from its own script's side, unless you picked another **Alignment** in their gear.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-card.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-card.png" width="360" alt="A page of a book with names underlined, and the card of the tapped one at the foot of the screen"></a><br>
<sub>KOAssistant 0.26.0</sub>

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-name-to-people.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/xray-name-to-people.gif" width="360" alt="An underlined name is tapped: its card opens, then its page; the way back leads through the list of people and the X-Ray's menu to the page"></a><br>
<sub>KOAssistant 0.27.0</sub>

**From card to card.** The names on a card have the dotted underline too: the ones in its text, and those in its **Connections** line, which gives the entry's own connections first, each with what connects the two ("Edric Fenn (father)"), then the entries that name this one, as many as two small lines hold. In large type a card can be too tall for its place on the screen: it then gives the names alone, or leaves the line out (**Connections** on the entry's page has them all); a card set to show the whole entry scrolls instead. Tap a name and that entry's card takes this one's place; **← Osric Fenn** at its top leads back to the card you came from (a tap anywhere over the name in bold does). So whose son somebody is, and who that father is, are two taps on the page you are reading. The names lead only to entries of the X-Ray the card is from, those from other books included; the card of a [name from later pages](#names-from-later-pages) has none.

For an entry of your X-Ray, the card shows its first sentence; **Card Shows** can make it show the whole entry: the description and what the entry's page has under it, such as its Significance and what other books add (swipe to scroll it, in the footnote panel and in the floating popup alike). Two small lines take room of their own, so you say when they stand on the card, **Always**, **With the whole entry** only, or **Never**: **Connections on the Card** (always, as shipped) and **Other Names on the Card**, the line "Other names: …" under the name (with the whole entry, as shipped; the card of a [name from later pages](#names-from-later-pages) never has it, since another name can say too much). Both show Arabic, Persian, Urdu, Hebrew and Devanagari names and text in the same faces as the chat windows ([Chat Windows](Chat-Windows#markdown-and-plain-text)). The floating popup is drawn as an answer's popup is: it follows your chat windows' view (Markdown or Plain Text) and font, at the Minimal Popup's font size when you set one, and its text can be selected as in a chat window: a single word is looked up, several open the selection menu with Copy, Translate, your quick actions and Chat/Action ([Selecting text in a window](Chat-Windows#selecting-text-in-a-window)). The three bars in its corner open its menu: the popup's font size, **Card Shows** (this book or all books) and **X-Ray Settings…**. What you change there shows on the card at once. A card also says where an entry comes from: **From the section X-Ray: *section*** for a section X-Ray's entry, **Also in *Title*'s X-Ray** when other books of the group know the name too, and, for a name this book has not reached, the book it is from.

**A name that several entries have.** Two people can share a nickname, a father and his son their name. The card then shows everybody who can be meant, each with a line about who they are: tap the one you mean, and that entry opens. Up to three stand on it, fewer where the footnote panel has no room for them; **and 2 more…** lists them all. The likelier one is on top: somebody the book has called by another of their names on this page or the ten before it, the latest first. That is a guess, so nobody is left out. On a name tapped inside the X-Ray's own pages, where no page of the book says who is meant, whoever the entry you are reading is connected with is on top, then the others in the X-Ray's order. A tap on the line above them asks which one you mean, as a list in the same order; so does any tap on the card in Plain Text, or with KOReader's **Tap to follow links** off. With **Open Entries As** set to **The entry's page**, the list comes at once. Two people of the very same name are told apart there by how their entries begin.

A place and a term of one name, listed in two categories, are one thing: the card shows it once, and **Also under Lexicon** on it leads to the other listing.

### Names from later pages

With **Names from Later Pages** on (the default), underlines, a text you select and cards also know entries that first come up past what your X-Ray covers, using only the next checkpoint built past your position, never a later one. This is identification only. Such names are underlined with short dashes, and their card warns that it comes from the next checkpoint and may contain spoilers. By default the card starts with the tapped name and its category alone; a tap adds the entry's first sentence, and another tap opens the entry's page behind a confirmation, whatever your spoiler setting. The first sentence names the entry, so for a nickname it tells you whose nickname it is; the entry's page stays behind the confirmation. The confirmation box and the entry's page both offer **Matching…**, with the same choices as Names and matching… (capitals only, any case, not matched, nothing that edits the entry itself), saved by the entry's name so they hold once the X-Ray reaches that checkpoint. From the box it lists the name you tapped alone, under its own words, so a wrong underline is switched off without reading the entry; from the entry's page it lists every name. Set to **First sentence right away**, Names from Later Pages shows that sentence at once, which can reveal that a name is another character's nickname. When that checkpoint reaches more than about a third of the book past your page (you have an X-Ray of the whole book and switched back to your position, say), its sentences were written knowing how things go on: the card then keeps to the name and category whatever you picked, and a tap asks before it opens the entry's page. Set Names from Later Pages to **Off** to keep underlines and lookups strictly to what your X-Ray covers.

### Selecting a name

Selecting text, or looking up a word in the dictionary, when it exactly matches one of an entry's names opens that entry instead of the dictionary or the highlight menu, ahead of any bypass action you set there. Anything that does not match falls through to your normal dictionary or highlight menu, and a very long press at the end of a selection always brings the plain highlight menu. To look a matching word up in the dictionary all the same: in the book, hold it longer for the highlight menu and tap KOReader's own **Dictionary** row; in a KOAssistant window (a chat, an X-Ray page), long-press it and tap **Dictionary** in the selection popup. Only books with an X-Ray are affected. With **Tap Underlined Names to Open** off, the underlines are only there to see, and a long press still opens matching entries. You can also set the dictionary bypass to **Look up in X-Ray**: a tapped word that is part of a name in the X-Ray is then looked up there (an exact match opens its entry, a partial one the results list), and any other word goes to KOReader's dictionary (see [Dictionary and Translation](Dictionary-and-Translation)).

### Look up in X-Ray

Select text while reading and tap **Look up in X-Ray** (in the highlight menu and the dictionary window, once the book has any X-Ray, main or section) for an instant lookup in the saved X-Ray: no AI call, no network. It handles multi-word names, which tapping a single word in the text cannot. It searches names, not descriptions, so a common word does not hit every entry whose description uses it.

- An exact match with one of an entry's names opens that entry; several entries sharing the name give a short chooser (a tap beside it takes you back to your page). Partial matches always open a results list (a lone partial match is never opened for you), grouped by X-Ray when they span several, with the rows [Search X-Ray](#search-x-ray) shows.
- With more than one X-Ray (the main X-Ray and section X-Rays), it searches them all at once.
- In a book group, a name this book has no entry for is answered from its entries from other books, then from the group's other X-Rays.
- When a lookup finds nothing, its message offers **Add as another name of an entry…**; when it finds the wrong entries, the results list starts with **Add "…" as another name…**. Pick the entry the name belongs to, and it is remembered for this book, so underlines and lookups know it from then on. When your X-Ray is well behind your position, the no-results message also hints that updating it may find the entry.

### Settings for underlined names and cards

Everything in this section is set for all books under Settings → X-Ray → Underlined Names & Cards: **Underline Names** (only after 10 unseen pages, as shipped), **Names to Underline** (all names), **Tap Underlined Names to Open** (on), **Open X-Ray Entry on Text Selection** (on), **Names from Later Pages** (name only), **Open Entries As** (footnote panel), **Card Shows** (first sentence only), **Connections on the Card** (always) and **Other Names on the Card** (with the whole entry). All but the card's two lines can also be set per book: the same rows are under **Underlined Names & Cards…** in the [X-Ray Settings window](#the-x-ray-settings-window). That page also names what the underlines and lookups read (this book's X-Ray, its section X-Rays, the other books in its group), and once the book has a value of its own its last row, **Follow global for all of these**, drops them all.

## Keeping the X-Ray current

X-Ray covers the book up to where you are, so it never spoils what you haven't read. There is no nagging popup: the X-Ray popup and the browser's ☰ menu show what is available right now (a free switch when a checkpoint is ready, a paid update to your exact position when it is not, and the versions).

### Updating by hand

How an update works:

1. You build an X-Ray at 30%.
2. You read on to 50%.
3. Tap X-Ray: the popup shows **View X-Ray (30%, today)** and **Update X-Ray (to 50%)**.
4. **Update** sends the new text (30% to 50%), a list of the entries there are, and in full the ones the new text names. The AI answers with what is new and nothing else: new entries, a line of news for one that is there, who has changed for good, who is connected with whom. In a book group, the list has only those names from other books that the new text mentions, so updates in a long series stay small.
5. Each piece goes to its place: news under the entry it is about, a connection into both entries, events after the ones before them; the status section is replaced. What an entry already says stays word for word, until KOAssistant asks for it to be written again because a few pieces of news have gathered; only who somebody is changes at once, when the new text changes it ([Entry pages](#entry-pages)). Someone new who only shares a name with an entry (a second person of that first name, a son named after his father) gets an entry of their own; when the AI finds that two entries are one, they become one with both names. Names you gave, and a pair you set to **Not the same**, stay as you left them.

When an answer cannot be read, or says nothing of the people the new text names, the request is sent once more by itself (an update you wait for says so). If the second one cannot be read either, or an answer is cut off, nothing is saved and the X-Ray stays as it was. An update is not sent at all when the new pages hold no readable text (a scan, a damaged file), or, in the background, when they are over your text limit: a message says which it is.

**An X-Ray begun before KOAssistant 0.27.0** is updated this way from its next update on, and it joins with every word it has: you build nothing again, and no extra request is sent. Its descriptions were written before an entry opened with who somebody is, and many begin with the latest event instead. So an update also asks for that one sentence for the people the new text names (up to 40 at a time) and puts it in front of the description; one that already begins by saying who somebody is stays as it is. The X-Ray from before the update is among the [versions](#versions).

**A research paper's X-Ray** goes on in the older way: the update sends the saved X-Ray with the new text, the AI returns the entries that are new or changed, and these take the place of the ones there, matched by name.

An update starts where the last one ended in the text, not at a page number, so a font or margin change, a turned device or a sidecar folder synced from another device neither skips text nor sends it twice (an X-Ray saved by an older version finds its place from its percentage and starts a little early). Your position must be more than 1% past the X-Ray's coverage. The update's confirm says how it relates to built checkpoints, and offers **Update in background (keep reading)**: the update is then a row under [Background tasks](Chat-Windows#background-tasks) with **Stop**, and you are told there when it is ready. When a built checkpoint is ready, the free **Switch to version at N%, instant** goes to it instead: the paid row is left out while a free checkpoint is ready or the next one is less than one checkpoint away (**Update to…** still reaches a paid update). Going back in the book does not use the saved X-Ray: building to an earlier position is a fresh build from **Rebuild…**, where the form marks it "rebuilt".

### Checkpoints

Checkpoints are versions of the book's X-Ray at points through the book, built one after the other in small requests. On the build form, pick how far it goes, then:

- **In N checkpoints, now**: builds the whole set now, one checkpoint at a time.
- **In checkpoints, as I read (automatic)**: lets [Automatic X-Ray](#automatic-x-ray) build them as you go.

A question names the plan (how many checkpoints, where) and the number of requests, and waits for **Build** or **Build in background** (**Start** for the automatic pick). Near the beginning of a book, where the first checkpoint is still ahead of you, a new X-Ray or a rebuild starts with a spoiler-free introduction (the premise, the setting, the first characters), so that there is something to open right away. That is one more request. Further into the book there is none: the first checkpoint is at your position or before it, and opens as soon as it is built. With spoiler protection off there is none either, since every checkpoint opens as soon as it is built.

**Spacing.** About one checkpoint every 10% of a normal-length book, adapting to length: wider on short books so a novella isn't sliced into tiny calls, narrower on very long books so a single version never covers an oversized slice. With Settings → X-Ray → Building & Updates → Checkpoints at Chapter Ends on (the default), each checkpoint moves to the nearest chapter end when the book has a usable table of contents, so versions read as "up to the end of a chapter" and the versions list shows chapter names. The form's **Spacing: every N% ▾** button changes it for this book (2.5% to 50%, the recommended value marked, with live checkpoint counts). The pick sticks for the book; **Checkpoint Spacing**, under **Building & Updates…** in the [X-Ray Settings window](#the-x-ray-settings-window), changes it later.

**While it builds.** After **Build**, a small window, **Building the X-Ray**, shows the checkpoint the build is at; its **Background** button sends the window away and the build goes on behind the page. **Build in background** starts it there. Either way the book must stay open, and behind the page the build says nothing until it is done (only when it waits for the connection, or stops). A build you started is also a row under [Background tasks](Chat-Windows#background-tasks) from its start to its end: a tap on its name brings the window back, as "Show build progress…" in the X-Ray popup and in the browser's ☰ menu does. When the build is done, one line at the top of the page says so and the X-Ray waits in that list with **View** (to be asked instead whether to open it: a long-press on **Background**, or Settings → Answer Windows → Background Tasks → X-Ray). **Sleep:** a Kobo, a Kindle, a PocketBook and every other e-reader that KOReader itself puts to sleep stays awake until the last checkpoint, with the window or without it; the power button and the cover still put it to sleep, and the build goes on after that. An Android e-reader that falls asleep a few seconds after the screen last changed needs the window: leave it open, its last line keeps moving, so the build runs through without pauses. There is an X-Ray to open after the first checkpoint. An X-Ray you have open takes each version the X-Ray switches to, and an update that ends behind the page: its first page shows how far the X-Ray reaches now, a list or an entry's page you are on stays as it is until you leave it, and whatever you open next is the new X-Ray. Cancel anytime with the window's **Cancel build**, the list's **Stop** or the popup's "Building checkpoints" row, and resume right away from where it stopped. The book's text is sent once in total, but every checkpoint also sends a list of the entries there are and gets back what is new, so a full set costs more than one request for the whole book (about twice as much in a measured build: a novel of 119,000 words on Claude Sonnet 5.5, eleven requests against one), while each request stays small. As you read past a checkpoint, your X-Ray switches to it without a word, so it follows your position with no waiting; all versions stay under **All versions**.

**Front matter.** A checkpoint of a new X-Ray that the AI finds nothing to build from (often an edition's opening pages: a biography, a chronology) is skipped, and the next one reads further: at most three times and never past half the book, after which the build stops and says that the AI found nothing in the text to build an X-Ray from. Each skipped checkpoint is still a request. A section X-Ray skips nothing: where the AI finds nothing in the section, it says so and nothing is saved. In a book whose front matter you hid with KOReader's hidden flows, checkpoints count only the visible pages, as your position does.

**Pages without text.** A stretch of a book that has nothing to read in it (plates, a scanned part, pages whose text is damaged though they look fine) is passed over: nothing is sent for it, and the next checkpoint reads on past it. Where no text comes any more, the build stops and says what works instead ([Troubleshooting](Troubleshooting#text-extraction-not-working)). At the start of a new X-Ray the limits of front matter hold (at most three checkpoints, never past half the book), so a scan is given up soon.

**PDF and DjVu.** Checkpoints work there as in an EPUB: built now or [as you read](#automatic-x-ray), up to a page or a section's end, resumed, and switched to as you read past them. Each one ends with a whole page, and the next begins with the page after it. A scan without a text layer has nothing to build from: the build says so, and nothing is sent.

**Which way to build.** One request and checkpoints give different X-Rays. Measured on a novel with Claude Sonnet 5.5 (other books and models will differ):

| | One request | Checkpoints |
|---|---|---|
| Best for | a finished book, or one whose spoilers do not worry you | reading along; a book too long for one request |
| The main entries | written once, with the whole story in view: who each person is and what became of them | open with who the person is; what happens to them comes in step by step, a line each time, and is written into the description once a few lines have gathered |
| Minor names and hard words | fewer (15 people and 8 hard words in the measured build) | about twice the names and many more hard words (35 and 60) |
| Versions for a reader part-way | none | one per checkpoint |
| Requests | one, as large as the text | one small request per checkpoint |
| Price | the lowest | about twice as much |

**With a small or fast model.** On the cheapest Claude model (a tendency, not a law) checkpoints confused people who share a name: in that novel, where names come back from one generation to the next, 5 of the 21 people with a shared name were told in somebody else's entry. In one request the same model kept that cast apart. A people-only X-Ray at Light depth cost a half to two thirds of the default and was shorter, not more accurate. So with a small model, build in one request when the book fits. The build form shows a gray **⚠ Fast model…** line when the model in use is its provider's fast one and you pick checkpoints or Deep depth; a tap on it says why. For a short, cheap X-Ray, the **Who's who** preset is the one to pick: it is smaller, not safer.

**When an X-Ray comes out wrong.** If one of yours does (two people in one entry, an entry that describes someone else, a description that no longer says who the person is), a report with the model, the way it was built and the entry helps: see [Contributing](Contributing).

**Three uses.** Checkpoints serve three purposes:

- **Spoiler-safe reading**: every position gets an X-Ray that never runs ahead of you.
- **A build in small requests**: a big book's X-Ray completed bit by bit instead of one oversized one, for a model or a plan that will not take the whole text. A failure keeps the finished versions, and resume continues from the highest.
- **The widest coverage**: each checkpoint reads a small part of the book closely, so the set names more of the minor people and explains more of the hard words than one request does.

If you built them for the second or third reason and don't want the spoiler gating, **Switch to complete version (100%), instant** goes to the finished 100% version for free. No merging is needed: each checkpoint already contains everything before it. A notice says the other checkpoints can be safely deleted; keeping them is fine too, and they stay browsable. The switch is not one-way: while the checkpoints are kept, **Switch back to your position (N%), instant** goes back to the version at or before your position, and the X-Ray follows you again. Both switches are free. **Switch to version at N% (ahead), instant** goes to the next built checkpoint ahead of you, on purpose. These rows sit in the popup's **Versions (N)…** group and in the browser's ☰ menu. They are useful before a re-read, for book clubs, or to give a book spoiler-safe X-Rays for its whole length up front.

**Spoiler protection decides which version you see.** With protection on, the X-Ray switches to each checkpoint as you reach it. With it off for the book (also by its [Type](Types-of-Text), or for a book marked Finished), it switches to the newest checkpoint as soon as that is built; **X-Ray Shows** (The newest version or Up to my position; the first row of the [X-Ray Settings window](#the-x-ray-settings-window)) keeps it at your position without protection, and picking **Up to my position** brings an X-Ray that is ahead back to where you are (the newer versions are kept; a version you switched to yourself stays). Settings → X-Ray → Spoiler Protection mirrors the global spoiler setting for this reason. See [Spoiler Protection](Spoiler-Protection).

**A version you switch to yourself stays.** Switch to an earlier version (from **All versions (N)…**) and it is the one you see, also when you have read further than it reaches. The versions you went back from do not come back by themselves: tap **Switch to version at N%, instant** to have one again. The X-Ray moves on when you reach the next checkpoint further on, or when you build a new version (an update, **Resume building checkpoints**, a build from the form): where the newest version shows right away, the one you just built is shown as soon as it is done.

**Looking ahead is not reading.** After a jump of more than five pages (a link, the table of contents, the progress bar, a search result, a position synced from another device) an X-Ray that follows your position stays as it was, and automatic building waits. Turn five pages in a row at the new place and it follows you there, and one line at the top of the page says so: "X-Ray moved with you to 67%." Go back before that, and nothing has changed. To have it there at once, tap **Switch to version at N%, instant** in the X-Ray popup.

### Automatic X-Ray

Automatic X-Ray keeps a book's X-Ray up to your position in the background, so you never face one giant catch-up request on a long book. It builds one checkpoint after the other, always keeping the next one ready ahead of you: when you reach a checkpoint the X-Ray switches to it at once, and the one after starts building. It is off by default.

**Where to turn it on:**

- **For one book**: set **Automatic X-Ray** to **On** (the **Automatic X-Ray:** row of the [X-Ray Settings window](#the-x-ray-settings-window)). A per-book On is self-contained: it covers the first build too, whatever the global setting. A per-book Off always wins. On in a [group's](Book-Groups-and-Series) or a [folder's](Book-Settings-and-Book-Hub#folder-settings) settings does the same for every book in it.
- **For all books**: Settings → X-Ray → Automatic X-Ray (all books). This only continues X-Rays you have already started; a book with no X-Ray is left alone until you start one.

**Nothing starts a book's first X-Ray on its own.** What starts one is the build form's **In checkpoints, as I read (automatic)** or an **On** of the book's own, its group's or its folder's. None of them spends anything unannounced: when there is work to do, a confirmation says how many background requests it needs right now and waits for **Start**, and Cancel leaves automatic building off. If a book is left switched On while it has no X-Ray, the same confirmation appears the moment the first build would start, with **Cancel (turn Automatic X-Ray off)** as the way out. Deleting a book's X-Ray also turns its Automatic X-Ray off, so nothing restarts behind you.

**Spend guards:**

- Incremental track only: it never touches complete, AI-knowledge, older-format or section X-Rays.
- After a checkpoint is declined, fails or is cancelled, it waits before trying again (Settings → X-Ray → Building & Updates → Wait Before Retrying (minutes), default 15, 0 = no wait; the row shows while Automatic X-Ray (all books) is on). A build that completes does not wait. Each request reads no more than the book's checkpoint spacing, so a single one is never oversized.
- It runs only when WiFi is already on, and never turns WiFi on. After a book's first build is confirmed, it never prompts again, except once for the book's text while that is still on Ask (below).
- It sends exactly what an [update by hand](#updating-by-hand) sends (what the X-Ray holds so far, and only the newly read text) to your configured provider, and checks that the book's text is allowed (the book's value, Allow for all books, or a trusted provider) each time, like a manual update. Never stops it; a book still on Ask is asked once, in the foreground.
- A section end picked on the build form also bounds it; Book Settings → X-Ray → **Build up to** shows or changes that limit.
- It works in every book whose text can be read, a PDF or a DjVu included. Where there is no text left to read (a scan has none at all), it sends nothing, says so once and [pauses](#when-a-build-stops) for that book.

Once you have confirmed a book's first build, Automatic X-Ray extracts book text and spends API tokens **without a per-request tap**, under a standing Allow for the book's text: the confirm that turns it on carries the question when the book is still on Ask (**Allow for this book and start**), and a book whose automatic building is on but whose text is still on Ask is asked once, at the moment a checkpoint would build; Cancel there pauses automatic building for the book. The interactive truncation and size warnings don't apply to background runs (an oversized background extraction stops instead of asking). Leave it off if you want every request to be deliberate.

Automatic building is quiet: a checkpoint that fails for a passing reason is retried without a word, and only a build that stops anyway shows a notice, which stays until you close it (see [When a build stops](#when-a-build-stops)). Turn on Settings → X-Ray → Building & Updates → Show Notifications for a brief notification when background work starts and completes, and when the X-Ray switches to a checkpoint.

### When a build stops

- **Passing problems** are retried: a checkpoint that fails for a passing reason (an empty reply, a dropped connection) is tried again, up to twice, before the build stops. When the provider names how long to wait, a build behind the page waits that long before its retry instead of guessing.
- **Sleep.** On e-readers where KOReader turns Wi-Fi off for sleep, a request in flight stops; the popup says the build is waiting for Wi-Fi, and the checkpoint is built again seconds after Wi-Fi reconnects. Meanwhile the X-Ray goes on switching to the checkpoints already built. A build you started says the same on its row under [Background tasks](Chat-Windows#background-tasks), where **Resume** connects and sends the request now. An **Update in background** that the sleep stopped waits there the same way and is sent again when Wi-Fi is back, without asking a second time what it may send.
- **No connection yet.** A build started while Wi-Fi is on and still connecting, or a checkpoint whose request cannot reach the provider, says "No connection yet: checkpoint N of M waits for it." and goes on by itself within seconds of the connection being there. After ten minutes without one the build stops with "connection problem" and its Resume.
- **Resume.** The notice of a stopped build stays until you close it, with a **Resume** button. Resume continues the build that stopped (to your position, to a section's end, or as one request) rather than planning to the end of the book. The X-Ray popup and the browser's ☰ menu also offer **Resume building checkpoints (from N%)…**, which also names why it stopped; it is there right after a build you cancelled, too. Resume is not offered after a build that found nothing to build from, or no readable text in its part.
- **Over your own limit.** A checkpoint whose text is over your Max Text Characters or Max Pages ([Text Extraction Settings](Privacy-and-Data#text-extraction-settings)) is never sent cut short. The build stops and the notice names the limit; **Change the limit…** opens its setting, the notice waits under it, and **Resume** goes on with that checkpoint.
- **No text to work with.** Where the pages hold no readable text, or the AI finds nothing in it to build an X-Ray from, the notice says so in full, with what works instead.
- **Reasons** the popup and the notices name include "request too large" (a per-minute plan limit, or the model's context or output limit), "account credits or billing" (an account limit at the provider: never retried, and only adding credits or raising the limit fixes it), "answer cut off at its length limit", "over your text limit", "rate limited", "model overloaded", "provider error", "request timed out", "connection problem", "unusable response" and "empty reply".
- **Automatic building pauses after a stop that would repeat.** With Automatic X-Ray on, an answer cut off at its length limit, a request too large for the model, an account out of credit, a checkpoint over your text limit, one too large to send without asking, or a book that gives it nothing to build from (no text left to read, or none the AI finds anything in) pauses automatic building for that book until you resume it, instead of trying the same checkpoint again after every wait (a cut-off answer is paid in full each time). **Resume automatic building (paused: …)…**, in the X-Ray popup and the browser's ☰ menu, names the reason. Closing the book keeps the pause; restarting KOReader ends it.
- **A cut-off answer is never saved as if whole.** An answer cut at its length limit, or ended early by the provider, is not saved, and you see it marked as cut off instead of your old X-Ray. "X-Ray not saved" says what helps: a lighter depth or fewer categories, updating in checkpoints, or a model that allows longer answers. Nothing is overwritten. When the AI makes no X-Ray of a text, the window says so and what works instead; the X-Ray you had stays.
- **An answer that cannot be read is not saved.** Sometimes a model answers with broken data or plain prose where an X-Ray was asked for. You see what it wrote, with "X-Ray not saved" and **Try again**; the X-Ray you had stays, a section's as well, and no first X-Ray is built from it. A checkpoint build stops there with "unusable response" and its **Resume**. For a model that keeps answering in prose, **X-Ray (Simple)** is the action that asks for prose.

## Versions

Every update or rebuild keeps the version it replaces, so an X-Ray is never silently overwritten.

- **All versions (N)…** (in the X-Ray popup's **Versions (N)…** group, also when the popup is opened from the file browser, and in the browser's ☰ menu) lists the earlier versions and the checkpoints, which can sit ahead of your position, hence "All". Main X-Ray only: section X-Rays have no versions.
- The list is split into **Earlier versions** (newest first) and **Checkpoints** (most complete first), with the X-Ray you have now marked **(current)**. A row shows its coverage (or "Introduction (spoiler-free)", or "Complete"), the chapter it ends at, when it was built ("built 14:05" today, "built 3d ago" before), and where relevant "edited", "replaced …", "checkpoint", **(ahead)** (it covers more of the book than you have read) or **(latest before your position)**.
- Tap a version for **View** (read-only, in the full X-Ray browser titled "X-Ray Version"), **Switch to this version (free)** (the version you had stays in the list, in the place of the one you switched to, so switching never makes the list longer) or **Delete**. While [spoiler protection](Spoiler-Protection#with-x-ray) is on, a version ahead of your position asks before it opens (unless the X-Ray you have already reaches as far) and before the X-Ray switches to it. Once it has, the free switches to checkpoints pause until you have read that far, and the popup offers the way back. An earlier version you switch to stays too: how long, and what brings a newer one, is under [Checkpoints](#checkpoints).
- Earlier versions also appear as **X-Ray Versions (N)** on every View Artifacts surface (Quick Actions, the file browser's long-press, the Chat/Action window's View Artifacts button, the Artifact Browser, and **Artifacts** under a saved result's **More…**; the Book Hub leaves them to the X-Ray itself), right under the X-Ray row, titled **Archived X-Ray Versions (N)** when the book has no X-Ray any more.

**Re-reading.** If you jump back in a book so that your X-Ray covers more than you have re-read, the X-Ray popup and the browser's ☰ menu offer **View earlier version (N%)**: the nearest earlier version or checkpoint at or before your position. The versions list marks it "(latest before your position)". This handles the one case where an X-Ray ahead of you could spoil a re-read.

**How many are kept.** Settings → X-Ray → Building & Updates → Earlier Versions to Keep (default 5, range 0-20). The one you just replaced always stays, also when it covers little of the book. Of the others, the versions covering the least of the book are dropped first, the oldest first among equals. 0 keeps none from then on; those already there stay until you delete them or the X-Ray itself. A version you replace by switching to another one is always kept, whatever the number. Checkpoints are stored separately and never trimmed by this.

**Deleting the X-Ray.** ☰ → **Delete X-Ray**, or **More… → Delete** in Full View. When it has earlier versions, you choose: **Archive X-Ray (keep N versions)** keeps them reachable under "Archived X-Ray Versions" in View Artifacts, and **Delete X-Ray and N versions** removes them too. The book's AI Wiki entries (the ones made from highlighted text included) and the checkpoints are deleted either way, and the book's Automatic X-Ray is turned off. The [Book Hub](Book-Settings-and-Book-Hub)'s ☰ menu → **Delete all artifacts…** deletes every saved result of the book at once. Deleting is also a way to start over, for example to change [tracks](#two-tracks-incremental-and-complete).

## Section X-Rays

Section X-Rays are focused X-Rays of one chapter, part or section, chosen from the table of contents, or by its pages in a document that has none. A book can have several alongside its main X-Ray; each is independent and stored separately.

**Building one:**

1. In the X-Ray popup, or in the ☰ menu of the book's X-Ray, open **Section X-Rays…** → **Build Section X-Ray…**.
2. Pick the section in the table of contents tree. In a document without a table of contents you pick [its pages](#picking-a-part-by-its-pages) instead.
3. Name it if you like (**Section X-Ray Name**; the name defaults to the table of contents title, or to the pages; 80 characters at most) and tap **Build**. A name already in use offers to replace that section X-Ray.
4. Only that section's text is sent: from its heading up to the next one, wherever on a page the two stand. (In a PDF a heading is found by its words. One that is not printed on its page, a cover for example, brings that page whole.) The result is a complete X-Ray, built with the book's X-Ray categories, depth, type and Current State setting, as a new X-Ray would be (Book Settings → X-Ray, or the defaults in Settings).

**Section ranges.** **Build for several sections…** (in the same group) asks for the first and the last section, in either order, and builds one section X-Ray spanning everything between them (chapters 3 to 7 as one, for example). The name defaults to "First – Last". That is one request, instead of building each chapter and merging them.

**Opening them:**

- X-Ray popup, or the ☰ menu of the book's X-Ray → **Section X-Rays (N)…** → **View Section X-Rays (N)**: every section with its pages and age. Tap one to open it in the X-Ray browser; hold one to delete it.
- While you read inside a section's pages, **View "Name" (pp X–Y, age)** appears in the same group for quick access.
- Every View Artifacts surface (Quick Actions, the file browser, the Artifact Browser) has a **View Section X-Rays (N)** group.

**How they differ from the main X-Ray:**

- The title reads **X-Ray § *Name***.
- Its section takes the place of your position: chapters outside the section's pages are dimmed, whatever you have read. Tap one to reveal it after a warning, or **Reveal all chapters** for all of them.
- Complete only: no updates and no versions, since the section is read whole in one request. To have it anew, build it again under the same name.
- The mark at your position shows only while your page is inside the section.
- The ☰ menu has **Delete Section X-Ray** and **Info** (the section, its pages, the model, the preset and the instructions it was built with).
- Font-size independence: they store document positions next to page numbers, so after a font-size change the page ranges in the list and the browser follow the new layout (EPUB).

**Merging them.** **AI merge section X-Rays…** (in the section list, in **Link and merge…**, and in the Section X-Rays group of a book with no main X-Ray) has the AI combine the section X-Rays you tick: into the main X-Ray (**Merge into main X-Ray**, **Replace main X-Ray (it is kept as an earlier version)**, or **Build main X-Ray from sections** when there is none), or into one **combined section X-Ray**. It warns about gaps between the sections and about text past your position. Merging into the main X-Ray needs the book open, unless the main X-Ray covers the whole book (the [complete track](#two-tracks-incremental-and-complete), or an incremental X-Ray updated to 100%): only with the book open can it place the sections against a partial X-Ray's coverage, wherever each was built. After a merge into the main X-Ray you can keep the sections or delete them. A request that fails, or an answer that was cut off before its end, merges nothing: a message says why and stays until you tap it, the main X-Ray and the sections stay as they were, and what you started the merge from is still open. When the answer reached its length limit, merge fewer sections at a time.

Search and the underlines use every X-Ray of the book, main and sections. A section X-Ray is built in the open book, not from the file browser.

> **Tip:** Section X-Rays suit books too large for one detailed X-Ray, and books whose chapters cover separate topics (textbooks, academic works, religious texts read chapter by chapter). Rather than trimming the whole document with hidden flows, a section gives a deep analysis of one part while the full document stays available to other actions. They also suit pivotal scenes in novels, essays in a collection, or an introduction you want to refer to on its own. To cut away what you never want analyzed (bibliography, indexes, notes, apparatus), use [hidden flows](#hidden-flows-and-tables-of-contents); the two work together. Other text-extraction actions can be scoped to a section too; see [Reading Analysis Actions](Reading-Analysis-Actions).

### Picking a part by its pages

Many PDFs and DjVu files, and plain text files, have no table of contents. There **Build Section X-Ray…** asks **Section X-Ray: which pages?** Set **From page** and **To page** with the arrows, or tap a number to type it. Two rows pick in one tap: **Up to my page (1–24)** and **From my page on (24–60)**. **Next…** goes on to the name.

- It opens on what you have read, starting after the last part you made.
- The part is named after its pages ("Pages 1–24"). In an EPUB or a text file, whose page numbers change with the font, the name is its share of the book ("0%–25%"), and the part stays where it is when you change the font.
- A table of contents that puts the whole document under one entry counts as none.
- To pick by heading instead, make a [custom table of contents](#hidden-flows-and-tables-of-contents) in KOReader. That works in a PDF too.

The section choice of every other action, and **Choose section…** on the [Scope button](Contexts-and-Chat#session-controls-chips), ask for the pages the same way. Pages picked by number are sent whole.

## Story guides from BookOrbit

> **Paused, and off by default.** [BookOrbit](https://github.com/bookorbit/bookorbit), a popular self-hosted library app, makes **story guides**: the people of a book described chapter by chapter, with chapter summaries, which it could save as a `.storyguide` file to share. This started as work toward one shared format for X-Ray guides, beginning with reading BookOrbit's. In December 2026 BookOrbit removed the sharing of guide files, so the work here is paused until that changes. Guide files you already have can still be imported: turn on **Settings → Advanced → Import Story Guides (BookOrbit)**.

KOAssistant imports a guide file and shows it as the book's X-Ray. No AI provider is asked for it and it costs nothing.

**Importing one:**

1. Turn on **Settings → Advanced → Import Story Guides (BookOrbit)**.
2. Put the `.storyguide` file on your device (beside the book is handy: the file picker starts there).
3. Open the book, tap **X-Ray**, then **Import a story guide…**. The row is there for an open book that has no X-Ray of its own (main or section).
4. In KOReader's file picker, **long-press** the file and confirm.
5. KOAssistant checks the guide against your copy (a few seconds; tap the message to cancel) and says whose guide it is, what it holds and how it fits. **Show story guide** keeps it with the book and opens it.

**How it fits your copy.** A guide is made from one edition's text and is placed in yours by passages both hold, so another edition of the same text still fits ("It fits your copy", or "most of your copy" where parts differ and a line may show a little early or late). A different text (another translation) or a book with fixed pages (a PDF) cannot be lined up: there you choose between **Follow my position roughly** (by how far you are in the book, one chapter behind) and **Show everything**.

**Reading with it.** The X-Ray page is titled **Story guide (N of M chapters)**. What the guide says about a chapter appears once you have finished that chapter: on the page that opens the next one, a few seconds after you turn to it, never a page before. Until the first chapter's end there is nothing to show. The page, Look up in X-Ray, search, Mentions and the [underlines and cards](#underlined-names-and-cards-while-you-read) work as they do for an X-Ray; someone the guide first describes in the chapter you are reading is underlined as a [name from later pages](#names-from-later-pages).

- **Spoiler protection decides.** With [spoiler protection](Spoiler-Protection) on for the book (the default) the guide follows your reading. With it off (or the book marked Finished, or its Type one that has nothing to spoil) the whole guide is shown at once: the import says so and its button reads **Show the whole guide**, the page is titled **Story guide (everything)**, and **Spoiler protection: … ▾** in the guide's menu changes it on the spot.
- **After a jump** (the table of contents, a position synced from another device) the guide waits, as an X-Ray does: once you have turned five pages in a row at the new place it follows you there, and one line says so. To have it there at once, the X-Ray button offers **Show it up to my position (through …)**.
- **It only moves forward by itself.** Paging back keeps what you have read; **Show it only up to my position** takes it back.

**The guide's menu** (the X-Ray button, and ☰ on the guide's page): **Open story guide**, **Show it up to my position**, **Spoiler protection: … ▾**, **About this story guide** (whose it is, the file it came from, how it fits) and **Remove story guide…** (asks first; nothing you made is deleted, and the file can be imported again). A guide has no update, rebuild, version, merge or entry edit: its pages are made from the file. Which names are underlined ([Managing entries](#managing-entries), Names and matching) is yours to set as for any X-Ray.

**What is taken from a guide:** the people it describes, their relationships, and its chapter summaries (under Story Arc, which opens as a list here: each chapter's summary has a page of its own). The people are listed with those the guide has said most about so far first. Names it only lists, with nothing written about them, are left out, and the import says how many.

**Good to know:**

- A chat about an entry and an AI Wiki page ask your AI provider, as for any X-Ray. Nothing is asked first, since a guide's entry holds none of your book's text, highlights or notes.
- Automatic X-Ray builds nothing for a book that shows a guide, and a guide's entries are not carried into the other books of a [group](#series-and-book-groups).
- The file is kept with the book's own settings and follows the book when you move it. **Delete all** for the book (the Book Hub's ☰) removes the guide with the rest.
- Turning **Import Story Guides (BookOrbit)** off again only takes the import row away: a guide you imported keeps following your reading until you remove it from its menu.
- After a font-size change the guide still follows the text. In a book whose chapters run on without a page break, a chapter's lines can then show up to a page late, never early.

## Series and book groups

Books in a group (a series or a project) share X-Ray knowledge:

- **Entries from other books**: each book keeps a list of entries from the group's other books (in a series, the earlier ones) that have not appeared in it yet, **From earlier books** (**From the group** in a project). A book in several groups gets the entries of [every project it is in](Book-Groups-and-Series#a-book-in-several-groups), beside those of its series. The list fills itself as you group books and build X-Rays, for free, and the Ask value does not stop it, since nothing is sent; a book whose text is set to Never contributes nothing, its names stay out of the requests that list names from other books, and its entries can't be added by hand either. What it had given to an entry before stays on your screen and [goes into no request](Privacy-and-Data#per-book-values). By default these entries are also listed inside the categories, after the book's own ("85 + 900" on a category row); the **Entries from Other Books** setting (Settings → X-Ray, a group, a book, or the browser's ☰ menu) can keep them on their own list only.
- **Link** (free, nothing sent) joins two names that are one thing, such as a short name here and the full name there; **Possibly the same** on that list proposes such pairs.
- **AI merge** (paid, every row says how many requests; experimental for now, see [Book Groups and Series](Book-Groups-and-Series#ai-merge-paid)) has the model combine another book's X-Ray into this one: **AI merge with another book (1 request)…**, **AI merge the series (1 request per book)…** or **AI merge the group into this book (1 request per book)…**. After the confirm, each asks once for the kinds the X-Rays in the run were built from (book text, for one) when they are still on Ask; a book whose text is set to Never is refused with a door to its settings. The section X-Ray merge and the duplicate review's AI merge ask the same way.
- Lookups, search, cards and underlines reach across the group: a name this book does not know yet is answered from the other X-Rays, labeled **From *Title***.
- **One X-Ray for all the books**: the Group Hub's row **Series X-Ray…** (**Project X-Ray…** in a project) lists everybody and everything of the books so far, with what each book says of them. It is put together from the books' own X-Rays, and free ([The X-Ray of the whole group](Book-Groups-and-Series#the-x-ray-of-the-whole-group)).
- **The series reveal**: in a series, later books stay out of reach until the ones before them are read (marked Finished, or read to the last page) or have their own spoiler protection off. When one is held back, a confirmation opens it by name, one book at a time.

These rows live in **Link and merge…** (the X-Ray popup and the browser's ☰ menu), with **→ Group** to switch between the books' X-Rays. [Book Groups and Series](Book-Groups-and-Series) has the full story.

## Hidden flows and tables of contents

**Hidden flows.** When KOReader's hidden flows are active (hiding endnotes, translator introductions, or the other books of a collected works), KOAssistant adapts:

- Text extraction skips hidden content: only visible pages are sent to the AI.
- Reading progress counts visible pages only (page 42 of 70 visible pages is 60%, not 42%).
- Mentions and Mentions by Chapter leave out the chapters of hidden flows.
- Checkpoints, and a section you pick as the end, count visible pages, as your position does.
- The X-Ray browser tells you when your position is inside a hidden part ("Your position is outside the active hidden flow").

This works for EPUB and PDF. The hidden content is simply invisible to KOAssistant. Hidden flows are one of the best ways to save tokens and improve results: hide front matter, introductions, appendices, bibliography, indexes and references, and what remains becomes the "whole book" for every action (X-Ray, summaries, analysis). For collected works or anthologies, hide everything but one volume: a complete X-Ray then treats the visible text as the entire document. Hidden flows and [section X-Rays](#section-x-rays) work together: hidden flows trim away what you never want analyzed, section X-Rays focus on chapters within what remains. KOReader's documentation explains how to set up hidden flows.

**Custom tables of contents.** Mentions and Mentions by Chapter use KOReader's active table of contents, including a custom one you made, and section X-Rays are picked from it. In a book with no table of contents the first two fall back to page-range chunks of 20 pages (a twentieth of the book, when that is longer), and a section is [picked by its pages](#picking-a-part-by-its-pages). For better results, in an EPUB as in a PDF, make a custom table of contents with KOReader's **Custom table of contents** (in the settings of its navigation menu): you add chapters in the Page browser by long-pressing a thumbnail, or by selecting text on a page to use as the chapter title.

**The chapter an event is in.** The text an X-Ray is made from says now and then which chapter it is in, in the words of that table of contents: a line like "[Part One, Chapter 3, continued]" about every two printed pages while a chapter goes on. A smaller model loses count without it, and an event of the Story Arc ends up in the chapter before or after its own. A book with no table of contents has no such lines, which is one more reason to make one.

## Costs and model choice

- **Output size.** An X-Ray is large structured output (often 10K to 30K+ tokens), and the action asks for up to 64K output tokens to avoid truncation. It is a demanding task: weaker models struggle to follow the format, and when they manage it, the content is weaker. Models with low output caps (some Groq models stop at 8K) give shorter, possibly cut-off X-Rays. Use larger models with higher output limits for the best results.
- **A model for X-Ray only.** In Settings → Actions & Prompts → Manage Actions, hold **X-Ray** and pick its **Model**. Your global model stays for everything else: for example a fast model as your global default for lookups and chat, and a more capable one for X-Ray. You can also switch your global model for one run and back, or [run it once with another model](#the-build-form). See [Actions and Menus](Actions-and-Menus).
- **Cheaper X-Rays.** In one request the book's own text is nearly all of the bill, so a smaller X-Ray saves little there (a few percent); the model is the lever. In checkpoints the size counts: the Who's who preset cost a half to two thirds of the default in our runs. Also: leaving the timeline out (the default); Current State off (shorter updates); a set type (a smaller request than Auto).
- **Start early.** Updates send only new text, so an X-Ray started at 10% and updated as you read keeps each request small; starting at 80% of a long novel sends the whole 80% at once. A one-request build of a long book is large: the large-extraction warning (over 500K characters) and the truncation warning appear before such a request is sent (see [Artifacts and Caching](Artifacts-and-Caching)).
- **Checkpoints** read the book once in total plus a fixed overhead per checkpoint: about twice the price of one full run, in small requests. Skipped front-matter checkpoints are still requests.
- **Automatic X-Ray** spends without a per-request tap once a book's first build is confirmed.
- **Reasoning is pinned off** for X-Ray (its checkpoints and background updates included), and an action's own setting outranks what you set for all models and for one model. On short, dense works (research papers, academic chapters, technical documents under about 100 pages) more reasoning can noticeably improve the depth and completeness of the entries, and the extra time is worth it. To let your reasoning settings reach X-Ray: in Settings → Actions & Prompts → Manage Actions, hold **X-Ray**, then **Reasoning** → **Your setting**. Then set the stance to Maximum, or raise your model's own reasoning level (Settings → AI Answers → Reasoning, or the Quick Settings Reasoning tile). See [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).

## Limits and storage

- Building and updating need the book open; X-Ray (Simple) also runs from the file browser.
- Complete X-Rays and section X-Rays do not update; every run is fresh.
- A scan without text has no underlines, in any view.
- X-Ray cannot be duplicated in the action manager, since its output needs the X-Ray browser.
- Older X-Rays saved as plain text can still be viewed; the next build replaces them with the current format.
- An X-Ray is stored as structured data with the book's other saved results in its sidecar folder, moves with the book, and is deleted with it; see [Artifacts and Caching](Artifacts-and-Caching). It is rendered as a document for Full View and for the `{xray_cache_section}` placeholder, which custom actions can use; whether a custom action may read it depends on how the X-Ray was built (see [Template Variables](Template-Variables)).

## Related

- [Book Groups and Series](Book-Groups-and-Series): entries from other books, Link and AI merge across a series or project.
- [Spoiler Protection](Spoiler-Protection): how protection decides which checkpoint you see and what an imported story guide shows, and what the AI is told.
- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): every per-book X-Ray row, and the Book Hub.
- [Artifacts and Caching](Artifacts-and-Caching): View Artifacts, the other saved results, context windows and costs.
- [Types of Text](Types-of-Text): what the text is, and the X-Ray for papers.
- [Reading Analysis Actions](Reading-Analysis-Actions): Recap and the other actions that read the book.
