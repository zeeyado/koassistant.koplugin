# Troubleshooting

What to check when something does not work, in the order people usually need it: missing data, text extraction, fonts and icons, keys and connections, menus, and the reset options. Most problems are a setting that is still off or a kind of data set to Never; the first two sections cover almost all reports.

## Features not working or empty data

If Analyze Notes, Connect (With Notes), X-Ray or Recap seem to ignore your reading data: **highlights, notes, the notebook and the book's text are each asked for the first time an action wants them, and a kind set to Never is left out.** Check what you answered (Book Settings → Privacy & Data for the book) and **Settings → Privacy & Data** for all books (its page **Trusted Providers**, for a trusted provider); a refusal names which of the three it comes from. A highlight or note from a page after the one you are on is also left out while spoiler protection is on, and a notice says so ([Spoiler Protection](Spoiler-Protection#your-highlights-and-notes)). After an update from an earlier version every sharing switch starts on Ask, the ones that were on included ([Privacy and Data](Privacy-and-Data#upgrading-from-an-earlier-version)).

| Feature not working | What to check |
|---|---|
| Analyze Notes or Connect (With Notes) is refused ("needs highlights, which is set to Never") | Highlights set to Never for the book or for all books; set it to Ask or Allow |
| Connect (With Notes) ignores your notes | Notes and Notebook: answer Allow when it asks, or set them to Allow |
| Recap misses your highlights | Highlights: answer Allow when it asks (allowing Notes allows them too), or check for a Never. X-Ray does not use highlights: it reads the book's text only |
| X-Ray is refused ("needs book text, which is set to Never") | Book text set to Never for the book or for all books (**Settings → Privacy & Data → Book text**); set it to Ask or Allow, or use X-Ray (Simple) instead |
| Document Analysis or Document Summary is refused | Book text set to Never |
| Recap uses only the book's title | Book text: answer Allow when it asks, or check for a Never |
| Explain in Context or Analyze in Context use only the title | Book text: pick a text source in their popup and answer Allow, or check for a Never. If no popup opens, hold the action: **Source** says what a tap takes |
| Analyze in Context ignores your highlights or notes | Highlights; Notes adds your notes, Notebook your notebook: answer Allow when it asks |
| A custom action with `{highlights}` stays empty | Highlights (or Notes) allowed, and **Highlights** ticked on the action's page |
| A custom action with `{notebook}` stays empty | Notebook allowed, and **Notebook** ticked on the action's page |
| A custom action with `{book_text}` stays empty | Book text allowed, and **Book text** on Yes on the action's page |
| A custom action with `{summary_cache}`, `{analyze_cache}` or `{xray_cache}` stays empty | The book has that result, Book text is allowed, and **Saved results** is ticked on the action's page |

**Why:** personal data (highlights, notes, notebook, book text) is not shared with AI providers unasked: each kind is on Ask, the first action that wants it asks, and "Not for this book" in that question sets the book's value to Never. Book text, highlights, notes, the notebook and the text around what you tap can each be set for one book in **Book Settings → Privacy & Data** (and for a whole folder in its [Folder Settings](Book-Settings-and-Book-Hub#folder-settings)), and a book's Never wins over the value here, even for a trusted provider. The whole model is on [Privacy and Data](Privacy-and-Data).

Actions that use document text still work without it: they do not fail, the AI is told to use its training knowledge and to be honest about what it does not recognize. For well-known books that often gives reasonable results; for obscure works or papers, allow the book's text. With book text allowed and a provider and model that can use tools, Explain in Context and Analyze in Context can look up the passages they need (**Search the text** in their source popup) instead of sending all of it; see [Text Search](Reasoning-Web-Search-and-Text-Search#text-search).

**Quick fix:** in **Settings → Privacy & Data → Preset**, **Allow everything** sends every kind without a question, book text included; **Default (Ask)** brings the questions back. A preset leaves each book's own values alone, so a book set to Never stays that way.

