# Select from Page

Some things on a page are not text you can select: a diagram, a table that is a picture, a formula, a map, a page of a scanned book. **Select from Page** shows you the page, you mark what you mean, and the AI gets a picture of it. Then you run an action on it or ask your own question, as you do with a passage you highlight.

It works in every kind of book KOReader opens: PDF, DjVu, comics, picture files, and EPUB and its relatives. The model has to be one that reads pictures, and most chat models do ([below](#models-that-read-pictures)). Making a picture from a passage is another feature: [Image Generation](Image-Generation).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/select-from-page.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/select-from-page.gif" width="360" alt="Select from Page is tapped in the Quick Actions panel, a finger draws a frame around a chart, Use this area is tapped, and a menu with Translate, Explain, Summarize and other actions opens under the picture of the chart"></a><br>
<sub>KOAssistant 0.27.0</sub>

## Opening it

- **Quick Actions:** the **Select from Page** button of the [Quick Actions panel](Setup-Gestures-and-Panels#quick-actions).
- **A gesture:** **KOAssistant: Select from Page**, in the reader ([Setup, Gestures and Panels](Setup-Gestures-and-Panels#gestures)).
- **A chat:** the **Attach** chip's **Select from Page…** row ([below](#a-picture-in-a-chat)).
- **The highlight menu,** if you want it there: **Settings → Menus & Buttons → Show Select from Page button** (off). The page then opens with a frame around what you selected.
- **When there is no text:** the message that a selection or a page holds no text (a scanned page) has a **Select from Page** button.

## Marking what you want

The whole page is shown, whatever part of it you were reading and at whatever zoom, without your highlights and without KOReader's status bar.

- **Drag across it** to draw a frame.
- **Tap it** and KOAssistant frames it for you: a chart with its numbers and the names of its axes, a table that has a border or lines across it, a drawing, or the paragraph under your finger. When that is too much or too little, change the frame. A formula or one line of a page is often quicker to frame by a drag.
- **Change the frame:** drag one of its corners or sides, or tap beside a corner to move the corner there. To frame something else, drag across that.
- **In an EPUB** a tap on a picture takes the picture itself, as the book's file has it, larger than you see it on the page.
- **Use this area** goes on with what is in the frame, **Whole page** with everything on the page, and **Cancel** closes it.

When a PDF scrolls and two pages are on the screen, a button with the other page's number shows that one instead. On a reader with keys and no touch screen, move the upper left corner with the arrow keys, press the middle key, move the lower right corner and press it again.

## What you can do with it

A menu opens on what you picked, with the picture above it (on KOReader 2025.10 and later):

- **Your highlight actions,** the ones you keep in the highlight menu and in your order: Translate, Explain, Summarize and the rest. The dictionary actions, AI Wiki, Look up in X-Ray and Generate Image are left out, since they work on words. A long press opens the same menu as elsewhere ([the action hold menu](Actions-and-Menus#the-action-hold-menu)); the models it offers are those that read pictures. A whole page you translate opens the translate window, as Translate Page does.
- **Read as Text** writes out the words in the picture as they are printed: paragraphs, headings, a table as a table, a formula as a formula. It translates and corrects nothing, and writes `[?]` for what cannot be read. Copy the text from the answer, or put it in your notebook with the **Notebook** button. Like every reading of a picture it can misread a word, so check names and numbers.
- **Chat/Action** opens the [input dialog](Contexts-and-Chat#managing-the-input-dialog) on the picture: type your own question, or run any other highlight action. There is no text around a picture to send along, so the dialog has the **Scope** chip in place of **Ctx**.
- **Your own highlight actions** are in the menu too, when you keep them in the highlight menu. Where their prompt says `{highlighted_text}`, the AI is given the picture.

Closing the menu brings you back to the frame. The answer opens where that action's answers open, and above it the chat says what it is about ("Picture: part of page 12"). You can reply and go on asking: the picture goes along with your replies. **Save to Note** is grayed out, because there is no highlight to keep the note on.

## A picture in a chat

In any chat while a book is on the screen, tap the **Attach** chip and then **Select from Page…**. Mark what you want as above, and it is attached to your next message, beside whatever else you attach. It works in the input dialog and in a reply, so you can ask about a passage and add the figure it refers to, or attach a second figure to go with the first. What you have typed stays in the box.

A picture goes with your typed messages and with the actions that take attachments ([Session controls](Contexts-and-Chat#session-controls-chips)). It can also go with a picture you have drawn: attach a page with a map or a portrait, type what you want and tap **Generate Image** ([Image Generation](Image-Generation#with-something-attached)).

## Models that read pictures

Nearly every chat model reads pictures: Claude, Gemini, the GPT models, Grok, Kimi, most of Mistral and Qwen. Reading a picture and making one are two different things, so nothing in the image settings matters here.

When your model is known to read none (DeepSeek's V4 Pro, for example, or Z.AI's GLM text models), KOAssistant says so before anything is sent:

- **Choose another model…** lists the models that read pictures, your favorites and recent picks first. The pick is for this picture; in a chat it becomes the chat's model.
- **Send it anyway** sends it to your model all the same, for when a provider has changed a model and KOAssistant does not know it yet. That is remembered for this model; if the provider refuses the picture, KOAssistant remembers that too and asks again next time.

For a model KOAssistant knows nothing about (a custom provider's, a new one) the picture is sent, and you see the provider's error if it cannot read it.

A whole page counts for about as much as a few pages of text, a part of a page for less.

## What is sent

- **The picture, and nothing around it.** Everything in the frame is in the picture: words, drawings, and what is written or printed on the page. Your highlights, notes and the status bar are not. The first time you send one, a notice says so.
- **The colors of the file,** also on a gray screen, so that the lines of a chart can be told apart.
- **What goes with every request about a passage** goes here too: the book's title and author, your domain and behavior ([What Gets Sent](Privacy-and-Data#what-gets-sent)).

A picture you pick counts as **Text around what you tap** in **Settings → Privacy & Data**: on Allow (the default) it goes without a question, on Ask you are asked, with the provider named, and under Never the tool says so and does not open. A book can have its own value. See [Privacy and Data](Privacy-and-Data).

**Pictures are not kept.** They are in memory while KOReader runs. A saved chat keeps the questions and the answers, not the picture: if you continue the chat after a restart, the AI still has what was said about it, KOAssistant tells you that the picture itself does not go along, and you can attach it again.

## A whole scanned book

Reading a page or a table this way is quick. For a whole scanned book, give the file a text layer once, on a computer: the free tool [OCRmyPDF](https://ocrmypdf.readthedocs.io/) reads every page and puts the words, invisible, behind the picture of the page. The book looks the same, and from then on you can select, look up and search in it in KOReader, and every action works, X-Ray and Recap included.

## Related

- [Contexts and Chat](Contexts-and-Chat): highlight actions, the input dialog and its chips.
- [Privacy and Data](Privacy-and-Data): what is sent, what is asked first, and per-book values.
- [Troubleshooting](Troubleshooting): when no text is found in a PDF.
- [Providers and Models](Providers-and-Models): choosing and changing models.
- [Image Generation](Image-Generation): making a picture from a passage.
