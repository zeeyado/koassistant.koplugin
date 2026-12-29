# Backups and Updates

How KOAssistant updates itself and how to update it by hand, what the update checker does, and the backup, restore, index-repair and reset tools under **Settings → Backup, Sync & Reset**. Keeping chats, saved results and notebooks the same on several devices has a page of its own: [Sync Between Devices](Sync-Between-Devices). The lists of what gets backed up, restored, preserved by an update and kept by a settings reset all come from one place in the plugin, its storage registry, so the flows cannot drift apart.

## Updating the plugin

### Automatic update, one tap

When KOAssistant detects a new version (on startup, or from a manual check), the release notes dialog has an **Update Now** button. Tap it and the plugin does everything:

1. Downloads the release zip from GitHub and checks it against the release's size and checksum, so a cut or damaged download never replaces your plugin. Slow Wi-Fi gets up to 10 minutes.
2. Extracts it to a staging folder and verifies the new version (`_meta.lua` and `main.lua` present, version as expected).
3. Preserves your configuration files: `apikeys.lua`, `configuration.lua`, `custom_actions.lua`, `custom_models.lua`, and custom `behaviors/` and `domains/` folders (a linked folder keeps its files). Your files are checked before anything is deleted; a file that cannot be carried over keeps the old folder in place and tells you where it is.
4. Swaps the old plugin folder aside and moves the new version into place; if the swap fails, the previous version is restored.
5. Restores your configuration files into the new version.
6. Asks you to restart KOReader.

The button appears in the original and the translated release-notes viewers, so you can read the notes in your language and update from the same dialog. An update always runs the updater you already have installed, which is why each release also tests that the previous release's updater installs it.

If you installed by cloning the git repository, the button does not appear: the updater never replaces a git checkout. Use `git pull` (below).

### What is safe during updates

Your settings and data are not touched by an update, automatic or manual:

- all settings (provider, model, features, privacy and the rest) live outside the plugin folder;
- API keys entered in Settings live outside the plugin folder;
- chat history, notebooks and saved results live in KOReader's settings and sidecar files;
- backups, exports and generated images live under KOReader's data folder (`koassistant_backups/`, `koassistant_exports/`, `koassistant_images/`), next to `koassistant_fonts/`, the Markdown view's copies of the fonts it draws Arabic, Hebrew, Devanagari and emoji with (not part of a backup; refilled when needed).

The updater also preserves the optional files inside the plugin folder listed above.

### Manual update

If you prefer to update by hand, or are updating from a version without the updater:

**Extract over the existing folder (recommended).** New and changed files are overwritten, your configuration files are untouched.

