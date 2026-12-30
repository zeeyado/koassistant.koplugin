# Contexts and Chat

KOAssistant works in four contexts: a passage you highlight, a book, your library, and a general chat with no book. Each context has its own built-in actions and opens the same kind of Chat/Action window, where chips set up this one chat, buttons run actions, and Send asks your own question.

## The four contexts

| Context | How you start it | Built-in actions |
|---|---|---|
| **Highlight** | Select text in a book, then tap **Chat/Action** in the highlight menu. See [Highlight mode](#highlight-mode) | Explain, Quick Explain, Simplify, ELI5, Summarize, Elaborate, Connect, Connect (With Notes), Explain in Context, Analyze in Context, Thematic Connection, Fact Check, Counterpoint, Current Context, Translate, AI Wiki, Grammar, Dictionary, Quick Define, Deep Analysis, Look up in X-Ray, Generate Image |
| **Book** | Long-press a book in the file browser, then **Chat/Action**; while reading, Settings → Book Chat/Action or a gesture. See [Book/document mode](#bookdocument-mode) | About, Find Similar, Suggest from Library, About Author, Historical Context, Related Thinkers, Reviews, X-Ray, X-Ray (Simple), Recap, Analyze Notes, Main Points, Key Arguments, Counterarguments, Discussion Questions, Quiz, Reading Guide, Document Analysis, Document Summary, Extract Key Insights, Generate Image |
| **Library** | Settings → Library Chat/Action, the Quick Settings panel, a gesture, or several books selected in the file browser. See [Library mode](#library-mode) | Next Read, Discover New, Analyze Library, Challenge My Taste, Compare, Find Common Themes, Analyze Collection, Quick Summaries, Reading Order, Recommend, Analyze Notes |
| **General** | Settings → General Chat/Action, the Quick Settings panel, or a gesture. See [General chat](#general-chat) | Generate Image, News Update |

- **Twelve actions work with your library:** the eleven library actions (four scan-based, seven that work on books you select) and Suggest from Library, a book action that uses library data.
- **Fact Check, Current Context, Reviews and News Update use web search**, which works with Anthropic, Gemini, OpenAI, OpenAI Subscription, xAI, Perplexity, OpenRouter, Z.AI, Qwen and DeepSeek (`deepseek-flash`). See [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).
- What the other actions need is in each context's table below. You can change these actions, create your own, or turn off the ones you don't use: see [Actions and Menus](Actions-and-Menus).

## Highlight mode

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/highlightmenu.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/highlightmenu.png" width="360" alt="The highlight menu with the model button and KOAssistant's actions"></a><br>
<sub>KOAssistant 0.26.0</sub>

Select text in a document and tap **Chat/Action** in the highlight menu. The [Chat/Action window](#the-chataction-window) opens with the highlight actions. There you can also add extra instructions to any action before it runs (for example "esp. the economic implications" or "in simple terms").

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/ask-a-passage.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/ask-a-passage.gif" width="300" alt="A passage is selected, Chat/Action tapped, a question typed, and the answer arrives in the chat window"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/explain-an-allusion.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/explain-an-allusion.gif" width="300" alt="A sentence that quotes a poem is selected, Explain tapped, and the answer says which poem it is and why it is there"></a><br>
<sub>A question of your own, and an action that needs no typing. KOAssistant 0.27.0</sub>

Two faster routes skip the dialog:

- **Actions in the highlight menu.** Frequently used actions can sit in KOReader's highlight menu as buttons of their own, such as "Explain" or "Translate (KOA)" (the mark is on a name one of KOReader's own buttons has too). Add one in the Action Manager: hold the action, then **In menus → Highlight menu**. The other enabled highlight actions stay one tap away behind **Chat/Action**. See [Actions and Menus](Actions-and-Menus).
- **Highlight bypass.** Runs your chosen action as soon as you select text, with no menu at all: **Settings → Text Selection → Highlight Bypass**, where you pick the action. Pick **Chat/Action** there and this dialog opens as soon as you select text. See [Setup, Gestures and Panels](Setup-Gestures-and-Panels#bypass-modes).

### Selecting text in a PDF

In a PDF or a DjVu, what is printed in the side margins is text like any other: a journal's address up the side of the page, the numbers of the lines in a copy for review, a page number beside the text. KOReader selects from it too, so a finger that ends a little beside a line can take all the text down to the end of the page, the address included.

KOAssistant keeps a selection to the text, in KOReader's own highlight menu and for every action alike:

- What stands in the margins is not taken along and not marked. To select it itself, long-press it.
- Where a highlight runs over the end of a page (KOReader's **Select**), the page's title and number stay out as well, and the two texts have a space between them.
- KOReader's search still finds what stands in the margins, and a highlight you already have keeps its text.

**Settings → Text Selection → Skip Margin Text in PDFs** (on by default) turns it off, and you select exactly as KOReader does. What the AI gets of a page's text follows [the same rule](Privacy-and-Data#text-extraction-settings), whatever this says.

### Highlight actions

| Action | What it does |
|---|---|
| **Explain** | Detailed explanation of the passage |
| **Quick Explain** | A short explanation (two or three sentences, on your provider's fast model) meant to land in the [minimal popup](Chat-Windows) rather than the full window. It knows what Explain knows: your domain and the book's Background note go with it. In the highlight menu by default |
| **Simplify** | The passage said again in plain words: everything it says, in the same order, with nothing added and nothing left out. For a sentence that is hard to get through, an old or a foreign one included (the answer is in your language). It is about as long as the passage and lands in the [minimal popup](Chat-Windows#minimal-popup) beside it. In the highlight menu by default |
| **ELI5** | Explain Like I'm 5: what the passage means, in everyday words, with comparisons and examples. (Simplify says the passage; this one explains it.) |
| **Summarize** | Concise summary of the text |
| **Elaborate** | Expands on concepts, with additional context and details |
| **Connect** | Draws connections to other works, thinkers, and broader context |
| **Connect (With Notes)** | Connects the passage to your personal reading journey. ⚠️ *Requires: your highlights or notes (asked the first time); your notes and notebook go along when notes and the notebook are allowed* |
| **Explain in Context** | Comprehension-focused: what the passage means, what leads up to it, and what it builds on. Source selection: the text, a summary, AI knowledge, or a search of the text |
| **Analyze in Context** | Reader-focused: connects the passage to your highlights, annotations, and the threads you've been tracking. Source selection: the text, a summary, AI knowledge, or a search of the text. ⚠️ *Best with: notes and the notebook allowed* |
| **Thematic Connection** | Craft-focused: the author's technique (language, structure, imagery) and how the passage fits into the work's thematic architecture. Source selection: full text, summary, or AI knowledge |
| **Fact Check** | Verifies claims using web search. ⚠️ *Requires: Web Search* |
| **Counterpoint** | Argues against the passage in good faith and at full strength: the strongest objections to its claim, reasoning and framing, and who would disagree. (Fact Check verifies accuracy; Counterpoint challenges the argument.) |
| **Current Context** | The latest information about a topic, using web search. ⚠️ *Requires: Web Search* |
| **Translate** | Translates to your configured language |
| **AI Wiki** | A Wikipedia-style encyclopedia entry about the selected text, from AI knowledge. Saved as an artifact (like the X-Ray browser's wiki entries). Uses web search when web search is on (the book's own setting, else the one for all books). In the dictionary window by default |
| **Dictionary** | Full dictionary entry: pronunciation, definitions, etymology, synonyms (also in the dictionary window and, by default, the highlight menu) |
| **Quick Define** | Minimal lookup: a brief definition only, no etymology or synonyms |
| **Grammar** | Plain-language grammar breakdown of the selected text: how the clauses fit together, the role of each significant word or phrase, and anything irregular (with the technical term in parentheses, and the native grammatical tradition's terms for languages that have one). Not placed in any menu by default; add it from the action managers |
| **Deep Analysis** | Linguistic deep-dive: morphology, word family, cognates, etymology path |
| **Look up in X-Ray** | Local, no AI call, works offline: searches the book's X-Rays (the main one and section X-Rays) for the selected text, by every name an entry has. An exact match opens that entry (or its card first), several entries with the same name give a short chooser, and partial matches open a results list grouped by X-Ray. In the highlight menu and the dictionary window, only when the book has an X-Ray. See [Using X-Ray](Using-X-Ray) |
| **Generate Image** | Turns the selected text into an image (below) |

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/simplify.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/simplify.gif" width="360" alt="A long sentence of an old novel is selected, Simplify tapped in the highlight menu, and the same in plain words opens under it"></a><br>
<sub>Simplify was [added to the highlight menu](Actions-and-Menus#highlight-menu) first. KOAssistant 0.27.0</sub>

**Generate Image** is a highlight action like the others, right before Chat/Action in the highlight menu by default, but it goes to an image-generation provider (OpenAI, xAI, Gemini, OpenRouter or Replicate, or another provider of yours that you pick for images) instead of the chat pipeline, with its own provider, model and settings. If nobody can make a picture yet, the first tap asks who makes your images, and you can add an API key right there. You place the button, or take it out, in the Highlight Menu manager like any other highlight action. Where images are kept, the Generated Images gallery and each book's images: [Image Generation](Image-Generation). The book and general windows have a **Generate Image** of their own, which draws what you type ([A picture in your own words](Image-Generation#a-picture-in-your-own-words)).

**Something you cannot select** (a diagram, a table that is an image, a formula, a word or a passage of a scanned book): [Select from Page Image](Select-from-Page-Image) runs these actions, and your own questions, on an image of it.

**What the AI sees:** your highlighted text, plus the document's metadata (title and author, as set by [Book information](Privacy-and-Data#what-gets-sent); Translate, Dictionary, Quick Define, Deep Analysis and Grammar leave it out). For a question you type, the AI can look things up in the text of the open book too, once you allow it ([Text Search](Reasoning-Web-Search-and-Text-Search#text-search)). Explain in Context and Analyze in Context also use extracted document text to understand the surrounding content. Custom actions can use reading progress, chapter info, your highlights and annotations, the notebook, and extracted book text, depending on the action's settings and your [privacy settings](Privacy-and-Data). See [Template Variables](Template-Variables).

### Surrounding context

Surrounding context sends a bounded window of text around your selection with highlight questions and actions, so the AI reads your words in their place: a few selected words often cannot be explained alone ("he", "the latter", a word with two senses). Choose it in Settings → AI Answers → Surrounding Context: **Sentence** (the default: the sentence the selection stands in and the one before it), **Paragraph(s)**, **Characters**, or **None** (the selection alone), hard-capped at 2000 characters. Paragraph mode trims to a sentence boundary rather than mid-word.

It goes with a question you type about a selection and with the actions that answer about it: Explain, ELI5, Quick Explain, Simplify, Elaborate, Summarize, Fact Check, Counterpoint, Connect, Connect (With Notes), Current Context, AI Wiki, Grammar, and your own actions, unless **Surrounding Context** on [the action's page](Actions-and-Menus#an-actions-page) says **No**. With **None** it goes with none of them. Not affected: dictionary lookups, which have a **Surrounding Context** of their own ([Dictionary and Translation](Dictionary-and-Translation#surrounding-context-of-a-word)), Translate, which has its own **Include Surrounding Context** switch (off), and actions with their own scope selection. (A word you pick from the image of a page takes the lines it stands in along for Translate too: [Select from Page Image](Select-from-Page-Image#what-is-sent).) Whether this text may go at all is the **Text around what you tap** value (Settings → Privacy & Data; Allow by default): on Ask the request asks first, and under Never the window is left out.

The other rows of that page tune the window:

- **Context Paragraphs:** paragraphs on each side in Paragraph(s) mode, 1 to 5 (default 1, the paragraph that holds the highlight).
- **Context Characters:** characters before and after the highlight in Characters mode, 20 to 1000 (default 100).
- **Context Direction:** **Both sides** (default) or **Before the selection only**. It also limits the context of every dictionary lookup ([Dictionary and Translation](Dictionary-and-Translation#the-text-after-the-word)).
- **Context Under Spoiler Protection:** how far past the selection the context may reach while [spoiler protection](Spoiler-Protection) is on: Nothing after the selection, To the end of its sentence, **To the end of its paragraph** (default), or No limit. Spoiler protection is on by default, so this shapes what is sent in the normal case. It limits the context of dictionary lookups the same way.

The mode can be set per book ([Book Settings and Book Hub](Book-Settings-and-Book-Hub)). The amount, the direction and the spoiler limit are global, and the **Ctx** chip changes all of them for one chat ([Session controls](#session-controls-chips)); it can also attach a range of book text.

**In a window:** words you select inside a window (a footnote popup, a looked-up entry, an answer, an X-Ray entry) have the window's own text around them, not the page's. There **Settings → Text Selection → Text Selection in Windows → Surrounding Context** takes this setting's place, with the whole text of a short window as its default, and each action takes what it takes here: [what an action is given in a window](Chat-Windows#what-an-action-is-given-in-a-window).

## Source selection

Several actions let you choose what the AI works from before they run. One popup combines the **scope** (what part of the book) and the **source** (what data to send). You can give it to other actions on selected text or on a book as well, and take it away again: **Book text → Ask every time** on [the action's page](Actions-and-Menus#an-actions-page).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/source_selection_popup.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/source_selection_popup.png" width="360" alt="Explain in Context's popup: the scope, then the source"></a><br>
<sub>KOAssistant 0.26.0</sub>

**Scope.** The rows shown depend on the action, whether the book has a table of contents, and your reading position.

- **Full document:** the entire document. For actions that already stop at your reading position (like Recap), this row reads **Up to current position (NN%)** instead.
- **Up to current position (NN%):** for whole-document actions, limits the scope to what you have read so far (spoiler-safe). Offered from 1% of the book to about 98%.
- **Pick section…:** a chapter or part from a hierarchical table-of-contents picker. In a document without a table of contents you pick [its pages](Using-X-Ray#picking-a-part-by-its-pages) instead; the row is gray there while book text is set to Never, and with **AI knowledge only** the AI gets the page numbers alone. The section's name appears below the scope buttons. Section results are saved as their own artifacts (for example "Section Key Arguments: Chapter 5"). The request is about that section alone; a Reading Guide of a section is a guide to that section, for when you are about to read it.
- **From section… (to NN%):** from a section you pick up to your reading position.
- **Pick section range…:** a start section and an end section.
- **Current chapter** and **Current chapter so far:** Quiz only.

**Source.**

- **Send the text:** the actual text of the scope you picked goes to the AI. Most accurate, but uses more tokens. Grayed out only when book text is set to Never; on Ask, the Run button asks first. Scoped to a section, only that section's text is extracted, from its heading up to the next one, also where they stand in the middle of a page.
- **Summary:** uses a saved summary (about 2-8K tokens) instead of the raw text. Much cheaper for repeated use or follow-up conversations. The row offers **Use existing summary** when the book has one, and **Generate summary** (one-time, reusable by other actions) when it has none and book text is not set to Never; under Never it is grayed out. The summary is then made first, in a request of its own: if it fails or is cut off, the action does not start, and a message says why. Scoped to a section, it uses that section's summary when there is one, and otherwise offers the whole document's summary or to generate a section summary. (The whole document's summary also covers what comes after the section, so with spoiler protection on it asks first.) A whole-document summary cannot be cut at a position, so the row is grayed out for Up to current position, From section… and section ranges.
- **Search the text (only passages are sent):** on Explain in Context, Analyze in Context, and any action on selected text you gave this popup. Instead of sending a whole stretch of text, the AI looks up the passages it needs and gets those alone. The scope sets what it may look at: the whole document, what you have read, or, with **Pick section…**, a range or **From section…**, that part alone. A part that is short enough goes whole instead of being searched. It needs the book's text (asked on the Run button the first time, or a trusted provider) and a provider and model that can use tools; with the text set to Never, or a provider that cannot, the row is grayed out with the reason. When it can run it is the picked row wherever the popup opens, whatever the Text chip of your Chat/Action window says. Only with Quick on does an action that takes Quick start on **Send the text**. See [Text Search](Reasoning-Web-Search-and-Text-Search#text-search).
- **AI knowledge only:** no document data is sent; the AI uses its training knowledge of the work. Free and fast, but less accurate for obscure works.

**Run or Run in background.** **Run** starts the action, and you wait for its answer in a window. With **Run in background** beside it the action starts behind the page, you go on reading, and you are told when the answer is ready ([Background tasks](Chat-Windows#background-tasks)). It asks the same questions first.

**Actions that come with this popup:** Explain in Context, Analyze in Context, Thematic Connection, Main Points, Key Arguments, Counterarguments, Discussion Questions, Quiz, Reading Guide, Extract Key Insights, Document Summary, Document Analysis, Recap.

- For an action on selected text (Explain in Context, Analyze in Context, Thematic Connection), the scope sets which part of the book's text is sent, or searched, for the highlighted passage; they get the same scope rows as book actions.
- Document Summary and Document Analysis require text extraction: the other sources are grayed out.
- Recap can't be pointed at an arbitrary section or range (a catch-up always runs up to where you are), but From section… is offered.

**The same popup wherever you tap.** A tap on an action on selected text that has this popup opens it (unless you [kept your pick](#always-run-like-this)) at every door: the highlight menu, the highlight bypass, the dictionary window, the selection menu of a window about the open book, and the Chat/Action window. Nothing is sent before you tap **Run**. With book text on Ask the question comes on Run and names what will go (for a search: the passages the AI looks up in the book). Words selected in a window about another book, or in a general chat's window, have no book text to choose from (the popup reads the open book): no popup opens there, and the AI answers from the passage and what it knows of the work.

**Copies, and actions of your own.** A copy of one of these actions (Duplicate) has the popup too. Where a tap should start at once instead, set **Book text** on the action's page to **Yes**: it then sends the book's text up to your reading position, or the whole text when [spoiler protection](Spoiler-Protection) is off, and an action about a book tells the AI to cover the work only up to there. (A prompt with `{full_document_section}` always takes the whole text.) With book text on Ask the question comes first and says what will go: **Continue without** sends none of it, and the AI answers from what it knows of the work. With book text on Never nothing of the book is sent.

**Spoiler protection in the popup.** While [spoiler protection](Spoiler-Protection) is on for the book, or switched on with the dialog's Spoiler chip for this chat, the popup preselects **Up to current position** instead of Full document whenever that row exists, and running a scope that covers text you haven't read yet asks once ("This covers parts you haven't read yet.") before it sends. The chip switched off lifts both for that run.

**When to use each source:**

- **Full text:** short to medium documents, one-off queries, when you need the AI to work from the actual text.
- **Summary:** longer documents, repeated queries, extended conversations, when token cost matters.
- **Search the text:** long documents where you want the passages that matter instead of everything at once, and the AI to decide which those are. Far cheaper than the full text.
- **AI knowledge:** well-known works the AI has good training data on, quick queries, where nuance and bias matter less.

**How sources change the answer.** These aren't just quality tiers; they change *how the AI thinks*. When you provide the actual text, the AI shifts from recall to analysis. Instead of (only) reconstructing a work from memory, filtered through whatever patterns, emphasis and blind spots its training absorbed, it analyzes the material in front of it: parsing structure, tracing arguments, finding patterns in what is actually written. Training-era biases and editorial slant matter less (but still matter) when the AI works from your text rather than its pre-trained impressions of it.

With AI knowledge only, the AI gives you its "remembered take" on a work, shaped by which reviews, summaries and discussions dominated its training data. For canonical works this is often good enough. But for anything where framing matters (political texts, contested histories, philosophical arguments, new research), the difference between "analyze this passage" and "tell me about this work" can be substantial.

**In short:** text extraction gives the AI a job to do on specific material; AI knowledge asks it what it thinks it knows.

For documents you'll query many times, generate the summary ahead of time with the Document Summary action. Opening a saved summary or any other artifact (from Quick Actions, View Artifacts or a gesture) is covered in [Artifacts and Caching](Artifacts-and-Caching).

### Always run like this

When you pick the same thing every time for an action on selected text (Explain in Context, Analyze in Context, Thematic Connection, or another one you gave the popup), keep it. The row **Always run like this** above **Run** offers **In this book** and **In all books**: pick one, tap **Run**, and from then on a tap on that action runs at once with the source and scope you picked, wherever you tap it.

- **Each action has its own.** Explain in Context can search the text at once while Analyze in Context still asks. Actions without this popup are not affected.
- **To change it,** long-press the action. **Source: … ▾** says what a tap takes; **Ask every time** there brings the popup back. **Scope and source…** opens the popup for this one run and changes nothing.
- **All of them on one list:** **Settings → AI Answers → Text Search → Source for Each Action…**. A book has the same list in Book Settings → Chat behavior, and so do a [group](Book-Groups-and-Series#group-settings) and a [folder](Book-Settings-and-Book-Hub#folder-settings). A book's own value comes first, then its group's, then its folder's, then the one for all books.
- **How far it reads:** up to your position while [spoiler protection](Spoiler-Protection) is on, the whole text otherwise. If you picked the other of the two, that is kept as well; a full document is then asked about once, when you keep it. A section is for one run only: with one picked the row is gray.
- **Quick and the Text chip don't change it.** What you kept is what a tap takes.
- **When it can't run** (the model can't search, book text is on Never, there is no summary yet), the popup opens and a gray line says so. Nothing else is sent in its place.

With book text on Ask, the first tap asks, as **Run** does.

### Send with every request

The [Scope chip](#session-controls-chips) sends a part of the text once, with one message. If you want the same part along every time, set it once:

- **Current chapter** (the one you are in), **Up to current position** or **Full document**. As shipped it is **Nothing**. With [spoiler protection](Spoiler-Protection) on, each of them ends at your page.
- **For one book:** a long press on **Scope** in its chat window (on selected text a long press on **Ctx** has the row), or Book Settings → Chat behavior.
- **For all books:** the **Global** tab there, or **Settings → AI Answers → Text Search → Send with Every Request**. A [group](Book-Groups-and-Series#group-settings) and a [folder](Book-Settings-and-Book-Hub#folder-settings) can have their own.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/send_with_every_request.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/send_with_every_request.png" width="360" alt="A long press on Scope: for this book the current chapter goes along with every message and every action on a passage"></a><br>
<sub>KOAssistant 0.27.0</sub>

**What takes it along:**

- **Every chat you start about the book by typing.** The chip shows it, "Scope (1)": tap it to leave the text out or to pick another part, for this chat alone. On selected text that is **Ctx → Also send book text...**. Your replies have the text too: it stands in the chat.
- **Every action on selected text that is given no text of its own:** Explain, ELI5, Simplify, Summarize, Fact Check and the like, from whatever menu you tap them. With Emoji Action Indicators on they carry [📄](Privacy-and-Data#seeing-what-an-action-uses).
- **Not:** dictionary lookups, Translate, actions that save their result, actions that pick their own source (for Explain in Context, [keep one](#always-run-like-this)), actions on the book itself, pictures, and chats about something else than the open book.

**Good to know:**

- **You are asked** at the first message or action while book text is on Ask. **Continue without** sends that one without the text.
- **Text Search** has nothing to do for a message that brings the text up to your position or all of it: the **Text** chip reads N/A for it. Your replies have that text too, so the chip reads OFF for them, until you have read on or tap it. Beside a chapter the search stays on, for what stands elsewhere.
- **The cost:** the text is paid for each time, and a whole novel is often more than 100,000 tokens ([what that costs](Artifacts-and-Caching#text-extraction-limits-context-windows-and-costs)). A provider that [caches prompts](Artifacts-and-Caching#prompt-caching) charges it at a fraction while you go on asking within some minutes. For more than 500,000 characters you are asked once each time you have opened the book, with the size and a way to send without it.
- **A saved chat does not keep the text,** only a line that says what went along. The chat you have open still has it; for one you open again from the history, attach the text again if your next question needs it.

### Page numbers in answers

When the text goes along (an action that reads it, **Send the text**, a part under Scope or Attach), or the AI looks something up in it with [Text Search](Reasoning-Web-Search-and-Text-Search#text-search), it is told which page it is on. It then gives the page after a sentence it quotes word for word, "(p. 132)", and when you ask where something stands. Elsewhere it is asked to leave page numbers out. For more of them, or for none, say so in your message or in an action's prompt.

- **In a PDF or a DjVu** it is the number printed on the page, the one a table of contents and anybody who cites it go by. KOReader counts the pages of the file, so the two can differ: a journal's paper may begin on page 1051, which is page 1 in KOReader. Where no number is printed, or the numbers begin again (several papers in one file), it is KOReader's count.
- **In an EPUB** it is KOReader's stable page number: the publisher's, if the file has them, or KOReader's own once you turn them on in KOReader's menu, under **Stable page numbers**. The pages you see on the screen are not used, since they change with the font size. A book without stable page numbers gets the chapter instead: "(Chapter 3)".
- **Not in** a translation, an X-Ray or a quiz. A Recap is told the chapters, not the pages.
- **The list of a search** (**Text search (3)** under an answer) names the same pages as the answer. In an EPUB without stable page numbers it has those of your screen.

## Book/document mode

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/ask-the-book.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/ask-the-book.gif" width="360" alt="A question about who is related to whom is typed into a book chat, and the answer arrives, up to the page the reader is on"></a><br>
<sub>KOAssistant 0.27.0</sub>

Long-press a book in the file browser and tap **Chat/Action**, or, while reading, use Settings → Book Chat/Action or a gesture (KOAssistant: Book Chat/Action).

Some actions work from the file browser, using the document's metadata (title, author) and what is saved with the book (highlights, notes, notebook, reading progress); others need the book open, because they read its text or use the scope and source popup. Those are hidden in the file browser.

- **One-tap buttons in the file browser.** Action Manager → hold an action → **In menus → File browser** pins it to the long-press menu, so it runs without the action selector. All the file browser buttons (utilities, pinned actions and Chat/Action) are spread over rows of up to 4. Long-press a pinned button for what it does, to run it once another way (on another model, for example), to move it or take it off the menu (**Move**, **Remove from Menu**), or for its page (**Edit…**), with no trip to the Action Manager. See [Actions and Menus](Actions-and-Menus#a-long-press-on-an-action).
- **A book that is not open.** A chat about a book other than the open one (from the file browser, a Book Hub, a group's page or the artifact browser) belongs to that book. Its dialog reads "KOAssistant: Book (not open)" and offers the closed-book actions; the chat uses that book's title, settings and saved reading position and is saved with it, as are the artifacts it makes (X-Ray (Simple), for example). Text Search stays off there, since it can only search the open book.
- **Book Hub** gathers one book's artifacts, chat, chat history, notebook, group and settings on one full-screen page: see [Book Settings and Book Hub](Book-Settings-and-Book-Hub).

### Book actions

| Action | What it does |
|---|---|
| **About** | Overview, significance, and why to read it |
| **Find Similar** | Recommendations for similar works. When Library Scan is allowed, notes which ones you already own |
| **About Author** | Author biography and writing style |
| **Historical Context** | When it was written and its historical significance. Adapts to the work type (novel, manifesto, religious text, research paper) |
| **Related Thinkers** | Intellectual landscape: influences, contemporaries, and connected thinkers |
| **Reviews** | Critical and reader reviews, awards, and reception. ⚠️ *Requires: Web Search* |
| **X-Ray** | Browsable reference guide built from the book's text: entries with their other names and connections, search across all X-Rays, mentions by chapter, AI Wiki entries, section X-Rays, local lookup, automatic upkeep, checkpoints and versions. ⚠️ *Requires: book text (asked the first time)*. See [Using X-Ray](Using-X-Ray) |
| **X-Ray (Simple)** | Prose companion guide from AI knowledge: characters, themes, settings, key terms. No text extraction needed. Uses reading progress to avoid spoilers |
| **Recap** | "Previously on..." style summary to help you resume reading. Source selection: extracted text (with incremental updates) or AI knowledge. Hidden flows limit its scope ([Using X-Ray](Using-X-Ray)). ⚠️ *Best with: book text allowed* |
| **Analyze Notes** | Patterns and connections in your notes and highlights. ⚠️ *Requires: your highlights or notes (asked the first time; your notes go along only when notes are allowed)* |
| **Main Points** | What the work, or one chapter of it, says, point by point in plain words, without judging it. For knowing what is in a chapter before you read it, or instead of reading it. Source selection: full text, summary, or AI knowledge. Supports section scope. Saved as an artifact. See [Main Points](Reading-Analysis-Actions#main-points) |
| **Key Arguments** | Thesis, evidence, assumptions, and counterarguments. Source selection: full text, summary, or AI knowledge. Supports section scope |
| **Counterarguments** | Prosecutes the case against the work: steelmanned opposing positions, the argument's weakest links, what would falsify it, and who disagrees and why. (Key Arguments maps the argument; this one argues back.) Source selection: full text, summary, or AI knowledge. Supports section scope. Saved as an artifact |
| **Discussion Questions** | Comprehension, analytical, and interpretive prompts. Source selection: full text, summary, or AI knowledge. Supports section scope |
| **Quiz** | Interactive comprehension quiz, one question at a time with answer selection, scoring, and review. Multiple choice (auto-graded), short answer and discussion (self-graded). Triggered at chapter ends (configurable) or run from Quick Actions with a scope picker; question types, count and difficulty are set in Settings. Saved as an artifact. Source selection: full text, summary, or AI knowledge. Supports section scope. See [Reading Analysis Actions](Reading-Analysis-Actions) |
| **Reading Guide** | Spoiler-free guide to what's ahead: threads in motion, patterns to notice, helpful background, how to approach the rest. Uses your reading position to stay safe. Source selection: full text, summary, or AI knowledge. Supports section scope |
| **Document Analysis** | Deep analysis: thesis, structure, key insights, audience. Saved as an Analysis artifact. Supports section scope. ⚠️ *Requires: book text (asked the first time)* |
| **Document Summary** | Comprehensive summary, saved as a Summary artifact that other actions can use as their document source. Supports section scope. ⚠️ *Requires: book text (asked the first time)* |
| **Extract Key Insights** | The most important takeaways: ideas worth remembering, novel perspectives, actionable conclusions. Source selection: full text, summary, or AI knowledge. Supports section scope |
| **Suggest from Library** | What to read next from your own library, based on the current book and your reading patterns. Also offered by the end-of-book popup. ⚠️ *Requires: Library Scan and a folder ticked for the run ([the folder window](Privacy-and-Data#the-folder-window))* |
| **Generate Image** | A picture in your own words: type what to draw, then tap it. The entries of the book's X-Ray that your words name, and the book's image style, go along, and in the open book the AI can look up [the scene you mean](Image-Generation#a-scene-from-the-book) first. See [Image Generation](Image-Generation#a-picture-in-your-own-words) |

**What the AI sees:** the document's metadata (title, author, and the DOI when one is detected). In a chat about the open book it can also look things up in the text, once you allow it ([Text Search](Reasoning-Web-Search-and-Text-Search#text-search)). How much book information goes with freeform chats and book-aware actions is set in **Settings → Privacy & Data → Book information**: None, Title only, Title & author (the default), or Title, author & position, which adds reading progress, chapter and page when Reading position is on (a book that is not open sends its saved progress only). A book whose metadata has no title is named by its file name, as a file name: an action's context line says the metadata has no title and gives the name, and the action's own words say "this text" (an AI title set in Book Settings counts as a title). None sends nothing that names the book, the title in an action's own prompt included, so the actions that answer only from what the AI knows about the book (About, Find Similar, Reviews and the like) say they cannot run ([Privacy and Data](Privacy-and-Data#what-gets-sent)). For Analyze Notes: your annotations. For full-document actions: the entire document text. For Suggest from Library: your library catalog (title, author, series, reading status, and progress for the books you are reading or have on hold). For library scan actions, when reading statistics are allowed: curated engagement groups (lists of books sorted by reading patterns; see [Privacy and Data](Privacy-and-Data)).

What the text is, a paper, an article, a manual, can be said once, as its [Type](Types-of-Text): the AI is told so, and a paper gets prompts, an X-Ray and a rule for web search of its own. What each reading-analysis action reads and which privacy setting it needs: [Reading Analysis Actions](Reading-Analysis-Actions).

## Library mode

Open Settings → Library Chat/Action, the **Library Chat/Action** tile in Quick Settings, or a gesture (KOAssistant: Library Chat/Action): you land straight in a Chat/Action window with all library actions. File-browser multi-select works too: in KOReader's select mode (long-press a book, then **Select**, and tap the others), open the selection menu (the check mark at the top right, or a long-press) and tap **Compare with KOAssistant**, its last button.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/library_dialog.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/library_dialog.png" width="360" alt="Library Chat/Action about two books: the Library Scan actions and the actions on the chosen books"></a><br>
<sub>KOAssistant 0.26.0</sub>

The library dialog splits its actions into two zones, each with its own button.

**Library Scan zone.** Scan-based actions under a **Library Scan ▾** button that manages folders. The button counts the folders in use, and its popup switches your library folders off or on for this session, lists the folders you added on the fly before (the last five, unticked; a tap adds one for this dialog) and adds folders for this session only (**+ Add Folder…**, which also remembers the folder among those recent ones; it never becomes a default folder). The pick lasts while the dialog is open: a new library dialog starts from your library folders, and with every folder unticked no list is sent. The zone shows by default so you can discover these actions; they need Library Scan not set to Never (Settings → Privacy & Data → Library Scan, also in Settings → Reading & Library) and a folder ticked here (default folders in Settings → Reading & Library → Library Folders start ticked): until one is, they stay grayed out. On Ask, a run asks first and names the ticked folders; on Allow it just runs ([Privacy and Data](Privacy-and-Data#the-folder-window)). While Library Scan is Never the actions stay grayed out, and tapping **Library Scan ▾** shows a notice that names the setting. To hide the zone, use the gear menu → **Hide Library Scan Actions**.

| Action | What it does |
|---|---|
| **Next Read** | What to read next from your library, including books worth revisiting or picking back up, based on reading patterns, what you've finished, and what has been sitting unread. When reading statistics are allowed, includes engagement context (stalled reads, briefly started books) |
| **Discover New** | Suggests new books based on your library: identifies your taste and recommends works you don't have, including a few picks outside your comfort zone ("Expand your horizons"). When reading statistics are allowed, includes deep reads and recently finished books for better taste inference |
| **Analyze Library** | The genres and authors you gravitate toward, completion patterns, and gaps in your collection. When reading statistics are allowed, includes full engagement data for richer pattern analysis |
| **Challenge My Taste** | Critiques your reading pattern rather than celebrating it: where your library is one-sided, which voices are missing, and what a sharp critic of your shelf would say, ending with a few books that would argue with it. When reading statistics are allowed, includes engagement patterns |

**Items zone.** Selection-based actions under an **Items ▾** button. They need two or more selected books and stay grayed out until then; long-press a grayed-out button to see what it does.

| Action | What it does |
|---|---|
| **Compare** | What makes each work distinct: contrasts, not just similarities |
| **Find Common Themes** | Shared DNA: recurring themes, influences, connections |
| **Analyze Collection** | What this selection reveals about the reader's interests |
| **Quick Summaries** | A brief summary of each work |
| **Reading Order** | Suggests an order based on dependencies, difficulty, themes |
| **Recommend** | Suggests 5-8 new works based on patterns across your selected works. When Library Scan is allowed, notes which recommendations you already own and prioritizes unread books |
| **Analyze Notes** | Highlights, annotations and notes across the selected books: patterns in what you mark, what you write, and how your thinking connects across works. ⚠️ *Requires: your highlights or notes; one question for the set, and each book's own value still applies* |

**Selecting books.** **Items ▾** offers presets (**Currently Reading**, **Recently Finished**, **On Hold**, **Last 5 from History**), **From a Group…** when you have groups, **Browse History…** and **Browse Folder…**; once books are selected, also **View/Edit Items (N)** and **Clear Selection**. Inside the book picker, its menu switches between history, folder and (if you have KOReader collections) collection sources without closing, and your selections persist across the switches. The picker's title shows how many books are selected, and so does the dialog's title.

**Freeform chat** works too: type a question and tap Send. With a folder ticked under **Library Scan ▾** (your library folders start ticked) and Library Scan not set to Never, the library catalog goes along as context (on Ask, the Send asks first and names the folders; with no items selected the catalog is the chat's only context, so there is no Continue without), and so do the selected items; Send stays grayed out until there is one or the other. Your library scan is sent only where it is allowed, judged for the provider the message actually goes to; a notice says so when it is left out. The input hint rotates suggestions ("What should I read next?", "How do these books connect?", "A book I've been neglecting").

**What the AI sees:** for scan-based actions, library catalog metadata (title, author, series, reading status, and progress for the books you are reading or have on hold). For selection-based actions, the selected titles and authors. Actions with sidecar flags (Analyze Notes, for example) also read each book's highlights, annotations and notebook entries from its sidecar files, with the same privacy double-gating as single-book actions, annotations degrading to highlights included; a warning appears when that data is large. Library scanning is explained in [Privacy and Data](Privacy-and-Data).

## General chat

Open Settings → General Chat/Action, the **General Chat/Action** tile in Quick Settings, or a gesture (KOAssistant: General Chat/Action; easier).

A free-form conversation without document context. If you start it while a book is open, that "launch context" is saved with the chat so you know where you launched it from, but it doesn't affect the conversation: the AI doesn't see where you launched it, and the chat is saved with your general chats.

| Action | What it does |
|---|---|
| **Generate Image** | A picture of anything, in your own words: type what to draw, then tap it. See [Image Generation](Image-Generation#a-picture-in-your-own-words) |
| **News Update** | Today's top news stories from Al Jazeera, with links. ⚠️ *Requires: Web Search* |

News Update is in the gesture menu by default but not among the buttons of a general chat; to add it there, see [Actions in the Chat/Action window](#actions-in-the-chataction-window). It shows the per-action web search override (`enable_web_search = true`): even with web search off globally, this action uses it. See [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).

> **Tip:** general-context actions can see their own recent saved results through the `{previous_results_section}` placeholder, which lets you build "repeating" actions that continue where they left off (a running journal, a rolling news digest). It reads the assistant replies of your most recent saved general chats of that same action, so you need saved chats for it. See [Template Variables](Template-Variables).

## The Chat/Action window

Every context opens a Chat/Action window. Its title names what you're chatting about: "KOAssistant: Highlight", "KOAssistant: Book", "KOAssistant: Book (not open)", "KOAssistant: X-Ray Chat", or "Library Chat/Action" with the selected count; general chat keeps the generic "KOAssistant Actions". A close X sits on the right of the title bar and a gear icon on the left.

Under the text field come, in order:

1. **The chips and Send**, sharing the first row. The [session chips](#session-controls-chips) control this chat; the row's font shrinks as it fills. Which ones show, and the order, Send's place included, is yours ([Your own toolbar](#your-own-toolbar)).
2. **The action buttons**, two per row, chosen per context ([Actions in the Chat/Action window](#actions-in-the-chataction-window)). The library dialog groups them in two zones ([Library mode](#library-mode)).
3. **Two utility buttons** when they apply: **View Artifacts** (books with saved artifacts) and **Group** (books in a group; it opens the group's members). Both can be turned off in Settings → Menus & Buttons → Chat/Action Window (**Show View Artifacts button**, **Show Group button**).

**Send** sends what you typed as a freeform chat, without an action template. On a highlight, Send with nothing typed discusses the selected text, and in a book chat it sends the book's details on their own; in general and library chats it asks you to type something first. Long-press **Send** to send with another model or without reasoning (your model buttons, **Without reasoning** and **More models…**); the pick stays for the rest of that chat. With nothing typed that could go, the window only says so.

**Action buttons** run on a tap. Long-press one for what it does, to run it once another way (on top of this window's chips), to move it or take it off (**Move**, **Remove from Window**; an action behind **Show More Actions…** has **Add to this window**), or for its page (**Edit…**): see [A long press on an action](Actions-and-Menus#a-long-press-on-an-action).

**Your typed text is kept.** Sending, running an action with typed text, or closing the dialog keeps a copy for this session, and **Restore last input** in the gear menu puts it back (after anything you have typed since). When a send fails or is cancelled, the message points you there.

### The gear menu

- **Your model**, first: 🤖 and its name (or "Model: …" without emoji icons). Tap it for your [favorite models](Providers-and-Models), recent picks and **More models…**. A pick changes your model, as the highlight menu's model button does, and the dialog reopens on it. In a dialog about something you picked from a page, it is the model for those, if you keep one ([Select from Page Image](Select-from-Page-Image#a-model-of-its-own)).
- **AI response language** (when Your Languages holds two or more): the language the chat this dialog starts is answered in. **Follow** (the row names your answer language or the book's), or one of Your Languages for that chat alone; the dialog follows again the next time it opens ([Languages](Languages#a-chats-own-language)).
- **Quick Settings:** the streamlined settings panel ([Setup, Gestures and Panels](Setup-Gestures-and-Panels)).
- **Choose and Sort Actions…:** reorder, show or hide the actions of this dialog's context.
- **Show More Actions…:** expands the grid to every enabled action for this context; it reads **Show Fewer Actions** once expanded.
- **Restore last input:** shown when there is typed text to restore.
- **Toolbar Buttons…:** which chips the row under the text field shows, and the order of its buttons, **Send** included ([Your own toolbar](#your-own-toolbar)).
- **Book Settings** (book and highlight chats): per-book overrides for the book you're chatting about ([Book Settings and Book Hub](Book-Settings-and-Book-Hub)).
- **Send book information** (book and highlight chats about the open book; not in the closed book's dialog, whose actions answer from what the AI knows and cannot run without the title): checked when the book information goes with this dialog's messages and the actions run from it. Tap it to switch for this dialog and the chat it starts (off sends nothing that names the book, as Book information set to None does, and an action that cannot run without the title says so; on sends the title and author even where None is set). An X-Ray started from this dialog keeps the choice in every one of its requests; one built as you read follows the book's own Book information setting, because its later steps come from no dialog. The switch ends when the dialog closes. Hold it for the setting itself, For this book or Global ([Privacy and Data](Privacy-and-Data#what-gets-sent)).
- **Hide Library Scan Actions** (library chats; **Show Library Scan Actions** brings them back).

### Actions in the Chat/Action window

| Context | Default actions |
|---|---|
| **Highlight** | Simplify, ELI5, Elaborate, Connect, Fact Check, AI Wiki, Counterpoint, Explain in Context, Translate, Explain, Summarize |
| **Book** | About, Find Similar, Main Points, Key Arguments, Counterarguments, Extract Key Insights, Discussion Questions, About Author, Reviews, Generate Image |
| **Closed Book (file browser)** | About, Find Similar, Analyze Notes, Related Thinkers, About Author, Historical Context, Reviews, Suggest from Library, X-Ray (Simple), Generate Image |
| **X-Ray Chat** | Explain, Elaborate, ELI5, Fact Check, Connect |
| **Library** | Next Read, Discover New, Analyze Library, Challenge My Taste, Compare, Find Common Themes, Analyze Collection, Quick Summaries, Reading Order, Recommend, Analyze Notes |
| **General** | Generate Image; use Send for freeform chat |

X-Ray Chat is the chat that "Chat about this" opens from an X-Ray entry ([Using X-Ray](Using-X-Ray)); Explain in Context and Analyze in Context are not offered there.

All defaults can be changed: add, remove or reorder actions for each context on its own. The other enabled actions stay reachable through **Show More Actions…**, a button at the end of the grid (except in general chat) and a row of the gear menu.

To change which actions appear:

- **In the dialog:** gear icon → **Choose and Sort Actions…**.
- **In the Action Manager** (Settings → Actions & Prompts → Manage Actions): hold an action → **In menus**, with a tick for each list of the window that can have it.
- **For any context:** Settings → Menus & Buttons → Chat/Action Window → Chat/Action Window Buttons, then pick A book, A book that is not open, Selected text, An X-Ray entry, Library (several books) or General chat.

The window of a general chat starts with Generate Image alone and shows the actions you add. To add one, open Settings → Actions & Prompts → Manage Actions, find the action under the **General chat** heading, hold it, and tick **General Chat/Action** under **In menus**.

Actions that need web search, such as News Update, are in the gesture menu by default but not in the Chat/Action window, so readers without a provider that can search don't see them. Add them as above if your provider can search ([which ones can](#the-four-contexts)).

## Session controls (chips)

The first row of buttons under the text field holds the **chips** and **Send**. Each chip controls one part of the request for this chat. As shipped they stand in this order: Domain, Web, Text, Quick, Scope, Attach, Spoiler, then Send; you choose which chips show and put the row in an order of your own ([Your own toolbar](#your-own-toolbar)). Most chips follow one pattern: a **tap** changes the value for this chat; a **long press** opens a small window that says what the chip does and has the default behind it, for this book or for all books. **Move** there puts the chip somewhere else in the row, **Remove from Toolbar** takes it off, and **All Settings…** opens the page it belongs to. What you pick for Web, Text, Quick, Scope, Ctx or Spoiler counts in this chat too, at once; looking and closing leaves the chip as you had it. (A default picked for all books leaves this chat alone while this book has a value of its own.) Chips that don't apply to a chat are hidden.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/input_dialog_chips.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/input_dialog_chips.png" width="300" alt="A book chat's input box: the chips, Send and the book actions"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/scope_chip_popup.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/scope_chip_popup.png" width="300" alt="The Scope chip: the book text to send with your message"></a><br>
<sub>KOAssistant 0.26.0</sub>

| Chip | Shown in | Tap | Long-press |
|---|---|---|---|
| **Domain** 🏛️ | Every chat | Lists your domains (For this book / Global, with Follow group for a grouped book; Global alone in general and library chats); a pick is saved, not only for this chat | The domain, the text's **Type** and, for this book, its Background |
| **Web** 🌐 | Every chat | Web search on or off for this chat; explains instead when your provider can't search | On or Off, for this book or global, and the **Search Depth** |
| **Text** 🔍 | Book and highlight chats about the open book | Text Search on or off for this chat: the AI can search the text and read what it needs | On or Off, for this book or global, the **Search Depth** and **Read Short Texts Whole** |
| **Quick** ⚡ | Every chat | Quick Answer on or off for this chat | On or Off, for this book or global, and **What It Turns Off…** |
| **Scope** 🎯 / **Ctx** | Book and highlight chats about the open book (not X-Ray chat) | Book chats: pick book text to send along. Highlight chats (**Ctx**): the surrounding context for this chat | Book chats (**Scope**): what of the text goes along [with every request](#send-with-every-request), for this book or global. Highlight chats (**Context**): how much text around the passage goes along, for this book or global, and that row |
| **Attach** 📎 | Every chat, X-Ray chat included | Stage extra material for this chat | **Attach Something…**, and what is staged already |
| **Spoiler** 🛡️ | Book and highlight chats | Spoiler protection on or off for this chat | On or Off, for this book or global |

The icons show with Settings → Menus & Buttons → Emoji & Icons → Emoji Menu Icons; without them the chips spell it out ("Web ON", "Text OFF", "Quick ON"), all but Spoiler, which shows a plain shield with ON or OFF. With **Emoji Action Indicators** on, the action buttons follow the Web and Quick chips at once: with one of them on, an action that takes it carries the chip's mark, and one that does not has no mark for it ([the marks](Privacy-and-Data#seeing-what-an-action-uses)). The Text chip changes no button: it is for what you type.

- **Domain** shows the active domain's name (with none set: "🏛️ None", or "Domain" without emoji icons) and lists your [domains](Prompts-Behaviors-and-Domains#domains), For this book or Global, with Follow group for a grouped book, Global alone in general and library chats. Long-press for the text's **Type** ([Types of Text](Types-of-Text)) and the Background beside it. While the text is treated as research (a paper, or one with a DOI), the chip shows 🔬 instead of 🏛️ (or "(research)" before the name).
- **Web** reads ON or OFF, or **N/A** when your provider or model can't search (a tap then explains and names the providers that can). The tap is a session toggle: it applies to freeform Send and to actions launched from this dialog, but doesn't change your saved web search default, and actions that always or never search keep that. Long-press for its default, for this book or for all books, and the Search Depth. See [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).
- **Text** turns [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) on or off for this chat: the AI can search what you are reading and read what it needs. As shipped it starts on, with [a few exceptions](Reasoning-Web-Search-and-Text-Search#turning-text-search-on-or-off). It counts for what you type, and where you turned it on yourself a book chat's Generate Image starts with its search on too ([a scene from the book](Image-Generation#a-scene-from-the-book)). Explain in Context, Analyze in Context and any other action that has the popup ask there and start on **Search the text**, or run with what you [kept for them](#always-run-like-this), whether the chip is on or off. It shows only in book and highlight chats about the open book. It reads ON or OFF when the search can run and **N/A** when it can't in this chat; a tap explains why (book text set to Never, a provider or model that can't use tools, a book whose pages are pictures, or an X-Ray chat, where it is off by design). With book text on Ask the chip works, and you are asked when the AI first wants to look something up ([Chat Windows](Chat-Windows#replying)). It also reads N/A while book text goes along already, as a Scope pick or attached: that send does not search (a chapter that goes [with every request](#send-with-every-request) leaves the search on). The rows of its long press are explained [there](Reasoning-Web-Search-and-Text-Search#the-settings-of-text-search).
- **Quick** reads ⚡ ON or OFF ("Quick ON" or "Quick" without emoji icons). A tap applies the Quick Answer posture ([below](#quick-answer-and-its-preset)). A chip that Quick has turned off reads **OFF\***, and a short note says that this doesn't count for every action ([the asterisk](#quick-answer-and-its-preset)). Long-press it to say whether the chip starts on in a new dialog, for this book or for all books; **What It Turns Off…** there has the bundle itself. In general and library chats the Web and Quick windows have Global only, since there is no book.
- **Scope** (book chats) sends the book's text, or a part of it, with your typed message: **No book text (metadata only)**, **Current page** (the text around what you tap, allowed by default), **Full document** (the whole text), **Up to current position (NN%)**, **Current chapter**, **Current chapter (to current position)**, **From section… (to current position)**, **Pick section range…**, or **Choose section…**. In a document without a table of contents, Choose section… asks for [its pages](Using-X-Ray#picking-a-part-by-its-pages), and the chapter, From section and range rows are left out. Everything except Current page is book text: on Ask the Send asks the first time, and under Never a tap on those rows explains why instead of picking (a trusted provider follows its own column). If a pick reaches beyond your position while spoiler protection is on, you get a confirm box instead of a refusal, and consenting also stands the spoiler reminder down for that one send; a section or range that starts before your position and ends after it is trimmed to your position when you send, while pages you picked by number go as you picked them once you have agreed. The pick turns into text when you tap Send (a long text, or one your [extraction limits](Privacy-and-Data#text-extraction-settings) cut, asks first, and a Cancel there keeps what you typed), and it lasts for this dialog only: a fresh dialog starts with what you set to go [with every request](#send-with-every-request), nothing as shipped. A long press sets that. The chip shows a count ("Scope (1)"). In a reply, and in a chat that has no Scope chip, the same list is under **Attach → Book text…**.
- **Ctx** (highlight chats) sets the surrounding context that rides with your selection for this chat (**Off**, **Sentence**, **Paragraph**, **Characters**), overriding the default from [Surrounding context](#surrounding-context). The label counts what goes along ("Ctx off", "Ctx (2)"). With **Text around what you tap** set to Never, for the book or for all books ([Privacy and Data](Privacy-and-Data)), nothing around the selection goes along whatever the mode: the chip reads "Ctx off", its popup marks **Off**, and picking a mode says where Never is set. AI Wiki always sends the sentence around the selection, Off or not: it needs it to know which topic you mean. The tap popup also has an amount button on the picked mode (paragraphs 1 to 5, characters 100, 250, 500 or 1000), a **Direction** row and, while protection is on, an **Under spoiler protection** row, both for this chat, and **Also send book text...**, which opens the Scope chip's list; once you have picked, the row names the pick ("Also send: Full document"). It goes with your message, and with an action you tap in this window that is given no text of its own. For a word, a passage or a formula you picked with [Select from Page Image](Select-from-Page-Image#what-is-sent) the chip decides how many of the lines around it are in the picture. Long-press for the default, for this book or for all books: the window is called **Context** and has **Send with Every Request** too ([what that is](#send-with-every-request)).
- **Attach** stages extra material that rides *alongside* your messages, as its own context message rather than as your question: **Book text…** (while a book is open: the Scope chip's list, for a reply and for a general, library or X-Ray chat, so the whole text or a part of it can go with any message; where the Scope chip is in the row it sets that chip, and with the chip hidden, what goes along [with every request](#send-with-every-request) is taken off here), **Notebook (this book)** (book and highlight chats), **X-Ray entries…** (book and highlight chats, when the book has an X-Ray: the people, places and terms you pick, without the rest of it; [Using X-Ray](Using-X-Ray#several-entries-in-any-chat)), **Artifact…** (any saved or pinned artifact; the current book's first, with an "All books…" option), **Chat…** (a saved chat; the magnifier at the top left [searches them](Conversations-Notebooks-and-Export#searching-your-chats)), **Text file…** (a `.txt` or `.md` file in UTF-8; a file in another encoding is refused with a notice), **Note…** (a free-text note such as "this is the 2nd edition" or "I'm reading this for a course"), and, while a book is on the screen, **Select from Page Image…** (an image of the page or of a part of it, for a model that reads images: [Select from Page Image](Select-from-Page-Image#an-image-in-a-chat)). The chip shows the count. Its long press has **Attach Something…**, the same as a tap, and once something is staged **Attached (2): manage…**, where you look at it or take it off. It works in every input context, X-Ray chat included. Attaching asks nothing. When something you attached needs your yes (the book's text, your notebook, or an artifact, X-Ray entries or a pinned answer made from something that is on [Ask](Privacy-and-Data#where-it-is-asked)), the question comes when it is sent: with **Send**, with a reply, or with the action you tap. One question covers everything of this book; something of another book is asked about by itself, with that book named. **Cancel** at a Send or a reply keeps your words and what you attached, and a reply that fails gives both back. What is set to Never is refused when you pick it. Attachments ride chats, plain actions and pictures ([Generate Image](Image-Generation#with-something-attached)), never an action that writes an artifact, the dictionary and translate actions or Look up in X-Ray: such an action drops what is staged and says so, so nothing rides the first reply of its result's chat.
- **Spoiler** shows only in book and highlight chats and turns [spoiler protection](Spoiler-Protection) on or off for this chat, and for a picture you start from it, without changing your settings; it starts in whatever state the book's or the global setting gives. Long-press for its default, for this book or for all books.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/attach-to-chat.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/attach-to-chat.gif" width="360" alt="In a book chat Attach is tapped, then Artifact… and the X-Ray of the book; a question about the two families is typed, and the answer arrives as a list of who belongs to whom"></a><br>
<sub>The X-Ray of a novel goes along with a question. KOAssistant 0.27.0</sub>

The Reply box has a shorter chips row of its own (Web, Text when it applies, Quick, Attach), in the same order as here: see [Chat Windows](Chat-Windows#replying).

### Quick Answer and its preset

Tapping the **⚡ Quick** chip applies a configurable bundle to the chat: short answers, reasoning off, web search off and Text Search off; each part can be turned off in the preset. Quick shapes your typed messages and the actions made for it (Explain, Quick Explain, ELI5, Elaborate, Explain in Context); other actions run as usual. All five are highlight actions, so in a book, library or general chat the chip reaches your typed messages and their replies only; the ⚡ mark on a button (Emoji Action Indicators) shows which buttons take it, in every menu an action is tapped from.

**The asterisk.** While Quick is on, a chip it has changed reads **OFF\*** ("🌐 OFF\*", or "Web OFF\*" without emoji icons): it is off for what you type and for the actions that take Quick. Every other action goes by the chip's own value, so with your Web chip on, Connect still searches the web. A long press on such a chip says the same in a sentence. No asterisk means that Quick is not the reason: the chip was off anyway, or you tapped it yourself while Quick was on. Your own tap on Web or Text is pinned, and the preset no longer overrides it for this chat. Turn Quick off, and every chip is back to its own value, also in a chat that began with Quick on. (Domain reads "None\*" or "Domain\*" while **Turn Domain Off**, below, leaves your domain out.)

Set up the bundle in Settings → AI Answers → Quick Answer (also from the chip's long press → **What It Turns Off…**):

- **Quick Answer On by Default:** start new chats with the chip already on (default off). It also runs the five actions that take Quick (Explain, Quick Explain, ELI5, Elaborate, Explain in Context) as Quick from the highlight menu, gestures and the panels. The Quick Answer tile of Quick Settings is the same switch, and so is a button you can add to the highlight menu ([The Quick Answer button](Actions-and-Menus#the-quick-answer-button)). Still overridable per chat, and per book from Book Settings or the chip's long-press.
- **Answer Length:** how short it asks the answers to be: **Standard** (a short, direct reply with no preamble; the default), **Ultra-brief** (a hard ceiling of three short sentences), or **Off**.
- **Turn Reasoning Off** (default on): models that can't disable reasoning drop to their lowest level.
- **Turn Web Search Off** and **Turn Text Search Off** (both default on).
- **Turn Domain Off** and **Turn Background Off** (both default off): leave the domain, or the book's Background note, out of Quick chats.
- **Behavior:** keep the current one (default), its Mini variant ("Mini of current style"), a specific behavior (the built-in Terse suits Quick Answer), or none. Actions that pin a behavior are unaffected.
- **Model:** Keep current (default), Fastest for provider, a tier of the active provider, or a pinned model; it applies to that chat only, and your default model is untouched. Custom providers keep the current model unless you have given them tier placements.

How Quick and reasoning interact is described in [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).

### Your own toolbar

The gear icon → **Toolbar Buttons…**, or **Settings → Menus & Buttons → Chat/Action Window → Toolbar Buttons**, opens the list of the buttons in that row: Domain, Web search, Text search, Quick controls, Scope & context, Attach, Spoiler protection and Send. Tap one to show or hide it; long-press one that is shown to move it. From the row itself it is one step: long-press a button there, then **Move** or **Remove from Toolbar**.

- **Send** can stand anywhere in the row, at the left for one, but it always stays: without it nothing you type could be sent.
- **One setup for every Chat/Action window.** A chip that has no place in the window you came from says so in the list ("not in this window"), and a window leaves out the ones it has no use for by itself: Text and Scope need a chat about the open book, Spoiler a book or highlight chat.
- **The Reply box follows it:** its chips (Web, Text, Quick, Attach) stand in the same order, and Send is on the same side: at the left when it is in the first half of your row, else at the right. A chip you hide here stays in the Reply box, which has no other place for it.
- **Reset to defaults** is in the list's ☰ menu.

## Quick UI features

### A long press on a button

A long press on any button of KOAssistant's says what the button does and has what you can change there. An **action's** window ([Actions and Menus](Actions-and-Menus#a-long-press-on-an-action)) has buttons that run it this one time another way (Quick answer, with or without the book information, another model, no reasoning, with or without web search), then its settings, **Move**, **Remove** and **Edit…**. A **chip's** window has the default behind the chip ([above](#session-controls-chips)), a **panel tile's** the setting it stands for ([Setup, Gestures and Panels](Setup-Gestures-and-Panels#a-long-press-on-a-tile)). Looking changes nothing.

### In the response window

The response window has its own page, [Chat Windows](Chat-Windows): its buttons and gear menu, quotes, links, the view modes, the Minimal Popup for short answers, text selection with **Add to reply**, and the Sources and Reasoning viewers. **Save to Note**, which keeps an answer as a KOReader note on your highlight, is [below](#save-to-note).

## Save to Note

**Save AI responses directly to your KOReader highlights.** When you work with highlighted text, the **Save to Note** button saves the AI response as a native KOReader note attached to that highlight, so explanations, translations and analysis join your reading annotations.

In the small popup it is one tap on the **+**, and a tap on the passage later shows the answer again:

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/keep-as-note.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/keep-as-note.gif" width="360" alt="The plus in the popup is tapped and turns into a tick; later a tap on the passage shows the answer again"></a><br>
<sub>KOAssistant 0.27.0</sub>

**How it works:**

1. Highlight text and run any KOAssistant action (Explain, Translate, and so on).
2. Review the response in the chat window.
3. Tap **Save to Note** (between Copy and Notebook).
4. The highlight is saved with the response as its note, and a short notice says so. Nothing else to confirm.

To change the note before it is saved, long-press **Save to Note** and pick **Edit before saving…**: KOReader's note editor opens with the response filled in. The same long-press lets you choose what goes in the note this one time; the choice a plain tap makes carries a tick, and that is also the one **Edit before saving…** opens.

**Key features:**

- **Native integration:** uses KOReader's standard highlight and note system. Tap the highlight later and the note shows again ([below](#tapping-a-highlight-that-has-a-saved-answer)); it is in KOReader's own lists and exports like any note of yours.
- **Configurable content:** Whole chat (the default), Last response only, Whole chat + metadata, Everything (debug), or Ask every time. Set it in Settings → Saving & Exporting → Content Format → Note Content, or long-press the button: its first rows pick the format for one save, **Always: …** for every save from now on ([This time, or always](Chat-Windows#this-time-or-always)). Whole chat is every message you typed and every answer, under a first line with the action and the model. When you ran an action and typed nothing yourself, the question is the action: the note starts with one line that names it, such as `Explain:`, and the answer comes under it. Last response only is always the answer alone.
- **One tap, or edit first:** a tap saves at once; a long-press offers **Edit before saving…**. What you leave unchanged in the editor is the saved answer, as after a tap; what you add or change there is your own note.
- **Creates a permanent highlight:** the selected text becomes a saved highlight with the note attached. In reflowable books KOReader extends that highlight to take in the punctuation around a whole sentence, as its own Add note does; for the answer of a [dictionary action](Dictionary-and-Translation#dictionary-actions) it stays on the word.
- **A passage that is already highlighted keeps its one highlight:** the note is added to it. If it already has a note, the new text goes under it after a blank line. Saving the same answer twice changes nothing.
- **On a scanned page too:** what you picked with [Select from Page Image](Select-from-Page-Image#keeping-what-you-picked) becomes a highlight with its note in the same way.
- **Works with translations:** good for keeping translations alongside the original text.
- **For Anki:** a book's saved translations and definitions can be written as a file Anki imports, a card per highlight ([Export saved answers for Anki](Conversations-Notebooks-and-Export#export-saved-answers-for-anki)).
- **Not mistaken for your own notes:** when an action sends your notes to the AI (Analyze Notes, Connect), an answer saved this way is marked as a saved answer, not as something you wrote ([the kinds of data](Privacy-and-Data#the-kinds-of-data)).
- **In every view:** the chat window and Translate View have **Save to Note**; the dictionary windows have a **+Note** button. [Dictionary actions](Dictionary-and-Translation#dictionary-actions) and Translate View have their own Note Content settings (Settings → Dictionary → Notes & Saving → Note Content, Settings → Translate → Notes & Saving → Note Content), which default to the answer alone.

### Tapping a highlight that has a saved answer

- **In KOAssistant's popup:** a tap on a highlighted passage whose note holds an answer KOAssistant saved shows the note in the [Minimal Popup](Chat-Windows#minimal-popup), beside the passage, with its formatting (bold words, lists). This goes for every saved answer, whatever action it came from, also when the Minimal Popup is off for new answers. The popup is as tall as the note, up to about four fifths of the screen; a longer note scrolls in it.
- **The note's menu:** a small menu sign (three bars) sits in the popup's bottom corner, where a new answer has its **+**. Tap it, or anywhere in the popup: **Edit note**, **Highlight menu**, **Open in KOReader's note window**, **Delete note** and **Delete highlight**, which do what the buttons of KOReader's own note window do. For a highlighted word there is also **Open KOReader's dictionary**, which looks the word up in KOReader's own dictionary and leaves the note showing underneath. Above them the menu says where each answer came from: the action, the model and the day it was saved (the model for answers saved with this version or later). Under them stand the popup's own switches (its shape and its font size) and the doors to the settings, as in the menu of every popup ([Minimal Popup](Chat-Windows#minimal-popup)).
- **In KOReader's note window:** your own notes open there, as always, and so does a saved answer once you turn **Settings → Saving & Exporting → Show Saved Answers in the Minimal Popup** off. There an answer saved from a chat window or a dictionary window is shown with its formatting, in the larger of KOReader's two note windows; a saved translation is plain text and opens in the small one.
- **After you edit the note** (with KOReader's **Edit note**, or in the editor of **Edit before saving…**) it opens where it did before: a correction or a line of your own does not move it out of the popup, which shows the note as it is now, and an answer that is shown with its formatting keeps it. What you type into a formatted note is read as Markdown too, so leave a blank line between lines that should stand apart. Once you delete the note, a new one you write on that highlight is yours alone and opens in KOReader's note window.

### Saving answers automatically

If you keep every answer of some action, let KOAssistant do it: **Settings → Saving & Exporting → Auto-save Answers as Notes** lists the highlight actions, and each one you tick saves its answer as a note on the selected text the moment it arrives, with no tap. Nothing is ticked by default. **Settings → Translate → Notes & Saving → Auto-save Translations as Notes** is the same switch for Translate, and so is **Auto-save … answers** in the Minimal Popup's own menu (long-press its **+**).

- In the [Minimal Popup](Chat-Windows#minimal-popup) such an answer arrives with a tick; tap the tick to take that one back out.
- In a full window a short notice says the answer was saved.
- An answer that was cut off, or that you ended with **Stop**, is not saved automatically; you can still save it with the button.
- Together with highlight bypass and the Minimal Popup this gives a one-step flow: select a sentence, read its translation beside it, and it is already kept.

**Use cases:** save explanations of difficult passages for later reference; keep translations alongside foreign text; build a glossary of term definitions within your book; annotate with AI-generated insights that become part of your reading notes.

**Note:** Save to Note works only in highlight chats (where you selected text or picked it from a page). In book, library and general chats the button is grayed out. It also works only in the window the answer arrives in: the selection is not saved with the chat, so the button is grayed out in a highlight chat reopened later from Chat History. Save the note when the answer arrives, or copy the answer and add it as a note in KOReader yourself.

## Related

- [Chat Windows](Chat-Windows): the response window, Minimal Popup, streaming, text selection and reply drafts.
- [Actions and Menus](Actions-and-Menus): manage, edit and create actions, and choose the menus they appear in.
- [Artifacts and Caching](Artifacts-and-Caching): summaries and other saved results, and the View / Update / Redo popup.
- [Spoiler Protection](Spoiler-Protection): what the Spoiler chip and the scope confirm protect, and how the reminder works.
- [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search): what the Web and Text chips switch on, and how the AI searches the text.
- [Privacy and Data](Privacy-and-Data): what each action may send, text extraction and library scanning.
