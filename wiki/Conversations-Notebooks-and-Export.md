# Conversations, Notebooks and Export

Where chats are kept and how to find them again, what you can do with a saved chat (continue, rename, tag, star, pin, export, delete), the per-book notebook and its Obsidian-friendly storage, exporting to the clipboard or a file, and what happens to all of it when books move or are deleted.

## Auto-save

By default every chat is saved, except those of dictionary actions and translations ([Dictionary and Translation](Dictionary-and-Translation#saving-lookups-and-translations)) and the artifact actions (X-Ray, summaries, recaps, quizzes and the like), whose results are kept as artifacts instead ([Artifacts and Caching](Artifacts-and-Caching)). **Settings → Saving & Exporting → Auto-save Chats** controls it: **All chats** (as shipped) saves every new conversation and its replies; **Continued chats only** saves the new replies of a chat that is already saved, one you saved with **Save** or continued from Chat History; **Off** saves nothing by itself. An unsaved chat is saved on its own before you star or tag it. An answer you sent to the background is saved by the same rule when it arrives; where new chats are not saved, one waits unsaved in the list of background tasks ([Background tasks](Chat-Windows#background-tasks)). A chat started about a book that is not open (from a Book Hub, a group page or the artifact browser while another book is open) is saved with that book, not the open one ([Chat Windows](Chat-Windows)).

## Chat History

**Settings → Chat History**: with a book open that has saved chats, it opens that book's chats, and the bottom-left up-arrow leads to the full list; **Browse… → Chat History** on the Quick Settings panel always opens the full list. Its ☰ menu goes to the notebooks, the artifacts and your [generated images](Image-Generation#the-gallery), [searches](#searching-your-chats) and [filters](#filtering-your-chats) your chats, groups the chats by domain (**View by Domain**) or by tag (**View by Tag**), and holds **Delete all chats** and **Quick Settings**.

The document view lists, in order: a **Starred** folder with every starred chat across all documents (shown when any chat is starred), General AI Chats, Library Chats (comparisons and analyses across several books), then the books, the one with the newest chat first. With emoji menu icons on, entries carry an emoji: 💬 general, 📚 library, and for a text that of its [Type](Types-of-Text#what-each-type-does) (📖 a book, 🔬 a paper, 📰 an article and so on); a starred chat carries a ★ in its list either way. Tap a document for its chat list; hold it for Open Book (books only), Delete All Chats, Cancel.

**A list of chats** has the newest one first. Under each title it says when the chat was last saved and which model answered. A chat you went on with after [changing its model](Chat-Windows#the-gear-menu) names every model that answered in it, the newest first ("gpt-6.1-terra, claude-opus-5-6"; after the third, "+1" says how many more). The number at the end of the row is how many messages the chat has. A list that crosses books (the starred chats, a domain's, a tag's) names each chat's book too.

**A chat's options** (select it): **Continue Chat**, **Rename**, **Tags**, **Star / Unstar**, **Pin Last Response as Artifact / Unpin from Artifacts**, **Export** (clipboard or file), **Open Book** (books only), **Delete Chat**. Above them stand the chat's date, its model and its number of messages. Where several models answered, each has a line of its own with how many answers it wrote, and with its provider when they came from more than one.

**Deleting a chat that waits for an answer** ([Background tasks](Chat-Windows#background-tasks)): the chat goes with its answer. A request on its way is stopped, an answer you have not opened yet is gone too, and you hear no more of either. The question before the deletion says so, for one chat and for all of them (**Delete All Chats**, **Delete all chats**).

**Continue Chat** opens the chat at once and asks nothing: opening a chat sends nothing. What the chat was given is checked when its stored context is about to go out again, at your **first reply**: a kind set to Never for the book since then stops it, with **Continue without the stored context** (your turns stay; the context saved with the chat is left out of the replies); a reply toward another provider than the one that answered asks once for the kinds still on Ask, and **Cancel** keeps what you typed. When the chat belongs to another book than the one on screen, the question says which book its answers are for. Chats saved before v0.24.0 carry no record and are not asked about.

A chat that was started from text selected in a window carries a label before its title in the lists: **Footnote**, **Lookup** (KOReader's dictionary window, whatever its source holds), **Wikipedia**, **Chat**, **Saved result** or **Text window** ([Chat/Action on selected words](Chat-Windows#chataction-on-selected-words)); a chat about an X-Ray entry is labelled **X-Ray**.

### Continuing your last chat

**Continue Last Chat** opens the chat you were in, about any book or none, without a way through the lists. It is a tile on [Quick Settings](Setup-Gestures-and-Panels#quick-settings), and it can have a gesture. Which chat that is, you pick: long-press the tile, or use **Settings → Saving & Exporting → Continue Last Chat**.

- **Last opened** (as shipped): the chat you had open last, also when you only read it.
- **Last saved**: the chat with the newest message, also when that came from another of your [devices](Sync-Between-Devices).

**This Book's Last Chat** does the same among the chats of the open book, and stands on [Quick Actions](Setup-Gestures-and-Panels#quick-actions). Under **Last opened**, when the chat you had open last is about something else, it opens the book's chat with the newest message.

Only saved chats count, so a chat you closed without saving is not among them ([Auto-save](#auto-save)). KOReader's gesture list also has **Continue Last Saved Chat**, which always takes the one saved last.

### Searching your chats

**Search chats…** finds a chat by any words you remember of it. It is in the ☰ menu of Chat History and of every list of chats: a book's, the starred ones, a domain's, a tag's, a [group's](Book-Groups-and-Series#the-group-hub). From such a list you choose where to look: in that list alone (**This book**, **Starred**, **This tag** and so on) or in **All chats**.

- **What is searched:** the title, the tags, the passage a chat is about, and everything you asked and were answered. What went along unseen (the book's text, the instructions) is not.
- **Every word has to be in the chat**, in any order and wherever it stands. A part of a word counts ("harb" finds "harbour"), and quotation marks keep words together ("harbour bell").
- **A book's name helps, but does not find its chats by itself:** with a book called *The Lantern Road*, "lantern bell" finds the chats about it that speak of a bell. A book whose title or author has your words stands first in the results, and opens its own list of chats.
- **A result** shows the words around the place, after the name of the chat's book, and the chat's date. The newest chat comes first. **Continue Chat** opens it at that place.
- **To narrow it down**, open **Search chats…** in the ☰ menu of the results: the words you typed are still there, add one.

The search happens on the device and sends nothing. With many long chats it can take a few seconds on an e-reader; a tap on its message cancels it.

### Filtering your chats

**Filter chats…** shows only the chats you pick, by what they are instead of by their words. It stands under **Search chats…** in the same ☰ menus. Its window has a button for each of these:

- **Action**: what the chat was started with, one of your actions or a **Typed question**.
- **Model**: any model that answered in it.
- **Date**: when it was last saved, in the last 7 days, 30 days or 12 months, or more than 30 days, 6 months or a year ago.
- **Length**: one answer, or two or more.
- **Starred** and **Tag**.

Tap one for what these chats have, each with its number. Pick as many as you like: the button at the bottom says how many chats are left (**Show 12 chats**). A grey button has nothing to choose, all the chats are alike there. To find old chats you may not need any more, pick **More than 6 months ago** and **One answer**, for example.

Under its title the list then says what it shows ("Explain · One answer (2 of 48)"). It stays filtered while you rename, star or delete chats in it. **Show all 48 chats** in its ☰ menu takes the filter off, and so does leaving the list. **Delete all chats for this book** is not in that menu while a filter is on: it would delete the chats you do not see too.

On the first page of Chat History, and in **View by Domain** and **View by Tag**, the filter goes over all your chats. What a search found can be filtered too, and a search started from a filtered list can keep to **These chats**.

## Export and save to file

**Export** on a chat in Chat History offers **Copy to Clipboard** (the formatted text) or **Save to File** (Markdown or plain text, in your Export Style). The chat window's own **Export** (under **More…**) only saves a file ([Chat Windows](Chat-Windows#copy-and-export)).

**What is included** is set under **Settings → Saving & Exporting → Content Format**: **Export Style** (Markdown, the default, or Plain Text, for Copy, Note and Save to File); **Copy Content** (default Whole chat + metadata); **Note Content** (default Whole chat); **Export Content** (default Follow Copy Content; what the chat window's Export writes); **Chat History Export** (default Ask every time). The formats: **Last response only** (the answer alone); **Whole chat** (a line with the action or chat name and the model, then every message you typed and every answer, in order; the highlighted text is left out; a note saved from an action you typed nothing for is shorter, see [Save to Note](Contexts-and-Chat#save-to-note)); **Whole chat + metadata** (a header with the title, date, book and model, the highlighted text, then your messages and the answers, no context messages); **Everything (debug)** (the same plus every context message, long ones shortened). A chat that several models answered names them all at its top, and each answer stands under the name of the model that wrote it ("KOAssistant (claude-opus-5-6)"). "Ask every time" shows a picker before each export. Copy Content, Note Content and Export Content can also be changed from a chat window: long-press **Copy**, **Save to Note** or **Export** and tap **Always: …** ([This time, or always](Chat-Windows#this-time-or-always)).

**Where files go**: **Settings → Saving & Exporting → Save Location**: the **KOAssistant exports folder** (the default, `koassistant_exports/` under KOReader's data folder), a **Custom folder** (the folder picker opens when you pick it), or **Ask every time**. In the exports or custom folder, files are sorted into `book_chats/`, `general_chats/` and `library_chats/`. The **Export Book Chats Next to the Book** row (off by default) puts book chats in a `chats/` folder next to the book instead; general and library chats always use the central folder. File names read `[book title]_[chat title]_[YYYYMMDD_HHMMSS].md` (`.txt` in Plain Text), spaces turned into underscores: the book title cut to about 30 characters (left out next to the book), the chat title cut to about 25, and a time. From Chat History the chat title is the saved chat's title (yours if you renamed it) and the time is the chat's last save; from the chat window it is the action's name (none for a typed question) and the time the chat started (its last save for a chat reopened from Chat History).

## Export saved answers for Anki

The answers you saved as notes in a book ([Save to Note](Contexts-and-Chat#save-to-note), the Minimal Popup's **+**, or saved automatically) can be written as a text file that [Anki](https://apps.ankiweb.net) imports, one card per highlight: the passage on one side, its note on the other. Words you picked on a scanned page and kept are in it like any others ([Keeping what you picked](Select-from-Page-Image#keeping-what-you-picked)). Nothing is sent anywhere and no AI request is made.

**To export one book:** open the book's [Book Hub](Book-Settings-and-Book-Hub#the-book-hub), tap the ☰ menu, then **Export saved answers for Anki**. A notice says how many answers were exported and where the file is. It lands in an `anki/` folder of your export folder (the Save Location above; with **Ask every time** you pick the folder), named after the book.

**To export every book into one file:** **Settings → Saving & Exporting → File for Anki → Export All Books' Saved Answers for Anki**. It writes `KOAssistant_All_Books_Anki.txt` into the same folder, with the saved answers of every book in KOReader's history that is still on the device. Each row names its book and carries it as a tag, so in Anki you can filter, move or delete the cards of one book. The rows and their ids are the same as in a book's own file, so importing both adds nothing twice.

**In Anki:** **File → Import**, pick the file, choose your note type and deck. The file is a `.txt` file, which Anki reads exactly as it reads a `.csv`; it says by itself that it is tab-separated and holds HTML, and which column is the tags.

**What a row holds:**

| Column | Holds |
|---|---|
| **ID** | When the highlight was made. It never changes, so the same highlight is the same row at every export |
| **Front** | The highlighted passage |
| **Back** | The note as it reads now: the saved answer, with anything you added or corrected. A definition's bold words and lists stay formatted. The line that shows a kept definition's headword is left out (see **Headword**) |
| **Book**, **Chapter**, **Page** | Where the highlight is |
| **Kind** | The action that made the answer (Translate, Quick Define, …) |
| **Tags** | `KOAssistant`, the action, and the book's title |
| **Model** (left out until you tick it) | What answered: the AI model, or the dictionary's name for a definition kept from KOReader's dictionary. Empty for answers saved before version 0.26 |
| **Saved** (left out until you tick it) | The day the answer was saved (the newest one, when a note holds several) |
| **Headword** (left out until you tick it) | For a definition kept from KOReader's dictionary: the word the dictionary lists it under ("sow" for a highlighted "sowed"). Filled by your choice under **Settings → Dictionary → Notes & Saving → Headword in the Note**: only when it is not the highlighted word (the default), always, or never |

**Your columns:** **Settings → Saving & Exporting → File for Anki → Anki Columns** lists every column. Tap one to tick it into the file or out of it; hold one to move it up or down or to **Rename…** it; the ☰ menu resets the list. Each row says what the column holds, whatever you call it. It is one setup for all books, used by a book's own file and by the file for all books. With **Tags** unticked the file still ends with an empty tags column: without one, Anki takes another column (the book's title, say) for tags.

- **Which answers:** those saved by Translate, Quick Define and Dictionary, unless you change the list under **Settings → Saving & Exporting → File for Anki → Answers Exported for Anki**. A definition you kept from KOReader's own dictionary ([keeping a definition](Dictionary-and-Translation#keeping-a-definition-from-koreaders-dictionary)) goes with Dictionary; its Kind reads "KOReader dictionary". A long explanation kept as a note is left out until you tick its action; ticked, it is exported the next time. Notes you wrote yourself on a highlight with no saved answer are not exported (KOReader's own **Export highlights** has them).
- **Exporting again:** every export writes the whole file again, so export whenever you like and import the same file. Anki recognises the notes it already has: in its import window, **Existing notes** set to **Preserve** adds only the new ones and leaves what you changed in Anki alone, **Update** also brings in notes you corrected in KOReader.
- **Your own note type:** Anki fills a note type's fields from the columns of the same name, so **Front** and **Back** fill Anki's stock note types with no mapping, and the other columns are simply left out there. If your note type has other field names, give the columns those names under **Settings → Saving & Exporting → File for Anki → Anki Columns** (hold a column, **Rename…**) and they fill by themselves too, in whatever order the columns stand. A note type whose first field is an id (a number or a time of its own) gets the **ID** column there, and the same words highlighted in two places stay two notes.
- **The headword goes with the word, never with the definition:** on a card you also review the other way round, the Back is the question, and a headword printed there would be its answer. So the Back never holds the headword of the card's own word, whatever the note in the book shows; a note type shows the **Headword** column where it belongs, beside the Front (`{{#Headword}} ({{Headword}}){{/Headword}}` after `{{Front}}` shows it only when there is one). Anki's stock note types have no field for it and simply leave it out. A definition you added from a second dictionary window is another word's: its headword stays in the Back, in bold above that definition.
- **Right-to-left books (Arabic, Hebrew, …):** Anki lays a whole card out in one direction, so on a card with an Arabic passage and an English answer the full stop of one side lands at the wrong end. The file leaves your text as it is; a side's direction is said in the note type, once. In Anki, **Tools → Manage Note Types → Cards**: write `<div dir="rtl">{{Front}}</div>` where the front template has `{{Front}}`, and `<div dir="ltr">{{Back}}</div>` where the back template has `{{Back}}` (your own field names if you changed them; the two values swapped if the answers are the right-to-left side). `dir="auto"` lets each card decide by its first letter, which goes wrong for a definition that starts with the looked-up word.

## Notebooks

A notebook is one persistent Markdown file per book for the AI insights, notes and observations you want to keep, as opposed to chat history, which keeps whole conversations. Custom actions can read it with the `{notebook}` placeholder ([Template Variables](Template-Variables)), and **→ Chat** in the notebook's window ("Chat about this notebook") tells the AI the notebook is your own notes. Both follow the notebook's value: Ask by default (the chat asks the first time, and **Allow for this book** keeps your answer), **Settings → Privacy & Data → Notebook** for all books, a trusted provider, or the book's own value ([Privacy and Data](Privacy-and-Data)).

### Where notebooks are stored

**Settings → Saving & Exporting → Notebook → Save Location**:

| Location | Where | File name |
|---|---|---|
| **Alongside book** (default) | the book's sidecar folder (`.sdr/`) | `koassistant_notebook.md` |
| **KOAssistant notebooks folder** | `koassistant_notebooks/` in KOReader's data folder | `Author — Title.md` |
| **Custom folder** | any folder, an Obsidian vault for instance | `Author — Title.md` |

Changing the location offers to move every existing notebook (Custom folder asks for the folder first); declining keeps the old location. A notebook outlives its book. When you delete a book in KOReader, a notebook stored alongside it is moved to the KOAssistant folder (`koassistant_notebooks/`) under the book's name and a message says where it is; central and custom-folder notebooks stay in their folder. Browse Notebooks lists each of them with the words **(book not on this device)**. A notebook with nothing in it goes with the book, and deleting a whole folder in KOReader takes the notebooks stored inside it along.

**Obsidian and synced folders.** Point the custom folder at your vault (or any synced folder) and notebooks are regular vault files: named `Author — Title.md` for discovery (cut to 100 bytes on a whole character; a second book with the same author and title gets `Author — Title (2).md`), with YAML front matter (title, author, book path, creation date, visible in Obsidian's metadata panel), in standard Markdown that any editor, plugin or sync service handles. The em-dash separator keeps them apart from the `obsidian-koreader-highlights` plugin's `Author - Title.md` (a hyphen): highlights and notebooks are different content, so different files are right. Without such a service, KOAssistant can carry the notebooks to your other devices itself: [Sync Between Devices](Sync-Between-Devices#notebooks).

### Saving to a notebook

- **From the highlight menu:** select text in the book and tap **Add to Notebook**; the selection is appended to the book's notebook (created if needed) with a timestamp and page information, no AI call. The button is not in the menu until you add it: tap **Add to Notebook** in **Settings → Menus & Buttons → Highlight Menu → Highlight Menu Buttons**, and hold it there to move it where you like it.
- **From the chat window:** the **Notebook** button (book chats only) offers **Add Chat to Notebook** (the latest answer, with the chat's first question and its highlighted text), **Add (choose format)...** (the same, as Question + Response or Last response only this once), **View Notebook** and **Edit Notebook** (both over the chat window), and under a double line **Content Format** (what **Add Chat to Notebook** adds from now on, the setting below) and **Notebook Settings…**. With no notebook yet the View and Edit rows are not there, and the first save creates it.
- **From a text selection:** select two or more words (or press one word a little longer) in any book-scoped KOAssistant window (the chat window, the X-Ray browser, the quiz, the Sources and Reasoning viewers, and, with Selection Menu in KOReader's Windows on, KOReader's own text viewer and dictionary window) and tap **Add to Notebook**; the selection is appended with a timestamp header. General and library chats have no book to target, so the button is hidden there. A toast names the book, which matters when the window's content belongs to a book other than the open one.
- **From a finished [quiz](Reading-Analysis-Actions#quiz):** **Notebook** on its results screen adds the questions, your answers and the score to the notebook of the quiz's book.

**What is saved** (**Settings → Saving & Exporting → Notebook → Content Format**): **Response only**; **Q&A** (the highlighted text, your question, the answer); **Full Q&A** (the default and the recommended one: the same plus anything attached with the Attach chip, notes, artifacts, chats, files; the generic book-context messages are left out, a notebook being book-specific already). Every entry carries the timestamp, the action's name and, with the book open, the page, the progress and the chapter title.

### Reading and editing a notebook

- **Browse all notebooks:** **Settings → Browse Notebooks**, newest change first; its ☰ menu goes to Chat History, the artifacts and your generated images, and to **Quick Settings**.
- **From the file browser:** long-press a book → **Notebook** (when one exists).
- **From the chat window:** the Notebook button's View or Edit.
- **Outside KOReader:** the `.md` file opens in any Markdown editor or in Obsidian.

Tapping a notebook in the browser offers **View**, **Edit**, **Open Book** and **Delete Notebook** (once [notebooks sync](Sync-Between-Devices#notebooks), it is deleted on your other devices too); a notebook whose book is not on this device offers **View** and **Delete Notebook**. View opens it in [an artifact window](Artifacts-and-Caching#the-artifact-window) with → Chat, Copy, **Edit** (the text editor), **Open in Reader** (KOReader's full reader, with Markdown rendering and page navigation), the arrows to the first and the last page, and Export (a copy of the file, into a folder you pick); the switch between Markdown and Plain Text is in its gear menu. **Settings → Saving & Exporting → Notebook → Viewer Mode** makes KOReader's reader the default viewer instead.

Notebooks are cumulative (new entries append), portable (plain `.md`), migrated with their front matter added or stripped when the location changes, and, in the central and custom folders, relinked on their own: a book that lost its settings and is added again finds its existing notebook by the generated file name, while another book of the same name that is still where the notebook's front matter recorded it keeps its own.

| | Notebooks | Chat History |
|---|---|---|
| Purpose | curated insights | full conversation logs |
| Storage | one `.md` file per book | many chats per book |
| Content | chosen answers and notes | the complete back-and-forth |
| Editing | by hand, any time | fixed once saved |
| Format | Markdown, Obsidian-compatible | structured data |

## Tags, starring and pinning

**Tags** are plain labels: no context attached, added or removed at any time, several per chat. Add them with **# Tags** under the chat window's **More…**, or with a chat's **Tags** option in Chat History; browse by tag from Chat History's ☰ menu.

**Starring** marks a whole conversation worth coming back to: a ★ prefix, and a place in the Starred folder at the top of Chat History. A starred chat stays an ordinary chat you can continue.

**Pinning** keeps one answer: it snapshots the chat's last AI response as a named, read-only artifact. A naming dialog is pre-filled with the action's name and the first line of the answer, cut to about 50 characters (or the chat's title when pinning from Chat History), and you can edit it. Pinned artifacts sit beside the generated ones, under your name: a book's pins in the **Pinned Artifacts** row of its artifacts (artifact browser, Book Hub, View Artifacts), each opening in a window marked "(Pinned)" with a **Delete** button; general and library pins under **General (Pinned)** and **Library (Pinned)** at the top of the artifact browser, where holding one offers **Rename** and **Delete**. They are stored with the book (in its sidecar folder), or globally for general and library chats, and move with the book. Pinning captures the most recent answer, usually the refined one after a few turns; a newer answer can be pinned again. The chat it came from is untouched, and deleting the pin does not touch the chat ([Artifacts and Caching](Artifacts-and-Caching)).

Both are reached from the chat window's **Pin / ★** button, under **More…** unless you put it on the row ([Chat Windows](Chat-Windows#your-own-row)) (a popup with Pin Last Response as Artifact and Star Conversation, whose labels turn into Unpin from Artifacts and Unstar Conversation) and from a chat's options in Chat History, for new and reopened chats alike.

## Where chats live, and what moves with a book

Chats sit in three places: **book chats** next to the book, in the `.sdr` folder's `koassistant_chats.lua` (the plugin's own file; per-book settings sit beside it in `koassistant_book_settings.lua`, and the images an EPUB's chats keep in `koassistant_chat_pictures.lua`: [Select from Page Image](Select-from-Page-Image#the-image-in-a-saved-chat)); **general chats** in `koassistant_general_chats.lua` and **library chats** in `koassistant_library_chats.lua`, both in KOReader's settings folder. So book chats travel with the book when you move or copy it, nothing is lost when you reorganize your library, and the indexes stay in step when you move, copy, rename or delete books in KOReader's file manager. Moving or renaming a whole folder there is followed too, as KOReader's own History and Collections follow it: the indexes, groups and pictures of the books inside, and the library folders, the index scan folders and the custom notebook and export folders when they are that folder or inside it. A move made outside KOReader is not followed; Rebuild Data Indexes heals the indexes after one ([Backups and Updates](Backups-and-Updates)). Library chats keep the full list of compared books in their metadata and have their own section in Chat History. Pinned artifacts travel with the book too (`koassistant_pinned.lua` in the sidecar folder); general and library pins are stored globally.

**Deleting a book** in KOReader's file manager deletes its KOAssistant data with it: chat history, saved artifacts, pinned artifacts, Book Settings, X-Ray search terms and a sidecar notebook, as KOReader deletes a book's settings, highlights and notes. General and library chats and pins are unaffected; central and custom-folder notebooks survive. KOReader's own **Reset** on a book (file browser long-press → Reset) clears KOReader's reading position, highlights and settings and no longer touches KOAssistant's chats, artifacts or per-book settings.

**On several devices.** [Sync Between Devices](Sync-Between-Devices) keeps the chats the same on all your devices, through a folder in your own cloud, and the notebooks too once you [turn them on](Sync-Between-Devices#notebooks). A chat you go on with in two places before they synced is kept as two chats; one you delete goes from the other devices too. An app that syncs your book folders, such as Syncthing, carries them as well ([how that works](Sync-Between-Devices#with-a-file-sync-of-your-own-such-as-syncthing)).

**Storage modes.** All three of KOReader's metadata storage modes work: "Book folder" (`.sdr` folders beside the books, the default), "KOReader settings folder" (centralized), and "Hash-based". Every per-book file (chats, Book Settings, saved results, notebook, pins, X-Ray search terms) follows the mode, and switching modes moves the files on first access.

**Indexes.** Small indexes map book paths to their chats, notebooks, artifacts, pins and images; a library that got out of step (files copied outside KOReader) heals when you open an affected book, and the Backup, Sync & Reset tools validate or rebuild the indexes for a whole folder ([Backups and Updates](Backups-and-Updates#data-indexes)).

**Older installs.** Chats and per-book settings kept in KOReader's `metadata.lua` by old versions are moved into the plugin's own files on first launch (the plugin no longer writes to `metadata.lua`); very old installs with chats in hash folders are offered an import (**Migrate Now** or **Later**), with the old files backed up to `koassistant_chats.backup/`.

## Related

- [Chat Windows](Chat-Windows): the Reply and Notebook buttons, and Save and Export under More….
- [Artifacts and Caching](Artifacts-and-Caching): pinned responses beside the generated artifacts.
- [Privacy and Data](Privacy-and-Data): whether a notebook may be sent to the AI.
- [Backups and Updates](Backups-and-Updates): backing chats up, the data indexes.
- [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains): browsing chats by domain.