1. Download `koassistant.koplugin.zip` from the [latest release](https://github.com/zeeyado/koassistant.koplugin/releases) → Assets.
2. Connect the device over USB, or use a file manager on Android.
3. Extract the zip directly over the existing `koassistant.koplugin` folder in the plugins folder (Kobo `/mnt/onboard/.adds/koreader/plugins/`, Kindle `/mnt/us/koreader/plugins/`, Android `/sdcard/koreader/plugins/`, macOS `~/Library/Application Support/koreader/plugins/`, Linux `~/.config/koreader/plugins/`). When asked about existing files, choose Replace, Overwrite or Merge. Merge keeps files from older versions beside the new ones; they do no harm, but deleting the old folder first, after copying out your own files (the ones an update preserves, listed above), leaves only the current ones.
4. Eject the device and restart KOReader.

On some file managers "extract here" into the plugins folder merges into the existing folder on its own; on others you drag the extracted folder over the existing one and confirm the overwrite.

**Clean install, if you have problems.** This deletes the old plugin folder, so back up your own files first:

1. Back up any files you created inside the plugin folder: `apikeys.lua` (if you use file-based keys), `configuration.lua`, `custom_actions.lua`, `custom_models.lua`, and your `behaviors/` and `domains/` folders.
2. Delete the existing `koassistant.koplugin` folder.
3. Extract the new zip into the plugins folder.
4. Copy your files back into the new folder.
5. Restart KOReader.

Keys entered in Settings are stored elsewhere and survive a clean install; only a file-based `apikeys.lua` needs backing up.

**Git pull, for developers.** In a cloned repository, `git pull` in the plugin folder gives you the latest development version, unreleased changes included. The updater detects a git checkout (a `.git` folder, or the `.git` file of a worktree or submodule) and never installs over it.

## Update checking

### Automatic check

By default KOAssistant checks for updates at most once a day, about 20 seconds after KOReader starts and only when Wi-Fi is on, deferred so it never competes with opening your book.

1. About 20 seconds after start, the check runs silently in a subprocess with an 8-second timeout; a check that already succeeded within the last 24 hours is skipped before any network work; with Wi-Fi off it is skipped entirely. Opening or closing a book starts the plugin again and can schedule another check, under the same rules.
2. If a new version exists, a dialog shows the current and the latest version, the full release notes with clickable links, **Update Now** (hidden for git checkouts and when the release has no zip), **Visit Release Page**, **Translate** (shown when you have a non-English interaction language) and **Later**.
3. If a response is streaming when the update is found, the dialog waits until streaming ends.

The check compares your installed version with GitHub's releases, pre-releases included, by semantic version (it strips `v` and `v.` prefixes and picks the highest version, not the newest entry). A failed check (Wi-Fi on, but GitHub unreachable) is tried again at the next KOReader start, or when you next open or close a book once 30 minutes have passed, never sooner; the 24-hour timestamp is recorded only on success, and a manual check is never held back.

To turn the automatic check off: **Settings → About & Updates → Check for Updates on Startup** (About & Updates is the last page of the settings). Or set `auto_check_updates = false` in the `features` table of `configuration.lua` and restart KOReader; a choice made in the menu wins over the file ([Advanced Configuration and Development](Advanced-Configuration-and-Development#configurationlua)).

### Manual check

**Settings → About & Updates → Check for Updates** always shows a result, an update or "You are running the latest version", with a longer 15-second timeout. A version newer than the latest release says "You are running a development version". Pre-releases order as alpha < beta < rc < release, and a final release outranks its own pre-releases.

## Where KOAssistant keeps your data

Everything is on your device, in three places. The table also says what goes into a [backup](#backup-and-restore) and what [Sync Between Devices](Sync-Between-Devices) keeps the same on all of them, unless you [chose less](Sync-Between-Devices#choosing-what-syncs). KOReader's data folder is `.adds/koreader/` on a Kobo (a hidden folder when the device is plugged into a Mac or a Linux computer) and `koreader/` at the top of the storage on Android and Kindle; its settings folder is `settings/` inside it. A book's `.sdr` folder sits beside the book, or in KOReader's `docsettings` or `hashdocsettings` folder, by KOReader's Book metadata location setting.

| What | Where | In a backup | Synced |
|---|---|---|---|
| Settings and menus, the actions, domains and behaviors made in the app, API keys entered in Settings | settings folder: `koassistant_settings.lua` | yes, under **Settings**, **Actions**, **Domains & Behaviors** and **API Keys** | no |
| General and library chats | settings folder: `koassistant_general_chats.lua`, `koassistant_library_chats.lua` | yes, under **Chats** | yes |
| General and library pinned answers | settings folder: `koassistant_pinned_general.lua`, `koassistant_pinned_library.lua` | yes, under **X-Rays & Saved Results** | yes |
| Groups, and the settings you made for folders ([Folder Settings](Book-Settings-and-Book-Hub#folder-settings)) | settings folder: `koassistant_book_groups.lua`, `koassistant_folder_settings.lua` | yes, under **Groups & Book Settings** | no |
| A book's settings (its Book Settings picks, its privacy values) | the book's `.sdr` folder: `koassistant_book_settings.lua` | yes, under **Groups & Book Settings** | no |
| A book's chats | `.sdr`: `koassistant_chats.lua` | yes, under **Chats** | yes |
| Images in the chats of an EPUB: parts of a page and images you picked ([Select from Page Image](Select-from-Page-Image#the-image-in-a-saved-chat)) | `.sdr`: `koassistant_chat_pictures.lua` | yes, under **Chats** | no |
| A book's saved results (X-Rays, summaries and the rest), its X-Ray checkpoints built ahead, the names you gave X-Ray entries, its pinned answers | `.sdr`: `koassistant_cache.lua`, `koassistant_xray_ladder.lua`, `koassistant_user_aliases.lua`, `koassistant_pinned.lua` | yes, under **X-Rays & Saved Results** | yes |
| Earlier versions of a book's X-Ray | `.sdr`: `koassistant_xray_checkpoints.lua` | yes, under **X-Rays & Saved Results** | no |
| A book's notebook | `.sdr`: `koassistant_notebook.md` by default; or `koassistant_notebooks/` in the data folder; or a folder you pick ([Save Location](Conversations-Notebooks-and-Export)) | yes, under **Notebooks** | once you [turn them on](Sync-Between-Devices#notebooks) |
| The name index behind the X-Ray underlines | `.sdr`: `koassistant_xray_index.lua` | no, it is built again from the book | no |
| The series, authors and keywords your books name, for [groups made from them](Book-Groups-and-Series#creating-a-group) | settings folder: `koassistant_book_details.lua` | no, they are read again from the books | no |
| The cloud folder of this device, the backups still to be uploaded, and what the last sync saw ([Sync Between Devices](Sync-Between-Devices)) | settings folder and `.sdr`: `koassistant_sync.lua` | no, they are this device's own | no |
| What you chose under **What to Sync** for all books ([Choosing what syncs](Sync-Between-Devices#choosing-what-syncs)); for a book, a group or a folder it is with their settings | settings folder: `koassistant_sync.lua` | no; what you chose for a book, a group or a folder: yes, under **Groups & Book Settings** | yes |
| Exported chats and results | data folder: `koassistant_exports/`, or a folder you pick | no | no |
| Generated images | data folder: `koassistant_images/` | no | no |
| Backups | data folder: `koassistant_backups/`; uploaded ones also in `koassistant_backups` in your [cloud folder](#backups-in-the-cloud-folder) | no | no |
| Your own files: `apikeys.lua`, `configuration.lua`, `custom_actions.lua`, `custom_models.lua`, `behaviors/`, `domains/` | the plugin folder | yes, with the row they belong to ([below](#what-a-backup-holds)) | no |

**Moving a book.** When KOReader moves, renames or copies a book, or a folder of books, the files in its `.sdr` folder go with it and every browser follows. A move made outside KOReader (over USB, by a sync tool) carries them only if the tool moves the `.sdr` folder too; **Rebuild Data Indexes** below finds them again.

**Deleting a book.** When you delete a book in KOReader, the KOAssistant files in its `.sdr` folder are deleted with it, as KOReader deletes the book's highlights and notes: its chats, saved results, pinned items and settings. Its **notebook is kept**: a notebook stored beside the book is moved to `koassistant_notebooks/` in the data folder under the book's name, a message says so, and **Browse Notebooks** lists it as a book that is not on this device, where you can read or delete it (an empty notebook is not kept). A notebook already in the notebooks folder or in a folder of your own stays where it is, and so do generated images and exports. Two limits: a whole folder deleted in KOReader takes the notebooks stored inside it along, as it takes KOReader's own; and a kept notebook is not attached again by itself when the book returns. To keep a chat or a result from a book you are about to delete, export it first ([Conversations, Notebooks and Export](Conversations-Notebooks-and-Export)).

## Backup and restore

A backup is one file with KOAssistant's data and settings, as they were at one moment. Create one before a big change, as a safety copy, or to set up another device like this one. It is saved on your device, and also in your [cloud folder](#backups-in-the-cloud-folder) if you want. KOAssistant can create them [automatically](#automatic-backup).

### What a backup holds

**Create Backup** has eight rows, and the window of a backup shows the ones it holds. You select them one by one, when you create a backup and again when you restore it, so one file can serve for a whole device and for a single thing.

| Row | What it holds |
|---|---|
| **Settings** | the settings in the menus: provider and model, languages, windows and their buttons, privacy, and added providers and models; the files `configuration.lua` and `custom_models.lua`, if they exist |
| **Actions** | custom actions, changes to built-in actions, the action menus and the panels; the file `custom_actions.lua`, if it exists |
| **Domains & Behaviors** | custom domains and behaviors, created in the app or as files (hidden files, such as a macOS `._name.md`, are left out) |
| **Groups & Book Settings** | your groups, and the settings of single books, groups and folders |
| **Chats** | all saved chats, with or without a book, and the pictures in them |
| **X-Rays & Saved Results** | for each book: the X-Ray with its earlier versions and the checkpoints built ahead, other saved results, pinned answers and corrected names; the general and library pinned answers too |
| **Notebooks** | all KOAssistant notebooks, including those of deleted books |
| **API Keys** | API keys, the file `apikeys.lua`, if it exists, and the sign-in of an OpenAI subscription, all as plain text |

**Not in a backup:** an imported story guide, generated images and exports. KOReader's own highlights, notes and reading positions are not KOAssistant's and stay where KOReader keeps them. The table [above](#where-koassistant-keeps-your-data) says it file by file.

### Creating a backup

1. **Settings → Backup, Sync & Reset → Create Backup**.
2. Select what to include. A long press on a row says what it holds. Everything is selected at first, except the API keys.
3. With KOReader's Cloud storage plugin there is one more row, **Upload to the cloud folder** ([below](#backups-in-the-cloud-folder)).
4. Tap **Create Backup**. The backup is saved in `koassistant_backups/` in KOReader's data folder, as a `.koa` file with the date, the time and the device in its name.

With many books it takes a moment; a tap on the message cancels it, and then no file is left behind. The last message names what is missing in the backup: the data of a book whose file is not there (on a memory card that was taken out, for example), or a file that could not be read. Such a backup is marked as incomplete in the list, and the row **⚠ Not included** in its window names the same files again.

Anyone with access to a file with API keys can use them. Select that row only for a file you keep to yourself, and delete the file when you no longer need it.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-create.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-create.png" width="360" alt="Create Backup: a row with a checkbox for each kind of data, everything selected except the API keys, and a row to upload the backup to the cloud folder"></a><br>
<sub>KOAssistant 0.27.0</sub>

### Automatic backup

**Settings → Backup, Sync & Reset → Automatic Backup** creates a backup by itself once a day, a week or a month. It is off as shipped; the [Setup Wizard](Setup-Gestures-and-Panels#setup-wizard) asks about it, once after an update too, and recommends **Weekly**. It contains everything except the API keys. The first one is created as soon as you turn it on, the next ones shortly after KOReader is started, a book is opened or the device wakes up. All of them are created in the background, so you can go on reading meanwhile.

- **The last three are kept**, older automatic ones are deleted. A memory card with books may have been missing when these were created, so two others can stay as well: the last one that is complete, and an older one that is clearly larger than all of these.
- **Backups you create yourself** are never deleted automatically.
- In the list they are marked as automatic. If one could not be created, or is incomplete, a message says why.

### Backups in the cloud folder

A backup can also be stored in a folder on your own cloud server. There it is safe if the device is lost or broken, and your other devices can restore it. This uses KOReader's Cloud storage plugin (WebDAV, Dropbox or FTP; KOReader 2026.07 or newer), and it is the same folder as for [Sync Between Devices](Sync-Between-Devices#setting-it-up). You do not have to sync for it: a folder chosen here is used for backups only.

- **Upload one backup**: in **Create Backup**, select **Upload to the cloud folder**. A backup that is on the device already has a row of the same name in its window. If no folder is set yet, you choose one first.
- **Upload every new backup**: turn on **Settings → Backup, Sync & Reset → Upload Backups to the Cloud Folder**. Automatic backups are then uploaded too.
- **Restore one**: **Restore from Backup → Backups in the cloud folder…** shows the backups of all devices that use the folder. Tap one, then **Download**. It is then in the list of this device too, and its window opens, where you select what to restore.
- **Delete one**: **Delete** in its window there deletes it in the cloud folder only. The copy on this device is kept.

Without a connection a backup is uploaded later, automatically, as soon as there is one (unless you turn **Upload Backups to the Cloud Folder** off before that). If an upload fails halfway it is tried again later, three times at most; then a message says so. After you choose another cloud folder, the latest automatic backup and all new ones are uploaded there; upload older ones from their windows. Of this device's automatic backups as many are kept in the cloud folder as on the device. One that you uploaded yourself stays until you delete it, and those of your other devices are not touched.

You can cancel an upload or a download with a tap on the message. (On a Mac, KOReader does not respond until the file is transferred.)

**Backups are not encrypted.** Anyone with access to the folder can read them, and so can the cloud's provider. Before a backup with API keys is uploaded, a question says so. Automatic backups never contain API keys.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-cloud.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-cloud.png" width="300" alt="The backups in the cloud folder: those of this device and of another one, with their dates and sizes, most of them automatic"></a><br>
<sub>KOAssistant 0.27.0</sub>

### Restoring

1. **Settings → Backup, Sync & Reset → Restore from Backup** (or **View Backups**, which opens the same list). The newest is at the top. Tap one. **Backups in the cloud folder…** at the end of the list shows the ones in your [cloud folder](#backups-in-the-cloud-folder).
2. Its window shows its size, the device and the version it was created with, and a row for everything in it. All rows are selected at first; tap the ones you do not want to restore.
3. Pick **Replace** or **Merge**:
   - **Replace** sets the selected items back to the state in the backup; what was added later is removed. Books without data in the backup are not changed. This is the way back to an earlier state, and the one selected at first for a backup created on this device.
   - **Merge** adds the selected items to the existing ones. If a setting exists in both, the value from the backup is used. This is the way to bring one device's data to another, and the one selected at first for a backup created on another device.
4. Tap **Restore**. At the end, restart KOReader (the last window offers it) for all changes to take effect.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-list.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-list.png" width="300" alt="The list of backups with their dates and sizes: one created by hand, automatic ones, a restore point, and the way to the backups in the cloud folder"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-window.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/backup-window.png" width="300" alt="The window of a backup: where it was created, Replace or Merge, a checkbox for everything in it, and a row to upload it to the cloud folder"></a><br>
<sub>KOAssistant 0.27.0</sub>

**A restore can be undone.** Before anything is changed, a restore point is created: a copy of the items the restore is about to change, API keys only when you restore keys. Restore points are in the same list, marked as such, and are deleted after a week, all but the latest one. Restore one with **Replace**, and everything is as it was before.

**When something goes wrong.** A restore that fails, because the storage is full for example, returns everything to its previous state by itself and says so. If KOReader is closed during a restore (the battery is empty, the app is killed), the next start undoes it and a message says so; then restore the backup again. If a file cannot be put back, because its memory card is gone, the message names it and the folder with its previous content, `koassistant_backups/previous_files_<date>_<time>/`; that folder stays until you delete it.

**Not while something is running.** A restore does not start during a sync, while there are unfinished or unopened [background tasks](Chat-Windows#background-tasks), or while an X-Ray is being updated in the background; a message says which it is.

**Your own files.** Where a backup has no `configuration.lua`, `custom_models.lua`, `custom_actions.lua` or `apikeys.lua`, the one on the device stays, even with **Replace**, and the last window says so. With **Merge** the one on the device always stays: two files you wrote yourself cannot be joined. The last window says where the backup has a different one, and of `apikeys.lua` the keys you do not have yet are added to your settings.

**What Merge does with each thing:**

- **Settings**: if both have a value, the one from the backup is used. Lists you add to (favorite models, custom providers and models, Ollama servers) are joined, and so are the reasoning settings of single models.
- **Actions, menus, domains, behaviors, groups**: yours and the backup's are both there. One that both have, by its name or its words, takes the backup's version. A book that uses one of them goes on using the right one.
- **The settings of a book, a group or a folder**: joined one by one, the backup's value where both have one.
- **Chats**: joined one by one, with their pictures. A chat that went on in both places becomes two chats, each whole.
- **X-Rays**: of two different ones, the one that reaches further into the book shows, and the other is among its earlier versions. No earlier version and no checkpoint built ahead is lost.
- **Other saved results**: of two different ones, the one that reaches further into the book stays in its place and the other becomes a pinned answer; of two quizzes or AI Wiki entries the newer one stays. It is the same way as [in a sync](Sync-Between-Devices#work-on-two-devices-before-they-synced).
- **Notebooks**: a notebook that is different on both sides becomes one with both texts in it.
- **API keys**: the keys of both are kept. If a provider has several, the one selected in the backup is used.

**Books are found by the file itself**, not by where it lies: a backup finds its books in any folder and under any name, also ones you have not opened yet on this device. It looks in KOReader's home folder and the folders below it, for a minute at most. The last window names the books it did not find. Copy such a book to the device, open it once, then restore again with **Merge**. Only what belongs to a folder goes by the folder: the settings of a folder this device does not have are left out, and a group that follows such a folder arrives with its books but follows nothing.

**What stays this device's own** when the backup comes from another device: its text sizes, the folders it scans, and where it keeps notebooks and exports. A device that has none of these yet takes over what fits it. Whether a device syncs or uploads its backups by itself is never taken from a backup: you turn that on on each device.

### Managing backups

The list shows every backup with its date and size, the name of the device if it was created on another one, and all of them together in its title. In a backup's window, **Delete** removes the file from this device, and **Upload to the cloud folder** (with KOReader's Cloud storage plugin) puts a copy in your [cloud folder](#backups-in-the-cloud-folder). A backup from another device appears as soon as its `.koa` file is in `koassistant_backups/`.

A `.koa` file is an ordinary archive (tar.gz) with your settings and content as text files and a `manifest.json` that says what is in it.

### Moving to another device

1. Create a backup on the first device. To set up the new one just like it, select **API Keys** as well.
2. Bring it to the other device:
   - **Through the cloud folder**: select **Upload to the cloud folder** when you create it. On the other device, add the same server in KOReader's Cloud storage, then open **Restore from Backup → Backups in the cloud folder…** and choose the same folder.
   - **As a file**: copy the `.koa` file into `koassistant_backups/` in KOReader's data folder on the other device (over USB, with a sync tool, with any cloud app).
3. Restore it there and restart KOReader.

This is also the way to test a new version with your real settings, and to use the request inspector on a computer ([Advanced Configuration and Development](Advanced-Configuration-and-Development)).

**Only the API keys:** select nothing but **API Keys** in Create Backup, or restore a full backup with only that row selected. The other device gets the keys, and nothing else changes there. Delete such a backup when you no longer need it, in the cloud folder too.

A backup is a copy of one moment: what you change afterwards stays on the device where you changed it. To keep chats, X-Rays and other saved results the same on all your devices, use [Sync Between Devices](Sync-Between-Devices). It also says how a backup, a restore and a reset behave beside it.

### Backups from older versions

A backup created before version 0.27 can be restored as before. It finds its books only in their original folder, and it does not contain X-Rays, saved results or notebooks. Its settings are brought up to date on the way, as an update would do it. Create a new backup after updating.

An action without a name or a prompt, and changes to a built-in action that no longer exists, are skipped in a restore, and the last window says so.

## Data indexes

The global browsers (artifacts, chats, notebooks, pinned items) run on small device-local indexes, while the data itself lives in the book's `.sdr` sidecar folder, wherever KOReader's Book metadata location setting keeps it (beside the book, or in KOReader's `docsettings` or `hashdocsettings` folder); after a change of that setting, each KOAssistant file moves to the new place the first time it is read. If you move or delete books outside KOReader, or sync sidecar files between devices ([with Syncthing, for example](Sync-Between-Devices#with-a-file-sync-of-your-own-such-as-syncthing)), the indexes can drift from what is on disk. Two tools keep them right, and a light self-heal runs on its own: each time you open a book, that book's entries in all four indexes are refreshed shortly after it loads, so synced or restored data becomes visible through normal reading.

- **Settings → Backup, Sync & Reset → Data Indexes → Validate Data Indexes** checks the four indexes for stale entries (books moved or deleted outside KOReader), repairs count mismatches and removes entries whose book file no longer exists.
- **Settings → Backup, Sync & Reset → Data Indexes → Rebuild Data Indexes** does the reverse: it finds books whose KOAssistant data is on disk but not in this device's browsers (after a sync, a restore or a migration), from your reading history, KOReader's central sidecar locations and the scan folders below; heals their entries; then prunes stale ones. It never wipes an index. Books on unmounted storage get pruned; run it again with the storage mounted. On a large library it takes a while, and it ends with a report: books checked, books with data, per-index totals, stale entries removed, synced sidecars that matched no local book.
- **Settings → Backup, Sync & Reset → Data Indexes → Index Scan Folders** points the rebuild at your synced book folders. A rebuild, and a backup gathering the data of your books, scan only these folders; folders absent on this device are skipped. A local scan, nothing leaves the device, kept separate from the library folders, which follow Privacy & Data. A settings reset clears the list.
- **Settings → Backup, Sync & Reset → Data Indexes → Auto-Rebuild on Startup** (off by default) runs the rebuild after KOReader starts, at most once a day, in the background, and only when scan folders are configured.

## Reset settings

**Settings → Backup, Sync & Reset → Reset Settings...** holds the resets. A long press on a row shows what it resets and what it keeps.

- **Quick: Settings only**: resets the menu's settings (provider, model, temperature, streaming, display, export, dictionary, translation, reasoning, debug) and keeps API keys, your languages (the translation and dictionary languages included), your selections (behavior, domain, trusted providers, the X-Ray defaults, favorite models, toolbar buttons, the export folder, the actions ticked for **Gestures**), all actions, custom behaviors and domains, custom providers and models, KOReader's gesture assignments and chat history.
- **Quick: Actions only**: resets everything about actions (custom actions, edits to built-in actions, disabled actions, and every action menu: highlight, dictionary, selection, general, file browser and the Chat/Action window's lists, plus the tiles of the Quick Settings and Quick Actions panels) and keeps the rest, the panels you made included.
- **Quick: Fresh start**: resets all settings (your selections included), all actions, custom behaviors and domains, custom providers and models, and deletes the panels you made; keeps API keys and your subscription sign-in, your languages, KOReader's gesture assignments, chats, notebooks and saved results, and the settings of single books, folders and groups; removes the cloud folder from this device, so that nothing is synced or uploaded any more until you [choose one again](Sync-Between-Devices#setting-it-up) (the files in it stay); then offers the Setup Wizard, every topic of it (**Later** leaves it to **Run everything** in **Settings → Setup Wizard**), and deletes `koassistant_chats.backup` (the copy of chats an old version's chat import kept), if there is one.
- **Custom reset...**: a checklist of what to reset: settings, custom actions, action edits, action menus, custom providers and models, behaviors and domains, API keys (marked ⚠ when set to Reset). Tap each item to switch between Keep and Reset, then Reset Selected.
- **Clear all chat history**: deletes every saved conversation: book, general and library chats. This cannot be undone. With a [sync between devices](Sync-Between-Devices) set up, the sync is turned off here first, so your other devices keep their chats.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/reset-settings-menu.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/reset-settings-menu.png" width="360" alt="The Reset Settings menu"></a><br>
<sub>KOAssistant 0.26.0</sub>

The action manager (**Settings → Actions & Prompts → Manage Actions**) has a ☰ menu with the action-related resets, and every ordering manager (Manage Actions, Highlight Menu Buttons, Dictionary Window Buttons, Selection Menu Buttons, File Browser Buttons, Chat/Action Window Buttons, the page of all panels and each panel's list) has a ☰ menu with links to the others. When to reset, and which option fits which problem: [Troubleshooting](Troubleshooting#settings-reset).

## Related

- [Sync Between Devices](Sync-Between-Devices): the same chats and saved results on all your devices.
- [Troubleshooting](Troubleshooting): which reset fits which problem.
- [Getting Started](Getting-Started): the first, manual installation.
- [Privacy and Data](Privacy-and-Data): the library folders, which are not the index scan folders.
- [Advanced Configuration and Development](Advanced-Configuration-and-Development): `configuration.lua`, which the updater preserves.
