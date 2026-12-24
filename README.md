# KOAssistant

[![GitHub Release](https://img.shields.io/github/v/release/zeeyado/koassistant.koplugin)](https://github.com/zeeyado/koassistant.koplugin/releases/latest)
[![Wiki](https://img.shields.io/badge/docs-wiki-blue)](https://github.com/zeeyado/koassistant.koplugin/wiki)
[![License: GPL-3.0](https://img.shields.io/github/license/zeeyado/koassistant.koplugin)](LICENSE)
[![AI-translated](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fhosted.weblate.org%2Fapi%2Fprojects%2Fkoassistant%2Fstatistics%2F&query=%24.fuzzy_percent&suffix=%25&label=AI-translated&color=8ab4f8&cacheSeconds=3600)](https://hosted.weblate.org/engage/koassistant/)
[![Human-reviewed](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fhosted.weblate.org%2Fapi%2Fprojects%2Fkoassistant%2Fstatistics%2F&query=%24.translated_percent&suffix=%25&label=human-reviewed&color=brightgreen&cacheSeconds=3600)](https://hosted.weblate.org/engage/koassistant/)

**An AI assistant inside [KOReader](https://koreader.rocks/), the reading app for e-readers, phones and computers.** Hold a passage and have it explained or translated right where you read. Tap a name and see who it is. Ask about the book and hear nothing of what is still to come. The AI is the one you choose: many providers, some of them free, a ChatGPT plan, or a model on your own computer.

<div align="center">

**[Install](#quick-setup)** · [What it does](#what-it-does) · [Privacy](#privacy-at-a-glance) · [AI providers](#supported-providers) · [Help](#getting-help) · **[Wiki](https://github.com/zeeyado/koassistant.koplugin/wiki)**, a page for every feature

</div>

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/tour_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/trio_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/tour_phone.webp">
    <img src="screenshots/readme/trio.webp" alt="Three e-readers. A passage is held and explained in a small popup under it; an underlined name is tapped and a card says who it is; an Arabic sentence is marked and translated in place">
  </picture>
</p>

## What it does

Tap a line to see it done.

#### When a passage stops you

<details name="how" open>
<summary><b>Argue with a passage</b>: ask your own question about the lines you marked</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-ask-a-passage_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-ask-a-passage_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-ask-a-passage_phone.webp">
    <img src="screenshots/readme/how-ask-a-passage.webp" alt="A passage is held, Chat/Action tapped, a question typed, and the answer arrives">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat">Contexts and Chat</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows">Chat Windows</a></sub>
</p>
</details>

<details name="how">
<summary><b>Explain a passage</b>: the answer appears under the line</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-explain_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-explain_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-explain_phone.webp">
    <img src="screenshots/readme/how-explain.webp" alt="A line in dialect is held, Quick Explain tapped, and the explanation appears under it">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat">Contexts and Chat</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows#minimal-popup">the Minimal Popup</a></sub>
</p>
</details>

<details name="how">
<summary><b>Keep an answer</b>: as the note on its passage, with one tap</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-keep-a-note_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-keep-a-note_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-keep-a-note_phone.webp">
    <img src="screenshots/readme/how-keep-a-note.webp" alt="The plus in the popup is tapped, and later a tap on the passage shows the answer again">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export">Conversations, Notebooks and Export</a></sub>
</p>
</details>

#### When you do not know the words

<details name="how">
<summary><b>Look up a word with AI</b>: what it means in this sentence</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-ai_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-ai_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-word-ai_phone.webp">
    <img src="screenshots/readme/how-word-ai.webp" alt="A German word is held and its meaning in the sentence appears beside it">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#dictionary-bypass">The dictionary bypass</a></sub>
</p>
</details>

<details name="how">
<summary><b>Look up a word in your own dictionaries</b>: no AI, no internet</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-dictionary_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-word-dictionary_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-word-dictionary_phone.webp">
    <img src="screenshots/readme/how-word-dictionary.webp" alt="A rare word is held and KOReader's own dictionary answers in the small popup">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#koreaders-dictionary-in-the-minimal-popup">KOReader's dictionary in the Minimal Popup</a></sub>
</p>
</details>

<details name="how">
<summary><b>Translate a sentence</b>: right under it, by AI or by Google</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-sentence_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-sentence_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-translate-sentence_phone.webp">
    <img src="screenshots/readme/how-translate-sentence.webp" alt="A German sentence is held, Translate tapped, and the English appears under it">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translation">Translation</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translate-with-google-instead-of-ai">with Google, no AI</a></sub>
</p>
</details>

<details name="how">
<summary><b>Translate the whole page</b>: from a tap on a corner</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-page_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-translate-page_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-translate-page_phone.webp">
    <img src="screenshots/readme/how-translate-page.webp" alt="A corner is tapped, Translate Page picked, and the page appears in English">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation#translate-page">Translate Page</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels">Gestures and Panels</a></sub>
</p>
</details>

#### When the book is long

<details name="how">
<summary><b>Tap a name</b>: who was that again? Told only as far as you have read</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-who-is-this_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-who-is-this_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-who-is-this_phone.webp">
    <img src="screenshots/readme/how-who-is-this.webp" alt="An underlined name is tapped: a card, the whole entry, and the people it is connected to">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray">Using X-Ray</a></sub>
</p>
</details>

<details name="how">
<summary><b>Ask, and hear no spoilers</b>: the answer stops where you are</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-no-spoilers_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-no-spoilers_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-no-spoilers_phone.webp">
    <img src="screenshots/readme/how-no-spoilers.webp" alt="Half way through a detective story the reader asks what an odd job is for, and the answer gives nothing away">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Spoiler-Protection">Spoiler Protection</a></sub>
</p>
</details>

<details name="how">
<summary><b>Pick up where you left off</b>: a recap up to your page</summary>
<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-recap_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/how-recap_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/how-recap_phone.webp">
    <img src="screenshots/readme/how-recap.webp" alt="A corner is tapped, Recap picked, and a summary of the story so far arrives">
  </picture>
  <br>
  <sub>In the wiki: <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions">Reading Analysis Actions</a></sub>
</p>
</details>

### Everything it can do

<p align="center">
  <picture>
    <source media="(max-width: 600px) and (prefers-reduced-motion: reduce)" srcset="screenshots/readme/trio2_phone_still.webp">
    <source media="(prefers-reduced-motion: reduce)" srcset="screenshots/readme/trio2_still.webp">
    <source media="(max-width: 600px)" srcset="screenshots/readme/trio2_phone.webp">
    <img src="screenshots/readme/trio2.webp" alt="Three e-readers. A recap of the story so far; the list of people in the book and one of them; a quiz question with its answer and why">
  </picture>
  <br>
  <sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions">Recap and quizzes</a> · <a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray">X-Ray</a></sub>
</p>

**While you read**

- **[The highlight menu](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat)**: translate, explain, define, summarize, analyze or connect what you marked, or ask your own question. Short answers land in a small popup beside your selection, longer ones in a [window](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows) where you can reply. The same menu works on words you select inside an answer, a footnote or a dictionary entry.
- **[Select from Page](https://github.com/zeeyado/koassistant.koplugin/wiki/Select-from-Page)**: a diagram, a table, a formula, or a word or a passage of a scanned page: tap or mark it, then look it up, translate it, ask about it or have it read out, with any model that reads pictures.
- **[Dictionary and translation](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation)**: a compact AI dictionary, KOReader's own dictionaries in the small popup, a held word or sentence straight to its meaning with no menu in between, and Google Translate in place of an AI model when you want a plain translation with no key.
- **[Spoiler protection](https://github.com/zeeyado/koassistant.koplugin/wiki/Spoiler-Protection)**: on from the start: the AI stays behind the page you are on. Switch it for one book or for one chat.
- **[Pictures](https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation)**: a passage, someone from the book or your own words, drawn by an image model of yours and kept in a gallery on the device.

**The whole book**

- **[X-Ray](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray)**: a guide to the people, places, ideas and terms up to where you are, kept current as you read, with known names underlined in the text.
- **[Recaps, summaries, quizzes](https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions)**: the story so far, a summary or an analysis of the document, an overview before you start, discussion questions, a quiz at a chapter's end, what to read next when you finish.
- **[Book Groups](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Groups-and-Series)**: a series or a project with a page and settings of its own, made by hand or kept in sync with a folder or a collection. What the other books' X-Rays know is carried in for free.
- **[Research Mode](https://github.com/zeeyado/koassistant.koplugin/wiki/Research-Mode)**: a paper with a DOI gets an academic X-Ray and prompts made for research, with no setup.
- **[Book Hub](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub)**: one page per book with its saved results, chats, notebook, group and settings. A folder can have settings too, for every book in it.

**You and the AI**

- **[Chats](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat)**: about a passage, a book, your library (what to read next, how books compare) or nothing in particular. A row of buttons under the text box sets what goes along: web search, how much of the book, attachments, spoilers.
- **[Web search, Text Search, reasoning](https://github.com/zeeyado/koassistant.koplugin/wiki/Reasoning-Web-Search-and-Book-Tools)**: current information from the web, the AI searching the text you are reading, thinking set per model.
- **[Notes and notebooks](https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export)**: an answer kept as the note on its passage, a notebook for each book, your saved answers as a file Anki imports, an Obsidian vault.
- **[Languages](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages)**: answers in any language the AI understands, in a book's own language if you like. The plugin's own screens come in 26.

**Yours to change**

- **[Your own actions](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus)**: write them, give each its model, and decide what stands in every menu the plugin appears in. [Prompts, behaviors and domains](https://github.com/zeeyado/koassistant.koplugin/wiki/Prompts-Behaviors-and-Domains) set how the AI answers.
- **[Private by default](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data)**: your highlights, notes, notebook, the book's text, library and reading habits are asked for before anything goes.
- **[Keeps itself current](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates)**: one-tap updates, backups and restore.

<details>
<summary><b>More screenshots</b> (the highlight menu, a button's long-press menu, the chat input, the two panels, the X-Ray)</summary>

<table>
  <tr>
    <td align="center"><a href="screenshots/wiki/first-action-highlight-menu.png"><img src="screenshots/wiki/first-action-highlight-menu.png" width="190" alt="KOAssistant's buttons in the highlight menu"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat">The highlight menu</a></sub></td>
    <td align="center"><a href="screenshots/wiki/action_hold_menu.png"><img src="screenshots/wiki/action_hold_menu.png" width="190" alt="An action button held: ways to run it once, then where it appears"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus">Hold a button to run it another way</a></sub></td>
    <td align="center"><a href="screenshots/wiki/input_dialog_chips.png"><img src="screenshots/wiki/input_dialog_chips.png" width="190" alt="The input window of a book chat with its chips and action buttons"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat">The chat input and its chips</a></sub></td>
    <td align="center"><a href="screenshots/wiki/quick-actions-panel.png"><img src="screenshots/wiki/quick-actions-panel.png" width="190" alt="The Quick Actions panel over a page"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels">Quick Actions</a></sub></td>
  </tr>
  <tr>
    <td align="center"><a href="screenshots/wiki/xray-browser.png"><img src="screenshots/wiki/xray-browser.png" width="190" alt="The X-Ray browser's categories"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray">X-Ray: the categories</a></sub></td>
    <td align="center"><a href="screenshots/wiki/xray-entry-list.png"><img src="screenshots/wiki/xray-entry-list.png" width="190" alt="A list of X-Ray entries, each with a role and a line of description"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray">X-Ray: a list of entries</a></sub></td>
    <td align="center"><a href="screenshots/wiki/xray-chapter-appearances.png"><img src="screenshots/wiki/xray-chapter-appearances.png" width="190" alt="Where a character appears, chapter by chapter, up to the page reached"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray">X-Ray: where a name appears</a></sub></td>
    <td align="center"><a href="screenshots/wiki/quick-settings-panel.png"><img src="screenshots/wiki/quick-settings-panel.png" width="190" alt="The Quick Settings panel"></a><br><sub><a href="https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels">Quick Settings</a></sub></td>
  </tr>
</table>

</details>

## Quick setup

You need KOReader, a connection, and one of these: a key from an AI provider ([some are free](#supported-providers)), a ChatGPT plan, or a local provider such as Ollama.

### 1. Install the plugin

Download `koassistant.koplugin.zip` from the latest [Release](https://github.com/zeeyado/koassistant.koplugin/releases) → Assets, extract it, and copy the `koassistant.koplugin` folder to your KOReader plugins directory:
```
Kobo:         /mnt/onboard/.adds/koreader/plugins/koassistant.koplugin/
Kindle:       /mnt/us/koreader/plugins/koassistant.koplugin/
Android:      /sdcard/koreader/plugins/koassistant.koplugin/
macOS:        ~/Library/Application Support/koreader/plugins/koassistant.koplugin/
Linux:        ~/.config/koreader/plugins/koassistant.koplugin/
```

The folder must be named exactly `koassistant.koplugin` (remove a "-main" suffix if you downloaded the zip of the main branch), with `main.lua` and `_meta.lua` directly inside it, not in a nested folder.

> **This is the only time you install by hand.** From then on KOAssistant updates itself: when a new version is out you see its release notes with an "Update Now" button, and one tap downloads, installs and keeps your settings. See [Updating](#updating).

**With no computer:** [Storefront](https://github.com/ultimatejimmy/storefront.koplugin) or the [App Store plugin](https://github.com/omer-faruq/appstore.koplugin) installs KOAssistant from inside KOReader, from releases or from the main branch.

**The latest code** (the newest features, untested, may break): Code → Download Zip, or `git clone https://github.com/zeeyado/koassistant.koplugin`.

### 2. Restart KOReader

KOAssistant's menu is at **Tools → KOAssistant**, the first row of KOReader's Tools menu; this page and the wiki call it **Settings**. The Setup Wizard runs the first time you open it: a provider, privacy, language, emoji icons, the (KOA) button mark, the selection menu in KOReader's own windows, where KOReader's dictionary shows, gestures; after an update it checks only what changed.

### 3. Add an API key

- **In the plugin:** **Tools → KOAssistant → API Keys & Auth**, tap a provider and paste its key (shown masked afterwards; several keys per provider are kept).
- **In a file:** copy `apikeys.lua.sample` to `apikeys.lua`, fill it in and restart KOReader; keys entered in the plugin take priority over it.
- **A ChatGPT plan, no key:** **Settings → API Keys & Auth → OpenAI Subscription → Connect** shows a URL and a one-time code; open the URL on another device, enter the code, tap **Check authorization**.

## First steps

- Answer the question the first time an action wants your data, or set a kind to Allow or Never for all books under **Settings → Privacy & Data**. [Privacy and Data](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data)
- Try the highlight menu: Translate, Explain, Quick Explain, Summarize, Quick Define and Dictionary are there by default. [Actions and Menus](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus)
- Try the bypass modes: a single word straight to the AI dictionary, a longer selection straight to a translation. [Dictionary and Translation](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation)
- Hold any action button for its description, one-time run options (Quick answer, another model, no reasoning, web search) and its placements.
- Open a book's X-Ray from Quick Actions and let checkpoints keep it current. [Using X-Ray](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray)
- Quick Settings and Quick Actions are two panels that hold most of what you need; the wizard gives each its gesture. [Setup, Gestures and Panels](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels)

## Privacy at a glance

KOAssistant sends data to AI providers to generate answers. The threat model is simple: you may include sensitive data (annotations, notes, book content) by accident. Pick providers thoughtfully; local or self-hosted models (Ollama and the local presets) keep everything on your own hardware.

- **Always sent:** your question, and the selected text for highlight actions.
- **Only if you choose it:** Translate can use Google Translate in place of an AI model (**Settings → Translate Settings → Translate With**, or **Take Over KOReader's Translate** for KOReader's own Translate button). The text you translate then goes to Google, with nothing else.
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

KOAssistant has **34 built-in providers**: a **curated set** the maintainer tests with real keys and automated probes, and a **community set** (marked `*` in the plugin, *Docs-based* below) implemented from provider documentation; plus any number of custom OpenAI-compatible providers you add yourself. OpenAI is listed twice: once for API keys, once for the ChatGPT-subscription login.

**Free:** Groq, Gemini, Ollama, OpenRouter's `:free` models, Z.AI, NVIDIA, a free ChatGPT account through OpenAI Subscription, and the API credits of Claude Max and Team plans.

<details>
<summary><b>All 34 providers, with where to get a key</b> (Anthropic, OpenAI with a key or a ChatGPT plan, Gemini, DeepSeek, Ollama, Groq, OpenRouter and 27 more)</summary>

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
| **Nebius AI Studio** | Open-model host | Docs-based* | [studio.nebius.com](https://studio.nebius.com/) |
| **Chutes** | Decentralized GPU marketplace | Docs-based* | [chutes.ai](https://chutes.ai/) |
| **Featherless** | Huge open-model catalog | Docs-based* | [featherless.ai](https://featherless.ai/) |
| **Vercel AI Gateway** | 200+ models behind one key | Docs-based* | [vercel.com](https://vercel.com/) |
| **NanoGPT** | 500+ models behind one key; prepaid credit or a monthly plan | Tested | [nano-gpt.com](https://nano-gpt.com/) |
| **OpenCode Zen** | Pay-as-you-go credit; open-weight models (GLM, DeepSeek, Kimi, MiniMax, Qwen) | Tested | [opencode.ai/auth](https://opencode.ai/auth) |
| **OpenCode Go** | The monthly subscription with its own model list; the same account key, entered under `opencode_go` | Tested | [opencode.ai/docs/go](https://opencode.ai/docs/go/) |
| **A2Agent** | Gateway to Chinese models (DeepSeek, GLM, Kimi, Qwen, MiniMax) behind one key | Tested | [a2agent.me](https://a2agent.me/) |

\* *Tested* providers are covered by the maintainer's own keys and probe tooling. *Docs-based* providers are implemented from their documentation and user reports; they should work the same way, but regressions can go unnoticed until someone reports them. You can promote one: test it and open an issue with what worked and what did not, or donate a limited-spend, revocable key to the contact email on the maintainer's GitHub profile.

</details>

- **Web search:** Anthropic, Gemini, OpenAI, OpenAI Subscription, xAI, Perplexity, OpenRouter, Z.AI, Qwen and DeepSeek (deepseek-flash).
- **Text Search** (the AI searches the open book): Gemini, Anthropic, Amazon Bedrock (the probed models), OpenAI (API or Subscription), OpenRouter, DeepSeek, Mistral, Groq, xAI, Fireworks, Together, Qwen, Kimi, OpenCode Zen, OpenCode Go, A2Agent, NanoGPT and Ollama.
- **Images:** OpenAI, xAI, Gemini, OpenRouter and Replicate, or another provider of yours that makes images (Z.AI, NanoGPT, a custom OpenAI-compatible server) once you pick it.

Custom providers and local presets (LM Studio, llama.cpp, Jan, vLLM, KoboldCpp, LocalAI), custom models, favorites, default models and tiers, quirks: [Providers and Models](https://github.com/zeeyado/koassistant.koplugin/wiki/Providers-and-Models).

## Updating

When a new version is out, KOAssistant shows its release notes with an **Update Now** button: one tap verifies the release, keeps your own files and settings, and asks you to restart. A git clone updates with `git pull`.

Manual updates, what is safe during an update, update checking, backups, restore and reset: [Backups and Updates](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates).

## Getting help

**Quick checks when something does not work:**
- **An action ignores your highlights, notes or the book's text.** Each kind is asked for the first time an action wants it, and "Not for this book" sets the book's value to Never: check Book Settings → Privacy & Data for the book and **Settings → Privacy & Data** for all books. With spoiler protection on, highlights and notes from pages after the one you are on are left out too.
- **"No API key found".** Add the key for the selected provider in **Settings → API Keys & Auth** or in `apikeys.lua`; a sample placeholder such as "your-key-here" counts as no key.
- **No response or a timeout.** Check the connection and read the error: it names the provider and model and adds one tip.
- **Menu icons show as boxes.** KOReader ships no emoji font; **Settings → Display Settings → Emoji → Emoji Font** installs the bundled one (a restart follows), and the rows below it turn the icons off.
- **Highlight menu or bypass actions do not appear.** In a book: KOReader's gear menu → Taps and gestures → Long-press on text; the action must be "Ask with popup dialog" for the highlight menu to open. A bypass that is on runs whatever is chosen there, except under "Do nothing", where it says so and offers to change it.

The whole list, with fonts for Arabic and other scripts, settings reset and debug mode: [Troubleshooting](https://github.com/zeeyado/koassistant.koplugin/wiki/Troubleshooting).

**Where to ask:** [Discussions](https://github.com/zeeyado/koassistant.koplugin/discussions) for questions, prompt ideas, setups and workflows; [Issues](https://github.com/zeeyado/koassistant.koplugin/issues) for bugs with steps to reproduce and for specific feature requests.

## Documentation

The [Wiki](https://github.com/zeeyado/koassistant.koplugin/wiki) holds the reference, one page per feature:

- **Getting started:** [Getting Started](https://github.com/zeeyado/koassistant.koplugin/wiki/Getting-Started) · [Setup, Gestures and Panels](https://github.com/zeeyado/koassistant.koplugin/wiki/Setup-Gestures-and-Panels) · [Privacy and Data](https://github.com/zeeyado/koassistant.koplugin/wiki/Privacy-and-Data)
- **Using KOAssistant:** [Contexts and Chat](https://github.com/zeeyado/koassistant.koplugin/wiki/Contexts-and-Chat) · [Chat Windows](https://github.com/zeeyado/koassistant.koplugin/wiki/Chat-Windows) · [Select from Page](https://github.com/zeeyado/koassistant.koplugin/wiki/Select-from-Page) · [Using X-Ray](https://github.com/zeeyado/koassistant.koplugin/wiki/Using-X-Ray) · [Book Groups and Series](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Groups-and-Series) · [Reading Analysis Actions](https://github.com/zeeyado/koassistant.koplugin/wiki/Reading-Analysis-Actions) · [Research Mode](https://github.com/zeeyado/koassistant.koplugin/wiki/Research-Mode) · [Spoiler Protection](https://github.com/zeeyado/koassistant.koplugin/wiki/Spoiler-Protection) · [Dictionary and Translation](https://github.com/zeeyado/koassistant.koplugin/wiki/Dictionary-and-Translation) · [Book Settings and Book Hub](https://github.com/zeeyado/koassistant.koplugin/wiki/Book-Settings-and-Book-Hub) · [Conversations, Notebooks and Export](https://github.com/zeeyado/koassistant.koplugin/wiki/Conversations-Notebooks-and-Export) · [Artifacts and Caching](https://github.com/zeeyado/koassistant.koplugin/wiki/Artifacts-and-Caching) · [Image Generation](https://github.com/zeeyado/koassistant.koplugin/wiki/Image-Generation)
- **Customization:** [Actions and Menus](https://github.com/zeeyado/koassistant.koplugin/wiki/Actions-and-Menus) · [Template Variables](https://github.com/zeeyado/koassistant.koplugin/wiki/Template-Variables) · [Prompts, Behaviors and Domains](https://github.com/zeeyado/koassistant.koplugin/wiki/Prompts-Behaviors-and-Domains) · [Languages](https://github.com/zeeyado/koassistant.koplugin/wiki/Languages)
- **Providers and models:** [Providers and Models](https://github.com/zeeyado/koassistant.koplugin/wiki/Providers-and-Models) · [Reasoning, Web Search and Text Search](https://github.com/zeeyado/koassistant.koplugin/wiki/Reasoning-Web-Search-and-Book-Tools)
- **Reference and support:** [Settings Reference](https://github.com/zeeyado/koassistant.koplugin/wiki/Settings-Reference) · [Backups and Updates](https://github.com/zeeyado/koassistant.koplugin/wiki/Backups-and-Updates) · [Advanced Configuration and Development](https://github.com/zeeyado/koassistant.koplugin/wiki/Advanced-Configuration-and-Development) · [Troubleshooting](https://github.com/zeeyado/koassistant.koplugin/wiki/Troubleshooting) · [Contributing](https://github.com/zeeyado/koassistant.koplugin/wiki/Contributing)

## Contributing

KOAssistant is in active development. Bug reports and feature ideas in [Issues](https://github.com/zeeyado/koassistant.koplugin/issues), questions and setups in [Discussions](https://github.com/zeeyado/koassistant.koplugin/discussions), pull requests on GitHub (the wiki is the repository's `wiki/` folder), translations on [Weblate](https://hosted.weblate.org/engage/koassistant/) (26 languages, AI-filled and waiting for human review). The test suite lives in `tests/` (clone the repository; `lua tests/run_tests.lua --unit` runs it without API calls). More: [Contributing](https://github.com/zeeyado/koassistant.koplugin/wiki/Contributing).

## Credits

This project was originally forked from [ASKGPT by Drew Baumann](https://github.com/drewbaumann/askgpt), renamed to Assistant, and expanded with multi-provider support, custom actions, chat history and more. It was renamed to KOAssistant after a naming conflict with [a fork of this project](https://github.com/omer-faruq/assistant.koplugin); some internal references may still show the old name.

Thanks to Drew Baumann for the original ASKGPT plugin, to the KOReader community for an excellent plugin framework, and to all contributors and testers.

This plugin is developed with AI assistance using (mostly) [Claude Code](https://claude.ai) (Anthropic). The well-documented KOReader plugin framework and codebase made it possible for AI tools to understand the existing patterns and contribute to development and documentation.

**License:** GNU General Public License v3.0, see [LICENSE](LICENSE).
