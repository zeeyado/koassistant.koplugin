# Book Settings and Book Hub

Book Settings is the per-book screen: every value set there applies to that book only, sticks to it (stored in KOAssistant's own file inside the book's `.sdr` folder, so it comes back every time you open the book), and overrides the global default. [Folder Settings](#folder-settings) sets the same things for every book in a folder. The Book Hub is the one page per book that gathers its artifacts, chats, notebook, group and settings.

## Opening Book Settings

A book must be in scope, so from the reader or the file browser:

| Entry point | Where |
|---|---|
| **Quick Actions** | the **Book Settings** tile, while you read; it can stand on Quick Settings too, or be taken off ([Arranging a panel](Setup-Gestures-and-Panels#arranging-a-panel)) |
| **File browser** | long-press a book → **Book Settings (KOA)** |
| **The Chat/Action window** | the gear menu → **Book Settings** (book and highlight chats) |
| **The Book Hub** | the **Book Settings** row, with its "N customized" count |

Several per-book values are also reachable from the Chat/Action window's chips. Long-press **Domain** for the domain, the Type and the Background, **Web** for web search (with its search depth), **Text** for Text Search (with its search depth and the read-whole size), **Quick** for the Quick Answer default (with what it turns off), **Spoiler** for spoiler protection, **Scope** for the text that goes with every request (in a highlight chat it reads **Ctx** and has the context around a highlight as well); each window has **For this book** and **Global**. Book Settings is the full screen; the chips' windows are the quick way to one setting, and both write the same values ([Contexts and Chat](Contexts-and-Chat)).

## What you can set per book

Each row shows its current value: most read "Follow global (X)" when the book has not set them, "Follow group X (value)" when the book follows one of its [groups](Book-Groups-and-Series) for that setting, and "Follow folder X (value)" when the [folder](#folder-settings) it lies in sets it. Most open a small picker in which **Follow global** is a choice, and so is following a group or a folder that sets the value; many of these pickers also have a **Global** tab beside **For this book**, and Book Settings opens them on the book's tab (the Global tab changes the global default instead). The screen leads with a few headline rows (Type, Domain, Background, Spoiler protection, Group, Folder, Image style, Image layout) and continues with six sub-screens, each with a badge counting its customized settings (the quiz overrides count as one): **X-Ray**, **Chat behavior**, **Privacy & Data**, **Identity**, **Quiz settings**, **Language**.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/book-settings-main.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/book-settings-main.png" width="300" alt="Book Settings of a book on its own: two values set for it, the rest following global"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/book_settings.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/book_settings.png" width="300" alt="Book Settings of a book in a group: spoiler protection following the group"></a><br>
<sub>KOAssistant 0.26.0</sub>

### Headline rows

| Setting | Choices | Notes |
|---|---|---|
| **Type** | Follow global / Automatic / Book / Fiction / Nonfiction / Academic book / Textbook / Paper / Article / Manual / Custom… (your own word) | what the text is: the AI is told that word, and a new X-Ray, the treatment as research and spoiler protection go by it ([Types of Text](Types-of-Text)). **Automatic (Paper)** is what the file itself [says it is](Types-of-Text#what-automatic-goes-by) |
| **Domain** | Follow global / None / a domain | the field the AI answers from: your domains, in the same list as behind the Domain chip of a chat ([Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains#domains)) |
| **Background** | free text; the editor says only the first 2,000 characters are sent (a longer note is kept whole, the rest just does not go out) | a standing note about this book, sent with behavior and domain in its requests ("I'm reading this critically; flag questionable claims"), so it reaches actions, gestures and chats on its own; actions that leave the domain out, such as Translate and the dictionary actions, leave it out too (Reviews is the one built-in that keeps it). There is no privacy switch: writing it is the consent ([Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains#the-per-book-background)) |
| **Spoiler protection** | Follow global / On / Off | [Spoiler Protection](Spoiler-Protection); a Type with nothing in it to spoil (a paper, a manual) stands it down, and so does a book marked Finished, unless this row is **On** for the book itself; the row says so |
| **Group** | tap: the Group Hub; hold: the memberships popup | the book's group membership ("None" when it is in no group): tap opens its Group Hub (a chooser when it is in several, the memberships popup when it is in none), hold opens the memberships popup, where the book joins a group or starts one |
| **Folder** | tap: the folder's settings | the folder the book lies in, with the number of settings it holds ("Papers (3 set)"). They count for every book in the folder ([Folder Settings](#folder-settings)). When a folder above it holds settings too, a tap asks which one |
| **Image style** | Follow global / a style of the list / Custom… (your own words) | how this book's pictures look, in place of **Settings → Images → Style**; the picture popup's **Style** button opens the same list ([Image Generation](Image-Generation#a-books-own-style-and-layout)) |
| **Image layout** | Follow global / One scene / Storyboard / Map or diagram | what kind of picture this book's pictures are, in place of **Settings → Images → Layout**; it goes with any style, and the picture popup's **Layout** button opens the same list ([Image Generation](Image-Generation#a-books-own-style-and-layout)) |
| **Read pages as images** | Follow global / Off / Pages without text / Every page | only for PDF, DjVu and comics: a long-press on the page picks from its image, for a scan or a book whose text comes out as the wrong letters ([Select from Page Image](Select-from-Page-Image#a-long-press-on-the-page)) |

### Chat behavior

| Setting | Choices | Notes |
|---|---|---|
| **Text search** | Follow global / On / Off | whether the AI can search this book's text ([Text Search](Reasoning-Web-Search-and-Text-Search#text-search)); a chat follows it until you tap its Text chip |
| **Text search depth** | Follow global / Light / Standard / Thorough | how much the AI may look up in this book for one question |
| **Read short texts whole** | Follow global / Off / Small / Medium / Large | how long this book's readable text may be and still go to the AI in one piece instead of being searched (16,000 / 64,000 / 128,000 characters) |
| **Web search** | Follow global / On / Off | the per-book web search default, under the chat's Web chip; an action tapped straight from a menu follows it too |
| **Web search depth** | Follow global / Light / Standard / Thorough | how much web searching the AI may do for one question about this book |
| **Quick answer default** | Follow global / On / Off | whether the Quick chip starts on for a new chat on this book, and whether actions that take the Quick preset (such as Explain) run quick when started directly; the chip wins once tapped |
| **Highlight context** | Follow global / None / Sentence / Paragraph(s) / Characters | how much surrounding text goes with highlight chats and actions on this book |
| **Dictionary context** | Follow global / None / Sentence / Paragraph(s) / Characters | the same for dictionary lookups on this book |
| **Send with every request** | Follow global / Nothing / Current chapter / Up to current position / Full document | the part of this book's text that goes along by itself with each chat you start about it and each action on selected text ([Contexts and Chat](Contexts-and-Chat#send-with-every-request)) |
| **Source for each action** | a list of the actions on selected text that have the scope and source popup (Explain in Context, Analyze in Context, Thematic Connection, and any you gave it), each with Follow global / Ask every time / Search the text / Send the text / Use the summary / AI knowledge only | what a tap on the action takes of this book's text; anything but Ask every time runs at once, with no popup ([Contexts and Chat](Contexts-and-Chat#always-run-like-this)). Thematic Connection has no search |

### X-Ray

**X-Ray** opens the [X-Ray Settings window](Using-X-Ray#the-x-ray-settings-window): what this book's X-Ray does now, then the four pages of Settings → X-Ray. What a book can have of its own there:

| Setting | Choices | Notes |
|---|---|---|
| **X-Ray Shows** | The newest version / Up to my position | whether the X-Ray may show a checkpoint ahead of your position while spoiler protection is off; picking Up to my position also brings an X-Ray that is ahead back to where you are. Switching to an earlier version by hand makes it follow your position too, until you build a new version or switch to the newest one. While spoiler protection is on, the row reads **Up to my position (protected)** and your pick is kept for when it is off |
| **Spoiler Protection** | Follow global / On / Off | the same setting as the headline row |
| **Automatic X-Ray** | Follow global / On / Off | one switch for background upkeep of this book's X-Ray. On covers the first build too, whatever the global setting, and confirms how many background requests it needs before starting; Off always wins |

Under **New X-Rays…**:

| Setting | Choices | Notes |
|---|---|---|
| **Preset** | Follow global / Who's who / Characters only / Characters and story / Reference / Everything / Light companion / Deep study | sets the categories, Current State and the depth in one tap; reads Custom when they match no preset |
| **Categories** | Follow global / a checkbox for each category (one stays checked), and the **Current State** checkbox | the categories (People & characters, Places, Themes & ideas, Terms & vocabulary, Timeline & development) and the Current State section for this book's future X-Rays and section X-Rays; the row lists what is ticked |
| **Depth** | Follow global / Light / Standard / Deep | how much each entry says in an X-Ray you build or rebuild from then on, and in section X-Rays; checkpoints and updates keep the depth the X-Ray started with |
| **Type** | the text's **Type**, as in the headline row | what an X-Ray you build or rebuild from then on holds, with the Type that says so ("Nonfiction (Type: Article)"); Automatic lets the AI decide between fiction and nonfiction; updates keep the kind the X-Ray has; a pick that asks for another kind than the open book's X-Ray offers to build it again ([Using X-Ray](Using-X-Ray#type)) |
| **Instructions** | free text; only the first 2,000 characters are sent | what this book's X-Ray should do your way: names, spelling, who gets an entry. Read at every build and every update, so a change counts from the next one ([Using X-Ray](Using-X-Ray#your-own-instructions)) |

Under **Building & Updates…**:

| Setting | Choices | Notes |
|---|---|---|
| **Checkpoint Spacing** | Recommended / every 2.5% to 50% | how far apart the background checkpoints land |
| **Build Up To** | Whole book / To the end of a section… (open book; **Up to a page…** in one without a table of contents) | how far the automatic build goes |

Under **Underlined Names & Cards…**:

| Setting | Choices | Notes |
|---|---|---|
| **Underline Names**, **Names to Underline**, **Tap Underlined Names to Open**, **Open X-Ray Entry on Text Selection**, **Names from Later Pages**, **Open Entries As**, **Card Shows** | Follow global / the choices for all books | seven rows: whether names are underlined and how often, which names, whether a tap opens them, whether selecting a name opens its entry, names from later pages and what their card shows first, how an entry opens (Footnote panel, Floating popup, The entry's page), and how much of an entry a card shows |

Under **Lists & Entry Pages…**:

| Setting | Choices | Notes |
|---|---|---|
| **Entries from Other Books** | Follow global / In the lists too / Separate list only | where the entries carried from a group's other books are listed in this book's X-Ray browser; a display choice, nothing is sent |

Everything these rows control is explained on [Using X-Ray](Using-X-Ray).

### Privacy & Data

The book's Privacy & Data screen has the same two tabs as the book's other pickers. **For this book** lists five values of this book's own, **Book text**, **Highlights**, **Notes**, **Notebook** and **Text around what you tap**, then **Book information**, **Sync between devices** (once this device syncs: [Choosing what syncs](Sync-Between-Devices#choosing-what-syncs)) and a "How this works…" row; each of the five reads **Follow global (Ask)** (the value for all books), **Follow group …**, **Follow folder …**, **Allow** or **Never**. **Global** lists the eight kinds and Book information with their values for all books, and has **What to Sync…** in place of the book's row. A row opens that setting's own picker on the same tab: **For this book** offers Follow global, a Follow group row when one of the book's groups sets the value, a Follow folder row when its folder does, Allow and Never; **Global** offers Ask, Allow or Never for all books (Reading position offers On or Off). The same screen opens from the Quick Settings panel's **Privacy & Data** tile, from the question's **More…** and from a refusal's "Change for this book…". The question an action asks writes these rows too ("Allow for this book", "Not for this book"). A book's Never always wins, even over trusted providers; a book's Allow lifts only the global gate, and actions still need their own data access. The rules are on [Privacy and Data](Privacy-and-Data#per-book-values).

**Book information** decides what the AI is told about this book with every request: **None** sends nothing that names it (no "Title: …" line, and an action's own prompt says "this text" where it would name the title and leaves out the author and any DOI; actions that answer only from what the AI knows about the book say they cannot work without the title); **Title only**; **Title & author** (the default: Title: "…" by its author); **Title, author & position** adds the reading progress, the current chapter and the page, which needs Reading position (**Settings → Privacy & Data → Reading position**). A chat about a closed book includes its saved reading progress, not the chapter or page. Its picker has the same two tabs with these four levels on both; for all books it is **Settings → Privacy & Data → Book information**.

### Identity

| Setting | Choices | Notes |
|---|---|---|
| **AI title** | Use the book's real metadata / Custom… / Send empty | what the AI is told the book is called |
| **AI author** | Use the book's real metadata / Custom… / Send empty | what the AI is told the author is |

These change only what KOAssistant sends to the AI and shows in its own chat header; KOReader's library metadata is never touched. The override reaches every action, X-Ray and the other artifacts included, through `{title}` and `{author}`. **Custom…** fixes wrong metadata, gives a working title, or uses a name the AI will recognize for a badly tagged file; **Send empty** sends nothing for that field (an anonymous author, a junk title suppressed).

### Quiz settings

Overrides for the chapter-end quiz and the Quiz action on this book, each Follow global by default:

- **Chapter-end quiz:** Follow global, or **Off: never quiz this book**. It can silence the chapter-end prompt for one book but cannot turn it on while the global Quiz on Chapter End is off; the offer's **Not for this book** button sets the same.
- **Question count**, **Difficulty**, **Multiple choice**, **Short answer**, **Discussion:** the same options as the global rows.
- **Chapter level:** which table-of-contents level counts as a chapter for this book's chapter-end quiz: Auto-detect, Top level (Level 1), Level 2, Level 3 or All TOC headings.
- **Min chapter length:** skip the chapter-end prompt for chapters shorter than N pages: No minimum, Follow global, or a page count.
- **Min reading time:** the same for the minutes spent in the chapter.

The global rows and the quiz itself: [Reading Analysis Actions](Reading-Analysis-Actions#chapter-quiz).

### Language

Five overrides, each Follow global by default: the **AI response language** for every action on this book, the **Translation language**, **Translate with** (the AI model or Google Translate, for this book), the **Dictionary language**, and the **Book text language** told to the AI when it searches the text. They are explained on [Languages](Languages).

## Resolution and reset

The order is: an action's own override where it declares one, then a chip you set in the current chat, then the book's own value, then that of a group it follows, then its [folder's](#folder-settings), then the global setting. Privacy values are the exception: a book's Never beats everything, including an allowance given for one run. Follow global means no per-book override; in a folder that sets the value it is a choice of the book's own, which passes the folder by. Because per-book values are sticky and silent, the screen shows them: its title reads "Book Settings (N customized)" when the book has overrides, and a **Reset book settings** button (shown then, with a confirm) clears every per-book override at once, group follows included (what the book's folder sets then counts for it), which is the fix when a global change "isn't taking effect" for one book that was customized long ago. A book follows a group for a setting only once the group's value is written into it: by the **Apply** confirm when the value is set at the group, by the ask when the book joins the group, or by a **Follow group** row in a picker. It then reads the group's value live until it picks its own ([Book Groups and Series](Book-Groups-and-Series#group-settings)).

## Folder Settings

What you set for a folder counts for every book in it and in its subfolders: the books that are there, the ones you have never opened, and the ones you add later. So a folder of papers can say that everything in it is a [paper](Types-of-Text), a folder of French novels can be answered in French, and a folder of private documents can have its text on Never. Nothing is written beside the books.

**Where to open them:**

- **In KOReader's file browser:** long-press a folder → **Folder Settings (KOA)**. Once the folder holds some, the button counts them: **Folder Settings (3) (KOA)**. (The "(KOA)" says that a button there is KOAssistant's: [Actions and Menus](Actions-and-Menus#file-browser). **Settings → Menus & Buttons → File Browser → Show buttons for folders** hides KOAssistant's buttons on a folder.)
- **Settings → Reading & Library → Folder Settings:** every folder that holds settings, and **Choose a folder…** for one that holds none yet.
- **From a book:** the **Folder** row of its Book Settings.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/folder-long-press.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/folder-long-press.png" width="300" alt="A folder held in KOReader's file browser: Folder Settings (3) (KOA) and New group from folder… (KOA)"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/folder-settings.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/folder-settings.png" width="300" alt="The settings of a folder of papers: Type Paper, a Background, one language set"></a><br>
<sub>KOAssistant 0.27.0</sub>

**What a folder can set:** what a group can ([Group settings](Book-Groups-and-Series#group-settings)): the Type, the domain, a Background, spoiler protection, the image style and layout, the text that goes with every request, the source for each action, **Read pages as images** for a folder of scans, the X-Ray settings, the five privacy values, whether its books [sync](Sync-Between-Devices#choosing-what-syncs) and the languages. Each row opens the picker Book Settings uses, with **For this folder** in place of **For this book**. **Clear all folder settings…** takes them all away again.

**What counts for a book:** its own value, then that of a group it follows, then its folder's, then the global setting. When folders lie inside one another, the nearest one that sets a thing decides. Book Settings says where a value comes from: "Spoiler protection: Follow folder Papers (Off)". To leave one book out, give it another value there, or pick **Follow global**. A subfolder can do the same.

**Automatic X-Ray: On** for a folder builds nothing by itself in a book that has no X-Ray: when you read in it, KOAssistant asks first, with the number of requests, as it does in every book.

**A folder or a group?** A folder is the quick way to say how the books in it are treated. A [group](Book-Groups-and-Series) is for books that belong together wherever they lie: it has a page of its own and an order, and its X-Rays share what they know. A book can have both, and a group can [keep in sync](Book-Groups-and-Series#keeping-a-group-in-sync) with a folder.

**When a folder gets another name or place.** Renamed or moved in KOReader, it takes its settings along. Renamed or moved on a computer, KOAssistant does not find it any more, and its settings count for no book. It tells you so once, when you next open a book: **Choose where it is…** gives them to the folder you pick, **Remove its settings** takes them away, **Not now** leaves them in the list in Settings as "not there now", where the same choices are. While a memory card is out, nothing is asked.

A folder's settings stay on this device: the same folder on another one does not have them. A [backup](Backups-and-Updates#backup-and-restore) holds them, and brings them to another device where the folder is there too.

## The Book Hub

One full-screen page per book with everything KOAssistant knows about it:

- every artifact with its coverage and age ("65%, today"), X-Ray first (an open book without one gets a row that builds it; the earlier versions of an X-Ray are under its **All versions** row, and a book whose X-Ray was deleted with its versions kept shows an **Archived X-Ray Versions** row instead, so a closed book can get one back); tap a row to view it. **Quiz** also holds the section quizzes: with the book open it opens its popup (View Quiz, the section quizzes, New Quiz…), with the book closed a choice of the quiz and the section quizzes (a book with section quizzes but no whole-book quiz lists them as **View Section Quizzes**);
- **Book Chat/Action**, **Chat History** with its count, **Notebook** (tap to view, hold to edit), **Search in book** (open book; hands off to KOReader's full-text search), **Group** (tap opens the Group Hub, hold the memberships popup, "Add to group…" when ungrouped), **Type** (what the text is, "Type: Automatic (Paper)"; tap to [change it](Types-of-Text)), **Book Settings** ("N customized") and **Open Book** (closed-book views); a book in a group also gets a bottom-left up-arrow to its Group Hub;
- rows refresh in place as you generate things;
- the title-bar ☰ menu: **Refresh index**, **Export all artifacts…** (as Markdown files, to a folder you pick), **Export saved answers for Anki** (the book's saved translations and definitions as a file Anki imports, see [Export saved answers for Anki](Conversations-Notebooks-and-Export#export-saved-answers-for-anki)), **Browse all books…** (the cross-book artifact browser), **Delete all artifacts…** (with a confirmation naming what it covers) and **Quick Settings** (the [panel](Setup-Gestures-and-Panels#quick-settings), over the page).

Open it from a file-browser long-press ("Book Hub (KOA)", switchable under **Settings → Menus & Buttons → File Browser → File Browser Buttons**), the KOAssistant menu (open book), the Quick Actions panel, a gesture ("KOAssistant: Book Hub"), the "Book Hub…" row on every View Artifacts surface, a book's row in its Group Hub, or the up-arrow at the top level of the book's X-Ray browser. A chat started from a closed book's hub while another book is open belongs to the closed book: its title, settings, saved position and chat storage are that book's ([Contexts and Chat](Contexts-and-Chat)).

## Related

- [Book Groups and Series](Book-Groups-and-Series): group settings, which a book can follow.
- [Settings Reference](Settings-Reference): the global rows these override.
- [Using X-Ray](Using-X-Ray): the X-Ray sub-screen's rows explained.
- [Privacy and Data](Privacy-and-Data): the per-book privacy values and the question that writes them.
- [Artifacts and Caching](Artifacts-and-Caching): the artifacts the hub lists.
