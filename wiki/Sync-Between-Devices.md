# Sync Between Devices

Your chats, X-Rays, other saved results and, if you want, your notebooks on each of your e-readers, phones and computers, through a folder in your own cloud. What you paid an AI for on one device, you do not pay for again on the next. There is no KOAssistant server and no account with us: KOReader's own Cloud storage carries the files, and the folder is yours. All your books sync, or [only what you choose](#choosing-what-syncs). The same folder can hold your [backups](Backups-and-Updates#backups-in-the-cloud-folder), with or without a sync.

An app such as Syncthing already keeps your book folders the same on your devices? Then you need none of this: see [With a file sync of your own](#with-a-file-sync-of-your-own-such-as-syncthing).

## What it needs

- **KOReader 2026.07 or newer**, with its **Cloud storage** plugin on (it is, unless you turned it off in KOReader's Plugin management).
- **A server in Cloud storage** on each device, the same one: WebDAV (Koofr, Nextcloud, a NAS and many others), Dropbox or FTP. For Koofr the address is `https://app.koofr.net/dav/Koofr`, the user name is your e-mail address, and the password is an app password you make in Koofr's own settings (Preferences → Password).
- **The same book file on each device.** Its name and its folder may differ: a book is recognized by what is in the file, as KOReader's Progress sync does it. A book that calibre converted separately for each device is a different file each time, and those copies are not brought together yet. Copy one and the same file to each device.

## Setting it up

Do this once on each device, with the same folder each time.

1. **Settings → Backup, Sync & Reset → Sync Between Devices → Cloud Folder** opens the list of servers in KOReader's Cloud storage. Add yours with the **+** at the top left if it is not there yet.
2. Tap the server, then long-press the folder you want and tap **Choose**. An empty folder made for this is best.
3. A question says what is synced and who can read it. **What to Sync…** lets you [choose](#choosing-what-syncs) before anything is uploaded. **Sync Now** starts the first sync. Tap the message to cancel it: what was done by then stays, and the rest follows the next time. **Use for Backups Only** keeps the folder for [backups](Backups-and-Updates#backups-in-the-cloud-folder), and nothing is synced.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/sync-question.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/sync-question.png" width="300" alt="The question after a folder was chosen: what is synced, who can read it, a button to choose what to sync, and one to use the folder for backups only"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/sync-result.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/sync-result.png" width="300" alt="The end of a sync: what was received from the other devices and what was uploaded"></a><br>
<sub>KOAssistant 0.27.0</sub>

The **Cloud Folder** row then opens a small window: when the last sync was, how many books the folder holds and how many of them are on this device, **What to Sync…**, **Choose Another Folder…** and **Turn Off Sync**. Turning it off deletes nothing, here or in the folder. The folder is still used for backups, until you tap **Remove Cloud Folder** in the same window.

## When it syncs

- **Sync Now** (in the same menu) syncs when you tap it, and looks at all the books that sync.
- **Automatic Sync** (off as shipped) does it for you, on each device where you turn it on.

### Automatic Sync

It syncs in the background, while you go on reading:

- when KOReader starts, and when you open or close a book;
- about half a minute after something was saved: an answer in a chat, an X-Ray, a recap;
- when the device wakes up or connects to a network;
- before the device goes to sleep or turns Wi-Fi off, if something was saved just before.

It never turns on Wi-Fi and never asks for it: without a connection it waits for the next of these moments. What you saved right before you quit KOReader goes when you start it again. When something came from another device, a line at the top of the screen says so for a moment.

**It does not ask the server all the time.** A device that lies open and unused hears of news at the next of these moments, or when you tap **Sync Now**. Most of the time a sync is one short question to the server, because it looks only at what changed here and at what is new in the folder. About once a week it looks at all your books.

### Sync Now on a panel or a gesture

**Sync Now** can stand on [a panel](Setup-Gestures-and-Panels#arranging-a-panel), Quick Actions for example: tap the panel's gear, then **Add a Tile… → KOAssistant Function… → Sync Now**. For [a gesture](Setup-Gestures-and-Panels#gestures) of its own, hold the tile and tap **Gesture…**, or pick **KOAssistant: Sync Now** in KOReader's Gesture manager.

A sign after its name says how things stand, on the tile and in the menu:

| You see | It means |
|---|---|
| **Sync Now ✓** | Everything on this device is synced |
| **Sync Now (2)** | Something changed here since the last sync, in two places: a book is one; the general chats, the library chats and a change under [What to Sync](#choosing-what-syncs) are one each |
| **Sync Now ⚠** | The last attempt failed, and it needs you: a wrong password, for example, or a full cloud |
| **Sync Now** | This device has not synced all its books yet |

Hold the tile to see when the last sync was and what is not synced yet. The same window has **Sync this book** (the open book's own choice), **What to Sync**, **Automatic Sync** and **Cloud Folder**. The sign knows this device alone: what another device uploaded since, the next sync finds out.

### How long it takes

The first sync of many books can take a while: the message counts them, and a tap on it cancels the sync (a file that is being uploaded is finished first). After that only what changed is uploaded or downloaded. (On a Mac, KOReader does not respond while a file is being transferred.)

A book you have never opened on this device gets its chats and results at the first sync after you opened it here.

## What syncs, and what stays

| On every device | Stays on its device |
|---|---|
| Chats of your books, general and library chats, with their titles, tags and stars | Settings, those of a single book, a folder or a group too; API keys; your own actions, behaviors and domains (a [backup](#backup-restore-and-reset-beside-a-sync) brings all of these over) |
| X-Rays, with the versions built ahead, and the names you corrected in them | Earlier versions of an X-Ray; an imported story guide |
| Summaries, recaps, analyses, quizzes, sections, AI Wiki entries and the other saved results | Groups |
| Pinned answers | Generated images, and the pictures in the chats of an EPUB |
| Notebooks, once you [turn them on](#notebooks) | KOReader's highlights, notes and bookmarks |

**An answer you saved to a highlight** is KOReader's own note on that highlight, so it stays where the highlight is. The chat it came from does sync, if it was saved. KOReader does not sync highlights itself. Plugins that do (AnnotationSync, for example) get along with this sync: they carry KOReader's files, this one carries KOAssistant's. On the other device such a note opens in KOReader's own window, with the same words.

**Settings** you bring over once, with a backup ([below](#backup-restore-and-reset-beside-a-sync)); from then on each device keeps its own.

Which version of an X-Ray you see goes by how far you have read on that device, as always. The versions built ahead are on all of them.

### Notebooks

Your [notebooks](Conversations-Notebooks-and-Export#notebooks) hold what you wrote yourself, so they sync only once you say so: turn on **Notebooks** under [What to Sync](#choosing-what-syncs). Doing it on one device is enough for all of them.

- **You wrote into the same notebook on two devices?** Each gets what was written on both. What you took out of it on one device goes on the other too. Of an entry you changed on both, the lines of both are there: where you changed the same line, the two versions stand one under the other.
- **Each device keeps its notebooks where it always did**: beside the book, in KOAssistant's folder, or in a folder of yours, such as an Obsidian vault. The lines at the very top of the file stay its own: the line with the book's title, and in such a folder the properties, those you added too.
- **To delete a notebook on all your devices, tap Delete Notebook** (or empty it in KOAssistant's editor). One whose file is only missing on a device comes back at the next sync.
- **While a notebook is open in the editor**, nothing changes in it. What is new for it comes once you have closed it.
- **What you change in it with another app**, Obsidian for example, KOAssistant sees when you open the book or tap **Sync Now**.
- **Another app already syncs the folder with your notebooks** (Obsidian Sync, Syncthing)? Then leave **Notebooks** off here.
- **The notebook of a book you deleted** stays on this device.

## Choosing what syncs

All of the left column above syncs, for all your books, until you say otherwise (only notebooks wait until you turn them on): **Settings → Backup, Sync & Reset → Sync Between Devices → What to Sync**. The same page opens from **Settings → Privacy & Data**, from the question before the first sync, and from the window of the [Sync Now tile](#sync-now-on-a-panel-or-a-gesture).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/what-to-sync.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/what-to-sync.png" width="300" alt="The page What to Sync: chats and saved results are on, notebooks are off, all books sync but those that are off, and a folder with the name Private is off"></a><br>
<sub>KOAssistant 0.27.0</sub>

| Row | What it does |
|---|---|
| **Chats**, **Saved Results** | Off means none of them, of whatever book |
| **Notebooks** | Off as shipped. On means the [notebooks](#notebooks) of all books that sync |
| **Which Books** | **All** (as shipped): every book except those you turn off. **Only chosen ones**: no book except those you turn on |
| **General Chats**, **Library Chats** | The chats without a book, and those about several books. Under **Only chosen ones** they are off until you turn them on |
| **Books From Other Devices** | Books in the cloud folder that you have not opened on this device. A tap on one deletes what the folder has of it, after a question. The devices that have it keep it |
| **With Their Own Setting** | The books, groups and folders you turned on or off. A tap on one changes it |
| **Turn Off for a Book, Group or Folder…** (**Turn On …** under **Only chosen ones**) | Adds one. A folder stands for every book in it and in its subfolders, those you have not opened yet too |

A book, a group and a folder have the same choice in their own settings: **Privacy & Data → Sync between devices**. The row is there once this device syncs.

- **What you turn off stays on your devices.** In the cloud folder it is deleted at the next sync, after this device has received what was new there. A question says so before. Turn it on again, and each device uploads what it has.
- **Your choice applies to all your devices.** Each one takes it over at its next sync, before it uploads anything, and shows it on the same page, where you can change it too. The last change counts. When you chose differently on two devices before they synced, the choice that syncs less counts.
- **A book is recognized by its file.** Its name and its folder may differ on each device. Groups and folders themselves do not sync: what you choose for one here reaches your other devices as the choice for each book that is in it here.
- **A choice stays until you change it**, for that book, its group or its folder. When you rename the folder on a computer, take a book out of the group or restore an older backup, nothing is turned on again by that.
- **A book's own choice comes before its group's, and the group's before the folder's.** So you can turn a folder off and leave one book in it on: the question before it says how many of its books stay on.
- **A whole group:** a book you turned off itself stays off when you turn its group on. When you turn a group off, all its books are off. The question tells you how many books have their own choice.

What the cloud folder may still say about a book you turned off: an X-Ray can contain names and facts from the earlier books of its series ([Entries from other books](Book-Groups-and-Series#entries-from-other-books)), so turn off the whole group to leave those out too. A library chat can be about several books. The title of a book that is off is not in the list of books there, only a code made from its file.

## Work on two devices before they synced

You chat on your e-reader on Monday, without Wi-Fi. On Tuesday you go on with the same book on your phone. On Friday both find a connection. Nothing is lost, whichever comes first: a sync does not let the newest file win. It compares each chat and each result by itself with what the device saw at its last sync.

| What happened | After both have synced |
|---|---|
| A chat or a result is new on one device | Both have it |
| It changed on one device | Both have the changed one |
| The same chat went on in both places | Two chats, each whole; one is called "... (other version)" |
| You renamed or starred a chat here and went on with it there | One chat with both |
| You wrote into the same [notebook](#notebooks) in both places | One notebook with both |
| The same result was made on both, a recap for example | The one that reaches further into the book stays in its place; the other becomes a pinned answer, "... (other version)" (an AI Wiki entry or a quiz: the newer one stays) |
| Two different X-Rays of one book | The one that reaches further shows; the other is among the earlier versions on the device where it was made |
| Deleted on one device | Deleted on the other too, unless it was changed there since |

An empty or missing cloud folder is never taken for a deletion: the next sync of each device fills it again. A chat that is open in a window or waits for an answer is uploaded as it is; what is new for it from another device comes once you have closed it. An X-Ray that is being made is left for the next sync.

This is made for one reader with several devices. Everybody who uses the folder gets everything in it.

## Backup, restore and reset beside a sync

A sync keeps your chats and results the same everywhere, again and again. A [backup](Backups-and-Updates#backup-and-restore) carries whatever you select, the settings, groups, notebooks and API keys too, once, when you want it. They get along: what a backup brought and what the cloud folder has are recognized as the same, so nothing arrives twice.

- **A new device, set up like the first one.** Create a backup with **API Keys** selected as well, and select **Upload to the cloud folder**. On the new device, open **Restore from Backup → Backups in the cloud folder…**, choose the same folder, and restore the backup ([Moving to another device](Backups-and-Updates#moving-to-another-device)). Then tap **Sync Now** there. The books may lie in other folders on the new device.
- **Only the API keys.** Select nothing but **API Keys** in **Create Backup**, and restore that backup on the other device. Its settings stay as they are. Delete the backup afterwards, in the cloud folder too: it holds the keys as plain text.
- **The same settings again, later.** Another backup with only **Settings** and **Actions** selected does it. Nothing keeps settings in step by itself.

What each step means for the other devices:

| What you do | On this device | On your other devices |
|---|---|---|
| Delete a chat, a result, or a notebook that syncs | It is gone | Gone at their next sync, unless it was changed there since |
| **Delete all** in Chat History, or of a book's results | They are gone; the question says that your other devices delete them too | The same |
| Reset Settings → **Clear all chat history** | The sync is turned off first, then the chats are gone here | They keep their chats. **Sync Now** asks whether to sync again, and then the chats come back here |
| **Quick: Settings only** | The folder and **What to Sync** stay; **Automatic Sync** and **Upload Backups to the Cloud Folder** are turned off | Nothing |
| **Quick: Fresh start** | The sync is off, and there is no cloud folder until you choose one again; chats and results stay, and so does what you chose for a book, a group or a folder under **What to Sync** | Nothing |
| Restore a backup | You have what the backup held. The next sync brings back what it lacked (**Automatic Sync** waits until you have restarted KOReader) | They get what the backup had and they did not. Nothing is deleted |
| Delete a book in KOReader | Its chats and results go with it. If you put the same file back, open it and sync, they return | Nothing |

The choice of the folder is never in a backup, so a restored device does not start to sync by itself. What you chose under [What to Sync](#choosing-what-syncs) for all books is not in one either: a new device takes it from the cloud folder at its first sync, before it uploads anything.

## With a file sync of your own, such as Syncthing

What KOAssistant keeps for a book lies in the book's `.sdr` folder, beside KOReader's own files. If an app carries your books **with their `.sdr` folders** from device to device, that data travels along, and there is nothing to set.

- **What travels:** the book's chats and their pictures, its X-Rays with the earlier versions, its saved results and pinned answers, the names you corrected, its own settings, and its notebook if it is saved with the book.
- **What does not:** general and library chats, groups, and all other settings. They are in KOReader's settings folder, and that one belongs to each device. A [backup](#backup-restore-and-reset-beside-a-sync) brings them over.
- **Books on a new device** show their chats and results as soon as you open them. The lists of all books (Chat History, the saved results) have a book once you opened it on that device, or all at once after **Settings → Backup, Sync & Reset → Data Indexes → Rebuild Data Indexes** ([Data indexes](Backups-and-Updates#data-indexes)).
- **You used the same book on two devices before the app ran?** Of a file that changed on both, such an app keeps one version and puts the other beside it, with "conflict" in its name. KOAssistant joins the two when you open the book, by the rules [above](#work-on-two-devices-before-they-synced), and removes the extra file. Nothing is lost; only a chat you had deleted on one of them may be back. For the book's own settings the version the app kept counts.
- **Let the app finish** before you open a book on the other device.
- **Another place for the `.sdr` folders** (KOReader's Book metadata location): the app has to carry that folder. It works best beside the books; in KOReader's settings folder they are found by the book's path, which is seldom the same on two devices.

Use one of the two for your books, such an app or the cloud folder. With both, a chat you deleted may come back.

## Privacy

- The folder holds your chats and results, and your notebooks once you turned them on, as plain text files. Whoever can open the folder can read them, and so can the cloud's provider.
- What the sync puts there contains no API keys, no settings, no password, and no names of your folders. It does contain the titles and authors of the books that sync. You can [leave out](#choosing-what-syncs) books, groups, folders, all chats or all saved results, or sync only the books you choose.
- A [backup](Backups-and-Updates#backups-in-the-cloud-folder) you upload contains what you selected for it, your settings too, and the API keys if you selected them. It is not encrypted either.
- The server's address, user name and password stay in KOReader's Cloud storage. KOAssistant remembers which server and which folder, nothing more.
- What you allow an AI to see is another matter: a book whose text is on **Never** ([Privacy and Data](Privacy-and-Data#per-book-values)) still syncs its chats and results to your own folder, unless you turn it off under **What to Sync**. The other way round, a book that is off there can still be sent to an AI provider, by its privacy values.

## When it does not work

The message at the end says what was wrong and what to do. Some that need a word more:

- **"This requires KOReader's Cloud storage plugin …"** Update KOReader, or enable the plugin in KOReader's Plugin management.
- **"The cloud server refuses further requests for now."** Some servers shut a user out for a while after a wrong password was tried several times (Koofr for an hour). Correct the password in KOReader's Cloud storage, then wait.
- **"The connection was interrupted."** Nothing came through for fifteen seconds, or the server ended the connection. The other books are synced all the same, and **Sync Now** tries this one again. All chats of one book are one file, so a book with very many chats meets this first.
- **"Another device uses a newer version of KOAssistant."** Update KOAssistant on this one; until then its data stays as it is.
- **A book's chats do not arrive.** Open the book on this device once, then sync. If they still do not come, look at [What to Sync](#choosing-what-syncs): the book, its group or its folder may be off. If it is on, the two devices have different files of that book.
- **"Notebooks: The folder you chose for notebooks was not found."** It is the folder under **Settings → Saving & Exporting → Notebook → Save Location**: a memory card that is not in, or a folder that was moved. Nothing was deleted. The next sync goes on once the folder is there again or you chose another one.
- **Starting over.** Tap **Turn Off Sync** on every device, delete the sync's files in the folder (the `.lua` files), and tap **Sync Now** on each device: every device uploads what it has, and nothing is deleted.

The files in the folder (`koassistant_books.lua` and, for each book, `koassistant_<code>_chats.lua`, `_results.lua`, `_ahead.lua` and `_notebooks.lua`) are written by the sync and are not made to be edited. The folder `koassistant_backups` beside them holds uploaded backups.

## Related

- [Backups and Updates](Backups-and-Updates): backup, restore, reset, and where each file lies on the device.
- [Conversations, Notebooks and Export](Conversations-Notebooks-and-Export): chat history, and notebooks in a folder of your own.
- [Artifacts and Caching](Artifacts-and-Caching): the saved results that sync.
- [Using X-Ray](Using-X-Ray): checkpoints and versions of an X-Ray.
