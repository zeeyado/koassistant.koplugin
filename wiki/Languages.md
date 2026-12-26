# Languages

Three different things are called "language" in KOAssistant: the languages the AI answers in, the target languages of the Translate and Dictionary actions, and the language of the plugin's own interface. This page covers all three, the per-book overrides, and right-to-left scripts, in the windows and in the pages of a PDF.

## The AI's languages

**Settings → AI Language Settings** controls what language the AI responds in.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/languages-your-languages.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/languages-your-languages.png" width="360" alt="Your languages: English and Arabic ticked"></a><br>
<sub>KOAssistant 0.26.0</sub>

**Auto-detection.** KOAssistant takes your language from KOReader's UI language. If you have not configured any languages, the AI answers in your KOReader language (KOReader in Français: the AI answers in French), and translation and dictionary actions follow it too. The detected language shows as "(auto)" on the Your Languages row of AI Language Settings. Once you set a language yourself, auto-detection is no longer used. A reader who completed the setup wizard before this feature existed and never configured languages gets a one-time prompt offering the detected KOReader language (non-English UIs only).

- **Your Languages**: the languages you speak or understand. The picker lists 47 languages in their own scripts (日本語, Français, Español …) and five classical ones; pick several. They are sent to the AI in the system prompt.
- **Primary Language**: which of your languages the AI answers in by default. The first in your list unless you choose another.
- **Additional Languages**: extra languages for translation and dictionary targets that do not affect the AI's response language. They are not sent in the system prompt; they appear in the translation and dictionary pickers and in the Language button of the dictionary and translate windows. Use them for scholarly work (Latin, Sanskrit, Ancient Greek), for a language you are learning (translate into it), or for a language you understand but do not want the AI to default to.
- **Answer in the Book's Language**: off by default. When on, a book whose text is in one of Your Languages is answered in that language: for every request about the book it is the primary language, exactly as if you had set it as the book's AI response language ([Per book](#per-book)), so the AI still switches when you write in another of your languages or ask for one. The book's language is the Book text language you picked or typed for it in Book Settings → Languages, else the one the book records: its metadata, and for an EPUB or other reflowable book that records none, the language of KOReader's Typography rules for it. A book that is not open (a request from the file browser) is read the same way from what KOReader saved when it was last opened; for a book never opened, the metadata the cover browser has read from it, if it has, and otherwise nothing. This does not depend on Tell the AI the Book's Language. A code (`de`, `de-DE`, `de_DE`, `deu`) and a name (`German`, `Deutsch`) count alike, and the variants of Chinese, Norwegian and Portuguese count as one language, so a book in European Portuguese is answered in Brazilian Portuguese if that is the one you listed. A book in a language that is not among Your Languages (an Additional Language included), or that records none or `und`, keeps your primary language, and so does any request that is not about one book (a general chat, a library action). A book's or group's own AI response language always wins. The translation and dictionary languages do not change ([Translation and dictionary languages](#translation-and-dictionary-languages)).
- **Tell the AI the Book's Language**: off by default. Set to "From the book's metadata", [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) tells the AI what language the book's text is in, so it searches in that language even if you ask in another. That is the language the book records; an EPUB or other reflowable book that records none sends the language of KOReader's Typography rules for it instead, and for a PDF that records none no language is named. It can be overridden per book or group in Book Settings → Languages, where you can also pick or type a language.

**Native scripts.** Languages appear in their own scripts in menus and settings; the system prompt uses their English names, which language models follow more reliably. Classical languages (Ancient Greek, Biblical Hebrew, Classical Arabic, Latin, Sanskrit) are shown in English only. **Custom languages:** "Add Custom Language..." at the top of the Your Languages and Additional Languages pickers takes a language that is not in the list; it stays there, and in the translation and dictionary pickers, until you untick it. "Custom..." at the end of the translation and dictionary pickers sets that one target without adding it to a list. A typed language reaches the AI exactly as typed.

**How answers work.** The AI answers in your primary language by default. When you write words of your own (a question, a comment, a reply) in another of Your Languages, it is told to answer in that one, and if you ask it to answer in another language ("answer in Spanish"), it does. The switch to the language you write in is best effort: it depends on the model, and a small or fast one may keep to your primary language, all the more when the book is written in it (a short "explain" typed in an Arabic book can come back in Arabic). To be sure of a language, ask for it in your message, or pick it for the chat ([A chat's own language](#a-chats-own-language)). Of its own accord the AI switches only among Your Languages and never answers in an Additional Language, even when the content is in that language, because Additional Languages are not part of the language instruction. Examples: Your Languages `English`: always English. Your Languages `Deutsch, English, Français`, primary `English`: English by default, German or French when you write in them. Additional `Latin, Sanskrit`: in the translation and dictionary pickers only. Your Languages `Deutsch, English`, primary `English`, Answer in the Book's Language on: English for an English or a French book, German for a German book, and English in the German book too when you write in English.

**How it reaches the AI.** Your languages go last in the system message, after the behavior, the domain and a book's Background note; the instruction tells the AI to answer in the language you write in when it is one of Your Languages, in your primary language when you only tap an action, and in any language you ask for ([Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains)). A built-in action you tap without typing anything also ends its request with one short line that names the same language ("Respond in Arabic."), because small, fast models follow a line at the end more reliably than the system message; the line is not kept in the chat, and a question you type, words you type with an action and your replies get none. A built-in whose [prompt you wrote yourself](Actions-and-Menus#changing-a-built-ins-prompt) keeps the line, unless your text names a language. Translate and the dictionary actions (Dictionary, Quick Define, Deep Analysis) have **Answer language: As the prompt says**, because their prompts name the target language themselves (`{translation_language}`, `{dictionary_language}`). Pick that for an action of your own whose prompt already names a language too; otherwise leave it on **Your setting** ([Actions and Menus](Actions-and-Menus#an-actions-page)). A prompt can also name your answer language with `{response_language}` (the primary in effect, a book's override and Answer in the Book's Language included); the X-Ray's prompts do, so a foreign-language book's X-Ray is still written in your language ([Template Variables](Template-Variables)). With Answer in the Book's Language on, the X-Ray of a book in one of Your Languages is written in the book's language. Saved results keep the language they were written in, and a chat keeps the language instruction it started with, also when you continue it later: an X-Ray built before you turned the setting on (or set the book's AI response language) stays in the old language until you rebuild it, and an update adds to it in the new one.

### A chat's own language

With two or more of Your Languages, the gear menu of the input dialog and of a chat window (and of its Reply box) has an **AI response language** row under the model. It names the language the chat is answered in. Tap it for **Follow** (your primary language, or the book's own, named in the row: "Follow global (Deutsch)", "Follow book (Français)") and each of Your Languages. A language picked there is this chat's alone:

- every request of the chat is answered in it, the first one and every reply, unless your words ask for another language; the row then reads "(this chat)";
- it is kept with the chat, and a chat you continue from Chat History keeps it;
- a new chat or action follows your languages again, and **Follow** gives this chat back to them.

Results a book keeps (an X-Ray, a summary, a recap, a quiz) are always written in the language set for the book, never in one picked for a chat, so a later update does not mix two languages. Translate and the dictionary actions name their own language, so a pick does not change their answer, and their windows have no such row. A pick reaches the AI as a language instruction of its own in place of the one above, and as one short line at the end of each request ("Otherwise respond in English."), which is not kept in the chat.

## Translation and dictionary languages

Four settings work together:

1. **Your Languages**: sent to the AI.
2. **Primary Language**: the default response language, one of Your Languages.
3. **Translation language** (**Settings → Translate Settings → Translation Language: …**): the language the Translate action translates into. It follows the primary language (`↵`) until you pick another one in its list, which holds **Follow Primary**, Your Languages, the Additional Languages and **Custom...**.
4. **Dictionary language** (**Settings → Dictionary Settings → Dictionary Language: …**): the language dictionary answers are written in; it follows the translation language by default (`↵T`), and can follow the primary (`↵`) or be set on its own, with the same picker.

Following the primary means your global Primary Language: neither a book's AI response language nor Answer in the Book's Language changes the translation or dictionary language, so an English book is not translated "into English". A book's own Translation language and Dictionary language set those per book ([Per book](#per-book)).

The **Languages** tile of [Quick Settings](Setup-Gestures-and-Panels#quick-settings) has the three languages in one window. The tiles **Translate** and **Dictionary**, which you can [add to a panel](Setup-Gestures-and-Panels#arranging-a-panel), also show what they follow: `↵` after a language means it follows the primary language, `↵T` that the dictionary follows the translation language. Two example setups:

- Your Languages English and Spanish, primary English, additional Latin, translation `↵`, dictionary `↵T`: the AI knows you understand English and Spanish, answers in English, translates into English, defines words in English, and Latin is available in the pickers for scholarly texts.
- Your Languages English, primary English, additional Spanish and Latin, translation Spanish, dictionary `↵T`: the AI answers in English, translates into Spanish, defines words in Spanish (useful while reading Spanish), and Latin is there for translation when needed.

The dictionary's and translator's other settings are on [Dictionary and Translation](Dictionary-and-Translation).

## Per book

[Book Settings](Book-Settings-and-Book-Hub) → Languages holds five overrides, each Follow global by default:

- **AI response language**: the language the AI replies in for every action on this book. Keep your global answers in English and set a French novel to French; the book's language joins Your Languages in the instruction, so the AI still switches when you write in one of your other languages. It wins over Answer in the Book's Language; with that setting on, the row of a book that is answered in its own language reads "Follow global (book's language: Deutsch)".
- **Translation language**: the Translate action's target for this book.
- **Translate with**: who translates in this book, the AI model or Google Translate with no AI ([Dictionary and Translation](Dictionary-and-Translation#translate-with-google-instead-of-ai)). A book only; a group and a folder have no such value.
- **Dictionary language**: the definition language for lookups in this book.
- **Book text language**: what language the book's text is in, told to the AI when it searches the text: Off, From metadata, a language from the list, or Custom (typed, so "German and Latin" works). It follows the global "Tell the AI the Book's Language" unless set here, in a group or for the book's folder. A language picked or typed here is also the book's language for Answer in the Book's Language; Off and From metadata leave that setting with the language the book records.

The AI response language changes the default reply language for every action; the translation and dictionary languages affect only Translate and the dictionary actions, and the book text language only what Text Search tells the AI. A [group](Book-Groups-and-Series)'s Group Settings and a [folder's settings](Book-Settings-and-Book-Hub#folder-settings) have the same Languages screen, for all their books. With a book open, the Language, Translate and Dictionary buttons of Quick Settings show the book's own value marked "(book)". Holding **Language** opens this screen; holding **Translate** or **Dictionary** opens that feature's quick panel, whose **This Book's Languages…** row leads here ([Setup, Gestures and Panels](Setup-Gestures-and-Panels#quick-settings)). With Answer in the Book's Language on, the Language button shows the book's language the same way when the book is answered in it. The list a tap on the Language button opens starts with that switch, above your languages.

## Right-to-left scripts

Right-to-left answers open in the Markdown view like any other: every paragraph is laid out in its own direction, so a mixed chat reads right block by block, and Arabic, Persian and Urdu letters are drawn in Noto Naskh Arabic wherever they appear, a word quoted inside an English sentence included (**Settings → Display Settings → Rendering → Right-to-left text font** picks another face, or None); Hebrew has its own face too ([Chat Windows](Chat-Windows#markdown-and-plain-text)).

In a **dictionary window** of a right-to-left language (Arabic, Classical Arabic, Persian or Urdu; a custom language you typed counts only when spelled exactly as in this list) a paragraph that starts with a right-to-left word is laid out right-to-left, so a headword followed by a pronunciation guide and an English gloss stays on the right, and mixed entries keep their order in Plain Text too: see [Dictionary and Translation](Dictionary-and-Translation#right-to-left-languages).

Plain text is your choice, never automatic: the view switch for one window (**View** in its gear menu, the **MD ON / TXT ON** button in a dictionary window), **Settings → Display Settings → Rendering → View Mode** for all of them, **Text Mode for Dictionary** for the dictionary windows. Fonts that do not render at all are a KOReader font question: see [Troubleshooting](Troubleshooting#font-issues-with-arabic-and-other-right-to-left-scripts).

## Arabic and Hebrew text in PDFs

A PDF holds the shapes on a page and where each of them stands, not the order in which they are read. In a line that runs from right to left KOReader therefore often gets the words wrong, although the page looks fine: letters change places (األوالد for الأولاد), vowel signs stand on the wrong letter, and words stick together or come in the wrong order. KOAssistant puts such a page right, on your reader and without AI, for everything that takes text from it:

- **Selecting and looking up.** The word under your finger is the word you get, in KOReader's dictionaries and its highlight menu as in KOAssistant's actions, and a selection is marked where its words stand.
- **Highlights.** A new one has the right words, and the arrows in its menu move its ends the way the text is read. One you made earlier keeps the text it has.
- **KOReader's search** finds what you type.
- **What the AI reads.** Actions, X-Ray, Recap, Translate Page and Text Search get every line in its order, with the cells of a table apart.

The same holds for Persian, Urdu and Hebrew, for lines that mix them with English, and for scans whose text comes from an OCR program such as Tesseract.

It cannot help where the file has no text or names the wrong letters, so that a copied word gives other letters or boxes: there [Select from Page](Select-from-Page) lets the AI read the picture of the page. Lines written up or down the page stay as KOReader reads them.

**Settings → Advanced → Repair Arabic and Hebrew Text in PDFs** (on by default) turns it off. It concerns PDFs alone: an EPUB holds its text in the order it is read.

## The interface's language

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/arabic-reader.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/arabic-reader.gif" width="260" alt="With KOReader in Arabic: a sentence is selected, the menu opens in Arabic, and Quick Explain answers in Arabic"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/chinese-reader.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/chinese-reader.gif" width="260" alt="The same with KOReader in Chinese: the menu and the explanation of two lines of verse"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/spanish-reader.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/spanish-reader.gif" width="260" alt="The same with KOReader in Spanish: the menu and the explanation of a line in English dialect"></a><br>
<sub>The menus and an explanation in Arabic, Chinese and Spanish. KOAssistant 0.27.0</sub>

The plugin's own menus, buttons and messages are available in 26 languages: French, German, Italian, Spanish, Portuguese, Brazilian Portuguese, Dutch, Finnish, Norwegian Bokmål, Swedish, Russian, Polish, Czech, Ukrainian, Simplified Chinese, Japanese, Korean, Vietnamese, Indonesian, Thai, Hindi, Bengali, Urdu, Arabic, Persian (Farsi) and Turkish. By default the interface follows KOReader's language (English when the plugin has no translation for it); **Settings → Display Settings → Plugin UI Language** picks another, or English for the original wording, and takes effect after KOReader restarts.

The translations are made by AI and marked "needs editing" on Weblate; reviewing them is the most useful small contribution there is ([Contributing](Contributing)).

## Related

- [Dictionary and Translation](Dictionary-and-Translation): the actions whose targets these settings set.
- [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains): where the language instruction sits in the prompt.
- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): the per-book rows.
- [Contributing](Contributing): translating the interface.