**See what an action needs:** **Settings → Menus & Buttons → Emoji & Icons → Emoji Action Indicators** adds marks to each action's name showing what a tap on it will use (📄 🔍 🔖 📝 📓 📚 📊 🌐 ⚡; a kind set to Never carries no mark, or the mark crossed out when the action cannot run without it; the legend is on [Privacy and Data](Privacy-and-Data#seeing-what-an-action-uses)). It needs an emoji font, below.

## Text extraction not working

If Recap, Explain in Context, Analyze in Context or a custom action with `{book_text}` or `{full_document}` return empty or generic answers based only on the title (X-Ray is refused without it; X-Ray (Simple) is the alternative):

**Book text is asked for the first time an action wants it.** If you answered "Not for this book", the book's value is Never: Book Settings → Privacy & Data → Book text sets it back to Follow global or Allow. For all books:

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/troubleshooting-privacy-table.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/troubleshooting-privacy-table.png" width="360" alt="Privacy & Data, page 2: Text Extraction, with book text on Ask"></a><br>
<sub>KOAssistant 0.26.0</sub>

1. Open **Settings → Privacy & Data → Book text**.
2. Set it to Ask (the question comes back) or Allow (no question).
3. On Allow a notice explains the token cost; that is expected.

For a custom action, also check that **Book text** is on Yes on the action's page, and that its prompt uses a text placeholder (`{book_text_section}` or `{full_document_section}`).

Why it asks: extraction sends the book's content to the provider, raises token use and cost, some readers prefer AI knowledge only, and the content may be sensitive. Without it most actions degrade rather than fail: the AI is told that no document text was provided and asked to use its knowledge of the work, with a guard against inventing details for works it does not recognize. X-Ray, Document Summary and Document Analysis are the exception: they are refused when book text is Never ([Privacy and Data](Privacy-and-Data#when-an-action-is-blocked)).

**Quick check:** if a Recap or a context-aware highlight action answers from the book's title and author alone, the book's text was not allowed for that run. X-Ray shows the refusal with a button to the screen that holds the value.

