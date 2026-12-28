# KOAssistant

[![GitHub Release](https://img.shields.io/github/v/release/zeeyado/koassistant.koplugin)](https://github.com/zeeyado/koassistant.koplugin/releases/latest)
[![Wiki](https://img.shields.io/badge/docs-wiki-blue)](https://github.com/zeeyado/koassistant.koplugin/wiki)
[![License: GPL-3.0](https://img.shields.io/github/license/zeeyado/koassistant.koplugin)](LICENSE)
[![AI-translated](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fhosted.weblate.org%2Fapi%2Fprojects%2Fkoassistant%2Fstatistics%2F&query=%24.fuzzy_percent&suffix=%25&label=AI-translated&color=8ab4f8&cacheSeconds=3600)](https://hosted.weblate.org/engage/koassistant/)
[![Human-reviewed](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fhosted.weblate.org%2Fapi%2Fprojects%2Fkoassistant%2Fstatistics%2F&query=%24.translated_percent&suffix=%25&label=human-reviewed&color=brightgreen&cacheSeconds=3600)](https://hosted.weblate.org/engage/koassistant/)

**A powerful, customizable, multi-provider AI assistant inside [KOReader](https://koreader.rocks/), the reading app for e-readers, phones and computers.**

<div align="center">

**[Install](#quick-setup)** · [Features](#features-and-capabilities) · [Privacy](#privacy-at-a-glance) · [AI providers](#supported-providers) · [Help](#getting-help) · **[Wiki](https://github.com/zeeyado/koassistant.koplugin/wiki)**

</div>

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/tour_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/trio_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/tour_phone.webp">
    <img src="screenshots/readme/trio.webp" alt="Three e-readers: a selected passage is explained in a small popup under it; an underlined name is tapped, its card opens, then its full entry, the list of characters and the page again; an Arabic sentence is translated in place">
  </picture>
</p>

## Features and capabilities

Tap a line to see it in action.

#### While reading

<details name="how" open>
<summary><b>Discuss a passage</b>: questions and follow-ups about the selected text</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-ask-a-passage_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-ask-a-passage_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-ask-a-passage_phone.webp">
    <img src="screenshots/readme/how-ask-a-passage.webp" alt="Text is selected, Chat/Action tapped and a question typed; a formatted answer arrives, then a reply and its answer">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat">Contexts and Chat</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows">Chat Windows</a></sub>
</p>
</details>

<details name="how">
<summary><b>Explain a passage</b>: a short explanation under the selection</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-explain_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-explain_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-explain_phone.webp">
    <img src="screenshots/readme/how-explain.webp" alt="A line in dialect is selected, Quick Explain tapped, and the explanation opens under it">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat">Contexts and Chat</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#minimal-popup">Minimal Popup</a></sub>
</p>
</details>

<details name="how">
<summary><b>Save an answer as a note</b>: kept with the passage it is about</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-keep-a-note_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-keep-a-note_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-keep-a-note_phone.webp">
    <img src="screenshots/readme/how-keep-a-note.webp" alt="The plus in the popup is tapped, and later a tap on the passage shows the answer again">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#save-to-note">Save to Note</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export">Conversations, Notebooks and Export</a></sub>
</p>
</details>

<details name="how">
<summary><b>Select from Page Image</b>: charts, tables, formulas and scanned pages</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-select_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-select_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-select_phone.webp">
    <img src="screenshots/readme/how-select.webp" alt="Select from Page Image is picked in the Quick Actions panel, a chart is tapped, Explain Figure picked, and the answer arrives">
  </picture>
  <br>
  <sub>In the wiki: <a href="wiki/Select-from-Page-Image.md">Select from Page Image</a></sub>
</p>
</details>

<details name="how">
<summary><b>Generate an image</b>: of a passage, a character or a description</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-image_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-image_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-image_phone.webp">
    <img src="screenshots/readme/how-image.webp" alt="A description of wind-bent trees is selected, Generate Image tapped and the style Woodcut picked; the image opens on the whole screen">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation">Image Generation</a></sub>
</p>
</details>

<details name="how">
<summary><b>Tables and lists</b>: answers are formatted as they arrive</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-table_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-table_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-table_phone.webp">
    <img src="screenshots/readme/how-table.webp" alt="A question asks for a table, and the answer arrives as a formatted table with a heading and a list">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#markdown-and-plain-text">Markdown and plain text</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#streaming">Streaming</a></sub>
</p>
</details>

#### Dictionary and translation

<details name="how">
<summary><b>AI dictionary</b>: the meaning of a word in its sentence</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-ai_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-ai_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-word-ai_phone.webp">
    <img src="screenshots/readme/how-word-ai.webp" alt="A German, an Arabic and an English dialect word are selected in turn, and the meaning of each opens beside it">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#dictionary-bypass">Dictionary bypass</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#dictionary-settings">Dictionary settings</a></sub>
</p>
</details>

<details name="how">
<summary><b>KOReader's dictionaries</b>: offline, in the same small popup</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-dictionary_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-dictionary_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-word-dictionary_phone.webp">
    <img src="screenshots/readme/how-word-dictionary.webp" alt="A rare word is selected and KOReader's own dictionary opens in the small popup">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup">KOReader's dictionary in the Minimal Popup</a></sub>
</p>
</details>

<details name="how">
<summary><b>Translate a sentence</b>: in place, by an AI model or by Google Translate</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-sentence_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-sentence_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-translate-sentence_phone.webp">
    <img src="screenshots/readme/how-translate-sentence.webp" alt="A German, an Arabic and a Chinese sentence are translated in turn, each in a small popup under it, then the German one by Google Translate">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translation">Translation</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translate-with-google-instead-of-ai">Google Translate</a></sub>
</p>
</details>

<details name="how">
<summary><b>Translate a page</b>: from the Quick Actions panel</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-page_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-page_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-translate-page_phone.webp">
    <img src="screenshots/readme/how-translate-page.webp" alt="A corner is tapped, Translate Page picked, and a Chinese page opens in English">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translate-page">Translate Page</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels">Setup, Gestures and Panels</a></sub>
</p>
</details>

<details name="how">
<summary><b>Languages</b>: answers in any language the model knows, menus in 26</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-languages_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-languages_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-languages_phone.webp">
    <img src="screenshots/readme/how-languages.webp" alt="Three e-readers with the menus and an explanation in Arabic, in Chinese and in Spanish">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Languages">Languages</a></sub>
</p>
</details>

#### X-Ray, recaps and spoiler protection

<details name="how">
<summary><b>X-Ray</b>: characters, places and terms, underlined in the text</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-who-is-this_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-who-is-this_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-who-is-this_phone.webp">
    <img src="screenshots/readme/how-who-is-this.webp" alt="An underlined name is tapped: its card opens, then its full entry; the way back leads through the list of characters and the X-Ray's menu to the page">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray">Using X-Ray</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray#marks-and-cards-while-you-read">Marks and cards while reading</a></sub>
</p>
</details>

<details name="how">
<summary><b>Every mention of a name</b>: listed by chapter, each one a tap away</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-mentions_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-mentions_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-mentions_phone.webp">
    <img src="screenshots/readme/how-mentions.webp" alt="An X-Ray entry's chapters are listed, then its mentions in one chapter, then one of them on its page in the book">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray#chapter-appearances">Chapter Appearances</a></sub>
</p>
</details>

<details name="how">
<summary><b>Spoiler protection</b>: answers stay within the pages read so far</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-no-spoilers_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-no-spoilers_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-no-spoilers_phone.webp">
    <img src="screenshots/readme/how-no-spoilers.webp" alt="Half way through a detective story a question is asked about the plot, and the answer gives nothing away">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Spoiler-Protection">Spoiler Protection</a></sub>
</p>
</details>

<details name="how">
<summary><b>Recap</b>: the story up to the current page</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-recap_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-recap_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-recap_phone.webp">
    <img src="screenshots/readme/how-recap.webp" alt="A corner is tapped, Recap picked, and a summary of the story so far arrives">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions#recap">Recap</a></sub>
</p>
</details>

### All features

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/trio2_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/trio2_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/trio2_phone.webp">
    <img src="screenshots/readme/trio2.webp" alt="Three e-readers: a recap of the story so far; the list of characters in the book and one of them; a quiz question with its answer and an explanation">
  </picture>
</p>

**While reading**

- **[Highlight menu](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat)**: translate, explain, define, summarize, analyze or connect the selected text, or ask a question about it. Short answers open in a small popup beside the selection, longer ones in a [chat window](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows) with replies. The same menu works on text selected inside an answer, a footnote or a dictionary entry.
- **[Select from Page Image](wiki/Select-from-Page-Image.md)**: pick a chart, a table, a formula or a word on a scanned page, to look up, translate, copy or ask about. For AI models that read images.
- **[Dictionary and translation](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation)**: an AI dictionary that takes the sentence into account, KOReader's own dictionaries in the same small popup, translation by an AI model or by Google Translate (no key needed), and lookups that open directly, without a menu.
- **[Spoiler protection](https://github.com/zeeyado/koassistant.koplugin/wiki/Spoiler-Protection)**: on by default. Answers stay within the pages read so far; adjustable for all books, for one book or for one chat.
- **[Image generation](https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation)**: an image of a passage, of a character or from a description, which can then be changed by saying what should be different, with a gallery on the device.

**Books and series**

- **[X-Ray](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray)**: a guide to the characters, places, ideas and terms up to the current page, updated while reading, with names underlined in the text.
- **[Recaps, summaries and quizzes](https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions)**: the story so far, a summary or an analysis of the document, an overview before reading, discussion questions, a quiz at the end of a chapter, suggestions for what to read next.
- **[Book Groups](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Groups-and-Series)**: a series or a project with a page and settings of its own, made by hand or kept in sync with a folder or a collection. The X-Rays in it share what they know, and one page shows everybody in all of its books.
- **[Types of Text](https://github.com/zeeyado/koassistant.koplugin/wiki/Research-Mode)**: a paper, an article, a manual, a textbook or a word of one's own, set for one text, a group, a folder or everything. The AI is told what it is, and papers have prompts and an X-Ray of their own.
- **[Book Hub](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub)**: one page per book with its saved results, chats, notebook, group and settings. A folder can have settings too, for every book in it.

**Chat**

- **[Chats](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat)** about a passage, a book, the library (what to read next, how books compare) or anything else. Buttons under the text box set what goes along: web search, the book's text, attachments, spoiler protection.
- **[Web search, Text Search and reasoning](https://github.com/zeeyado/koassistant.koplugin/wiki/Reasoning-Web-Search-and-Book-Tools)**: current information from the web, the AI searching the text of the open book, reasoning set per model.
- **[Notes and notebooks](https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export)**: answers saved as notes on their passages, a notebook for each book, export for Anki, notebooks in an Obsidian vault.
- **[Languages](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages)**: answers in any language the AI model knows, or in the language of the book. The interface is translated into 26 languages.

**Customization and data**

- **[Custom actions](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus)**: new actions with a prompt and a model of their own, changes to the built-in ones, and a choice of what stands in every menu. [Prompts, behaviors and domains](https://github.com/zeeyado/koassistant.koplugin/wiki/Prompts-Behaviors-and-Domains) set how the AI answers.
- **[35 AI providers](#supported-providers)** with an API key, a ChatGPT plan or a model on a computer at home.
- **[Privacy controls](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data)**: highlights, notes, the notebook, the book's text, the library and reading habits are sent only with permission, given once, for a book or for all books.
- **[Sync between devices](wiki/Sync-Between-Devices.md)**: the same chats, X-Rays and other saved results on every device, through a folder in the reader's own cloud (WebDAV, Dropbox or FTP).
- **[Updates and backups](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates)**: updates with one tap, backup and restore.

### More screenshots

<details>
<summary><b>Selected text</b>: the highlight menu, one-time options, what goes along</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-selection_phone.webp">
    <img src="screenshots/readme/more-selection.webp" alt="The highlight menu, the menu of a long press on one of its buttons, and the choice of how much text goes along">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat">Highlight menu</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus#a-long-press-on-an-action">Long press on a button</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#source-selection">Scope and source</a></sub>
</p>
</details>

<details>
<summary><b>Chat</b>: the input window, the answer, a library chat, background tasks</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-chat_phone.webp">
    <img src="screenshots/readme/more-chat.webp" alt="The chat input with its buttons, a chat window, a chat about the library, the choice of text to include, Text Search and the list of background tasks">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#managing-the-input-dialog">Chat input</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows">Chat window</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#library-mode">Library chat</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Reasoning-Web-Search-and-Book-Tools">Text Search</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#background-tasks">Background tasks</a></sub>
</p>
</details>

<details>
<summary><b>Pictures</b>: a chart on a page, an image of a passage</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-pictures_phone.webp">
    <img src="screenshots/readme/more-pictures.webp" alt="The menu on a chart selected on a page, the options for an image of a passage, and a box for an image in one's own words">
  </picture>
  <br>
  <sub>In the wiki: <a href="wiki/Select-from-Page-Image.md">Select from Page Image</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation">Image Generation</a></sub>
</p>
</details>

<details>
<summary><b>Dictionary, translation and languages</b>: a dictionary entry, translation with the original</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-languages_phone.webp">
    <img src="screenshots/readme/more-languages.webp" alt="KOReader's dictionary in the small popup, a translation with its original, and the list of answer languages">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup">KOReader's dictionary</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translation">Translation</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Languages">Languages</a></sub>
</p>
</details>

<details>
<summary><b>X-Ray</b>: categories, entries, chapter appearances</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-xray_phone.webp">
    <img src="screenshots/readme/more-xray.webp" alt="The X-Ray's categories, a list of its entries, and the chapters one of them appears in">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray#browsing-the-x-ray">Browsing the X-Ray</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray#chapter-appearances">Chapter Appearances</a></sub>
</p>
</details>

<details>
<summary><b>Books, folders and quizzes</b>: settings for one book or a whole folder</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-books_phone.webp">
    <img src="screenshots/readme/more-books.webp" alt="Book Settings, the settings of a folder, and the options of a quiz">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub">Book Settings</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub#folder-settings">Folder settings</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions#quiz">Quiz</a></sub>
</p>
</details>

<details>
<summary><b>Panels and gestures</b>: Quick Actions, Quick Settings</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-panels_phone.webp">
    <img src="screenshots/readme/more-panels.webp" alt="The Quick Actions panel, the Quick Settings panel, and the list of gestures">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels#quick-panels">Quick panels</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels#gestures">Gestures</a></sub>
</p>
</details>

<details>
<summary><b>Settings</b>: the wizard, privacy, providers and models, custom actions</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/more-settings_phone.webp">
    <img src="screenshots/readme/more-settings.webp" alt="A question of the Setup Wizard, the privacy settings, the provider and model screens, the list of actions, and the settings of a custom action">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels#setup-wizard">Setup Wizard</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data">Privacy & Data</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Providers-and-Models">Providers and models</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus#managing-actions">Actions</a></sub>
</p>
</details>

## Quick setup

Requirements: KOReader, an internet connection, and one of these: a key from an AI provider ([some are free](#supported-providers)), a ChatGPT plan, or a model on a computer at home (Ollama, for example).

### 1. Install the plugin

Download `koassistant.koplugin.zip` from the latest [Release](https://github.com/zeeyado/koassistant.koplugin/releases) → Assets, extract it, and copy the `koassistant.koplugin` folder to your KOReader plugins directory:
```
Kobo:         /mnt/onboard/.adds/koreader/plugins/koassistant.koplugin/
Kindle:       /mnt/us/koreader/plugins/koassistant.koplugin/
Android:      /sdcard/koreader/plugins/koassistant.koplugin/
macOS:        ~/Library/Application Support/koreader/plugins/koassistant.koplugin/
Linux:        ~/.config/koreader/plugins/koassistant.koplugin/
```

The folder must be named exactly `koassistant.koplugin` (remove a "-main" suffix if you downloaded the zip of the main branch), with the files directly inside it, not in a second folder:
```
koreader
└── plugins
    └── koassistant.koplugin
        ├── _meta.lua
        ├── main.lua
        └── ...
```

> **This is the only time you install by hand.** From then on KOAssistant updates itself: when a new version is out you see its release notes with an "Update Now" button, and one tap downloads, installs and keeps your settings. See [Updating](#updating).

**With no computer:** [Storefront](https://github.com/ultimatejimmy/storefront.koplugin) or the [App Store plugin](https://github.com/omer-faruq/appstore.koplugin) installs KOAssistant from inside KOReader, from releases or from the main branch.

**The latest code** (the newest features, untested, may break): Code → Download Zip, or `git clone https://github.com/zeeyado/koassistant.koplugin`.

### 2. Restart KOReader

KOAssistant's menu is at **Tools → KOAssistant**, the first row of KOReader's Tools menu; this page and the wiki call it **Settings**. The Setup Wizard runs the first time you open it, with a few short questions that can each be skipped: a provider and its key, privacy, language, gestures and more. After an update it checks only what changed.

### 3. Add an API key

- **In the plugin:** **Tools → KOAssistant → Model & Keys → Providers & Keys**, tap your provider (it is under **Add Provider…** when the list does not have it yet) and type or paste its key, or tap **From a file…** and pick a text file with the key in it, copied over from a computer. Keys are shown masked afterwards; several per provider are kept.
- **In a file:** copy `apikeys.lua.sample` to `apikeys.lua`, fill it in and restart KOReader; keys entered in the plugin take priority over it.
- **A ChatGPT plan, no key:** **Settings → Model & Keys → Providers & Keys → Add Provider… → Makers of Models → OpenAI Subscription**, then **Connect**, shows a URL and a one-time code; open the URL on another device, enter the code, tap **Check authorization**.

## First steps

- Answer the question the first time an action wants your data, or set a kind to Allow or Never for all books under **Settings → Privacy & Data**. [Privacy and Data](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data)
- Try the highlight menu: Translate, Explain, Quick Explain, Summarize, Quick Define and Dictionary are there by default. [Actions and Menus](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus)
- Try the bypass modes: a single word straight to the AI dictionary, a longer selection straight to a translation. [Dictionary and Translation](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation)
- Long-press any button for what it does and what can be changed there. An action's also has one-time run options (Quick answer, another model, no reasoning, web search).
- Open a book's X-Ray from Quick Actions and let checkpoints keep it current. [Using X-Ray](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray)
- Quick Settings and Quick Actions are two panels that hold most of what you need; the wizard gives each its gesture. [Setup, Gestures and Panels](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels)

## Privacy at a glance

KOAssistant sends data to AI providers to generate answers. The threat model is simple: you may include sensitive data (annotations, notes, book content) by accident. Pick providers thoughtfully; local or self-hosted models (Ollama and the local presets) keep everything on your own hardware.

- **Always sent:** your question, and the selected text for highlight actions.
- **Only if you choose it:** Translate can use Google Translate in place of an AI model (**Settings → Translate → Translate With**, or **Take Over KOReader's Translate** for KOReader's own Translate button). The text you translate then goes to Google, with nothing else.
- **Sent by default:** the book's title and author (Book info, which None turns off so nothing names the book), the enabled system content (languages, domain, behavior), your reading position (progress, chapter, time since you last read), the text around what you tap (a few sentences or one page), and a per-book Background note if you wrote one.
- **Asked the first time:** highlights, annotation notes, the notebook, the book's text (for X-Ray, Recap and the like), the library scan, reading habits (curated groups with rounded hours and days; the raw statistics stay on the device). The question names the action, the provider and the amount; **Allow once** covers that run, **Allow for this book** keeps your answer.

| Preset | What it does |
|---|---|
| **Default (Ask)** | Every value as it ships: the kinds above are asked for the first time an action wants them. |
| **Allow everything** | Every kind goes without a question, book text included. |
| **Block everything** | Every kind set to Never: only your question, the selected text and the book info go (and the behavior, domain and Background texts). |

Book text raises token costs, so its question says how much would go; trusted providers (a local Ollama, say) have their own values; a book's own Never beats everything.

The full model, the double-gating of book text, what each action accesses, and the design choices: [Privacy and Data](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data).

## Supported providers

KOAssistant has **35 built-in providers**: a **curated set** the maintainer tests with real keys and automated probes, and a **community set** (marked `*` in the plugin, *Docs-based* below) implemented from provider documentation; plus any number of custom OpenAI-compatible providers you add yourself. OpenAI is listed twice: once for API keys, once for the ChatGPT-subscription login.

**Free:** Groq, Gemini, Ollama, OpenRouter's `:free` models, Z.AI, NVIDIA, a free ChatGPT account through OpenAI Subscription, and the API credits of Claude Max and Team plans.

<details>
<summary><b>All 35 providers, with where to get a key</b> (Anthropic, OpenAI with a key or a ChatGPT plan, Gemini, DeepSeek, Ollama, Groq, OpenRouter and 28 more)</summary>

| Provider | Description | Status | Get API key |
|----------|-------------|--------|-------------|
| **Anthropic** | Claude models (primary focus). Claude Max and Team plans include monthly API credits | Tested | [console.anthropic.com](https://console.anthropic.com/) |
| **OpenAI** | GPT models | Tested | [platform.openai.com](https://platform.openai.com/) |
| **OpenAI Subscription** | GPT models through your ChatGPT plan's Codex access (device login; no API key, no API credits; unofficial) | Tested | [Quick setup, step 3](#3-add-an-api-key) |
| **DeepSeek** | Cost-effective reasoning models | Tested | [platform.deepseek.com](https://platform.deepseek.com/) |
| **Gemini** | Google's Gemini models | Tested | [aistudio.google.com](https://aistudio.google.com/) |
| **Ollama** | Local models (no API key needed) | Tested | [ollama.ai](https://ollama.ai/) |
| **Groq** | Extremely fast inference; free tier | Tested | [console.groq.com](https://console.groq.com/) |
| **Fireworks** | Fast inference for open models; Text Search supported | Tested | [fireworks.ai](https://fireworks.ai/) |
| **SambaNova** | Fast inference; the advertised free tier now needs a card | Docs-based* | [cloud.sambanova.ai](https://cloud.sambanova.ai/) |
| **Together** | 200+ open source models | Tested | [api.together.xyz](https://api.together.xyz/) |
| **Mistral** | European provider; prepaid credit | Tested | [console.mistral.ai](https://console.mistral.ai/) |
| **xAI** | Grok models, up to 1M context | Tested | [console.x.ai](https://console.x.ai/) |
| **OpenRouter** | Meta-provider, 500+ models | Tested | [openrouter.ai](https://openrouter.ai/) |
| **Amazon Bedrock** | AWS-hosted models through the Converse API; a Bedrock API key and a region setting; no streaming yet | Docs-based* | [console.aws.amazon.com/bedrock](https://console.aws.amazon.com/bedrock/) |
| **Requesty** | OpenAI-compatible model router | Docs-based* | [requesty.ai](https://requesty.ai/) |
| **Cohere** | Command models | Tested | [dashboard.cohere.com](https://dashboard.cohere.com/) |
| **Qwen** | Alibaba's Qwen models | Tested | [modelstudio.console.alibabacloud.com](https://modelstudio.console.alibabacloud.com/) (international; the CN console differs) |
| **Kimi** | Moonshot models | Tested | [platform.kimi.ai](https://platform.kimi.ai/) (international; platform.moonshot.cn for the China region setting) |
| **Doubao** | ByteDance Volcano Engine | Docs-based* | [console.volcengine.com](https://console.volcengine.com/) |
| **Z.AI** | GLM models, free tier available | Tested | [z.ai](https://z.ai/) |
| **Perplexity** | Sonar plus other companies' models, each answering with Perplexity's web search and citations | Tested | [perplexity.ai](https://www.perplexity.ai/settings/api) |
| **NVIDIA** | Nemotron family and hosted open models; generous free tier, no card; no web search | Tested | [build.nvidia.com](https://build.nvidia.com/) |
| **Cerebras** | Very fast open-model inference | Docs-based* | [cloud.cerebras.ai](https://cloud.cerebras.ai/) |
| **MiniMax** | MiniMax M-series models | Docs-based* | [platform.minimax.io](https://platform.minimax.io/) |
| **DeepInfra** | Many open models, low prices | Docs-based* | [deepinfra.com](https://deepinfra.com/) |
| **Novita AI** | Open-model marketplace | Docs-based* | [novita.ai](https://novita.ai/) |
| **Hyperbolic** | Open-model host | Docs-based* | [app.hyperbolic.ai](https://app.hyperbolic.ai/) |
| **Nebius Token Factory** | Open-model host | Docs-based* | [tokenfactory.nebius.com](https://tokenfactory.nebius.com/) |
| **Chutes** | Decentralized GPU marketplace | Docs-based* | [chutes.ai](https://chutes.ai/) |
| **Featherless** | Huge open-model catalog | Docs-based* | [featherless.ai](https://featherless.ai/) |
| **Vercel AI Gateway** | 200+ models behind one key | Docs-based* | [vercel.com](https://vercel.com/) |
| **TrustedRouter** | Gateway to many makers' models behind one key | Docs-based* | [trustedrouter.com](https://trustedrouter.com/console/api-keys) |
| **NanoGPT** | 500+ models behind one key; prepaid credit or a monthly plan | Tested | [nano-gpt.com](https://nano-gpt.com/) |
| **OpenCode Zen** | Pay-as-you-go credit; open-weight models (GLM, DeepSeek, Kimi, MiniMax, Qwen) | Tested | [opencode.ai/auth](https://opencode.ai/auth) |
| **OpenCode Go** | The monthly subscription with its own model list; the same account key, entered under `opencode_go` | Tested | [opencode.ai/docs/go](https://opencode.ai/docs/go/) |
| **A2Agent** | Gateway to Chinese models (DeepSeek, GLM, Kimi, Qwen, MiniMax) behind one key | Tested | [a2agent.me](https://a2agent.me/) |

\* *Tested* providers are covered by the maintainer's own keys and probe tooling. *Docs-based* providers are implemented from their documentation and user reports; they should work the same way, but regressions can go unnoticed until someone reports them. You can promote one: long-press one of its models, run **Test Model** and open an issue with the report, or donate a limited-spend, revocable key to the contact email on the maintainer's GitHub profile.

</details>

- **Web search:** Anthropic, Gemini, OpenAI, OpenAI Subscription, xAI, Perplexity, OpenRouter, Z.AI, Qwen and DeepSeek (deepseek-flash).
- **Text Search** (the AI searches the open book): Gemini, Anthropic, Amazon Bedrock (the probed models), OpenAI (API or Subscription), OpenRouter, DeepSeek, Mistral, Groq, xAI, Fireworks, Together, Qwen, Kimi, OpenCode Zen, OpenCode Go, A2Agent, NanoGPT and Ollama; on the others, your own included, with a model that can use tools.
- **Images:** OpenAI, xAI, Gemini, OpenRouter and Replicate, or another provider of yours that makes images (Z.AI, NanoGPT, a custom OpenAI-compatible server) once you pick it.

Custom providers and local presets (LM Studio, llama.cpp, Jan, vLLM, KoboldCpp, LocalAI), custom models, favorites, default models and tiers, quirks: [Providers and Models](https://github.com/zeeyado/koassistant.koplugin/wiki/Providers-and-Models).

## Updating

When a new version is out, KOAssistant shows its release notes with an **Update Now** button: one tap verifies the release, keeps your own files and settings, and asks you to restart. A git clone updates with `git pull`.

Manual updates, what is safe during an update, update checking, backups, restore and reset: [Backups and Updates](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates).

## Getting help

**Quick checks when something does not work:**
- **An action ignores your highlights, notes or the book's text.** Each kind is asked for the first time an action wants it, and "Not for this book" sets the book's value to Never: check Book Settings → Privacy & Data for the book and **Settings → Privacy & Data** for all books. With spoiler protection on, highlights and notes from pages after the one you are on are left out too.
- **"No API key found".** Add the key for the selected provider in **Settings → Model & Keys → Providers & Keys** or in `apikeys.lua`; a sample placeholder such as "your-key-here" counts as no key.
- **No response or a timeout.** Check the connection and read the error: it names the provider and model and adds one tip.
- **Menu icons show as boxes.** KOReader ships no emoji font; **Settings → Menus & Buttons → Emoji & Icons → Emoji Font** installs the bundled one (a restart follows), and the rows below it turn the icons off.
- **Highlight menu or bypass actions do not appear.** In a book: KOReader's gear menu → Taps and gestures → Long-press on text; the action must be "Ask with popup dialog" for the highlight menu to open. A bypass that is on runs whatever is chosen there, except under "Do nothing", where it says so and offers to change it.

The whole list, with fonts for Arabic and other scripts, settings reset and debug mode: [Troubleshooting](https://github.com/zeeyado/koassistant.koplugin/wiki/Troubleshooting).

**Where to ask:** [Discussions](https://github.com/zeeyado/koassistant.koplugin/discussions) for questions, prompt ideas, setups and workflows, or [r/koreader](https://www.reddit.com/r/koreader/) on Reddit, where u/zeeyad0 can be tagged; [Issues](https://github.com/zeeyado/koassistant.koplugin/issues) for bugs with steps to reproduce and for specific feature requests.

## Documentation

The [Wiki](https://github.com/zeeyado/koassistant.koplugin/wiki) holds the reference, one page per feature:

- **Getting started:** [Getting Started](https://github.com/zeeyado/koassistant.koplugin/wiki/Getting-Started) · [Setup, Gestures and Panels](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels) · [Privacy and Data](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data)
- **Using KOAssistant:** [Contexts and Chat](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat) · [Chat Windows](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows) · [Select from Page Image](wiki/Select-from-Page-Image.md) · [Using X-Ray](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray) · [Book Groups and Series](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Groups-and-Series) · [Reading Analysis Actions](https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions) · [Types of Text](https://github.com/zeeyado/koassistant.koplugin/wiki/Research-Mode) · [Spoiler Protection](https://github.com/zeeyado/koassistant.koplugin/wiki/Spoiler-Protection) · [Dictionary and Translation](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation) · [Book Settings and Book Hub](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub) · [Conversations, Notebooks and Export](https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export) · [Artifacts and Caching](https://github.com/zeeyado/koassistant.koplugin/wiki/Artifacts-and-Caching) · [Image Generation](https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation)
- **Customization:** [Actions and Menus](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus) · [Template Variables](https://github.com/zeeyado/koassistant.koplugin/wiki/Template-Variables) · [Prompts, Behaviors and Domains](https://github.com/zeeyado/koassistant.koplugin/wiki/Prompts-Behaviors-and-Domains) · [Languages](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages)
- **Providers and models:** [Providers and Models](https://github.com/zeeyado/koassistant.koplugin/wiki/Providers-and-Models) · [Reasoning, Web Search and Text Search](https://github.com/zeeyado/koassistant.koplugin/wiki/Reasoning-Web-Search-and-Book-Tools)
- **Reference and support:** [Settings Reference](https://github.com/zeeyado/koassistant.koplugin/wiki/Settings-Reference) · [Sync Between Devices](wiki/Sync-Between-Devices.md) · [Backups and Updates](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates) · [Advanced Configuration and Development](https://github.com/zeeyado/koassistant.koplugin/wiki/Advanced-Configuration-and-Development) · [Troubleshooting](https://github.com/zeeyado/koassistant.koplugin/wiki/Troubleshooting) · [Contributing](https://github.com/zeeyado/koassistant.koplugin/wiki/Contributing)

## Contributing

KOAssistant is in active development. Bug reports and feature ideas in [Issues](https://github.com/zeeyado/koassistant.koplugin/issues), questions and setups in [Discussions](https://github.com/zeeyado/koassistant.koplugin/discussions), pull requests on GitHub (the wiki is the repository's `wiki/` folder), translations on [Weblate](https://hosted.weblate.org/engage/koassistant/) (26 languages, AI-filled and waiting for human review). The test suite lives in `tests/` (clone the repository; `lua tests/run_tests.lua --unit` runs it without API calls). More: [Contributing](https://github.com/zeeyado/koassistant.koplugin/wiki/Contributing).

## Credits

This project was originally forked from [ASKGPT by Drew Baumann](https://github.com/drewbaumann/askgpt), renamed to Assistant, and expanded with multi-provider support, custom actions, chat history and more. It was renamed to KOAssistant after a naming conflict with [a fork of this project](https://github.com/omer-faruq/assistant.koplugin).

Thanks to Drew Baumann for the original ASKGPT plugin, to the KOReader community for an excellent plugin framework, and to all contributors and testers.

This plugin is developed with AI assistance using (mostly) [Claude Code](https://claude.ai) (Anthropic). The well-documented KOReader plugin framework and codebase made it possible for AI tools to understand the existing patterns and contribute to development and documentation.

**License:** GNU General Public License v3.0, see [LICENSE](LICENSE).
