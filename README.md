# KOAssistant

[![GitHub Release](https://img.shields.io/github/v/release/zeeyado/koassistant.koplugin)](https://github.com/zeeyado/koassistant.koplugin/releases/latest)
[![Wiki](https://img.shields.io/badge/docs-wiki-blue)](https://github.com/zeeyado/koassistant.koplugin/wiki)
[![License: GPL-3.0](https://img.shields.io/github/license/zeeyado/koassistant.koplugin)](LICENSE)
[![AI-translated](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fhosted.weblate.org%2Fapi%2Fprojects%2Fkoassistant%2Fstatistics%2F&query=%24.fuzzy_percent&suffix=%25&label=AI-translated&color=8ab4f8&cacheSeconds=3600)](https://hosted.weblate.org/engage/koassistant/)
[![Human-reviewed](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fhosted.weblate.org%2Fapi%2Fprojects%2Fkoassistant%2Fstatistics%2F&query=%24.translated_percent&suffix=%25&label=human-reviewed&color=brightgreen&cacheSeconds=3600)](https://hosted.weblate.org/engage/koassistant/)

**A powerful, customizable, multi-provider AI assistant inside [KOReader](https://koreader.rocks/), the reading app for e-readers, phones and computers.**

<div align="center">

**[Install](#quick-setup)** · [Features](#features) · [Privacy](#privacy-at-a-glance) · [AI providers](#supported-providers) · [Help](#getting-help) · **[Wiki](https://github.com/zeeyado/koassistant.koplugin/wiki)**

</div>

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/top_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/top_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/top_phone.webp">
    <img src="screenshots/readme/top.webp" alt="Three e-readers side by side, each going through three examples: a passage explained in a small popup, a name with its X-Ray card, its entry and its chapters, a sentence translated in place; a chat with a follow-up, the X-Ray browser, an image generated from a passage and then changed; a word in KOReader's dictionary and in the AI dictionary, a recap and a quiz, and a passage and a drawing selected on the image of a scanned page">
  </picture>
</p>

## Features

Each line opens to a short description with pictures.

<details>
<summary><b>Selected text</b>: explained, summarized, analyzed or asked about</summary>

- [Highlight menu](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat): explain, define, summarize, analyze or connect the selected text, or ask a question about it.
- Short answers open in a [small popup](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#minimal-popup) beside the selection, longer ones in a [chat window](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows) with replies.
- A [long press](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus#a-long-press-on-an-action) on a button has options for one run, such as a quick answer or another model.
- The same menu works on text [selected in a window](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#selecting-text-in-a-window): an answer, a footnote or a dictionary entry.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-selected-text_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-selected-text_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-selected-text_phone.webp">
    <img src="screenshots/readme/how-selected-text.webp" alt="Three e-readers: a line in dialect is explained in a small popup under it; an old sentence is put into plain words from the highlight menu; a typed request is answered with a table that compares two terms">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-selected-text_phone.webp">
    <img src="screenshots/readme/sheet-selected-text.webp" alt="The highlight menu, the menu of a long press on one of its buttons, and the choice of how much text goes along">
  </picture>
</p>
</details>

<details>
<summary><b>Dictionary</b>: KOReader's own or an AI's, in a small popup</summary>

- [KOReader's dictionaries](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup) in the small popup: offline, with the buttons of KOReader's own window.
- [AI dictionary](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation): the meaning of a word in its sentence, in any language.
- [Without a menu](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#dictionary-bypass): a selected word opens its entry directly.
- Entries can be kept as notes on their words and exported for [Anki](https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export#export-saved-answers-for-anki).

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-dictionary_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-dictionary_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-dictionary_phone.webp">
    <img src="screenshots/readme/how-dictionary.webp" alt="Three e-readers: a rare word in KOReader's own dictionary, with a row of buttons; a German and an English dialect word, each with its meaning in the sentence; an Arabic word explained in English">
  </picture>
</p>
</details>

<details>
<summary><b>Translation</b>: a sentence in place, or the whole page</summary>

- By an AI model or by [Google Translate](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translate-with-google-instead-of-ai), which needs no key.
- [Translate Page](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translate-page) from the Quick Actions panel or by a gesture.
- [Without a menu](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels#highlight-bypass): a selected sentence is translated directly.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translation_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translation_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-translation_phone.webp">
    <img src="screenshots/readme/how-translation.webp" alt="Three e-readers: an Arabic and a Chinese sentence are translated in a small popup beside them; a German sentence is translated by Google Translate; a whole Chinese page is translated from the Quick Actions panel">
  </picture>
</p>
</details>

<details>
<summary><b>Select from Page Image</b>: text on scanned pages, charts, tables, formulas and drawings</summary>

- Words, lines and passages are selected on the image of a page, where KOReader has no text to select; a tap takes a whole chart, table, formula or drawing, and a frame anything else.
- What is selected is explained, looked up, translated, copied as text or asked about.
- [Read Pages as Images](wiki/Select-from-Page-Image.md#a-long-press-on-the-page): words can also be selected on the scanned page itself. Off by default; for a book, a folder or all books.
- For AI models that read images. In the wiki: [Select from Page Image](wiki/Select-from-Page-Image.md)

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-select_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-select_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-select_phone.webp">
    <img src="screenshots/readme/how-select.webp" alt="Select from Page Image is picked in the Quick Actions panel, two lines of an old Arabic print are selected on the image of the page, Translate is tapped, and the English opens under them; then the same steps with a drawing of the phases of the moon, a star atlas, a machine, a map and a chart">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-scans_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-scans_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-scans_phone.webp">
    <img src="screenshots/readme/how-scans.webp" alt="Three e-readers with scanned pages: a German word is long-pressed and defined; two Arabic lines are selected and translated; a line of a seventeenth-century print is selected and comes back as text">
  </picture>
</p>
</details>

<details>
<summary><b>X-Ray</b>: characters, places and terms, underlined in the text</summary>

- [Cards](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray#underlined-names-and-cards-while-you-read): a tap on an underlined name shows who or what it is; a second tap opens the entry's page.
- [Mentions by chapter](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray#mentions-by-chapter): where a name comes up, with every mention a tap away.
- [Kept current](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray#keeping-the-x-ray-current) while reading: it covers the pages read so far, and each update adds what is new.
- In a [series](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Groups-and-Series), the books' X-Rays share what they know, and one page shows everybody in all of them.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-xray_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-xray_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-xray_phone.webp">
    <img src="screenshots/readme/how-xray.webp" alt="Three e-readers: an underlined name is tapped, its card opens, then the entry's page; the chapters a main character appears in, the mentions in one of them, and one of these on its page; the X-Ray's categories, the list of characters, and Current State">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-xray_phone.webp">
    <img src="screenshots/readme/sheet-xray.webp" alt="A character's connections to the others, the places of a book, and its ideas">
  </picture>
</p>
</details>

<details>
<summary><b>Images</b>: generated from the text, changed on request, kept in a gallery</summary>

- From a passage, an X-Ray entry or a description: one scene, a storyboard, a map or a diagram, in any of eight styles or one of the reader's own.
- An image can be [changed](https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation#changing-a-picture) by saying what should be different; every version is kept.
- A character can have [one look](https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation#a-persons-look-in-every-picture) for every image of a book.
- A [gallery](https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation#the-gallery) on the device, by book, person or style.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-image_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-image_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-image_phone.webp">
    <img src="screenshots/readme/how-image.webp" alt="A description of wind-bent trees is selected, Generate Image tapped and a style picked; the image fills the screen, is changed in words to a winter scene, and both versions are kept">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-images_phone.webp">
    <img src="screenshots/readme/sheet-images.webp" alt="The options for an image, a storyboard and a map; on a wide screen also an image with its versions, the gallery, and the people and things in a book's images">
  </picture>
</p>
</details>

<details>
<summary><b>Recaps, summaries and quizzes</b>: the story so far, a chapter, a whole book</summary>

- [Recap](https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions#recap): the story up to the current page.
- [Summaries, analyses and discussion questions](https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions) for a section, a chapter or the whole book, an overview before reading, suggestions for what to read next.
- [Quizzes](https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions#quiz) with explanations, offered at the end of a chapter when that is turned on.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-recap_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-recap_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-recap_phone.webp">
    <img src="screenshots/readme/how-recap.webp" alt="Three e-readers: a recap of the story so far; the main points of a chapter; a quiz question with its answer and an explanation">
  </picture>
</p>
</details>

<details>
<summary><b>Spoiler protection</b>: answers stay within the pages read so far</summary>

- On by default; adjustable for all books, for one book or for one chat.
- Covers chats, actions and the X-Ray. In the wiki: [Spoiler Protection](https://github.com/zeeyado/koassistant.koplugin/wiki/Spoiler-Protection)

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-spoilers_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-spoilers_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-spoilers_phone.webp">
    <img src="screenshots/readme/how-spoilers.webp" alt="Half way through a detective story a question is asked about the plot, and the answer gives nothing away">
  </picture>
</p>
</details>

<details>
<summary><b>Chat</b>: about a passage, a book, the library or anything else</summary>

- [Attachments](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#session-controls-chips): part of the book's text, the notebook, X-Ray entries, saved results, other chats, text files, images of a page.
- [Web search, Text Search and reasoning](https://github.com/zeeyado/koassistant.koplugin/wiki/Reasoning-Web-Search-and-Book-Tools): current information from the web, the AI searching the text of the open book.
- [Library](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#library-mode): how books compare, and what to read next.
- [Background tasks](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#background-tasks): reading goes on while an answer is made.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-chat_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-chat_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-chat_phone.webp">
    <img src="screenshots/readme/how-chat.webp" alt="Text is selected, Chat/Action tapped and a question typed; a formatted answer arrives, then a reply and its answer">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-attach_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-attach_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-attach_phone.webp">
    <img src="screenshots/readme/how-attach.webp" alt="The paperclip in the Chat/Action window is tapped, the X-Ray of the open book picked from its saved results, a question typed, and the answer draws both family trees of the story">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-chat_phone.webp">
    <img src="screenshots/readme/sheet-chat.webp" alt="The Chat/Action window with its toolbar, the choice of text to include, and the settings of Text Search; on a wide screen also what goes along with every request, a chat about the library, and the list of background tasks">
  </picture>
</p>
</details>

<details>
<summary><b>Notes, notebooks and saved results</b>: kept with the book, searched and exported</summary>

- [Save to Note](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#save-to-note): an answer becomes the note of its passage, and a tap on the passage shows it again.
- A [notebook](https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export#notebooks) for each book, in an Obsidian vault too; export for Anki.
- One [browser](https://github.com/zeeyado/koassistant.koplugin/wiki/Artifacts-and-Caching) for the X-Rays, recaps, summaries and quizzes of every book.
- [Chat history](https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export#chat-history) with search, filters, tags and stars.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-note_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-note_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-note_phone.webp">
    <img src="screenshots/readme/how-note.webp" alt="The plus in the small popup is tapped, and later a tap on the passage shows the answer again">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-results_phone.webp">
    <img src="screenshots/readme/sheet-results.webp" alt="The books that have saved results, a book's notebook, and its chat history">
  </picture>
</p>
</details>

<details>
<summary><b>Books, series and folders</b>: a page and settings for each</summary>

- [Book Hub](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub): one page per book with its saved results, chats, notebook and settings. [Folders](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub#folder-settings) have settings too.
- [Book Groups](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Groups-and-Series): a series or a project, made by hand, or kept in step with a folder, a collection, or the series your books name.
- [Types of Text](https://github.com/zeeyado/koassistant.koplugin/wiki/Research-Mode): a paper, a manual, a textbook or a word of one's own, so that the AI knows what it reads.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-series_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-series_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-series_phone.webp">
    <img src="screenshots/readme/how-series.webp" alt="A folder is long-pressed in the file browser, New group from folder tapped and Series picked, and the page of the new group opens with its books in order">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-seriesxray_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-seriesxray_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-seriesxray_phone.webp">
    <img src="screenshots/readme/how-seriesxray.webp" alt="In the Group Hub of a series, Series X-Ray opens one page for the X-Rays of its books; the cast of all of them is listed, and one character's page shows what the first and what the second book says">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-books_phone.webp">
    <img src="screenshots/readme/sheet-books.webp" alt="The Book Hub of one book, the list of types, and the settings of a folder">
  </picture>
</p>
</details>

<details>
<summary><b>Panels, gestures and menus</b>: Quick Actions, Quick Settings and panels of one's own</summary>

- Any action, setting or page of the plugin can stand on a [panel](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels#quick-panels), KOReader's own functions too.
- Every panel, action and page can have a [gesture](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels#gestures).
- Every [menu](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus#menus--buttons) can be arranged: which buttons it has, and in which order.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-panel_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-panel_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-panel_phone.webp">
    <img src="screenshots/readme/how-panel.webp" alt="A corner is tapped, a panel with settings, actions and functions of KOReader's opens, and Toggle night mode turns the screen dark">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-panels_phone.webp">
    <img src="screenshots/readme/sheet-panels.webp" alt="The Quick Actions panel, the Quick Settings panel, and the list of KOReader's functions for a panel">
  </picture>
</p>
</details>

<details>
<summary><b>Custom actions and prompts</b>: with a model and settings of their own</summary>

- [Actions](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus#creating-actions): new ones with a prompt, a model and a place in any menu, and [changes](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus#tuning-built-in-actions) to the built-in ones.
- [Behaviors and domains](https://github.com/zeeyado/koassistant.koplugin/wiki/Prompts-Behaviors-and-Domains): how the AI answers, and the field it answers from; a background note for one book.

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-action_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-action_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-action_phone.webp">
    <img src="screenshots/readme/how-action.webp" alt="In Manage Actions a new action gets a name, a prompt and a place in the highlight menu; then text is selected, its button tapped, and the answer arrives">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-actions_phone.webp">
    <img src="screenshots/readme/sheet-actions.webp" alt="The list that arranges the highlight menu, the list of behaviors, and the domain, the type and the background of one book">
  </picture>
</p>
</details>

<details>
<summary><b>Languages</b>: answers in any language, menus in 26</summary>

- In the reader's language, the book's, or the one a question is written in; one chat can have [another](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages#a-chats-own-language).
- [Arabic, Hebrew](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages#right-to-left-scripts) and other right-to-left scripts, in PDFs too. In the wiki: [Languages](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages)

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-languages_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-languages_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-languages_phone.webp">
    <img src="screenshots/readme/how-languages.webp" alt="Three e-readers with the menus and an explanation in Arabic, in Chinese and in Spanish">
  </picture>
</p>
</details>

<details>
<summary><b>Providers and models</b>: 35 built-in providers, or a model on a computer at home</summary>

- With an API key ([some are free](#supported-providers)), a ChatGPT plan, or a [local server](https://github.com/zeeyado/koassistant.koplugin/wiki/Providers-and-Models#local-servers), where everything stays at home.
- Another model for one chat, one action or one run; [favorites](https://github.com/zeeyado/koassistant.koplugin/wiki/Providers-and-Models#favorite-models); [reasoning](https://github.com/zeeyado/koassistant.koplugin/wiki/Reasoning-Web-Search-and-Book-Tools) set per model.
- The list, with what each can do: [Supported providers](#supported-providers)

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-models_phone.webp">
    <img src="screenshots/readme/sheet-models.webp" alt="The list of providers, the model button's list in the highlight menu, and the reasoning levels of a model">
  </picture>
</p>
</details>

<details>
<summary><b>Privacy, sync and backups</b>: what is sent, and where it is kept</summary>

- [Privacy](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data): highlights, notes, the notebook, the book's text, the library and reading statistics are sent only with permission, given once, for a book or for all books.
- [Sync](wiki/Sync-Between-Devices.md) of chats, X-Rays, saved results and notebooks through a folder in the reader's own cloud (WebDAV, Dropbox or FTP).
- [Backups and updates](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates): backups by hand or automatic, updates with one tap.

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-data_phone.webp">
    <img src="screenshots/readme/sheet-data.webp" alt="The privacy settings, the choice of what syncs, and the window of a new backup">
  </picture>
</p>
</details>

<details>
<summary><b>Without AI</b>: what needs no key and no provider</summary>

- [KOReader's dictionaries](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup) in the small popup, with their buttons; an entry can be [kept as a note](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#keeping-a-definition-from-koreaders-dictionary).
- [Google Translate](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translate-with-google-instead-of-ai) for a sentence or a whole page.
- [Panels and gestures](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels#koreaders-own-functions-on-a-panel) with KOReader's own functions on them.
- In PDFs, [margin text](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat#selecting-text-in-a-pdf) stays out of a selection, and [Arabic and Hebrew lines](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages#arabic-and-hebrew-text-in-pdfs) are read in their order.

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="screenshots/readme/sheet-without-ai_phone.webp">
    <img src="screenshots/readme/sheet-without-ai.webp" alt="KOReader's dictionary in the small popup, a sentence translated by Google Translate, and a panel with KOReader's own functions, the Book Hub and the notebook">
  </picture>
</p>
</details>

## Quick setup

Requirements: KOReader and, for what uses AI, an internet connection and one of these: a key from an AI provider ([some are free](#supported-providers)), a ChatGPT plan, or a model on a computer at home (Ollama, for example).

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
- **Only if you choose it:** Translate can use Google Translate in place of an AI model (**Settings → Translate → Translate With**, or **Show KOReader's Translate in KOAssistant** for KOReader's own Translate button). The text you translate then goes to Google, with nothing else.
- **Sent by default:** the book's title and author (Book information, which None turns off so nothing names the book), the enabled system content (languages, domain, behavior), your reading position (progress, chapter, time since you last read), the text around what you tap (a few sentences or one page), and a per-book Background note if you wrote one.
- **Asked the first time:** highlights, notes, the notebook, the book's text (for X-Ray, Recap and the like), the library scan, reading statistics (curated groups with rounded hours and days; the raw statistics stay on the device). The question names the action, the provider and the amount; **Allow once** covers that run, **Allow for this book** keeps your answer.

| Preset | What it does |
|---|---|
| **Default (Ask)** | Every value as it ships: the kinds above are asked for the first time an action wants them. |
| **Allow everything** | Every kind goes without a question, book text included. |
| **Block everything** | Every kind set to Never: only your question, the selected text and the book information go (and the behavior, domain and Background texts). |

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

\* *Tested* providers are covered by the maintainer's own keys and probe tooling. *Docs-based* providers are implemented from their documentation and user reports; they should work the same way, but regressions can go unnoticed until someone reports them. You can promote one: long-press one of its models, run **Test Model** and open an issue with a screenshot of the page it ends on, or donate a limited-spend, revocable key to the contact email on the maintainer's GitHub profile.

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