**A PDF can have no text to send.** A PDF made of page images (a scan without a text layer) gives no text even with Book text allowed. In some other PDFs the text is damaged though the pages look fine: the file does not say which letters its signs are, and copying from it gives odd boxes. KOAssistant sends nothing of such pages. An X-Ray says "No readable text was found in these pages" and what works instead, and is not asked for; a checkpoint build passes over such a part and stops where no text comes after it, and an update leaves the X-Ray as it was. For any other action the message asks whether to send anyway, in which case the AI answers from its general knowledge, not the book. (At the beginning of a book the message says that there is no text before your position yet: the file is fine, read on.) A selection on such a page has no text either: an action you tap there says "There is no text in this selection" and sends nothing, and Translate Page says the same of the page. Both messages have a **Select from Page Image** button: tap a word or a figure there, mark a passage or take the whole page, and the AI gets an image of it ([Select from Page Image](Select-from-Page-Image)). With **Always do this in this book**, the last button of the first message, a long-press on such a page does it by itself from then on ([A long-press on the page](Select-from-Page-Image#a-long-press-on-the-page)). It helps as well in a PDF whose text comes out as the wrong letters. (RTL words whose letters only come in the wrong order are put right by themselves: [Languages](Languages#arabic-and-rtl-text-in-pdfs).) For the whole book, use an EPUB of it, or run the PDF once through an OCR tool on a computer: the copy has a text layer the plugin can read ([A whole scanned book](Select-from-Page-Image#a-whole-scanned-book)).

## Emoji font setup

Emoji icons in the plugin's menus and buttons (Emoji Menu Icons, Emoji Action Indicators) need an emoji font installed in KOReader, which ships none. The icons work in menus, the action manager, the X-Ray browser and chat-window buttons. The Markdown chat view needs no install: it draws emoji with the plugin's bundled copy of the same font. Plain Text windows, and the Minimal Popup when your View Mode is Plain Text, use KOReader's interface fonts, so they show emoji only once the font is installed.

**The short route:** **Settings → Menus & Buttons → Emoji & Icons → Emoji Font** installs the bundled Noto Emoji font into KOReader's fonts folder and enables it as a UI fallback font. KOReader uses it at once, without a restart, and the row shows the icons and asks whether you see them: **Yes, turn the icons on**. Once the font is there, or an emoji font of your own, a tap on the row asks the same any time (with the icons already on, its answers are **Yes** and **No, install the font again**, which copies the font once more). The row's label says where you are (Not Installed, Restart KOReader, Installed); a restart is needed only where your own **Additional UI fallback fonts** leave no room for one more until KOReader's next start, or after the font was copied again. The Setup Wizard's Icons question (**Settings → Setup Wizard**) does the same install. If the icons are on and no emoji font is there, the plugin offers the install once when it starts. The steps below are the same thing by hand.

**Step 1, install the font.** KOAssistant carries a copy in its own folder, `koassistant.koplugin/fonts/NotoEmoji-Regular.ttf`; you can also download **Noto Emoji** (monochrome, `.ttf`) from [Google Fonts](https://fonts.google.com/noto/specimen/Noto+Emoji): `NotoEmoji-Regular.ttf`, not Noto Color Emoji, which KOReader's text renderer cannot use. Copy it to KOReader's fonts folder (KOReader does not look for fonts inside plugin folders) and restart KOReader:

| Platform | Font folder |
|---|---|
| Kobo | `/.adds/koreader/fonts/` |
| Kindle | `koreader/fonts/` (on the USB root) |
| PocketBook | `/applications/koreader/fonts/` |
| Android | `/koreader/fonts/` on device storage |

On Android, KOReader's **Enable system fonts** does not help here: the only emoji font the Additional UI fallback fonts menu offers is one named Noto Emoji, and Android's own is Noto Color Emoji, so copy the file as on the other platforms.

**Step 2, enable it as a UI fallback font.** Installing the file is not enough: from any screen, open KOReader's gear menu → **Device** → **Additional UI fallback fonts**, check **Noto Emoji**, and restart when asked.

**Step 3, enable the icons in KOAssistant:** **Settings → Menus & Buttons → Emoji & Icons → Emoji Menu Icons** and, if you want them, **Emoji Action Indicators**.

Platform notes: Android, Kobo and PocketBook: copy the file, enable it as a fallback. Kindle has limited emoji support; some glyphs may stay question marks even with the font installed, and if results are poor, turn the emoji options off.

Still not working? The font must be Noto Emoji itself (the fallback menu lists no other emoji font); the font must be enabled under Additional UI fallback fonts, not just copied; restart KOReader fully, not just the book; as a last resort turn Emoji Menu Icons off, the plugin works without them.

## Font issues with Arabic and other right-to-left scripts

The Markdown view draws Arabic, Persian and Urdu in Noto Naskh Arabic, Devanagari in KOReader's Noto UI face and emoji with the bundled Noto Emoji: its renderer (KOReader's MuPDF) cannot fall back letter by letter, but it takes a named font file for a run of text, and that is how each script gets its face wherever it appears, a word inside an English sentence included. A letter none of those faces cover (Thai, for one) goes to a fixed fallback face (the CJK font, then FreeSerif). If text renders wrongly there, switch to plain text: for one window with **View: Markdown** in its gear menu (in a dictionary window, the **MD ON / TXT ON** button), or for good with **Settings → Answer Windows → View Mode → Plain Text**; plain text uses KOReader's interface fonts letter by letter and keeps headers, bold and lists readable ([Chat Windows](Chat-Windows#markdown-and-plain-text)). For the Arabic face, **Settings → Answer Windows → Text & Fonts → Right-to-left text font** picks Noto Sans Arabic UI, any font KOReader knows, or None.

The plugin keeps a copy of each of those font files in `koassistant_fonts/` under KOReader's data folder, made the first time an answer needs the face, because KOReader's renderer reads a window's fonts from a folder the window hands it (since MuPDF 1.28, in KOReader's builds from November 2026, it reads them from nowhere else). The folder is safe to delete; a missing file is copied again when an answer needs it.

Every window stays in your view mode whatever the language; plain text is your choice (the button, View Mode, or **Plain Text** for the dictionary windows), never automatic ([Languages](Languages#right-to-left-scripts)). Direction itself is not a font question: in the Markdown view every paragraph is laid out in its own direction ([Chat Windows](Chat-Windows#markdown-and-plain-text)).

## "No API key found"

Add the key for the selected provider in **Settings → Model & Keys → Providers & Keys** or in `apikeys.lua`. A key still set to a placeholder from `apikeys.lua.sample` (such as `YOUR_GEMINI_API_KEY`) counts as no key. Pasted keys are cleaned on read: spaces, line breaks (including one in the middle of the key, which is how a key copied from a wrapped text file usually fails) and invisible characters are dropped, so a key saved with them starts working without re-entering it; saving a key in Settings says how many stray characters it removed.

The lists of providers (**Settings → Model & Keys → Model**, Quick Settings, **More models…**) show only the ones you have set up, plus Ollama, which needs no key, and the current provider, marked "(no key)" when it has none. One that is missing has no key yet: add it under **Settings → Model & Keys → Providers & Keys → Add Provider…**.

## "API key not valid"

The provider did not recognize the key it was sent. Under such an error, KOAssistant names the key that was sent: its name if you gave it one, whether it was added in the app or comes from `apikeys.lua`, its first 3 characters and its length. Compare them with your key:

- **The start differs?** A key copied from a file opened in KOReader often loses its start. KOReader's selection starts at the start of the letters and digits under your finger, and a dot, dash or underscore ends them, so a selection that does not begin on the key's first character leaves out its first few characters (the `AQ.` of a Gemini key, the `sk-` of an OpenAI key). What is left still looks like a key, so it saves without complaint. Hold the key's first character and drag to its end and check the start after pasting (the key window's gray note says the same), or tap **From a file…** in the key window: it reads the key from the text file itself, whole.
- **Not the key you meant?** The key in use is the one marked ● in the provider's key list (**Settings → Model & Keys → Providers & Keys**, then the provider, then **API Key**). A key you save in the app becomes the one in use; a key you add to `apikeys.lua` does not replace one entered in the app, so tap it in the list.
- **Made for another region?** Z.AI, Qwen, Kimi and Amazon Bedrock have a server for each region, and a key made for one region can be refused by the others. The error then names the region your request went to; pick the one your key was made for under **Region** on the provider's page (**Settings → Model & Keys → Providers & Keys**, then the provider).

## No response or a timeout

1. Check the internet connection.
2. Read the error: a provider's refusal names the provider and the model, keeps the provider's own sentence with its HTTP status (such as "HTTP 429"), and when the cause is a known one (a rate limit, an account out of credits, a request too large for the model) one tip says what to do. An error stays on screen until you tap it (cancelling a request is the one brief message); a rate limit, an overloaded model or an account out of credits comes with a **Try again** button where a retry makes sense. **Settings → Advanced → Debug → Console Debug** also writes the provider's own error text to `crash.log`.
3. "Cannot reach https://…" means that the server gave no answer at all. The words after it say why: "host or service not provided, or not known" when the device has no internet (or the address of a server of your own is mistyped), "connection refused" when nothing answers at that address (a local server that is not running, or listens on another port), "timeout" when no answer came in time.
4. Try **Settings → Model & Keys → Test Model**.
5. Be patient with very long requests: the plugin waits up to 15 minutes for the provider to send something, so a big X-Ray or a full-document run on a slow model is not cut off early.
6. If the provider stopped the answer for a reason of its own (a content filter, a recitation block, a refusal), the reply says so by name instead of reporting a broken response; a partial answer is kept and marked as cut short, never saved as complete. For Gemini, see **Settings → Model & Keys → Content Filter**.
7. If the connection breaks in the middle of an answer that streams, what had arrived stays, with a line under it that says so. Ask for the rest in a reply, or send the question again ([Streaming](Chat-Windows#streaming)).

## The e-reader goes to sleep in the middle of a long run

A Kobo, a Kindle, a PocketBook and most other e-readers go to sleep when nothing was touched for a while (in KOReader 15 minutes, unless you changed it). While KOAssistant waits for an answer, or something you started is on its way behind the page (an X-Ray, a picture, a saved answer), it holds that sleep off. When the last one is done, the device goes to sleep as usual. Your settings are not changed.

The power button and the cover put the device to sleep at once, as always. What is on its way stops then on a device that turns Wi-Fi off for its sleep, and goes on when Wi-Fi is back ([Background tasks](Chat-Windows#background-tasks)). A task that waits for the connection lets the device sleep too.

An Android e-reader goes to sleep by its own rules, not by KOReader's: see the next section.

## A wait stops until you touch the screen

Some Android e-readers put the processor to sleep a few seconds after the last touch, even while a page is on screen; on a Boox it was about 5 seconds. KOReader stops with the device and goes on when it wakes, at your next touch or the next change on screen. While KOAssistant waits, something on the screen keeps moving, which keeps such a device awake: the chat window's waiting dots, a line with the seconds and dots under a waiting message, and dots after an answer that pauses (during a web search, or when the provider is slow).

These can still stop until you touch the screen:

- **KOReader's start.** KOReader draws nothing while it starts, so a start that takes longer than those few seconds goes on only when the device wakes. Every plugin adds a little to the start.
- **Work in the background.** X-Ray updates while you read, checkpoint builds, AI merges and a picture or an answer sent to the background ([Background tasks](Chat-Windows#background-tasks)) go on at each page turn. For a checkpoint build, leave its window open instead: the window keeps moving.
- **Work that holds the screen still.** An update's install, an index rebuild and Ollama's **Refresh Installed Models** show nothing moving while they run.

What helps is a touch: tap the screen once when a start or a wait seems stuck. KOReader's own **Keep screen on** (gear menu → Screen → Screen timeout) does not stop this sleep: on the Boox where it was tried, starts stayed as slow with it, while touching the screen during a start cut it from 30 seconds or more to about 10. A start that finishes within those few seconds is never interrupted, which is why the same device starts in 3 seconds one time and in a minute the next. Your device may have a power-saving option of its own for the app. The background is in [issue #126](https://github.com/zeeyado/koassistant.koplugin/issues/126).

## Streaming not working

Check **Settings → Answer Windows → Streaming**; some providers differ in what they support. Dictionary and translate windows also have their own **Enable Streaming** row (**Settings → Dictionary → Answer Display**, **Settings → Translate → Answer Display**), and answers shown in the Minimal Popup never stream.

## The wrong model is used

Check the **Settings → Model & Keys → Model** row for the current global default. When you switch providers, the model resets to that provider's default. If a chat still uses an unexpected model, something is redirecting that request: the action's own **Model** (on its page), a speed instead of a model there (**Settings → Model & Keys → Faster Models for Quick Actions** turns those off), a global tier pin (**Settings → Model & Keys → Tier Models (Global)**), the Quick Answer preset's own **Model**, or a model picked for one run by holding Send or the action. See [Providers and Models](Providers-and-Models).

## Chats not saving

Check **Settings → Saving & Exporting → Auto-save Chats**, or save by hand: **Save** is under **More…** in the chat window. Dictionary lookups and translations are not saved by default: **Settings → Dictionary → Notes & Saving → Save Lookups as Chats** and **Settings → Translate → Notes & Saving → Save Translations as Chats** start off. See [Conversations, Notebooks and Export](Conversations-Notebooks-and-Export).

## Bypass or highlight menu actions do not appear

KOReader's own text selection settings decide what a long-press does while no bypass is on. In a book, open KOReader's gear menu → Taps and gestures → Long-press on text (the long-press action itself is also a row in KOAssistant's **Settings → Text Selection**, under the same name):

- The long-press action must be **Ask with popup dialog** (the default) for KOReader's highlight menu, and KOAssistant's actions in it, to open. With any other choice KOReader does that instead (Highlight, Translate and so on); holding the press a moment longer still opens the menu.
- **Dictionary on single word selection**, turned off, treats a single word like any other selection, so it gets the long-press action too.
- **Do nothing** turns long-presses on text off altogether.

A bypass does not depend on these. While Highlight Bypass, Dictionary Bypass, **Look Up Short Selections** or **Read Pages as Images** is on, it takes its touch whatever KOReader's long-press action is, and when you turn it off KOReader does its own thing again. A bypass changes none of KOReader's settings. The one exception is **Do nothing**: no long-press starts a selection then, so there is nothing to take over. Turn a bypass on under it and a notice says so and offers to set the action to Ask with popup dialog (**Change It**; **Leave It** keeps KOReader as it is). Until then the bypass's own tile on the Quick Settings panel says **On (not running)**, and the window behind **Text Selection…** says why.

**In a PDF another menu opens, with an image of the word on top:** [Read Pages as Images](Select-from-Page-Image#a-long-press-on-the-page) is on for the book. **Open KOReader's menu** in it leads to KOReader's own. To turn it off, hold **Select from Page Image** in Quick Actions, tap **Read pages as images** and pick **Off** (Book Settings has the same row).

## I cannot find a setting

**Settings → Search Settings**: type a word of the setting's name ("anki", "bypass", "streaming"). The results say where each row is; **Open** takes you there, and **Walk me there** shows the way step by step. It is KOReader's own menu search: in KOAssistant's own Settings window (the one **More Settings…** in the Quick Settings panel and the Settings gesture open) it covers KOAssistant's rows alone; opened from KOReader's Tools menu it covers KOReader's own menus too, as KOReader's **Menu search** does (which finds KOAssistant's rows as well). Every row is also listed on the [Settings Reference](Settings-Reference).

## Settings reset

After a problematic update, or for a fresh start: **Settings → Backup, Sync & Reset → Reset Settings...**

- **Settings wrong?** **Quick: Settings only** resets the settings, keeps API keys, languages, your selections and actions.
- **Action problems?** **Quick: Actions only** resets every action setting, keeps everything else.
- **Strange behaviour after an update?** **Quick: Settings only** is the safest first step. After a manual update, restart KOReader and see [Manual update](Backups-and-Updates#manual-update): a clean install rules out files left from an older version.
- **Many things broken?** **Quick: Fresh start** puts every setting, action and menu back as it ships, and removes the actions, panels, providers, models, behaviors and domains you added in the app. It keeps your API keys and subscription sign-in, languages, gesture registrations, chats, notebooks and saved results, and the settings of single books, folders and groups. It then offers the Setup Wizard, every topic of it; **Later** leaves it to **Run everything** in **Settings → Setup Wizard**.
- **Want to redo the provider, privacy, language, what a long press on a word brings up, text selection, button marks, gestures, the automatic backup or icons?** **Settings → Setup Wizard** lists each topic with its state; a tap re-runs that step.
- **Exact control?** **Custom reset...** lists what to reset.

A long press on any reset row shows exactly what it resets and keeps. The options are described on [Backups and Updates](Backups-and-Updates#reset-settings).

## Debug mode

**Settings → Advanced → Debug → Console Debug** is the switch that fills `crash.log` for a bug report: KOAssistant's own tracing is silent by default, and this turns it on without raising KOReader's global log level. With it on, the log holds your questions and the answers (never your API keys): look through it before you post it. **Show Debug in Chat** shows the messages sent and the provider, model and settings used, above the conversation in the chat window. What each shows, and the token usage line: [Advanced Configuration and Development](Advanced-Configuration-and-Development#debugging).

## Related

- [Privacy and Data](Privacy-and-Data): the settings most "not working" reports come down to.
- [Getting Started](Getting-Started): install paths and the key options.
- [Backups and Updates](Backups-and-Updates): the reset options, updating, restore.
- [Advanced Configuration and Development](Advanced-Configuration-and-Development): debugging, configuration.lua, the request inspector.
- [Contributing](Contributing): what to include in a bug report.
