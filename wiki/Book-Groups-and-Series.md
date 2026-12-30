# Book Groups and Series

A group is a named list of books: a series, a project on one subject, or just a list. You add the books yourself, or let the group [keep in sync](#keeping-a-group-in-sync) with folders, KOReader collections, and series, authors or keywords that your books name. The X-Rays of a series or a project share what they know, on their own and for free, and you can link names by hand. An AI merge, for one request per book, is there too; it is [experimental for now](#ai-merge-paid). In a series, reading order is spoiler order: a later book stays out of reach until the books before it are read.

## Group kinds

The kind decides what passes between the books' X-Rays.

| Kind | Order | Between the X-Rays | Later books |
|---|---|---|---|
| **Series** | Reading order, one continued story | What the earlier books' X-Rays know is carried into the later books on its own | Stay out of reach until the books before them are read |
| **Project** | None: books on one subject | What each book's X-Ray knows is carried into every other book on its own | Nothing is held back, except the later books of a series you are reading |
| **Plain** | None: just a list | Nothing is carried; an AI merge between any two X-Rays is still available | Nothing is shared |

Whatever the kind, the books share a hub, a group chat and group settings. A series and a project also have [one X-Ray for all their books](#the-x-ray-of-the-whole-group), put together from the books' own.

Only a Series is ordered, and its order decides what may feed what: earlier books feed later ones. Switching a series to Project or Plain turns the order off, and everything that depends on it stands down: carrying from earlier books, the series AI merge and the "book N of M" labels.

A new group asks **What kind of group?** right after you name it; a tap outside keeps Series (Plain for the books of an author or a keyword). A group made from a series is a Series without the question. To change the kind later, use **Kind: …** (the row names the current kind) in the Group Hub's ☰ menu, or in the popup you get by holding the group in the Groups list. That popup describes the current kind, and a tap on another kind switches at once.

## How a group's X-Rays share what they know

| Way | What it does | Cost |
|---|---|---|
| **Entries from other books** | What the group's other books know waits on a list of its own in this book's X-Ray, and joins the X-Ray on its own when the book introduces it. An entry this book already has gets the other book's description attached. | Free and automatic; nothing is sent |
| **Link** | You say two names are one thing: an entry from another book and one of this book, two entries from other books, or entries in two books' own X-Rays. | Free; nothing is sent |
| **AI merge** | The model reads two X-Rays, links names that differ between the books, and writes what the other book adds to the entries they share. Experimental for now. | One request per book; the X-Rays are sent, never the books |
| **Merge duplicates** | Two entries of one X-Ray become one (**Find duplicates…**, see [Using X-Ray](Using-X-Ray)). | Free; its AI merge option, a combined description, sends a request |

Each is described below: [Entries from other books](#entries-from-other-books), [Link](#link-joining-two-names-free), [AI merge](#ai-merge-paid).

### A book in several groups

A book can be in as many groups as you like. What it gets from them:

- **From projects: from every one.** The X-Rays of the other books of every project it is in answer in it, and its own answers in all of them. A series beside them changes nothing: a volume of a series that is also in a project with a companion book has the earlier volumes' entries and the companion's.
- **From series: from one.** Two series can put the same books in two orders, by date of print and by the story for example. So what is carried into a book, and which of two books is the later one, goes by the series that stands higher in the Groups list. The other one's hub says so in a row, **X-Rays go by the order of "*name*"…**. Tap it to see how many books that is about; **Go by this order instead** puts this series above the other, and what the books take from each other follows.
- **From plain groups: nothing**, wherever they stand.

A later book of a series you are reading waits in a project as well. While you read the first volume, a project that also holds the third shows nothing of the third's X-Ray, and nothing it gave to the project's other books, until the volumes before it are read or you open it yourself ([The series reveal](#the-series-reveal)). In a book that is in the project but not in the series, such as that companion, nothing waits.

What a book has already carried stays for as long as any of its groups would give it.

## Creating a group

Open the Groups list from Settings → Groups, or from **Browse…** on the Quick Settings panel. Its create rows sit at the bottom of the list and in its ☰ menu:

- **New group…**: name it, then pick its kind.
- **New group with this book…** (with a book open): the book's title is prefilled.
- **New group from folder…**: every book in the folder joins, in natural filename order (volume 2 before volume 10), and the folder's name is prefilled. The window says how many books will be added, and has two ticks, both on to start with: **Subfolders too** (when it has books in subfolders; the number goes by it) and **Keep in sync with this folder** ([below](#keeping-a-group-in-sync)).
- **New group from collection…** (when you have KOReader collections): every book of the collection joins, in the collection's own order, and its name is prefilled. The tick **Keep in sync with this collection** starts on.
- **New group from series, author or keyword…**: every book that names it joins (below).
- **New group from series "*name*"…** (when the open book names a series that has no group yet): the same for this one series. **Find its books** looks for the other volumes.

**From a series, an author or a keyword.** This goes by your books' own metadata: what KOReader's **Book information** shows of a book, with what you corrected there. What a book lacks or has wrong you can type in on that page: hold the line, then **Set custom**.

1. Tap **Series…**, **Authors…** or **Keywords…**. A list shows every one your books name, with the number of its books. Those that only one book names stand at its end, under **In one book each**.
2. Tap one, and save the name of the group. The tick **Keep in sync with this series: new volumes join by themselves** (or "this author", "this keyword") starts on ([below](#keeping-a-group-in-sync)).
3. The volumes of a series stand in the order of their numbers. For an author or a keyword you are asked what kind of group it is.

**Look in: …** in the same window says where the books are looked for. It starts with your home folder and the folders in it; **Another folder…** and **A collection…** change that.

The first time, KOAssistant reads the metadata of every book there. With many books that takes a while: a message counts them, and a tap stops it. The list then has what was read by then, and its first row, **N book(s) are not read yet. Tap to go on.**, reads the rest. What was read once is kept: the next list comes quickly, and later only new and changed files are read. Nothing is sent.

**From a folder.** Long-press a folder in KOReader's file browser: **New group from folder… (KOA)** makes a group of its books, as the row above does. Once a group keeps in sync with that folder, the button is **Group Hub (KOA)** and opens it. The button above it, **Folder Settings (KOA)**, sets things for every book in the folder without a group ([Folder Settings](Book-Settings-and-Book-Hub#folder-settings)). To hide both, turn off **Settings → Menus & Buttons → File Browser → Show buttons for folders**.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/series-start.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/series-start.gif" width="360" alt="A folder is long-pressed in KOReader's file browser, then New group from folder…, its name and Series; the Group Hub shows the folder's three volumes in order"></a><br>
<sub>A series made from a folder. KOAssistant 0.27.0</sub>

**From a book.** The **Group** row of Book Settings and of the [Book Hub](Book-Settings-and-Book-Hub) opens the book's memberships popup when you hold it, or when you tap it while the book is in no group (the Book Hub's row then reads **Add to group…**). The popup lists each group the book is in (**In *group* (book 2 of 5)** for a series, **In *group* (3 books)** otherwise; tap one for its hub), an **Add to *group*** row for every other group, **New group with this book…** and, when the book names a series that has no group yet, **New group from series "*name*"…**.

## Adding books and their order

The Group Hub's add rows sit last (and again in its ☰ menu), one per source:

- **Add from history…**: your reading history; tick several books and confirm.
- **Add from files (a book or a folder)…**: tap a book to add just that book, or long-press a folder for all its books, in filename order. The tick **Subfolders too** says whether those in its subfolders count.
- **Add from a collection…** (when you have KOReader collections): its books, in the collection's order.
- **Add from series, author or keyword…**: the books that name it, picked from the same lists as for [a new group](#creating-a-group). The volumes of a series go to the places their numbers give them.

A folder, a collection, a series, an author or a keyword asks before anything is added. The question says how many of its books are not in the group yet, and has **Add all (N)**, **Choose which…** (those books, all ticked, so you can drop a few) and **Cancel**. They are read this once; tick **Keep in sync** in the question, and the books that come later join by themselves (next section).

Each picker stays on its own source; its menu filters, searches and confirms. Other books join at the end, so an order you set by hand survives. When the group sets values, the books you add are asked once whether to take them (see [Group settings](#group-settings)).

To reorder, hold a book on the hub: **↑** and **↓** move it one place and the dialog stays open for the next press, and **Move to position…** jumps straight to a slot. The same dialog has **Open this book** and **Remove from group**. In a series the order is the reading order, so it decides which books count as earlier.

## Keeping a group in sync

A group can follow folders, KOReader collections, and series, authors or keywords that your books name, as many of them as you like: a book that comes later joins the group by itself. It stands at the end of the list; a volume of a series you follow stands at the place its number gives it. For a folder or a collection only file names are read and no book is opened. For a series, an author or a keyword the metadata of new files is read. Nothing is sent.

**Turning it on**

- **When you make the group** from a folder, a collection, a series, an author or a keyword: leave the tick **Keep in sync with this folder: new books join by themselves** (or "this collection" and so on) on.
- **When you add the books** of a folder, a collection, a series, an author or a keyword to a group: the question has the same tick. It starts off, unless the group is still empty. With **Choose which…**, the books you leave out now stay out.
- **For any group**: **Keep in sync…** in the Group Hub's ☰ menu, or in the popup you get by holding the group in the Groups list. Pick a folder, a collection, or a series, an author or a keyword; the same question comes up, with the tick on.

You can mix them: a folder and an author in sync, some books of a collection added once, a few more by hand.

**When new books join.** When you open the Group Hub or the Groups list, and when you open the new book itself, its Book Hub or its Book Settings. A short notice says so ("3 new books joined the group …"). The Groups list counts them ("Series · 4 books · 2 new"), and the Group Hub marks them "new" the first time you open it afterwards. In a series that follows a folder or a collection alone, look at the order then: a new book stands last, wherever it belongs, until you move it. If the group follows the series by its name as well, its volumes go to their places.

**Which books came by themselves.** In a group that has both, books of what it follows and books you added from somewhere else, the Group Hub shows two small round arrows at the end of the first ones' rows, and a grey line above the books says what they mean.

**What stays, what stays out.** No book leaves a group by itself. One that is deleted, moved to another folder or taken off the collection stays, marked "(missing)", "not in the folder" or "not in the collection", until you take it out. So does one whose metadata you corrected: it is marked "not in the series", "not by this author" or "not with this keyword". A group that follows several things marks a book that none of them has any more "no longer in sync". A book you take out of the group yourself stays out, whichever of them holds it. Books you added from somewhere else are left alone.

**Changing it.** The Group Hub of such a group has the row **In sync with the folder "*name*"…** (or the collection, the series, the author, the keyword). With several it names two and counts the rest: **In sync with: *name*, *name* + 3 more…**. It opens the list of what the group follows:

- A row for each folder, collection, series, author and keyword, with a window of its own behind it: **Subfolders too** (On or Off) for a folder, **Look in: …** for a series, an author or a keyword (the folder or the collection its books are looked for in), and **Stop keeping in sync** (its books stay, and new ones no longer join by themselves).
- **Add a source…**: one more thing to follow.
- **New books take the group's settings**: On or Off, for a group that sets some ([Group settings](#group-settings)).
- **Take out the N book(s) that are gone…**: all of them in one step. What you saved for them stays with them.
- **Bring back the N book(s) you took out**.

**A card that is out, a folder with a new name.** While a folder cannot be read, the row says "not there now" and nothing changes; when it is back, the group goes on where it was. A folder or a collection renamed in KOReader is followed. A folder you renamed or moved on a computer is not: tap the row, then the folder, then **Another folder…** (for a series, an author or a keyword, **Look in: …**), and pick the folder where it is now. KOAssistant sees the same books in it and asks **Was the folder renamed or moved?** With **Yes, the books keep their places** nothing joins twice, and the order and the links between the books' X-Rays stay as they were.

## The Groups list

The Groups list (Settings → Groups) shows every group with "Kind · N books" beside it (and "N new" when books [joined by themselves](#keeping-a-group-in-sync) since you last opened its hub), and an icon per kind (Settings → Menus & Buttons → Emoji & Icons → Emoji Menu Icons, on by default). Tap a group for its hub. Hold it for **↑** and **↓** to move it in the list, **Kind: …**, **Keep in sync…**, **Group settings…**, **Rename…** and **Delete group…**. Deleting a group never touches the books or their artifacts; only the grouping is removed.

The title-bar ☰ menu repeats the create rows and adds **Sort groups…** (**By name** or **By kind, then name**) and **Quick Settings**. A sort reorders the list once; you can still move groups by hand afterwards.

## The Group Hub

A full-screen page per group: the title is the group's name, the subtitle its authors, kind and number of books. Top to bottom:

- **Series X-Ray…** or **Project X-Ray…**: everybody and everything the X-Rays of its books hold, in one list (see [The X-Ray of the whole group](#the-x-ray-of-the-whole-group)). A plain group has no such row.
- **Series Chat/Action…**, **Project Chat/Action…** or **Group Chat/Action…**: the library chat with every book of the group already selected, for questions and comparisons across them (see [Contexts and Chat](Contexts-and-Chat)).
- **Chat History…**: the saved chats about its books and the ones you started from this page, in one list, which can be [searched](Conversations-Notebooks-and-Export#searching-your-chats) and [filtered](Conversations-Notebooks-and-Export#filtering-your-chats).
- **Group Settings…**, with how many values the group sets and how many books do not follow them (see [Group settings](#group-settings)).
- **In sync with the folder "*name*"…** (or the collection, the series, the author, the keyword; **In sync with: …** and their names for several), on a group that [keeps in sync](#keeping-a-group-in-sync).
- **X-Rays go by the order of "*name*"…**, on a series whose books are also in another series that stands higher in the Groups list ([A book in several groups](#a-book-in-several-groups)).
- The books in order. Tap one for its Book Hub; hold it to move, open or remove it. The open book is marked "open", a book whose file is gone "(missing)", one that just joined by itself "new"; two small round arrows stand at the books of what the group keeps in sync with, where it has others too. A book that has an X-Ray says so at the end of its row: "X-Ray", or "X-Ray 40%" when it does not reach the end of the book.
- The add rows.

The ☰ menu has the add rows, **Kind: …**, **Keep in sync…**, **Rename…**, **Delete group…** and **Quick Settings**; the bottom-left up-arrow goes to the Groups list.

Other ways in: the **Group** row of a book's Book Settings or Book Hub (a **Which group?** chooser when the book is in several groups), the **Group Hub** button of the Quick Actions panel (shown only when the open book is in a group), the **→ Group** button in the window of a grouped book's saved artifact (a summary, an analysis and the like), and **Group hub…** in the group's member list (see [Moving between the group's X-Rays](#moving-between-the-groups-x-rays)). A grouped book's Book Hub has a bottom-left up-arrow back to its Group Hub.

## Group settings

A group can hold values for many of the settings a book can, so a series is set up once:

- **Type** ([what its texts are](Types-of-Text)), **Domain**, **Background**, **Spoiler protection**, **Image style** and **Image layout** (one look and one kind of picture for all its books, [Image Generation](Image-Generation#a-books-own-style-and-layout));
- **Send with every request**: the part of a book's text that goes along by itself with each chat about it and each action on selected text ([Contexts and Chat](Contexts-and-Chat#send-with-every-request));
- **Source for each action ▸**: what a tap on Explain in Context, Analyze in Context or Thematic Connection takes of the text ([Contexts and Chat](Contexts-and-Chat#always-run-like-this));
- **Read pages as images**: for scans, a long-press on a page of these books picks from its image ([Select from Page Image](Select-from-Page-Image#a-long-press-on-the-page));
- under **X-Ray ▸**: **Automatic X-Ray**, **Preset**, **Categories** (with Current State), **Depth**, **Type**, **Instructions** ([what the X-Rays should do your way](Using-X-Ray#your-own-instructions), one spelling of the names in a whole series for instance), **Checkpoint Spacing** and **Entries from Other Books**;
- under **Privacy & Data ▸**: **Book text**, **Highlights**, **Notes**, **Notebook** and **Text around what you tap**, each Not set, Allow or Never. A group's Never keeps that kind of every member out of every request, trusted providers included, as a book's own Never does ([Privacy and Data](Privacy-and-Data#group-values)). Once this device syncs, also **Sync between devices**: whether the chats and saved results of its books go to your cloud folder ([Choosing what syncs](Sync-Between-Devices#choosing-what-syncs));
- under **Language ▸**: the AI response language, translation language, dictionary language and book text language.

Open the screen with the hub's **Group Settings…** row, or **Group settings…** in the Groups list's hold popup. Each row opens the same picker Book Settings uses, with **For this group** in place of **For this book**.

Setting a value asks **Apply *setting*: *value* to all N books in *group*?** (for example "Apply Book text: Never to all 6 books in …?"), and says how many of them have their own value, which it replaces, and how many have another one from their [folder](Book-Settings-and-Book-Hub#folder-settings), which the group's then comes before. **Not now** keeps the value at the group without writing it into the books. (**Sync between devices** has its own question, before anything is saved: [Choosing what syncs](Sync-Between-Devices#choosing-what-syncs).) A book that follows the group reads the group's value live; its Book Settings row and the pickers show **Follow group *name* (*value*)**. A book that picks its own value stops following the group for that setting, and a notice says so; the **Follow group…** row in a picker makes it follow again. The screen lists the books that do not follow in **Re-apply to all (N not following: …)**, which writes every group value into every book (a book that has **Sync between devices** turned off itself stays off).

Books added to a group that sets values are asked once per batch whether to take them, with each setting and its value named: **Apply** or **Keep their own**. A book that [joins by itself](#keeping-a-group-in-sync) takes the group's values without a question, except where it already has a value of its own (or another group's, or its folder's), and unless you turn that off in the group's **In sync with…** row. **Automatic X-Ray: On** comes along to a book that has no X-Ray yet: when you read in it, it asks before anything is built, with the number of requests, as it does in every book. A book that has an X-Ray already is left as it is. A book that leaves the group, and every book of a deleted group, goes back to its folder's settings, or the global ones, for what it followed from the group. **Clear all group settings…** does the same for every book at once, and clearing a single value at the group does it for that setting.

How a book resolves each setting (its own value, its group, its folder, or global) is on [Book Settings and Book Hub](Book-Settings-and-Book-Hub).

## Entries from other books

These are what the other books of a group know that this book has not met yet: in a series, the people, places, ideas and terms of the earlier books; in a project, those of every other book. They wait on a list of their own in this book's X-Ray, **From earlier books**, and join the X-Ray on their own the moment an update brings an entry under that name, unless you set the two to [Not the same](#possibly-the-same) or used [Not the same as in another book…](#taking-two-apart).

### How the list fills

- On its own, at no cost: nothing is sent. Building or updating any X-Ray of the group, and any change to the group (books added, removed or moved, the kind changed), refreshes the books' lists in the background.
- The list follows the group as it is now. When a book leaves the group, the group is deleted, the books are put in another order or the kind changes, each book drops the entries, and the "From" lines on its own entries, of the books it no longer takes from: a book that left, every book of a deleted group, in a series a book that now comes after it, everything in a plain group. What an AI merge added stays, and so do an entry you put on the list by hand (**Add to this book's entries from other books**), one you made an entry of this book, and the ones you removed. What came from a book whose file is no longer on the device stays as well, in the group or out of it, so deleting a volume you have read costs the later ones nothing. Putting a book back brings its entries back.
- In a series, a book's list comes from the nearest earlier book with an X-Ray, and that book's own list comes along with it, so one book passes on everything before it. In a project it comes from every other book with an X-Ray. A book that is in both takes from both ([A book in several groups](#a-book-in-several-groups)).
- A book has this list once it has its own main X-Ray. A book whose text is set to Never contributes nothing; a book on Ask does, since nothing is sent (see [Privacy and Data](Privacy-and-Data)).
- An entry this book already has is not on the list: it gets what the other book says about it attached as a line naming that book, also at no cost. "Already has" means an entry of the same kind (a person as a person, a place as a place): the earlier book's character "the Warden" is carried even when this book has the term "Warden". It also takes a main name: the one's main name is a name of the other. A nickname the two merely share ("the Captain" there and "the Captain" here) joins nobody, and neither does a name that fits two entries equally well. Capitals make no difference, in any alphabet. A Russian place or term of several words is also known in another case or number («Пути мага огня» there, «Путь мага огня» here), unless the earlier book has an entry for each form; a person never is: «Александра» may be a form of «Александр», or a name of her own. Whom that leaves on the list, [Possibly the same](#possibly-the-same) offers you.
- A book's timeline (or key developments) and its Current State are never carried: they belong to that book.
- When the earlier books name one character differently (a short name in one volume, the full name in the next), the list still shows one row, with the other volume's description as a "From earlier books" line. When two books have the same entry, each book's text is kept as that book's line.
- Japanese names that a model wrote with "_" or "-" in place of "・" are read as one name, so one character does not become two entries.
- An update request lists only the names from other books that its new text mentions, and an AI merge request only those the other X-Ray mentions, so a long list does not make every request bigger.

### Where they appear

- **The list.** The X-Ray browser's **From earlier books** row, with its count, opens it. In a project the row is called **From the group**, for a book that is in a series and a project **From other books**. A list of several kinds opens on one row per category (Cast, World, Ideas and Lexicon in a novel's X-Ray) with its count, **All** for the whole list, and **Other** for entries this X-Ray's type has no category for (a nonfiction concept in a novel's X-Ray, say); a list of one kind opens as one page. On a category's page each row shows the entry's role and the book it comes from (in a series, the book's number: "Book 3"); on **All** and **Other**, its category and book. A long title is shortened so the name stays whole.
- **Inside the categories.** With **Entries from Other Books** at **In the lists too** (the default), each category lists this book's entries first, then those from other books in name order, under a header with the list's name. A category row counts both ("85 + 900"), and a category this book has not filled yet still shows when other books have entries for it. They stay entries from other books: their page still says they have not appeared in this book yet. Hundreds of them do not slow a category down: a row's details are worked out when it comes on screen.
- **Mentions.** With the same setting, the names from other books that a chapter mentions are listed under the same header.
- **Search X-Ray.** Those that match are listed under the same header.
- **The text.** Their names are underlined too (see [Looking things up across a group](#looking-things-up-across-a-group)).

The setting **Entries from Other Books** is **In the lists too** (the default) or **Separate list only**: for all books in Settings → X-Ray → Lists & Entry Pages → Entries from Other Books, for a group in Group Settings → X-Ray, for one book under **Lists & Entry Pages…** in the [X-Ray Settings window](Using-X-Ray#the-x-ray-settings-window), and in the X-Ray browser's ☰ menu when the book has any. The list is there either way. Changing the setting sends nothing and rebuilds nothing.

They belong to the book's main X-Ray: a section X-Ray or an earlier version does not list them.

### The page of an entry from another book

Tap such an entry for its page: its name and role, its other names, the book it comes from and its description there, the lines other books left on it (one block for each book, under **From earlier books** in a series and **In other books** otherwise), and a closing note that it has not been seen in this book yet and is linked on its own when an update names it. The names in its text [lead to their entries](Using-X-Ray#entry-pages), this book's and other books'. Its buttons:

- **Open in *Title*'s X-Ray**: the entry in the book it comes from, when that book's X-Ray still has it.
- **Link to an entry of this book…**: for a name that changed between books (a short name here, the full name there). Pick the entry (from the same category; a long category has a name filter): each is listed with its role, a line of its description and its first other name at the end of the row, which tells two similar entries apart. The entry you pick takes the other's names and what the other books say about it, and the row leaves the list. Free: nothing is sent.
- **Add as a new entry**: after a confirm, it becomes an entry of this book's X-Ray. It stays an entry when the X-Ray switches to another version or is rebuilt, until you move it back with **Move back to entries from other books** in the entry's **More…** popup.
- **Remove**: takes it off the list for good. Neither an update in the group nor a switch to another version brings it back; adding it again by hand from the other book's entry does.
- **←** goes back to the list the page was opened from, or to the page whose text named it; **◀** and **▶** step through that list.

Rebuilding an X-Ray, or switching to another version, keeps the list, and a row that comes back after a rebuild still names its book.

## Link: joining two names (free)

Link tells KOAssistant that two names are one thing. It never sends a request.

### Possibly the same

The list of entries from other books finds likely pairs for you. When a name on it looks like an entry of this book, or like another name on it, the list opens with a **Possibly the same** row and the count. A pair is proposed for the same name with other capitals or spacing, for a name in common, or, for people and places, for one name inside the other, such as a first name here and the full name there. A word more than three entries share, such as a title or a family name, proposes nothing.

The review lists the pairs **With this book's entries** first, then **Between entries from other books**, each with its reason: "same name", "a name in common" or "contained name". A pair opens with both descriptions and the book each comes from (**Full descriptions…** shows them whole):

- **Link**: joins them. An entry from another book gives the entry of this book its names and what the other books say about it; two entries from other books become one.
- **Not the same**: they stay two, at every later update, checkpoint and rebuild too, whatever name an update gives one of them. When the entry already has names or lines of the other, it gives them back (the question says so). You undo it under **Pairs marked not the same (N)…** in **Find duplicates…**. AI merges into this book are told about these pairs too.

Below **Possibly the same**, the **AI merge…** row offers the [AI merges between books](#ai-merge-paid) for the names no rule can match.

### Taking two apart

A name can still join the wrong two: two books each have a Thomas, and they are not the same man. When an entry's page tells you, under **In other books of the group**, something that is about somebody else, tap **More… → Not the same as in another book…** (with lines from several books, first pick which one is wrong). **Not the same** takes what that book says off the entry, with the names that came with it, and puts the other one back on the list of entries from other books, where you can still link the two or add it as a new entry. Like a pair set to **Not the same**, the two stay two at every later update, checkpoint and rebuild, and **Pairs marked not the same (N)…** in **Find duplicates…** undoes it. Free: nothing is sent.

### Linking an entry with another book's entry

In an entry's **More…** popup, **Link with an entry of another book…** asks for a book of the group, then for its entry. A later book the series holds back asks before its entries are listed (see [The series reveal](#the-series-reveal)). Each entry gets the other's names too, so the jumps between the books' X-Rays and later AI merges take them for one. No text is copied.

### Adding another book's entry to this book

An entry found in another book of the group (by a lookup, a card or the search) opens read-only with **Open in *Title*'s X-Ray** and **Add to this book's entries from other books**: it then waits on that list like the others, at no cost. The row reads **Already in this book's X-Ray** or **Already among this book's entries from other books** when that is so, by the same rule as [the list itself](#how-the-list-fills): an entry of the same kind, and more than a shared nickname. Adding is refused only when the other book's text is set to Never.

## AI merge (paid)

**Experimental: not recommended for now.** How well an AI merge links names that differ between two books has not been measured, and a wrong link puts a name on the wrong entry. In a series, what is carried for free and **Possibly the same** already do most of the work. If you use it: the X-Ray from before the merge is under **All versions**, a name it put on the wrong entry can be set to **Not matched** in that entry's **Names and matching…**, and two it took for one can be [taken apart](#taking-two-apart). KOAssistant never starts an AI merge or offers one by itself: you start it from the rows below.

An AI merge asks the model to combine two X-Rays. It matches entries by their names and descriptions (a role in one book can be a name in the other), links the names that differ, and writes what the other book adds to the entries the two share. Every row, confirm, progress line and result of a paid merge says **AI merge**, and every row ends with its request count.

### What is sent and what changes

- One request per book: the two X-Rays are sent, never the books.
- This book's entries are kept exactly as they are. What the other book says is attached to each shared entry as a line naming that book. What else in the other book matters for this one can arrive as new entries, and the rest goes on this book's list of entries from other books. This book's timeline and Current State are never touched.
- It brings in everything the other X-Ray covers, later events included. A book that comes later in the series can be merged in; the confirm cautions that what it says includes events beyond this book.
- This book's X-Ray is first kept as an earlier version, so an AI merge can be undone from **All versions**. With Settings → X-Ray → Building & Updates → Earlier Versions to Keep at 0 it is not kept, and there is no undo.
- Every confirm says how many requests it will send, and whether a book was merged in before. Merging one book again sends both X-Rays again, which is worth it only when one of them has changed. The series and project merges skip the books already merged and up to date (**AI merge new only**), run again the ones whose X-Ray changed, and can run everything again (**Re-run all**, **AI merge all**).
- After the confirm it asks once for what the X-Rays were built from, where that is still on Ask; a book whose text is set to Never is refused, with a button to its settings.
- When the two books share nothing, it says so and changes nothing. A request that fails, or an answer that was cut off before its end, changes nothing either: the message names the reason and stays until you tap it. A merge of several books stops there and keeps what the books before it brought. The X-Ray you started from stays open all the while, and then shows what came. When the merge may have left one figure under two names, it offers **Review duplicates…**.
- The X-Ray browser's ☰ menu → **Info** lists the books AI merges brought in under **AI merged with:**, each marked (up to date) or (changed since the AI merge).

### The AI merge rows

| Row | Where | What it does | Requests |
|---|---|---|---|
| **AI merge with another book (1 request)…** | **Link and merge…**, **AI merge…** on the list of entries from other books, **AI merge X-Rays…** in the member list | Merges one book you pick into this one. The group's books come first (the earlier ones nearest first), then every other book with an X-Ray, under **Other books with an X-Ray (N)…**. | 1 |
| **AI merge the series (1 request per book)…** | **Link and merge…** (a book with two or more earlier books) | Merges each book's X-Ray into the next one's, oldest first (1 into 2, 2 into 3, and so on) up to this book, so every book ends up with what the books before it say. It changes the X-Ray of every book after the first; each is first kept as an earlier version. To cover the whole series, start it from its last book. | 1 per merge: one fewer than the books it covers |
| **AI merge the group into this book (1 request per book)…** | **Link and merge…** (a project) | Merges every other book's X-Ray into this one. The other books are not changed. | 1 per other book with an X-Ray |

Books without an X-Ray are skipped, and the confirm says how many. The receiving book needs its own main X-Ray. A project merge keeps this X-Ray as an earlier version at every merge, and only as many of those are kept as Settings → X-Ray → Building & Updates → Earlier Versions to Keep says: with many merges, or when the list is full of versions that cover more of the book, the version from before the run may drop out of it, and the confirm says so.

### A new X-Ray in a series

A new X-Ray of a later book in a series is built like any other: no question comes first and no extra request is sent. What the earlier books know is carried in for free: their names stay linked, and what they say about a person, place or term is attached when this book has that entry.

The new X-Ray's request lists the earlier book's names, so a recurring character, place or term can be linked to its earlier name even when this book calls it something else. Every new X-Ray of a later book in a series gets this list, built in one request or in checkpoints, and so does a rebuild. It rides in the X-Ray's own request, so it adds no request of its own. When the previous book has no X-Ray at all, a note after the build says so: build one there, and this book's X-Ray gets what it says. An AI merge is never part of a new X-Ray: to run one afterwards, use the rows above.

## The Link and merge group

The X-Ray popup and the X-Ray browser's ☰ menu show the same **Link and merge…** group, in this order:

1. **From earlier books (N)…** (**From the group (N)…** in a project, **From other books (N)…** for a book in both): opens the list of entries from other books, where names are linked by hand for free.
2. **AI merge with another book (1 request)…**
3. **AI merge the series (1 request per book)…**, or in a project **AI merge the group into this book (1 request per book)…**
4. **AI merge section X-Rays (N)…**: the book's own section X-Rays (see [Using X-Ray](Using-X-Ray)).
5. **Find duplicates…**: Merge duplicates (see [Using X-Ray](Using-X-Ray)).

A row that does not apply is left out. The X-Ray popup shows the group when the book is in a group or has section X-Rays; the browser's ☰ menu has it on every main X-Ray. The **AI merge…** row on the list of entries from other books opens the two AI merges between books. The Group Hub has no AI merge row: a paid merge starts from the X-Ray it changes.

## Looking things up across a group

Looking a name up in a later book answers from the whole group, not only the open book. Tapping an underlined name, an exact dictionary or highlight match, a card and the X-Ray browser's search all fall back to this book's entries from other books first, then to the group's other X-Rays, nearest book first. Later books count only as far as [the series reveal](#the-series-reveal) allows.

- Cards and result rows name their source: **From *Title*** for an entry on this book's list, **From *Title*'s X-Ray** for one found in that book's own. A card for an entry that other books of the group also know adds **Also in *Title*'s X-Ray**.
- The browser's search lists the other books' hits in the same results, under a **From *Title*** header per book. A hit from another book opens read-only, with **Open in *Title*'s X-Ray** and **Add to this book's entries from other books**.
- An entry's page ends with what the other books of the group have on it, one block for each book under **In other books of the group**: the line that came along from that book or, where there is none, the start of that book's own entry. An entry you set to **Not the same** as this one is left out, and so is one that only shares a nickname with it. It is for reading only: **Chat about this** still sends this book's entry (with the line that came along, unless that book's text is set to Never), and for words you select on the page another book's own entry goes along only while that book's text is on Allow.
- A lookup that finds nothing says that the earlier books have nothing either.
- In the text, the names of this book's entries from other books, and those in the group's other X-Rays, are underlined too, with the same dotted line as this book's own (in a series, that content is already behind you). A character known under two names across the series is underlined under both. A book needs no X-Ray of its own for this: in the next volume of a series, the names come from the earlier volumes' X-Rays.
- **Underlined Names & Cards…** (a page of the [X-Ray Settings window](Using-X-Ray#the-x-ray-settings-window)) says where the underlined names and the lookups come from (this book's X-Ray, its section X-Rays, the other books in its group), also for a book whose only X-Rays are those of other books in its group.

## The series reveal

In a series, lookups look past a book only once it is read (marked **Finished** with no **On** of its own for spoiler protection, or read to its last page) or its own spoiler protection is off (globally, for that book, or by its [Type](Types-of-Text)). The first book of the chain that is still unread and protected hides every book after it, whatever their own settings: volume 3 stays out of reach while volume 1 is unread and protected. See [Spoiler Protection](Spoiler-Protection).

- When a later book with an X-Ray is held back, the search results and the no-results message carry a row naming it: **Search *Title* too (may contain spoilers)…**. The row shows whether or not that book has a hit, so it gives nothing away.
- Each confirm (**Search this book**) opens exactly one more book, on its own page (**Results for "…" in *Title***), stacked over the page you confirmed from, so going back steps to the previous book. That page carries the row for the next one. A reveal does not stick: the next search starts at the chain again.
- In the member list (**→ Group**), a held-back book is listed as "(later in the series)" without checking whether the entry appears in it, and opens only after a confirm (**Open it**). The Group Hub's book rows say and ask the same before that book's Book Hub opens, judged from the book the hub was opened for (its Group button, Book Hub or X-Ray), or from the open book when you come from the Groups list; with no book open nothing is held back. A later book of any series this book is in waits, wherever that series stands in the Groups list; where two series put two books in opposite orders, the higher one decides.
- Underlined names, cards and a name you select never reach past the chain.
- A project shares between all its books in both directions. Only a later book of a series you are reading waits there too, and what it gave to the project's other books waits with it. A plain group shares nothing.

## The X-Ray of the whole group

**Series X-Ray…**, in a project **Project X-Ray…**, is the first row of the Group Hub. It opens one list of every person, place, idea and term of the books so far, each of them once, with what every book says about it. It is put together from the books' own X-Rays when you open it, so it sends nothing, costs nothing and is never behind them.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/series-xray-list.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/series-xray-list.png" width="300" alt="The Cast of a series X-Ray: each person with a role, the start of the newest description and the books they are in"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/series-xray-entry.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/series-xray-entry.png" width="300" alt="One person's page in the series X-Ray, with a part for each of the three books"></a><br>
<sub>KOAssistant 0.27.0</sub>

- **The first page** has a row for each kind (Cast, World, Story Arc and so on) with its count, **Current State** (where each book stands, book by book), and **Search the series…** or **Search the project…**. The line under the title says which books are in it: "Books 1–3 of 4".
- **A kind's list** puts first who is in the most books. Each row ends with the books it is in: "Books 1–3", in a project the book's title or "2 books". Events are listed book by book, the chapter in bold and the event under it.
- **An entry's page** has a part for each book, under the book's title. A percentage beside the title says how far that book's X-Ray goes, when it does not reach the end. **Open in a book's X-Ray…** leads to the entry in one book's own X-Ray, where you can change it, follow its connections or chat about it; when you close that one, you are back here. **◀** and **▶** go through the list.
- **The search** looks at names, other names and descriptions in all of these books.

**What a series holds back.** The page shows what a lookup may show ([The series reveal](#the-series-reveal)): the books up to the one you are reading, and later ones only once the books before them are read. The next book it holds back has a row of its own, **Include Book 3: *Title*…**, marked "may contain spoilers". It asks first, and then that one book is in until you close the page. With no book open, the page starts from the last book of the series you have begun, or from the first one on the device. A project holds back only the later books of a series you are reading, with the same row for the next one.

**One person with two names.** Entries of different books are joined by the same rule as [the entries from other books](#how-the-list-fills): by a main name, and only within one kind. Somebody the books call by different names is listed twice, until you [link](#link-joining-two-names-free) the two names in a book's X-Ray. Two you set to **Not the same** stay two.

A book that has no X-Ray yet is named in a last row, **No X-Ray yet: *Title***. One whose file is no longer on the device is named as **Missing: *Title***: its X-Ray went with the file. What it gave to the other books is still in their X-Rays, so a volume you read and deleted stays on the page with that: the people, places and terms, each with its text, under the book's title and "(kept by the other books)". Its events and its Current State are not kept.

## Moving between the group's X-Rays

In the X-Ray browser, **→ Group** (in the ☰ menu, and under an entry page's **More…**) opens the group's member list: its books in order. A book opens its X-Ray at the same entry, or at the same category when it has no such entry. From an entry page the other book's entry opens read-only over the page, with **Open in *Title*'s X-Ray** to switch; that X-Ray's up-arrow at its top level brings you back. A book is marked "(this book)", "(no X-Ray)", "(not in its X-Ray)" or "(later in the series)". Below the books: **AI merge X-Rays…** (a series or a project), **Group hub…** and **Manage groups…**.

The Chat/Action window of a grouped book has a **Group** button that lists the group's books and opens their X-Rays (Settings → Menus & Buttons → Chat/Action Window → Show Group button). In a series, a later volume is marked (later in the series) and asks before it opens.

## Where groups are kept

Groups are stored in KOAssistant's settings folder, not inside the books, and are part of a backup (see [Backups and Updates](Backups-and-Updates)). They survive a book, or a folder of books, moved or renamed in KOReader's file browser, and so do the links the group's X-Rays keep to them (what was AI merged from them, the entries they gave), updated a few seconds after the move. A move made outside KOReader (on a computer, say) is not followed by itself; a group that keeps in sync with a folder can be [led to its new place](#keeping-a-group-in-sync). A copy of a book file joins no group, unless it lies in a folder a group keeps in sync with. Deleting a book never silently edits a group: the missing book stays listed as "(missing)", so a book on a removed SD card keeps its place in the series, and removing it is up to you.

## Related

- [Using X-Ray](Using-X-Ray): one book's X-Ray, its browser, underlined names and cards, checkpoints, versions and Merge duplicates.
- [Spoiler Protection](Spoiler-Protection): what "read" and "protected" mean for the series reveal.
- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): a book's own settings, following a group, and the Book Hub.
- [Contexts and Chat](Contexts-and-Chat): the library chat that a group's Chat/Action row opens.
- [Privacy and Data](Privacy-and-Data): text extraction and trusted providers, which decide what is carried and what an AI merge may send.
- [Backups and Updates](Backups-and-Updates): groups are part of a backup.
