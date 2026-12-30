# Spoiler Protection

Spoiler protection keeps the AI from revealing what lies beyond your position in the book you chat about. It is on by default, and one posture drives both the chat layer and the X-Ray layer: what the AI is told, how far Text Search may read, which of your highlights and notes go along, whether you see a model's thinking, which version of the X-Ray you see, and how far a text scope may reach.

## How it works

When protection is on, a short reminder is added to each request (never to the saved chat) telling the AI your current reading progress ("The reader is currently at 42% of this text") and forbidding anything beyond that point, including anything found in web-search results. The same reminder says that a research paper, an article, a manual or a textbook has nothing in it to spoil, so the AI answers about all of one. (Once a text is known to be one of these, by the [Type](Types-of-Text) you picked or because its file says that it is a paper or an article, the reminder goes, and the AI is only told that there is nothing to spoil.) Your position is read again at every send, so a chat that is already open follows you as you read. Whether protection is on is decided when the chat starts (the chip's value, or what the text's Type, a Finished book, the book's row and the global setting give); a chat you reopen from the chat history decides again at each reply, from the book's current settings. When reading progress is unavailable, a generic form is used ("The reader has not finished this text"); the same generic form is used when **Reading position** (Settings → Privacy & Data) is off (a trusted provider follows its own column), so your position is never disclosed without consent ([Privacy and Data](Privacy-and-Data)).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/names-too-early.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/names-too-early.gif" width="300" alt="A question about three names, asked early in a novel: the answer says what the text has told so far and leaves the rest open"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/asked-too-early.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/asked-too-early.gif" width="300" alt="Half way through a detective story the reader asks what an odd job is for, and the answer gives nothing away"></a><br>
<sub>Two questions the books answer later. KOAssistant 0.27.0</sub>

Where the position comes from: the live reader for an open book, the saved progress for a book in the file browser, and the generic form when no progress is known (0% or unknown).

## What it covers, and what it leaves alone

Covered:

- freeform chat (the Send button) in book and highlight contexts, and every reply in the same session, resumed chats included: protection follows your live position on each reply;
- book and highlight actions that do not opt out, X-Ray "Chat about this" chats included;
- the scope and source popups: while protection is on (for the book, or switched on with the chat's Spoiler chip) they pre-select **Up to current position** instead of Full document whenever that row exists, and running a scope that reaches past your position (Full document, or a section or range that ends beyond it) asks once, "This covers parts you haven't read yet.", before sending. The same goes for **Use document summary** picked for a section you have read: that summary covers the whole text, and the question says so. Consenting to a section or range also lifts the reminder for that one request, and so does consenting to Full document for an action about a book. For an action on selected text it stays: the whole text is there to explain the passage by ([Contexts and Chat](Contexts-and-Chat));
- an action that sends the book's text with no popup (Explain in Context, Analyze in Context or Thematic Connection with a [source you kept](Contexts-and-Chat#always-run-like-this), or an action you set to start at once: **Book text → Yes** on [its page](Actions-and-Menus#an-actions-page)): while protection is on the text stops at your position, the last page on screen included (a search of the book reads no further either), and an action about a book tells the AI to cover the work only up to there. Only a **Full document** you kept yourself goes past it: that is asked once, when you keep it;
- the Scope chip in the Chat/Action window, and the same list under **Attach → Book text…** (a reply has it there): **Full document**, and a section or range that starts beyond your position, ask first (and, if you agree, lift the reminder for that request), one that only ends beyond it is trimmed to your position (pages picked by number ask in both cases), and a From section pick has to start at or before it;
- the text that goes along [with every request](Contexts-and-Chat#send-with-every-request): whatever part you set, it ends at your page, and nothing is asked;
- artifact actions run on a book that is not open, which has no scope popup: with protection on and the book not read to its end (99.5% or more), they ask once, "This covers the whole book, including parts you haven't read yet."

Left alone on purpose:

- actions that opt out: the artifact-generating family (X-Ray, Recap, Document Summary and the rest, which have their own position handling; About is the exception and carries the reminder in its own prompt), Translate and the dictionary family, and the plugin's internal merge and duplicate runs. An action of your own can opt out too, with `skip_spoiler = true` in `custom_actions.lua` ([File-based actions](Actions-and-Menus#file-based-actions)). Opting out is about the reminder alone: the highlights and notes such an action takes still stop at your page ([Your highlights and notes](#your-highlights-and-notes));
- artifact chats (discussing a result that already exists);
- library and general chats (no book to spoil).

## Controls

For a chat, the first of these that applies decides: the chip; the [Type](Types-of-Text) you picked, where it turns protection off; **On**, where you set it for the book itself; a book marked Finished, which turns it off; the book's row (**Off**, or the value it follows from a group or its folder); a paper or an article that Automatic [found by itself](Types-of-Text#what-automatic-goes-by), which turns it off; the global setting. With none set, protection is on. Which version of the X-Ray you see goes by the same order without the chip.

- **Global:** **Settings → AI Answers → Spoiler Protection**, on by default; **Settings → X-Ray → Spoiler Protection** mirrors it.
- **Per chat:** the **Spoiler** chip in the Chat/Action window (book and highlight chats only; a shield reading ON or OFF) flips protection for the current chat without touching your saved settings, and never changes which version of the X-Ray you see. The chip starts in the state your per-book or global default resolves to; on a book marked Finished that has no **On** of its own, or a text whose Type has nothing to spoil, it starts OFF, and tapping it ON protects that chat anyway. The Chat/Action window's gear menu → **Toolbar Buttons…** shows or hides it.
- **Per book:** the Spoiler protection row in [Book Settings](Book-Settings-and-Book-Hub) (Follow global / On / Off) seeds the chip each time the Chat/Action window opens; a long press on the chip opens the same per-book or global picker.
- **For several books at once:** the settings of a [group](Book-Groups-and-Series#group-settings) and of a [folder](Book-Settings-and-Book-Hub#folder-settings) have the same row.
- **Quick Settings panel:** the Spoiler Protection tile reads On or Off for the open book, adding (book), (group), (folder), (Type: Paper) or (book finished) when one of those decides. A tap turns over what you see: the book's own value where it says (book), the global setting where nothing is added. Where the group, the folder, the Type or Finished decides, a tap opens the window of a long press: it says why, and has the choice for this book and for all.
- **Stands down on its own:** marking a book **Finished** in KOReader's own status screen, or picking a [Type](Types-of-Text) that has nothing in it to spoil (**Academic book**, **Textbook**, **Paper**, **Article**, **Manual**; for the text, its group, its folder or everything), disables protection for that book without changing your stored setting; un-finishing the book, or another Type, restores it. **Reading a finished book again, with protection?** Set its row to **On**: On for the book itself counts although the book is finished (an On that comes from its group or its folder does not). A paper or an article that Automatic [finds by itself](Types-of-Text#what-automatic-goes-by) starts without protection too, until you turn it **On** for the text, its group or its folder. The Book Settings row says so ("off: book finished", "off: Type is Paper"). Marking a book finished does not change text extraction: the artifact actions keep their own position handling.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/spoiler-chip-picker.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/spoiler-chip-picker.png" width="360" alt="The Spoiler chip held: For this book or Global, On or Off"></a><br>
<sub>KOAssistant 0.26.0</sub>

## With Text Search

When the AI searches what you are reading ([Text Search](Reasoning-Web-Search-and-Text-Search#text-search)), protection bounds the search in code, not only in words: on, it can read only up to your current page, so the AI cannot read ahead; off, it can read the whole document. The same bound decides how much text **Settings → AI Answers → Text Search → Read Short Texts Whole** may send.

## The model's thinking

A model that reasons writes its thoughts down before it answers, and nothing keeps those to your page: it can ask itself "should I mention who did it?" and name the person, on its way to an answer that gives nothing away. While protection is on, the window in which an answer arrives therefore says only "Thinking ...", with a line under it that says why. Tap that line to see the thinking of this one answer all the same. Once the answer is there, the thinking is under **More… → Show Reasoning (may contain spoilers)**, on every device.

This holds for every request about the book, also for the actions that carry no reminder (Translate, the dictionary, Recap). With protection off, in a general or a library chat, and in a chat about a saved result, the thinking shows as it arrives ([Chat Windows](Chat-Windows#streaming)).

## Your highlights and notes

While protection is on for a book, a request about it carries only the highlights and notes from the pages up to the one you are on. A highlight on a later page (you looked ahead, or you went back in a book you had read further) stays on the device with its note, as the later text does. A highlight on the page in front of you counts as read; with two pages side by side, both do. For a book that is not open, your page is the one you closed it on.

This holds for every action that takes highlights or notes, Recap and Analyze Notes included (they word their own reminder, but follow the same page), and for **Chat about this** on an X-Ray entry, which carries the highlights that mention the entry.

- **Some left out:** the request says how many, so the AI knows the list is not whole, and a short notice tells you ("Spoiler protection left out later highlights: 2"). When the request asks first (Highlights on Ask), the question counts only what goes: "your highlights up to this page (3)".
- **All of them on later pages:** an action that needs highlights asks before it sends (**Send without them** or **Cancel**), and the line above the answer reads "highlights (all on later pages)".
- **To send them all:** run Analyze Notes on everything (**Redo Analyze Notes (complete)**, or **Generate Analyze Notes (complete)** the first time), turn the chat's Spoiler chip off, or turn protection off for the book. A section or range you confirmed to reach past your page is not cut either, nor is a book marked Finished or a text whose Type has nothing to spoil. A Full document run keeps the cut, as it keeps the reminder.

Chats and actions about several books of your library are not cut: they have no single page to stop at.

## With X-Ray

Protection decides which version of the X-Ray you see. On, the X-Ray switches to a [checkpoint](Using-X-Ray#checkpoints) only when you reach it, so the entries you open describe only what you have read. A look ahead does not move that position: after a jump in the book the X-Ray waits until you have turned five pages in a row at the new place ([Using X-Ray](Using-X-Ray#checkpoints)). Two things are deliberate exceptions: a version ahead of your position that you open or switch to on purpose (it asks first), and the card for a [name from later pages](Using-X-Ray#names-from-later-pages), which comes from the next built checkpoint, starts with the name alone and asks before it opens the entry's page. Off, or on a book marked Finished or a text whose Type has nothing to spoil, the X-Ray switches to the newest checkpoint as soon as it is built (after you switch to an earlier version yourself, that one stays until you build a new one: [Using X-Ray](Using-X-Ray#checkpoints)). The row **X-Ray Shows: The newest version / Up to my position** (the first of the [X-Ray Settings window](Using-X-Ray#the-x-ray-settings-window)) matters only then: **Up to my position** keeps that book's X-Ray at your position and brings one that is ahead back to where you are (a version you switched to yourself stays), and while protection is on, the X-Ray follows your position whatever you picked there (the row then reads **Up to my position (protected)**). Building is separate from switching: a checkpoint can be built ahead of you and waits until you reach it, while an update reads only up to your position ([Using X-Ray](Using-X-Ray)).

An imported [story guide](Using-X-Ray#story-guides-from-bookorbit) follows the same switch: on, it shows what it says up to the last chapter you finished; off, the whole guide.

In a series, later volumes stay closed: a lookup looks past a book only once that book is read (Finished with no **On** of its own, or read to its last page, which is 99.5% or more) or its own protection is off, and a confirmation opens a later book by name, one at a time ([Book Groups and Series](Book-Groups-and-Series)).

## Context around a selection

While protection is on, the text sent around a highlight or a looked-up word is clamped on the far side: **Settings → AI Answers → Surrounding Context → Context Under Spoiler Protection** sets how far past the selection the context may reach (nothing after the selection, to the end of its sentence, to the end of its paragraph, which is the default, or no limit). **Settings → AI Answers → Surrounding Context → Context Direction** set to Before the selection only (the default is Both sides) sends nothing after the selection at all, protection or not. The clamp covers a lookup from KOReader's dictionary window, the dictionary bypass, the highlight menu and the Chat/Action window alike, and the text an image prompt carries around the selection ([Image Generation](Image-Generation)), whose prompt writer is also told to show nothing later in the story than the passage (or, for an illustrated X-Ray entry, than its description); a picture started in a chat window follows that window's Spoiler chip. The Ctx chip can change both settings for one chat. Selections made inside the plugin's own windows are not clamped, since they are not the book. See [Contexts and Chat](Contexts-and-Chat) and [Dictionary and Translation](Dictionary-and-Translation).

## In custom actions

For every covered request the instruction is added at send time. A custom action that wants to control where it sits in the prompt can carry `{spoiler_free_nudge}`, which resolves to the instruction while protection is active and to nothing otherwise ([Template Variables](Template-Variables)); the first request of such an action then carries it there only, and replies get the send-time reminder. A few built-ins carry it inline: AI Wiki, Reviews, About. When you [write a built-in's prompt yourself](Actions-and-Menus#changing-a-built-ins-prompt) and leave out the placeholder, or the words by which it kept to your position in the book (Recap, Reading Guide, X-Ray (Simple)), its requests get the send-time instruction instead.

## Related

- [Using X-Ray](Using-X-Ray): checkpoints, versions, and what **Up to my position** does.
- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): the per-book row and the X-Ray Shows row.
- [Contexts and Chat](Contexts-and-Chat): the chips row and the scope popup.
- [Privacy and Data](Privacy-and-Data): Reading position, which the position reminder depends on.
