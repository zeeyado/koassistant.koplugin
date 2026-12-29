# Dictionary and Translation

KOAssistant adds AI lookups to KOReader's dictionary and an AI translator for selected text and whole pages. Translate can also run on Google Translate, with no AI model ([Translate with Google instead of AI](#translate-with-google-instead-of-ai)). This page covers the AI buttons in the dictionary window, the dictionary bypass, the dictionary and translate windows, Translate Page, the Vocabulary builder, and the settings behind them.

## How it works

*Built with help from contributions to [assistant.koplugin](https://github.com/omer-faruq/assistant.koplugin) by [plateaukao](https://github.com/plateaukao) and others.*

When you select a word in a document, KOReader normally shows its dictionary window. KOAssistant gives you two ways to use AI there:

1. **AI buttons in the dictionary window:** tap **Dictionary (KOA)** or another KOAssistant button in KOReader's dictionary window ([below](#the-buttons-in-koreaders-dictionary-window)).
2. **Dictionary bypass:** skip KOReader's dictionary and go straight to your chosen KOAssistant dictionary action ([Dictionary bypass](#dictionary-bypass)).

A word you cannot select, on a scanned page or in a PDF whose text comes out as the wrong letters, can be looked up too: open [Select from Page Image](Select-from-Page-Image) and tap the word. **Dictionary**, **Quick Define** and KOReader's own dictionary are in the menu that opens. In such a book a long-press can take the word right on the page, and with the dictionary bypass on its meaning comes at once ([A long-press on the page](Select-from-Page-Image#a-long-press-on-the-page)).

> **Tip:** for the best results, duplicate a built-in dictionary action and tailor it to your language pair, give it a light model (for example Haiku) for speed, and make it your bypass action for one-tap lookups. See [Custom dictionary actions](#custom-dictionary-actions).

- **No AI buttons in KOReader's dictionary window:** turn off **Settings → Menus & Buttons → Dictionary Window → Show KOAssistant Buttons**.
- **Copy and Translate for text in dictionary results:** turn on **Settings → Text Selection → Text Selection in Windows → Selection Menu in KOReader's Windows** (it applies to the next window you open). In KOReader's dictionary, Wikipedia, footnote popups and other viewers, a single word then opens the dictionary, and selecting several words, or long-pressing one word, opens a popup with Copy, Dictionary, Translate and your quick actions ([Chat Windows](Chat-Windows#selecting-text-in-a-window)).

### X-Ray entries come first

If the book has an X-Ray and the word you look up (or the text you select) is exactly an entry's name, or one of its other names, KOAssistant opens that entry instead of the dictionary or the highlight menu, ahead of any bypass action you set. Anything that does not match falls through to your normal behavior, and a very long press at the end of a selection always brings back KOReader's plain highlight menu. KOReader's own **Dictionary** row in that menu opens KOReader's dictionary for the word, X-Ray entry or not.

What opens is the entry's card (a footnote panel by default, or a floating popup next to the word), with the entry's page one tap away, or, if you prefer, the entry's page at once. It is on by default. Set it for all books under **Settings → X-Ray → Underlined Names & Cards** (**Open X-Ray Entry on Text Selection**, **Open Entries As**), or per book in Book Settings → X-Ray or under **X-Ray Settings…** (the X-Ray popup and the X-Ray browser's menu), **Underlined names & cards…**. See [Using X-Ray](Using-X-Ray#selecting-a-name).

## The buttons in KOReader's dictionary window

With **Show KOAssistant Buttons** on (the default), KOAssistant adds its dictionary actions to KOReader's dictionary window. Four AI actions are there by default, plus a local lookup that appears only when it can help:

| Action | Purpose | What you get |
|---|---|---|
| **Dictionary** | Standard dictionary entry | Pronunciation, part of speech and lemma, numbered definitions, a brief etymology, synonyms |
| **Quick Define** | Fast, minimal lookup | A one-line definition: no etymology, no synonyms |
| **Deep Analysis** | Linguistic deep-dive | Morphology (roots, affixes), word family, etymology path, cognates; it adapts to the word's language family (Semitic roots, Indo-European stems) |
| **AI Wiki** | Encyclopedia entry | A Wikipedia-style overview: definition, history, key facts, significance |
| **Look up in X-Ray** | Local lookup, shown only when the book has an X-Ray | The word's entry in the book's X-Ray, when it has one. No AI call, works offline |

- Dictionary, Quick Define and Deep Analysis answer in your dictionary language ([Dictionary settings](#dictionary-settings)). Dictionary and Quick Define are in the highlight menu by default too.
- AI Wiki keeps its entry with the book: looking the same text up again reopens the saved entry, whose window has **Regenerate** and, under **More…**, **Delete** ([Artifacts and Caching](Artifacts-and-Caching#the-artifact-window)).
- You can also add **Switch model**, the model button: it goes first among the AI buttons, shows your model, and switches it without closing the window. To run one lookup on another model, long-press the action instead.
- **Chat (KOA)**, the list's last button by default, is no action either: it opens the Chat/Action window on the whole entry shown, to ask about it or run an action on it ([Chat Windows](Chat-Windows#chataction-on-selected-words)). KOReader's Wikipedia window has this button too, and none of the word's actions; on a full-page article it stands between Save as EPUB and Close.
- After all of them comes **+Note**, which is no AI action: it keeps the dictionary's own definition as a note on the word ([keeping a definition](#keeping-a-definition-from-koreaders-dictionary)).

### Choosing the buttons

- **Settings → Menus & Buttons → Dictionary Window → Dictionary Window Buttons** lists every highlight action, built-in and custom, with a ✓ on those in the window: tap to add or remove, hold to move, and the ☰ menu for the other managers and **Reset to defaults**. Entries that appear only sometimes are marked "(dynamic)".
- Or from **Settings → Actions & Prompts → Manage Actions**: hold an action, then tick **Dictionary window** under **In menus**.
- **☰ → New Action…** in that list makes an action of your own that is in the window at once ([Custom dictionary actions](#custom-dictionary-actions)).
- The manager only adds, removes and orders. The action the bypass runs is chosen separately, under **Settings → Dictionary → Dictionary Bypass** (Quick Define by default).
- **Long-press** a KOAssistant button in the window for what it does, to run it once another way (another model, no reasoning, with your domain), for its settings, and to move it or take it off (**Move**, **Remove from Window**). The window stays open and shows a changed row of buttons at the next lookup. See [Actions and Menus](Actions-and-Menus#a-long-press-on-an-action).
- A button that could be taken for one of KOReader's own carries a "(KOA)" mark that tells them apart: **Dictionary (KOA)**, and **Chat (KOA)**, which stands among KOReader's own buttons. **Settings → Menus & Buttons → Dictionary Window → (KOA) Mark** keeps it only on those (as shipped), on every button, or on none (from the next lookup).
- The AI actions are left off Wikipedia result windows; **Chat (KOA)** is the one KOAssistant button there.

## Dictionary settings

**Settings → Dictionary** controls how lookups behave: the language, how a lookup starts and what is sent first, then three pages, **Answer Display**, **KOReader's Dictionary** and **Notes & Saving**. Which buttons KOReader's dictionary window shows is set under **Settings → Menus & Buttons → Dictionary Window** (above). Every row with its default is on [Settings Reference](Settings-Reference#dictionary). Surrounding Context, Enable Streaming, Note Content, Copy Content and Save Lookups as Chats hold for every [dictionary action](#dictionary-actions), your own included, in whatever window it answers.

- **Dictionary Language** (**Settings → Dictionary → Dictionary Language**): the language definitions are written in. By default it follows your translation language (the row reads "Dictionary Language: Follow Translation (English)", with the language in use); it can follow the language of your answers instead, be one of your languages, or a language you type (**Custom...**). A book can have its own: Book Settings → Language → Dictionary language. See [Languages](Languages#translation-and-dictionary-languages).
- **Dictionary Bypass:** an AI action in place of KOReader's dictionary ([Dictionary bypass](#dictionary-bypass)).
- **Look Up Short Selections:** how many selected words still count as a word ([Dictionary bypass](#dictionary-bypass)). Both rows are the same as under **Settings → Text Selection**.
- **Surrounding Context** and **Context Characters:** how much text around the word goes with a lookup ([below](#surrounding-context-of-a-word)).

**Answer Display:**

- **Show Excerpt:** opens the answer with the passage around the word ([Show Excerpt](#show-excerpt)).
- **Enable Streaming** (on): shows the answer as it is written. A lookup whose action is one of the [Minimal Popup](Chat-Windows#minimal-popup)'s (Quick Define is, by default) arrives whole while the popup is on, whatever this row says.
- **Plain Text** (off): dictionary windows always use Plain Text, whatever your view mode ([Chat Windows](Chat-Windows#markdown-and-plain-text)).

**KOReader's Dictionary:**

- **Show KOReader's Dictionary in the Minimal Popup** (off): the definitions of your KOReader dictionaries in the small popup beside the word, in place of KOReader's dictionary window. **Headword in the Popup** (Always) says when the dictionary's headword is written above a definition there, **Dictionary Name in the Popup** (With several entries) when the dictionary's name stands at the bottom of the popup ([below](#koreaders-dictionary-in-the-minimal-popup)). **Buttons in the Popup** (off) puts a row of buttons under the definition, and **Minimal Popup Buttons** picks which ones ([A row of buttons](#a-row-of-buttons)).

**Notes & Saving:**

- **Auto-save Answers as Notes:** tick Quick Define or Dictionary and every such answer for a word you long-press is saved as a note on that word, with no tap. It is the same list as under **Settings → Saving & Exporting** ([saving answers automatically](Contexts-and-Chat#saving-answers-automatically)).
- **Show +Note**, **Save Selected Part of a Definition** and **Headword in the Note:** keeping a definition from KOReader's own dictionary ([Keeping a definition](#keeping-a-definition-from-koreaders-dictionary)).
- **Note Content** and **Copy Content:** what **+Note** (**Save to Note** in the chat window) and **Copy** take of the answer. **Definition only** by default; the other choices are Follow global setting, Ask every time, Whole chat + metadata, Whole chat and Everything (debug). A definition saved as a note is shown with its formatting when you tap the highlighted word later ([Save to Note](Contexts-and-Chat#tapping-a-highlight-that-has-a-saved-answer)).
- **Save Lookups as Chats** (off): whether lookups go into your chat history by themselves. Off, they stay out of it unless you save them or write a reply ([Saving lookups and translations](#saving-lookups-and-translations)).
- **Dictionary Bypass: Auto Add New Words** (on): how the bypass treats the [Vocabulary builder](#vocabulary-builder).

> **Tip:** try dictionary actions, with more and with less text around the word, in the [request inspector](Advanced-Configuration-and-Development#the-request-inspector) on a computer to find what works best for your reading, and consider [custom dictionary actions](#custom-dictionary-actions) for your language pair.

### Dictionary actions

A dictionary action is one that is about a single word. Quick Define, Dictionary and Deep Analysis are, and so is any action of yours with the tick **Dictionary action** on [its page](Actions-and-Menus#an-actions-page). The Dictionary settings are its settings:

- **The word's sentence goes along,** as much as [Surrounding Context](#surrounding-context-of-a-word) says, with the word marked in it. It stands where the prompt has `{context_section}`, else at the prompt's end.
- **The answer is kept as a definition.** A note takes what **Note Content** says and a copy what **Copy Content** says (the definition alone, as shipped), and the [Anki file](Conversations-Notebooks-and-Export#export-saved-answers-for-anki) counts it among the definitions. The highlight stays on the word.
- **It stays out of your chat history** until you save it or write a reply, unless **Save Lookups as Chats** is on ([Saving lookups and translations](#saving-lookups-and-translations)).
- **What you attached** in a Chat/Action window stays out of it.

The tick decides this, not the window the answer opens in and not the place you started it from. A dictionary action can answer in the chat window. An action without the tick stays an ordinary one in a dictionary window too, and under the buttons of KOReader's dictionary: Explain, tapped there, is a chat saved like any other.

An action you make with **New Action…** from the list of the dictionary window's buttons has the tick from the start. An action you made before v0.27 whose answer opens in a dictionary window got it with the update.

## Surrounding context of a word

**Settings → Dictionary → Surrounding Context** sends the text around the word with a lookup: **None** (only the word), **Sentence** (the default: the sentence holding the word), **Paragraph** (more surrounding text) or **Characters** (a fixed number before and after the word, set by **Context Characters**: 100 by default, 20 to 500, active only in this mode). A book can have its own mode: Book Settings → Chat behavior → Dictionary context ([Book Settings and Book Hub](Book-Settings-and-Book-Hub#chat-behavior)).

The **Ctx** button in the dictionary window turns context on or off for one lookup by running it again with or without the surrounding text ([The window's buttons](#the-windows-buttons)).

**Words selected inside a window:** a dictionary action run from a window's selection menu (Quick Define on words of a footnote, of a looked-up entry, of an answer) gets the same thing, cut from that window's text: the sentence the words stand in, or what Surrounding Context says. A footnote's text follows "the text around what you tap"; text that needs your yes first (an X-Ray entry built from the book's text while that is on Ask) is asked for at the tap, and **Continue without** looks the words up alone ([Chat Windows](Chat-Windows#what-an-action-is-given-in-a-window)). A single word selected in a window with the dictionary bypass on gets its sentence the same way, and so does a word looked up from a window when you tap a KOAssistant button in KOReader's dictionary window; where the window holds the word more than once, the sentence is the one you touched.

**In KOReader's dictionary window:** the KOAssistant buttons get the word's sentence for a word you held on the page or in a window, also when you came there from the small popup after its **+** kept the definition, or by **Open KOReader's dictionary** in the menu of an answer or of a note. The same word looked up again there keeps its sentence: with **Search with preset**, or when you make the window larger (spread two fingers on it). Another word that you type there, or open through a link of an entry, stands nowhere in your text, so it is looked up without a sentence.

**Context off:**

- a natural, complete dictionary entry
- every meaning and homograph (for example "round" as noun, verb and adjective)
- a faster answer (less text to process)
- no idea which meaning your reading needs

**Context on** (the default):

- a precise definition for this use of the word
- the word's role in this sentence explained
- other meanings may be left out (the context picks one, so homographs are not shown)
- a slightly slower answer (more text to process)

**Best practice:** keep context on while reading, and tap **Ctx** to turn it off when you want the full range of a word's meanings rather than the one the sentence forces.

### Show Excerpt

**Settings → Dictionary → Answer Display → Show Excerpt** (off by default; also on the gear menu of the dictionary windows) opens the answer with a short excerpt of the text around the word, the word in bold. It is for display only: nothing extra is sent, and it appears only for lookups that sent context (Ctx on). In the full chat window, **Hide Highlighted Text** in the gear menu hides it.

### The text after the word

Dictionary, Quick Define, Deep Analysis and Translate do not carry the [spoiler protection](Spoiler-Protection) reminder; what they send from the book is the context itself. Two rows under **Settings → AI Answers → Surrounding Context** limit the side after the word: **Context Direction** (**Before the selection only** sends nothing after it) and, while spoiler protection is on, **Context Under Spoiler Protection** (up to the end of the word's sentence or paragraph, or nothing after it). They apply to every dictionary lookup: from the dictionary window, the highlight menu, the bypass and the Chat/Action window.

## Dictionary bypass

With the bypass on, selecting a word skips KOReader's dictionary window and runs your chosen AI action at once. Turn it on with **Settings → Dictionary → Dictionary Bypass** (**Settings → Text Selection** has the same row): a tap on the box before the name turns it on or off, a tap on the name opens the list of actions, every one on selected text, your own too, and **Chat/Action**. A tap on an action turns the bypass on with it. If the action a bypass points at was deleted, KOReader's own dictionary (or the highlight menu) opens, with a one-time notice, until you pick another; deleting an action clears a bypass that pointed at it.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/define-word.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/define-word.gif" width="300" alt="A German word is selected on the page, and its meaning in that sentence appears in a small popup beside it"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/define-word-arabic.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/define-word-arabic.gif" width="300" alt="An Arabic word is selected, and its form and its meaning in that sentence appear in English"></a><br>
<sub>A German and an Arabic word. KOAssistant 0.27.0</sub>

Something held that has no letter in it (a number, a verse or footnote mark, a lone symbol) is left to KOReader's own lookup: a dictionary action has nothing to define there, and a plugin that answers such a hold with a window of its own keeps doing so. A lookup another plugin starts itself is never the bypass's either.

**KOReader's dictionary stays one step away.** From an AI answer, **Open KOReader's dictionary** opens KOReader's own dictionary window for the same word, with the bypass still on and nothing sent to the AI. The row is in three places: the menu of the [Minimal Popup](Chat-Windows#minimal-popup) (long-press its **+** or tick, or tap its menu sign), the menu of a saved answer you tapped on the page ([the note's menu](Contexts-and-Chat#tapping-a-highlight-that-has-a-saved-answer)), and the list behind the action's name in a dictionary window. The answer you came from stays open underneath. Or go there straight from the page: keep your finger on the word a few seconds longer (KOReader's very long press), KOReader's highlight menu opens, and its own **Dictionary** row opens KOReader's dictionary for that word. **Dictionary (KOA)** in the same menu is KOAssistant's action. KOReader's window stays KOReader's when you make it larger (spread two fingers on it) or tap **Search with preset** in its search box; a word you type there for **Search dictionary** goes to the bypass, as any other does. A word you tap in the Vocabulary builder's review list also opens in KOReader's dictionary, where the builder's **Forgot** and **Got it** buttons are.

Any highlight action, built-in or custom, can be the action of the bypass. One that is no [dictionary action](#dictionary-actions), Explain for example, answers as it does anywhere else and is saved as a chat. **Chat/Action** opens the [Chat/Action window](Contexts-and-Chat#the-chataction-window) on the word, for a question of your own. Quick Define is the one it starts with, because it is fast; switch to the full **Dictionary** action when you want etymology and synonyms, or point the bypass at a lightweight action of your own. The AI button under KOReader's own dictionary in the small popup runs the same action, with the bypass on or off ([A row of buttons](#a-row-of-buttons)).

> **Tip:** set the bypass to **Look up in X-Ray**. A tapped word the X-Ray knows then opens its entry (or a list of entries when it matches only part of their names), and any other word, like every word in a book without an X-Ray, falls through to KOReader's normal dictionary.

- **Quick switching:** assign **KOAssistant: Toggle Dictionary Bypass** to a gesture ([Setup, Gestures and Panels](Setup-Gestures-and-Panels#gesture-toggles)); a brief notification confirms the new state. On the Quick Settings panel, **D.Bypass** turns it on and off with one tap; hold it to pick the action. Both bypasses stand together behind [Text Selection…](Setup-Gestures-and-Panels#text-selection).
- **Where the answer appears:** short bypass answers land in the [Minimal Popup](Chat-Windows#minimal-popup), next to the word or in a panel at the foot of the screen by its Popup Style (Quick Define is one of its actions by default: **Settings → Minimal Popup → Actions Using Minimal Popup**). Longer answers under When it fits, and lookups started from the buttons of KOReader's own dictionary window, open the small dictionary window. Deep Analysis uses the full-size dictionary window ([Dictionary windows](#dictionary-windows)).
- **Words inside windows:** a single word you select inside a KOAssistant window (chat, artifact, X-Ray browser, quiz), or inside KOReader's own viewers with **Selection Menu in KOReader's Windows** on, goes through the bypass too, and a short answer comes in the Minimal Popup beside the word, in that window. Such a lookup gets the sentence the word stands in from that window's text ([Surrounding context of a word](#surrounding-context-of-a-word)); **Ctx** is grayed out only where the window holds no text around the word.
- **Whatever KOReader's long-press settings say:** with the bypass on, a single selected word runs the bypass action, also when you turned KOReader's **Dictionary on single word selection** off (which otherwise treats a single word like any other selection). Turn the bypass off and KOReader does its own thing with the word again; nothing of KOReader's is changed. The one exception is KOReader's long-press action **Do nothing**, under which no long-press starts anything: see [Troubleshooting](Troubleshooting#bypass-or-highlight-menu-actions-do-not-appear).
- **Two or three words as one lookup:** KOReader looks up a word you long-press; anything you drag over is a selection, even one word. **Settings → Text Selection → Look Up Short Selections** (Off by default; up to 2, 3, 4 or 5 words) sends a selection of up to that many words where a single word goes: to KOReader's dictionary, or to the bypass action when the bypass is on. Useful for phrases such as "give up" or "se rendre compte". Longer selections open the highlight menu, or run the [highlight bypass](Setup-Gestures-and-Panels#highlight-bypass), as before. The same number counts for text you select inside KOAssistant's windows. In the book it applies whatever KOReader's own long-press action is set to; a very long press still opens the highlight menu. The same row is in **Settings → Dictionary**.

The highlight bypass does the same for text selections, running an action (Translate by default) instead of opening the highlight menu: see [Setup, Gestures and Panels](Setup-Gestures-and-Panels#highlight-bypass).

## Dictionary windows

An action's answer opens in one of these windows, set on its page (**Answer opens in**, for actions on selected text; see [Actions and Menus](Actions-and-Menus#an-actions-page)). The window is how the answer looks; what makes an action a [dictionary action](#dictionary-actions) is its tick:

- **Small dictionary window** (the default for Dictionary and Quick Define): a small window for quick lookups. It opens at 60% of the screen height and grows to fit a longer answer, up to 80%, so there is always room to tap outside and close it. Tap **→ Chat** to continue in the full chat window.
- **Dictionary window** (the default for Deep Analysis): a full-size window with the same buttons, and more room for detailed content such as morphology and etymology. **→ Chat** opens the full chat window.
- **Chat window:** the full one with all its buttons (reply, save, tag, pin, export and the rest) and no dictionary buttons ([Chat Windows](Chat-Windows)).
- **Translate window:** [described below](#the-translate-window).

An action in the [Minimal Popup](Chat-Windows#minimal-popup) list opens there first; the window above comes when you expand the popup (or, with the popup set to When it fits, when the answer does not fit).

### The window's buttons

Both dictionary windows share two rows of buttons:

- **Row 1:** MD ON / TXT ON, Copy, +Note, Wiki, +Vocab
- **Row 2:** → Chat, Language, Ctx, the action's name, Close

| Button | Does |
|---|---|
| **MD ON** / **TXT ON** | Switches between Markdown and Plain Text ("MD ON" while Markdown is active). Long-press for the display options ([Chat Windows](Chat-Windows#markdown-and-plain-text)) |
| **Copy** | Copies what **Copy Content** names (the definition only, by default). Long-press to choose for this time, or for good under **Always: …** ([This time, or always](Chat-Windows#this-time-or-always)) |
| **+Note** | Saves the answer at once as a KOReader note attached to the looked-up word (the highlight stays on the word; a word that is already highlighted keeps its one highlight and gets the note). Long-press to choose the note's content for this time or for good, or to edit it first. Grayed out when the word's position is not known, as for a word looked up inside another window |
| **Wiki** | Looks the word up through KOReader's Wikipedia lookup |
| **+Vocab** | Adds the word to KOReader's Vocabulary builder; the button then reads **Added**, grayed out ([Vocabulary builder](#vocabulary-builder)) |
| **→ Chat** | Opens the answer in the full chat window, with every option (continue the conversation, save, export and the rest) |
| **Language** | Runs the lookup again in another language, picked from your languages. The window closes and a new one opens with the result; your setting stays as it is |
| **Ctx: ON** / **Ctx: OFF** | Runs the lookup again with or without the surrounding text. A lookup done without context (mode None) can turn it on for a context-aware definition (Sentence); one done with context can drop it for a plain definition. Not sticky: the next lookup follows your setting again. Grayed out where there is no text around the word (a word looked up in a window that holds nothing else) |
| **The action's name** | Shows the current action; tap for a list under the button: the other actions of the dictionary window, to run the lookup again with one of them, and **Open KOReader's dictionary**, which opens KOReader's own dictionary for the word over this window. AI Wiki, Look up in X-Ray and Switch model are not offered here |
| **Close** | Closes the window. Long-press to close everything down to the page at once (dictionary windows and the highlight menu too) |

The gear menu of both windows has **Show Excerpt** ([Show Excerpt](#show-excerpt)); the full-size window also has **Window Size** ([Chat Windows](Chat-Windows#window-size-and-rotation)). In a window you opened by a tap in the Minimal Popup it has **Back to Popup** ([Minimal Popup](Chat-Windows#minimal-popup)). For right-to-left dictionary languages both windows lay mixed entries out correctly ([Right-to-left languages](#right-to-left-languages)).

## Translation

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-sentence.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-sentence.gif" width="300" alt="An Arabic sentence is selected, Translate tapped, and the English appears under it"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-verse.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-verse.gif" width="300" alt="Two lines of Chinese verse and their translation in the small popup"></a><br>
<sub>A sentence of Arabic, two lines of Chinese verse. KOAssistant 0.27.0</sub>

A sentence on a scanned page, which holds no text to select, is translated through [Select from Page Image](Select-from-Page-Image#a-long-press-on-the-page), beside the sentence too. The whole page is [Translate Page](#translate-page)'s.

### The translate window

Every translation action (Translate from the highlight menu, the highlight bypass with Translate, [Translate Page](#translate-page)) opens the **translate window** (Translate View), a minimal window built for translations. A translation of a highlight lands in the [Minimal Popup](Chat-Windows#minimal-popup) first while that is on (a long one scrolls there); tapping it opens the translate window.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-both.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-both.gif" width="360" alt="A German sentence is translated in the small popup, and a tap on the popup opens the translate window with the sentence and its translation"></a><br>
<sub>KOAssistant 0.27.0</sub>

One row of buttons sits under the translation: **→ Chat**, then an icon each for **Copy**, **Save to Note**, **Show Original** (a quotation mark), the first and the last page (**⇱**, **⇲**), **More…** (three dots) and **Close** (an X). Hold an icon and it says its name, or opens its choices where it has some. **More…** opens a menu with what else you can do with the translation. Which buttons stand on the row, in which order, and whether they show icons or words, is yours to pick: see below the table.

| Button | Does |
|---|---|
| **→ Chat** | Opens the full chat window with every option (continue the conversation, save and the rest). After a Google translation this button reads **With AI** and translates the same text again with your AI model ([Translate with Google instead of AI](#translate-with-google-instead-of-ai)) |
| **Copy** | Copies what **Copy Content** names (the translation only, by default). Long-press to choose for this time, or for good under **Always: …** ([This time, or always](Chat-Windows#this-time-or-always)) |
| **Save to Note** | Saves the translation at once as a note on your highlight and closes the translate window; a short notice says it is saved. A passage that is already highlighted keeps its one highlight and gets the note. Long-press to choose the note's content for this time or for good, or pick **Edit before saving…** for KOReader's note editor. Grayed out when the text did not come from a highlight (Translate Page) |
| **Show Original** / **Hide Original** | Shows or hides the text you translated. A row of the gear menu too |
| **⇱**, **⇲** | To the start or the end of a long translation |
| **Close** | Closes the window, as the **×** at the top does. Long-press to close everything down to the page |

Under **More…** as shipped:

| Row of More… | Does |
|---|---|
| **Language** | Runs the translation again into another of your languages, picked from a list; your setting stays as it is |
| **Export** | Writes the translation to a file ([Copy and export](Chat-Windows#copy-and-export)) |
| **Show Image** | What you picked on the page, when the translation is of an image ([Select from Page Image](Select-from-Page-Image)) |
| **Show Reasoning**, **Show Sources** | The model's thinking, and the web sources it used, once there are any ([Chat Windows](Chat-Windows#show-sources-and-show-reasoning)) |
| **Back to Popup** | Closes the window and shows the translation in the [Minimal Popup](Chat-Windows#minimal-popup) again, when you opened the window by a tap in it |

The switch between Markdown and Plain Text is in the window's [gear menu](Chat-Windows#the-gear-menu).

**The row is yours.** The gear menu's **Translate Window Buttons…**, a long-press on **More…**, or **Settings → Menus & Buttons → Window Buttons → Translate Window Buttons** opens the list: tap a button to put it on the row or to take it off, long-press one on the row to move it. If you translate the same passage into several languages, put **Language** on the row, in place of a button you use less. It works as the chat window's list does ([Your own row](Chat-Windows#your-own-row)).

In the Markdown view every line of the original and of the translation is its own paragraph, so the paragraphs of a page or of a longer selection stay apart (KOReader hands them over one line break apart, and a translation usually keeps those breaks). A PDF or a DjVu does not say where its paragraphs begin. KOAssistant tells it by how the page is set (a first line set in from the edge, a gap, a line that ends early), so now and then two paragraphs run together there, or one is split. Lists, tables, headings and code in a translation are shown as in any chat window.

Translations are not auto-saved by default: like dictionary lookups, they are meant to be read and let go ([Saving lookups and translations](#saving-lookups-and-translations)).

### Translate settings

**Settings → Translate** sets who translates, the language and what is sent first; its pages **Answer Display** and **Notes & Saving** are about the translate window and about what is kept. Every row with its default is on [Settings Reference](Settings-Reference#translate).

- **Translate With:** **AI model** (the default) or **Google Translate (no AI)**. See [Translate with Google instead of AI](#translate-with-google-instead-of-ai).
- **Translation Language:** translations go into the language of your answers until you pick another one under **Settings → Translate → Translation Language**: one of your languages, or one you type (**Custom...**); **Follow Answers**, the list's first row, goes back. A book can have its own target: Book Settings → Language → Translation language ([Languages](Languages#per-book)).
- **Show KOReader's Translate in KOAssistant** (off): shows the translations of KOReader's own Translate in KOAssistant's popup and window. Also on the Translate tile's panel (below). See [KOReader's own Translate in KOAssistant's windows](#koreaders-own-translate-in-koassistants-windows).
- **Enable Streaming** (on): shows the translation as it is written. A translation of selected text arrives whole while Translate is one of the [Minimal Popup](Chat-Windows#minimal-popup)'s actions and the popup is on, whatever this row says (also when the popup is set to When it fits and the answer is too long for it, so that the translate window opens); the row counts for Translate Page, and for selected text once the popup is off or Translate is taken off its list.
- **Include Surrounding Context** (off): sends the text around the highlight with the translation, so the AI can resolve pronouns, tone and ambiguous words. It uses the mode of **Settings → AI Answers → Surrounding Context**, or a sentence when that is off. For words you select inside a window (a footnote, a looked-up entry, an answer) it sends that window's text, as much as **Settings → Text Selection → Text Selection in Windows → Surrounding Context** says ([what an action is given in a window](Chat-Windows#what-an-action-is-given-in-a-window)). It never applies to full-page translation, nor to a translation by Google Translate. A word you pick from the image of a page needs no switch: the lines it stands in go along while Surrounding Context is on ([Select from Page Image](Select-from-Page-Image#what-is-sent)).
- **Copy Content** and **Note Content:** what **Copy** and **Save to Note** take (also under **Always: …** when you long-press either button). **Translation only** by default; the other choices are Follow global setting, Ask every time (a picker each time, also when inherited from the global setting), Whole chat + metadata, Whole chat and Everything (debug). A saved translation shows in the Minimal Popup again when you tap the highlighted passage later ([Save to Note](Contexts-and-Chat#tapping-a-highlight-that-has-a-saved-answer)).
- **Save Translations as Chats** (off): whether translations go into your chat history by themselves. Off, one is saved only when you save it through **→ Chat**.
- **Auto-save Translations as Notes** (off): every translation of text you select is saved automatically as a note on that text, with no tap. It is the same switch as Translate under **Settings → Saving & Exporting → Auto-save Answers as Notes** ([saving answers automatically](Contexts-and-Chat#saving-answers-automatically)).
- **For Anki:** the translations and definitions you saved in a book can be written as a file Anki imports, one card per highlight: the book's Book Hub, its ☰ menu, **Export saved answers for Anki** ([Export saved answers for Anki](Conversations-Notebooks-and-Export#export-saved-answers-for-anki)).
- **Original text:** **Original Text** decides whether the text you translated shows above the translation: **Hide Long** (the default; hidden when longer than **Long Text Threshold**, 280 characters by default), **Always Hide**, **Never Hide**, or **Follow Global**, which uses the quote settings of **Settings → Answer Windows → Show Highlighted Text** ([Chat Windows](Chat-Windows#the-highlighted-text-above-an-answer)). **Hide for Translate Page** (on) always hides it for Translate Page, whatever the other rows say. **Show Original** in the window changes it for one translation.

**What you change most, at hand:** on the [Quick Settings panel](Setup-Gestures-and-Panels#quick-settings), a tap on the tiles **Dictionary** and **Translate** lists their languages, and a long press on either opens a short panel. Translate's has who translates, the language, Show KOReader's Translate in KOAssistant, the text around the selection and saving translations as notes; Dictionary's has the language, the bypass and its action, short selections, KOReader's dictionary in the Minimal Popup, the context and saving answers as notes. **All Settings…** in either opens the full screen. The two languages are also behind a long press on the **Language** tile. Each short panel also opens from the [Minimal Popup](Chat-Windows#minimal-popup) that shows a translation or a definition ([KOReader's dictionary there](#koreaders-dictionary-in-the-minimal-popup) too): long-press its **+** (or tap its menu sign) and tap **Translate Settings…** or **Dictionary Settings…**.

### Translate with Google instead of AI

**Settings → Translate → Translate With** chooses who translates when you use Translate (KOA), Translate Page, a bypass set to Translate, or the **Translate** row you get when you select text inside a KOAssistant window:

- **AI model** (the default): your AI provider, as you set Translate up.
- **Google Translate (no AI):** the free service KOReader's own Translate button uses. It needs no AI provider and no key.

Google Translate is fast and gives the same result every time. An AI model reads context, tone and idiom better. What you get is Google's classic translation, the one KOReader's own Translate button gets: this free service has no switch for the newer translations that Google's app and website make with its Gemini models. For one of those, keep **AI model** and pick a Gemini model.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-google.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-google.gif" width="360" alt="A German sentence is selected, Translate tapped, and Google's translation opens in the small popup under it"></a><br>
<sub>The German sentence from above, by Google Translate. KOAssistant 0.27.0</sub>

- **What is sent:** only the text you translate and the two languages (Google works out the language of the text itself). No prompt, no book title, no text around your selection, no key. It goes to the server KOReader's own translator is set to, and like any web request it carries the app's name and version.
- **Where the answer shows:** in the same [Minimal Popup](Chat-Windows#minimal-popup) or translate window as a model's, with the same **+** to keep it, **Save to Note**, automatic saving and export for Anki. A saved translation's menu, and the Anki file's Model column, say **Google Translate**.
- **While it waits:** a small "Translating…" notice in the corner of the screen, for a selection and for a whole page, so the page stays readable. A tap, a swipe or the Back key cancels; a page button does nothing.
- **The same text with AI:** in the translate window, the first button reads **With AI** in place of → Chat. In the Minimal Popup, long-press the **+** and pick **Translate again with AI**. No AI model has seen the text, so there is no chat to continue; this is the way to one.
- **For one translation:** long-press **Translate (KOA)** in the highlight menu. It offers **With AI** or **With Google Translate**, whichever is not your setting ([Actions and Menus](Actions-and-Menus#a-long-press-on-an-action)).
- **For one book:** Book Settings → Language → **Translate with** ([Languages](Languages#per-book)).
- **When it cannot translate:** if Google cannot be reached, refuses (too many translations in a short time), or has no translation for your language (Norwegian Nynorsk, Ancient Greek and Biblical Hebrew among the listed ones), a message says so and offers **Translate with AI**.
- **Words you type along with Translate** in the Chat/Action window are an instruction, so that translation goes to the AI model.
- **Your own translating actions** are prompts for a model and stay with the AI model whatever this setting says.
- **On a page of a PDF or a DjVu** the printed lines are joined into paragraphs before Google translates them, so sentences are translated whole.

### KOReader's own Translate in KOAssistant's windows

KOReader has a Translate of its own, which uses Google Translate and opens KOReader's translation window. It has three doors in a book:

- the **Translate** button of the highlight menu, beside **Translate (KOA)**;
- the long-press action **Translate** (KOReader's gear menu → Taps and gestures → Long-press on text), which translates whatever you select with no menu;
- **Translate current page** (KOReader's menu and its gesture).

**Settings → Translate → Show KOReader's Translate in KOAssistant** (off by default) makes all three answer in KOAssistant's [Minimal Popup](Chat-Windows#minimal-popup) or translate window instead:

- **What you gain:** the popup beside the text you selected, the **+** that keeps the translation as a note with one tap, **Save to Note**, automatic saving, export for Anki, and the popup again when you tap the kept passage later.
- **Who translates:** still Google Translate, whatever **Translate With** says. So the two buttons can be two translators: **Translate** asks Google, **Translate (KOA)** asks your AI model. **With AI** in the window and **Translate again with AI** on the popup's **+** work as after any Google translation.
- **The language:** KOAssistant's **Translation Language** (and a book's own), not the **Translate to** language of KOReader's translation settings. Google works out the language of the text itself.
- **No restart:** the switch works from the next translation, and turning it off gives KOReader's own window back.
- **Translate current page** then behaves as [Translate Page](#translate-page) does, the question before a page is sent included.

What stays KOReader's:

- **The Translate button in KOReader's dictionary window.** KOReader shows none there unless you add it (KOReader 2026.07 and later: under the magnifier tab of KOReader's top menu, its settings row, then Dictionary settings → Customize buttons), and the box behind the pencil beside the headword has one too. Both translate the word, in KOReader's window.
- **A selection on a scanned page**, which KOReader reads with its own text recognition.
- **Alternate translations and a definition.** For a single word KOReader's window lists them under the translation; KOAssistant's popup shows the translation alone. With the switch off you have KOReader's window again.

### Translate Page

**KOAssistant: Translate Page** translates all the text on the page you see: it extracts the visible page's text, sends it to the Translate action, and opens the result in the translate window. It is the Translate action as you have set it up: a model or a behavior you gave Translate on [its page](Actions-and-Menus#an-actions-page) counts here too, and for the **Translate** row you get when you select text inside a KOAssistant window. It works with PDF, EPUB, DjVu and the other document formats KOReader opens.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-page.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-page.gif" width="360" alt="A corner is tapped, Translate Page picked in Quick Actions, and a German page appears in English in the translate window"></a><br>
<sub>KOAssistant 0.27.0</sub>

- Run it from a gesture (reader only; the gesture can be bound on **Settings → Menus & Buttons → Gestures**) or from the **Translate Page** button of the Quick Actions panel ([Setup, Gestures and Panels](Setup-Gestures-and-Panels)).
- The original text is hidden (**Hide for Translate Page**, on by default).
- No surrounding context is added, the Minimal Popup is never used, and **Save to Note** is grayed out, since there is no highlight.
- KOReader's own **Translate current page** opens this window too, with Google, once **Show KOReader's Translate in KOAssistant** is on ([above](#koreaders-own-translate-in-koassistants-windows)).
- With **Translate With** on Google Translate the page goes to Google. The page is "the text around what you tap" ([Privacy and Data](Privacy-and-Data)): if you have that on Ask, the question names Google Translate, and **With AI** in the window asks again for your AI provider before the page goes there.
- In a PDF or a DjVu what is printed around the text (the title over the page, its number, an address up the margin) is left out, as in [all that is sent of such a book](Privacy-and-Data#text-extraction-settings).
- **A page without text** (a scan) can be translated from its image, by a model that [reads images](Select-from-Page-Image#models-that-read-images). Translate Page first says that there is no text, and sends nothing until you choose:
  - **Translate the Image** sends an image of the whole page, this once.
  - **Always do this in this book** does that by itself from now on, on every page of the book without text. It is the setting [Read Pages as Images](Select-from-Page-Image#a-long-press-on-the-page) for this book, so a long-press on such a page then picks from its image too.
  - **Select from Page Image** opens the page, to translate a part of it.
- **A PDF whose text comes out as the wrong letters** translates badly from its text. Set [Read Pages as Images](Select-from-Page-Image#a-long-press-on-the-page) to **Every page** for that book, and Translate Page always sends the page's image.
- **Google Translate takes text only.** With **Translate With** on Google Translate, a page's image goes to your AI model only when you tap **Translate the Image**.
- Good for academic reading and foreign-language texts.

## Language indicators

The dictionary and translation languages can follow other settings. Their own tiles on Quick Settings, **Dictionary** and **Translate**, show return symbols when they do (tap a tile to change the language):

- `↵` = following your answer language (for example "Translate: English ↵")
- `↵T` = following your translation language (for example "Dictionary: English ↵T")

A book's own language shows "(book)" instead. In the Settings menu the rows say it in words: "Translation Language: Follow Answers (English)", "Dictionary Language: Follow Translation (English)" or "Follow Answers (English)". How the languages work together: [Languages](Languages#translation-and-dictionary-languages).

## Right-to-left languages

Dictionary and translate windows handle right-to-left (RTL) languages specially. When your dictionary or translation language is Arabic, Classical Arabic, Persian or Urdu:

- **Direction:** the window lays its text out right to left: in the Markdown view paragraph by paragraph (in a dictionary window a paragraph that starts with a right-to-left word is laid out right-to-left, so a headword followed by a Latin pronunciation guide and an English gloss stays on the right; in a translate window the translation reads right-to-left and the original left-to-right), in Plain Text as a whole. **Settings → Dictionary → Answer Display → Plain Text** (off by default) uses Plain Text in dictionary windows whatever your View Mode.
- **Bidirectional alignment:** entries with right-to-left content are aligned correctly, and mixed content (an Arabic headword with an English pronunciation guide) reads in the right order.
- **Phonetic transcriptions** are anchored to display correctly beside right-to-left headwords.

A word or a sentence taken from a PDF in one of these languages, or in Hebrew, arrives as it is printed, though KOReader alone often gets its letters or words in the wrong order: [Arabic and Hebrew text in PDFs](Languages#arabic-and-hebrew-text-in-pdfs).

Both views draw Arabic, Persian and Hebrew in their own faces (in the Markdown view the **Right-to-left text font** for Arabic and Persian, FreeSans for Hebrew). Your Markdown or Plain Text preference stays as it is whatever the language. Chat and artifact windows lay every paragraph out in its own direction the same way: see [Chat Windows](Chat-Windows#markdown-and-plain-text) and [Languages](Languages#right-to-left-scripts). Fonts that do not render at all: [Troubleshooting](Troubleshooting#font-issues-with-arabic-and-other-right-to-left-scripts).

## Custom dictionary actions

The built-in dictionary actions use prompts that work in many situations:

- **monolingual lookups** (an English word, English definitions)
- **bilingual lookups** (a French word, English definitions and translations)
- **context-aware disambiguation** (Ctx on)

For the best results, fit them to your own use. You can [change a built-in's prompt](Actions-and-Menus#changing-a-built-ins-prompt) on its page, or **create dictionary actions of your own** beside them:

1. Open **Settings → Actions & Prompts → Manage Actions**.
2. **Hold** Dictionary or Quick Define, then **☰ → Duplicate** (tapping the row only turns the action on or off). The copy's page opens.
3. Change its **Prompt** for your language pair or learning style.
4. Add it to KOReader's dictionary window: tick **Dictionary window** under **In menus**.
5. Make it the bypass for one-tap lookups: **Settings → Dictionary → Dictionary Bypass**.
6. For the fastest answers, leave the bypass on Quick Define, or point it at your own lightweight action.

A duplicate keeps the original's window, its model and reasoning settings and the tick **Dictionary action**. Put the dictionary language into your prompt with `{dictionary_language}`, and say with `{context_section}` (or `{context}`) where the word's sentence stands; without it the sentence comes at the end ([Template Variables](Template-Variables)).

**From scratch:** open **Settings → Menus & Buttons → Dictionary Window → Dictionary Window Buttons** and tap **☰ → New Action…**. Give it a name and a prompt, and it is in the window and a [dictionary action](#dictionary-actions) from the start ([Creating actions](Actions-and-Menus#creating-actions)).

**Examples:**

- **"EN→AR Dictionary":** explicit Arabic translation with English metalanguage
- **"Monolingual French":** definitions only in French, no translations
- **"Etymology Focus":** start from Deep Analysis and remove the morphology sections
- **"Quick Vocab":** a minimal definition and an example sentence, for flashcards

**Tips:**

- Give dictionary actions a **lighter model** (for example Haiku) of their own (**Model** on the action's page). Translate and Quick Define already ask for your provider's faster model while **Settings → Model & Keys → Faster Models for Quick Actions** is on (the default; see [Providers and Models](Providers-and-Models)).
- **Context on** (the default) disambiguates the word as it is used; **context off** gives complete entries with every sense.

## Vocabulary builder

The dictionary windows (small and full-size, from the bypass and from the buttons in KOReader's window) work with KOReader's Vocabulary builder:

- **Auto add on** (KOReader's Vocabulary builder has **Auto add new words** on): a word you look up through the dictionary bypass is added for you, and the window's button reads **Added**, grayed out. A word looked up from KOReader's dictionary window is handled by KOReader itself, and the button shows the same state.
- **Auto add off:** the window shows **+Vocab** to add the looked-up word by hand. When the answer came in the [Minimal Popup](Chat-Windows#minimal-popup), long-press its **+**: **Add to vocabulary builder** is in that menu. The word is stored as KOReader's own lookups store it, the punctuation around the selection removed; both need the Vocabulary builder plugin enabled.

**What the builder keeps:** the word, its book and, with its own **Save context** on, the sentence around the word (for a word the bypass adds and for a word you add by hand too, when it was looked up in the book). It keeps no definition: at review it looks the word up in whatever dictionaries are installed then, so an AI answer never shows there. To keep a definition or an AI answer with the word, save it as the word's note ([Saving lookups and translations](#saving-lookups-and-translations)).

**Settings → Dictionary → Notes & Saving → Dictionary Bypass: Auto Add New Words** (on by default) decides whether the bypass follows KOReader's auto-add. Turn it off if you use the bypass to analyze words you already know and do not want them added; **+Vocab** still adds a word by hand.

## Keeping a definition from KOReader's dictionary

A definition from the dictionaries you installed in KOReader can be kept as a note on the word, the way an AI answer is kept ([Save to Note](Contexts-and-Chat#save-to-note)). No AI is used.

- **+Note** on KOReader's dictionary window saves the definition on screen as the note of the word you looked up, and closes the window. The word gets one highlight; look the same word up again and the next definition joins the same note. The button shows for a word looked up in a book, when the dictionary found something, also for a word you picked on a scanned page ([Select from Page Image](Select-from-Page-Image#keeping-what-you-picked)) and when you came from an AI answer through **Open KOReader's dictionary**: the definition is then kept on that same word, under the AI answer if you saved one. **Settings → Menus & Buttons → Dictionary Window → Show +Note** turns it off (the same switch is under **Settings → Dictionary → Notes & Saving**).
- **A part of a definition:** select the words you want inside the definition. With **Settings → Dictionary → Notes & Saving → Save Selected Part of a Definition** on (off by default), that part is saved at once as the word's note, in the entry's own words and paragraphs, and the window closes; this takes the place of KOReader's own lookup of the selected text there. With **Selection Menu in KOReader's Windows** on instead, the selection popup has **Save Selection to Note**. The same row is in the selection popup of KOAssistant's own dictionary and translate windows, and of the Minimal Popup, so you can keep three words of an AI answer too.
- **A word looked up inside a definition:** select a word in a definition and KOReader opens a second dictionary window for it. **+Note** shows there too (and a selected part is saved there the same way): that definition is added to the note of the word you started from, under what the note already holds, with the other word in bold above it so you can tell the definitions apart. Every save adds to the note; nothing is replaced, and the same text is not written twice. The popups close after a save; to add another definition, look the word up again.
- **The headword:** a dictionary lists a word under its headword, "sow" for "sowed". The highlight is the word as the book prints it, so the headword is written above the definition in the note, in bold, when it is not the word in the book. **Settings → Dictionary → Notes & Saving → Headword in the Note** has **When it differs** (the default), **Always** and **Never**. It is not written twice: not above a definition that starts with its headword, and not above a second part of the same entry. In the [file for Anki](Conversations-Notebooks-and-Export#export-saved-answers-for-anki) the headword is never part of the Back; it has a column of its own.
- **Later:** tap the highlighted word and the note shows in the Minimal Popup, with the dictionary's name in its menu ([tapping a highlight](Contexts-and-Chat#tapping-a-highlight-that-has-a-saved-answer)). Such notes are KOReader's own highlight notes, and they go into the [file for Anki](Conversations-Notebooks-and-Export#export-saved-answers-for-anki) with your other dictionary answers.

## KOReader's dictionary in the Minimal Popup

**Settings → Dictionary → KOReader's Dictionary → Show KOReader's Dictionary in the Minimal Popup** (off by default; the [Setup Wizard](Setup-Gestures-and-Panels#setup-wizard) asks once what a long press on a word should bring up, and this is one of its answers; the same switch is in **Settings → Minimal Popup**, and behind a long press on the **Dictionary** or the **Minimal Popup** tile of Quick Settings, as **KOReader's Dictionary in the Popup**) shows the definitions of the dictionaries you installed in KOReader in the [Minimal Popup](Chat-Windows#minimal-popup), beside the word you selected, in place of KOReader's dictionary window. No AI is used and nothing is sent.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/koreader-dictionary.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/koreader-dictionary.gif" width="360" alt="A rare word is selected and the definition of KOReader's own dictionary appears in the small popup beside it"></a><br>
<sub>KOAssistant 0.27.0</sub>

- **What it shows:** each definition as KOReader's own window shows it, with the dictionary's own formatting (bold, italics, lists, its line breaks and its own stylesheet), in the popup's font size; a short definition gets a small box. The headword is in bold above it, as KOReader's window shows it. **Settings → Dictionary → KOReader's Dictionary → Headword in the Popup** has **Always** (the default), **When it differs** (only when the headword is not the word you selected, as in a note) and **Never**. It is not written twice above a definition that starts with it.
- **Several dictionaries:** the count stands between two arrows in a small line at the bottom of the popup (‹ 1 / 3 ›). Tap an arrow, or swipe left or right on the popup, as in KOReader's window; after the last comes the first again. The page-turn keys scroll a long definition and then go on to the next one, as in KOReader's window; on a device with a keyboard, Shift and a page key goes there at once. Hold an arrow to go straight to the last or the first. The arrows are small and stand right by the count, but a tap near one counts: about a fingertip wide (9 mm) each side of the middle of the count. Each definition takes the place of the one before: the popup keeps its width, its side of the word and the edge next to the word, and only grows or shrinks away from the word.
- **The dictionary's name** stands in small grey text beside the count, so you know which dictionary you are reading. With several definitions it has a small ▾ after it: tap the name for the list of all of them, and tap the one you want. A long name is cut short; it never makes the popup wider. **Settings → Dictionary → KOReader's Dictionary → Dictionary Name in the Popup** has **With several entries** (the default: only when there is something to turn through), **Always** and **Never**.
- **A link to another entry** (a "see also") is followed with a tap: that entry opens in a second popup beside the link, over the first, as a word you select in a definition does. A link to a web page opens KOReader's external link dialog, as in any answer ([Chat Windows](Chat-Windows#the-chat-window)).
- **Moving it:** hold the popup's edge or a blank part of it and drag, as for any [Minimal Popup](Chat-Windows#minimal-popup). A swipe does not move it (up and down scroll a long definition, left and right turn), as in KOReader's dictionary window.
- **A row of buttons** can stand under the definition: Wikipedia, a search in the book, Translate, your AI action and **More…**. It is off by default ([below](#a-row-of-buttons)).
- **Tap the popup** (anywhere but a link, an arrow, a button or the **+**) and KOReader's dictionary window opens for the same word, at the definition you were reading, with all its buttons (Highlight, +Note, Wikipedia and the rest).
- **Tap outside**, or press Back, to close it. The word stays marked for half a second longer, as after KOReader's window, so that your eye finds the place. The page-turn keys never close it.
- **The +** keeps the definition shown as the word's note, as **+Note** does ([Keeping a definition](#keeping-a-definition-from-koreaders-dictionary)): it turns into a tick and the popup stays. Tap the tick to take it out again. Long-press the **+** for the popup's menu. At the top: **Open KOReader's dictionary**, **Look up another word…** (below), **Show all entries…** (the list of the definitions, where the popup shows no name to tap), **Add to vocabulary builder** (when KOReader has not added the word already) and your AI action on the word (Quick Define as shipped: the one the [Dictionary Bypass](#dictionary-bypass) runs). Under them the popup's switches: its shape, its font size and **Buttons in the Popup** (the row of buttons, [below](#a-row-of-buttons)). A tap on one changes the popup at once and the menu stays open ([Minimal Popup](Chat-Windows#minimal-popup)). At the bottom: **Dictionary Settings…** and **Minimal Popup Settings…**. These two open the panels you get by holding the **Dictionary** and the **Minimal Popup** tile of Quick Settings, over the popup: close the panel and the definition is there again, and if you switched the dictionary's popup off in it, the same word opens in KOReader's window. **All Settings…** in a panel closes the popup and opens that feature's whole screen; the headword's and the name's choices are there under **KOReader's Dictionary**. A word looked up from a window rather than the page has no place in the book to keep it at: the menu sign (three bars) sits in the corner instead of the **+**, and a tap on it opens the menu.
- **A word inside a definition:** hold it and its definitions open in a second popup beside it, over the first. What you keep there goes on the word you started from, as in KOReader's window. Close it and the first one is back.
- **Another word:** when the dictionary found the wrong thing (another form of the word, a letter the scan got wrong), long-press the **+** (with the row of buttons on, tap **More…**) and pick **Look up another word…**. KOReader's own box opens with the word in it: change it and tap **Search dictionary**. The new definition opens in a second popup beside the same word on the page.
- **Where KOReader's window opens as before:** Wikipedia, a word with no definition (KOReader's window then offers a fuzzy search and Wikipedia), a word you look up inside KOReader's own dictionary window, that window made larger (spread two fingers on it), the dictionary search from the menu, and the word under review in the Vocabulary builder.
- **With other plugins:** a plugin that changes what KOReader's dictionary shows (one that keeps only the entry for the place you are reading, say) does so in the popup too. A lookup such a plugin opens in a window of its own, with its own buttons, stays in that window.
- **With the [dictionary bypass](#dictionary-bypass) on**, a long-press runs its action instead; the popup then shows only the words you look up with KOReader's **Dictionary** button in the highlight menu. An exact X-Ray name still opens its X-Ray entry first.

### A row of buttons

**Settings → Dictionary → KOReader's Dictionary → Buttons in the Popup** (off by default) puts a row of buttons under every definition in the popup. The same switch is in the popup itself: long-press the **+** and tap **Buttons in the Popup**. The row is there at once, and a second tap in the same place takes it away again. With the row the popup is one row taller, and always as wide as it gets.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/dictionary-buttons.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/dictionary-buttons.png" width="360" alt="A rare word is selected, its definition stands in the small popup, and under it a row of buttons: icons for Wikipedia, Search and Translate, then Quick Define, and three dots for More…"></a><br>
<sub>KOAssistant 0.27.0</sub>

| Button | Tap | Long-press |
|---|---|---|
| **Wikipedia** | KOReader's Wikipedia window for the word, over the popup | |
| **Search** | KOReader's own search for the word in the book. The popup closes | |
| **Translate** | Your [Translate](#translation) action on the word | The long press of the action |
| **Quick Define** (your AI action, by its name) | Asks the AI about the word, whether the dictionary bypass is on or off | Your other AI actions for a word: tap one to run it this once. Below them, **Always: …** picks what the button runs from now on (the [Dictionary Bypass](#dictionary-bypass), once on, runs the same action), and **Choose Actions…** opens the list of actions, which is the one of KOReader's dictionary window ([Choosing the buttons](#choosing-the-buttons)) |
| **More…** | Every button that is not on the row | The list that picks the row |

All but your AI action show an icon as shipped: hold **Wikipedia** or **Search** and it says its name. With **Button Icons** off they have words.

Under **More…**, unless you put them on the row:

- **AI Actions…**: the same choice as a long-press on the AI button.
- **Highlight**: marks the word in the book, without a note. (The **+** marks it too, and keeps the definition as its note.) **Unhighlight** takes the mark off again.
- **Copy the definition**, **Add to vocabulary builder** and **Look up another word…**
- **→ Chat**: opens the Chat/Action window on this definition, to ask about it or run an action on it.
- **Open KOReader's dictionary**: KOReader's own window for the word, as a tap on the text does.

A button shows only where it has something to do: a word you looked up inside a definition does not stand on the page, so it has no Search and no Highlight. When your AI action is Translate, there is one button for the two. On a small screen the last buttons that do not fit are under **More…** as well.

**The row is yours.** A long-press on **More…**, **Choose Buttons…** in the menu of the **+** (long-press it), or **Settings → Menus & Buttons → Window Buttons → Minimal Popup Buttons** opens the list: tap a button to put it on the row or to take it off, long-press one on the row to move it. At the foot of the list you can turn the whole row off again, or have words in place of icons (**Button Icons**, one setting for every window's buttons; your AI action has its name either way). It works as the chat window's list does ([Your own row](Chat-Windows#your-own-row)), but this popup always has one row.

With the row on, the menu of the **+** holds the popup's switches and settings alone: everything else it had is on the row or under **More…**. The buttons are for KOReader's dictionary only. An AI answer in the popup has none: a tap on it opens its window.

## Saving lookups and translations

The answers of [dictionary actions](#dictionary-actions) are **not saved as chats** by default (**Settings → Dictionary → Notes & Saving → Save Lookups as Chats** is off), so single-word lookups do not clutter your chat history. An ordinary action you run on a word, Explain for example, is saved as a chat, from KOReader's dictionary window too.

- **Off** (the default): to keep a lookup, or to ask more about it, tap **→ Chat** in the dictionary window (small or full-size). The full chat window opens. **Save**, under its **More…**, keeps the chat with the current document. You can ask follow-up questions there, for example about etymology or usage patterns, and while **Auto-save Chats** is on **All chats** the first of them saves the chat.
- **On:** dictionary chats follow **Settings → Saving & Exporting → Auto-save Chats** ([Conversations, Notebooks and Export](Conversations-Notebooks-and-Export#auto-save)).

Translations work the same way with **Settings → Translate → Notes & Saving → Save Translations as Chats** (off by default): save one through **→ Chat**.

## Related

- [Setup, Gestures and Panels](Setup-Gestures-and-Panels): Text Selection, the highlight bypass, the bypass gestures and the tiles of the panels.
- [Languages](Languages): your languages, the dictionary and translation targets, and per-book languages.
- [Chat Windows](Chat-Windows): the full chat window behind → Chat, the Minimal Popup, and selecting text inside windows.
- [Using X-Ray](Using-X-Ray): underlined names, cards and Look up in X-Ray.
- [Actions and Menus](Actions-and-Menus): editing and creating actions, their view modes and their menus.
- [Settings Reference](Settings-Reference): every row of the Dictionary and Translate settings with its default.
