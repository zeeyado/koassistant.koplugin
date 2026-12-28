# Select from Page Image

Some things on a page are not text you can select: a diagram, a table that is an image, a formula, a map, a word on a page of a scanned book. **Select from Page Image** shows you the page, you tap or mark what you mean, and an AI model that reads images gets an image of it. Then you run an action on it, look it up, copy its words or ask your own question, as you do with a passage you highlight.

It works in every kind of book KOReader opens: PDF, DjVu, comics, image files, and EPUB and its relatives. Most chat models read images ([below](#models-that-read-images)). Having a picture made from a passage is another feature: [Image Generation](Image-Generation).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/select-from-page.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/select-from-page.gif" width="360" alt="Select from Page Image is tapped in the Quick Actions panel, a finger taps a chart, and a menu with Explain Figure, Translate, Summarize and other actions opens under the image of the chart; then a finger taps a single word, and the menu for that word opens, with the dictionaries in it"></a><br>
<sub>KOAssistant 0.27.0</sub>

## Opening it

- **Quick Actions:** the **Select from Page Image** button of the [Quick Actions panel](Setup-Gestures-and-Panels#quick-actions). Hold it for its settings ([below](#its-settings)).
- **A gesture:** **KOAssistant: Select from Page Image**, in the reader ([Setup, Gestures and Panels](Setup-Gestures-and-Panels#gestures)).
- **A chat:** the **Attach** chip's **Select from Page Image…** row ([below](#an-image-in-a-chat)).
- **The highlight menu,** if you want it there: tap **Select from Page Image** in **Settings → Menus & Buttons → Highlight Menu → Highlight Menu Buttons** to add it, and hold it to move it where you like it. The page then opens with a frame around what you selected.
- **When there is no text:** the message that a selection or a page holds no text (a scanned page) has a **Select from Page Image** button.
- **A long-press on the page itself,** in a scanned book, once you turn that on: no screen to open first ([below](#a-long-press-on-the-page)).

## Marking what you want

The whole page is shown, whatever part of it you were reading and at whatever zoom, without your highlights and without KOReader's status bar. KOAssistant finds the words, the formulas and the drawings by looking at the page. So a tap works on a scan too, and in a PDF whose text cannot be selected or comes out as the wrong letters.

- **Tap a word,** and the menu opens on it. The buttons at the top of the menu take more instead: its **Line**, its **Paragraph**, or the **Figure** it belongs to.
- **Tap a chart, a table, a drawing or a formula,** and the menu opens on all of it: a chart with its numbers and the names of its axes, a table that has a border or lines across it, a formula that stands on a line of its own. **Word** then takes only the word or the sign under your finger.
- **Select from one word to another,** as you select text in a book, for everything from the first word to the last. The menu opens when you lift your finger.
- **Drag across the page** to draw a frame around anything else, then tap **Use this area**. When you lift your finger, the sides of the frame go to the edges of the words, so that no word is cut in two.
- **Change what is framed:** tap outside the menu to close it. The frame is still there: drag one of its corners or sides, drag its middle to move all of it, or tap beside a corner to move the corner there. For something else, tap that or drag across it.
- **Small things:** **Zoom in** brings what you framed nearer, so that a cell of a table or a part of a drawing is easy to frame exactly. A page of a PDF, a scan or a comic is drawn sharp from its file; an EPUB's is enlarged as it stands on the screen. The view goes along when you drag a corner to its edge. **Zoom out** shows the whole page again, with your frame on it. Two fingers do the same (apart to come nearer, together to go back), and so do the page-turn keys.
- **In an EPUB** a tap on an image takes the image itself, as the book's file has it, larger than you see it on the page.
- **Whole page** goes on with everything on the page, and **Cancel** closes it.

In very small print and in handwriting, and now and then in closely set Arabic, the words are not always told apart, and a formula or a drawing is not always seen as one thing. Then draw a frame around it.

When a PDF scrolls and two pages are on the screen, a button with the other page's number shows that one instead. On a reader with keys and no touch screen, move the upper left corner with the arrow keys, press the middle key, move the lower right corner and press it again. The page-turn keys zoom there too, and the corner then moves in smaller steps.

## A long-press on the page

In a scanned book you may want this for every word you look up. Turn on **Read Pages as Images**, and a long-press on the book's own page does it: the word under your finger is marked, and when you lift your finger, the menu opens on its image.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/long-press-on-a-scan.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/long-press-on-a-scan.gif" width="360" alt="On a scanned page a finger rests on a word, the word is marked in gray, and a menu opens with the word's image on top and Translate, Explain, Dictionary and other actions under it; then the finger goes from one word to another, and the menu is about all of them"></a><br>
<sub>KOAssistant 0.27.0</sub>

It is for PDF, DjVu and comics, and off until you turn it on. With the book open, hold **Select from Page Image** in Quick Actions and tap **Read pages as images**: the list has a tab for this book and one for all books (**Global**). The same choice is in other places too:

- **For one book:** [Book Settings](Book-Settings-and-Book-Hub) → **Read pages as images**. In a scanned book, the message that your selection or the page holds no text turns it on too, with its button **Always do this in this book**.
- **For a shelf of scans:** the same row in the settings of a [folder](Book-Settings-and-Book-Hub#folder-settings) or a [group](Book-Groups-and-Series#group-settings). A book's own choice counts first.
- **For all books:** **Settings → Text Selection → Select from Page Image → Read Pages as Images**, or the row of the same name behind [Text Selection](Setup-Gestures-and-Panels#text-selection) on the Quick Settings panel.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/long-press-turn-on.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/long-press-turn-on.gif" width="360" alt="Select from Page Image is long-pressed in the Quick Actions panel and a small panel opens; Read pages as images is set to Pages without text there, for this book; back on the scanned page a word is long-pressed, and the menu with its image opens"></a><br>
<sub>KOAssistant 0.27.0</sub>

**Pages without text** takes only the long-presses on pages where KOReader finds no text; on all others they do what they always did. **Every page** is for a book whose text comes out as the wrong letters. The same choice says what [Translate Page](Dictionary-and-Translation#translate-page) sends in this book: the text of a page, or its image.

Your finger does what it does on a page with text: long-press a word to take it, or keep the finger down and move on to take everything up to another word. Long-press a chart, a table or a drawing to take all of it. From a place where nothing is printed, drag a frame. The menu is the one [below](#what-you-can-do-with-it), with two more buttons:

- **Select from Page Image** opens the screen above with the same thing framed, for when you want a little more or less of it.
- **Open KOReader's menu** opens KOReader's own menu for the same place, to highlight it in another style or to add a note of your own. While the long-press is on for the book, KOReader marks the same words there as this menu does.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-a-scan.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/translate-a-scan.gif" width="360" alt="A sentence on a scanned page of an Arabic book is selected from its first word to its last, Translate is tapped in the menu, and the English opens under the sentence, which has a line around it"></a><br>
<sub>A sentence in a scanned Arabic book, translated in place. KOAssistant 0.27.0</sub>

While the [dictionary bypass](Dictionary-and-Translation#dictionary-bypass) or the [highlight bypass](Setup-Gestures-and-Panels#highlight-bypass) is on, its action runs at once here too, and a very long press opens the menu instead. In comics a long-press stays KOReader's Panel zoom, unless you turn this on for the comic itself, its group or its folder. It also stays KOReader's while KOReader reflows the page.

## A passage over two pages

A sentence of a scan often begins on one page and ends on the next. To take it as one passage, pick its first word as above and tap **Select** in the menu. Then turn the page and long-press the last word: the menu opens for everything from the first word to the last.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/passage-over-two-pages.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/passage-over-two-pages.gif" width="360" alt="The first word of a sentence on a scanned page is long-pressed and Select is tapped in its menu; the page is turned, the last word is long-pressed on the next page, and the menu opens for the whole sentence, its two parts in one image"></a><br>
<sub>KOAssistant 0.27.0</sub>

- **This is KOReader's own Select.** While it waits for the last word, a striped square stands in the upper left corner of the page: tap it to stop. The last word can also be on the same page, which is easier than a long drag, or on the page before.
- **The AI gets one image,** the second part right under the first. The title at the top of a page, its number, its footnotes and what is printed in the margin are left out.
- **All the rest is as on one page.** The answer opens beside the part you see, **Copy** and **Read as Text** give you one text, and a highlight is marked on both pages.
- **Two pages at most,** one after the other, and words only: a figure or a frame stays on its page.

It works in a PDF, a DjVu file or a comic, and you do not have to turn on **Read Pages as Images** for it: after **Select**, the next long-press on a page is the end of the passage.

## What you can do with it

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/explain-figure.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/explain-figure.gif" width="360" alt="A chart on a page is tapped, Explain Figure picked in the menu, and the answer says what the two curves of the chart show"></a><br>
<sub>KOAssistant 0.27.0</sub>

A menu opens on what you picked, with its image above it (on KOReader 2025.10 and later):

- **What you mean,** after a tap: a row with **Word**, **Line**, **Paragraph**, **Formula** and **Figure**, as far as there is one. Tap another, and the menu is about that.
- **Your highlight actions,** the ones you keep in the highlight menu and in your order: Translate, Explain, Summarize and the rest. **Dictionary**, **Quick Define**, **AI Wiki** and **Look up in X-Ray** are there when you picked a word or a few (up to five). **Generate Image** is there when you picked more than one word, and for a whole page: your model reads the words first, in one short request, then the popup opens as it does for text you select ([Image Generation](Image-Generation#generating-an-image)). A long press opens the same window as elsewhere ([A long press on an action](Actions-and-Menus#a-long-press-on-an-action)); the models it offers are those that read images. A whole page you translate opens the translate window, as [Translate Page](Dictionary-and-Translation#translate-page) does, which can send a page's image by itself.
- **The model button and Quick Answer,** where your highlight menu has them: a tap changes the model, or turns short, fast answers on or off, and the menu stays open for the action you tap next. The model's list has two tabs: **Select from Page Image** for a model that only what you pick from a page goes to ([more](#a-model-of-its-own)), and **Global** for the model you chat with.
- **Explain Figure,** on a chart, a table, a diagram, a map or another image: what it shows, what can be read off it (what the lines of a chart stand for and what they do, which cells of a table stand out) and what to take from it. It says more about a figure than **Explain** does. On a figure it comes before your highlight actions, and **Read as Text** right after it.
- **Select,** on words, is for a passage that goes on on the next page ([more](#a-passage-over-two-pages)).
- **Highlight** makes a highlight of it in the book ([Keeping what you picked](#keeping-what-you-picked)).
- **Copy** puts its words on the clipboard, and nothing opens. Your model reads them from the image first, in one short request; a word or a few are then shown in a notice, so that you see a wrong letter. Words you just copied or highlighted are not read a second time. On a page of an EPUB the words are the book's own, and nothing is sent for them. A chart or a table has no **Copy**: use **Read as Text**.
- **Change picture…,** on a figure, an image of an EPUB, a part you framed or a whole page: say what should be different ("in color", "as a pencil sketch"), and an image model draws it so from what you picked. The new picture is saved under [Generated Images](Image-Generation#the-gallery); the book is not changed ([Changing a picture](Image-Generation#changing-a-picture)).
- **Open KOReader's dictionary,** for a word or a few: your model reads the word from the image (one short request), then KOReader's own dictionary opens on it.
- **Read as Text** writes out the words you picked as they are printed: paragraphs, headings, a table as a table, a formula as a formula, footnotes with their raised numbers and what stands in the margin. It translates and corrects nothing, and writes `[?]` for what cannot be read. The text of a word, a passage or a part of the page comes in the [Minimal Popup](Chat-Windows#minimal-popup) beside it, unless you take the action's tick off there; a whole page comes in a window. Copy the text from the answer, put it in your notebook with the **Notebook** button, or keep it as a highlight with the popup's **+**. Like every reading of an image it can misread a word, so check names and numbers.
- **Chat/Action** opens the [Chat/Action window](Contexts-and-Chat#the-chataction-window) on what you picked: type your own question, or run any other highlight action. On a word, a passage or a formula the dialog has the **Ctx** chip, as it has on text you select ([what goes along](#what-is-sent)). Around anything else there is no text to send along, and the **Scope** chip stands in its place.
- **Your own highlight actions** are in the menu too, when you keep them in the highlight menu. Where their prompt says `{highlighted_text}`, the AI is given the image.
- **Choose and Sort Actions…** opens the list of the highlight menu, where you add, remove and move actions, **Chat/Action** and the model button among them. The two menus share that list, and closing it brings you back.

Closing the menu brings you back to the frame. The answer opens where that action's answers open: one that comes in the [Minimal Popup](Chat-Windows#minimal-popup) stands beside the part of the page you picked, with a line around that part while you wait and read. In a chat window, a line above the answer says what it is about ("Image: part of page 12"): tap it, or **More… → Show Image**, to see the image again. You can reply and go on asking: the image goes along with your replies.

## Keeping what you picked

A word, a passage or a figure you picked can be kept in the book, as text you select can:

- **With its answer:** tap the **+** in the popup's corner, or **Save to Note** in a larger window. What you picked becomes a highlight, and the answer is its note ([Save to Note](Contexts-and-Chat#save-to-note)). Keep another answer about the same words, and it joins the same note.
- **By itself:** tap **Highlight** in the menu.
- **With a definition from KOReader's dictionary:** tap **+Note** in the dictionary's window.

These are KOReader's own highlights, saved with the others of the book. They are drawn on the page, a tap on one shows its note, and they are in KOReader's list of bookmarks, in its exports and in the [file for Anki](Conversations-Notebooks-and-Export#export-saved-answers-for-anki). Words are marked in your highlight style; a figure or a part you framed gets a line under it.

**The highlight's own words.** A list or a card needs the words, and on a scanned page there is only an image of them. So they are read:

- An answer about a word, or about a few (up to five) that stand in one line, begins with them, in bold, so that you see what was read. Nothing more is sent to keep them, and the note does not repeat them.
- The answer of **Read as Text** is the text itself.
- After any other answer (about a longer passage, about words that go on on the next line, or in a chat where you typed the question), and for **Highlight**, KOAssistant asks the model to write the words out, in one more short request. For a word or a few, a notice shows what was read, so that you see a wrong letter.
- Until then, and when it fails (without a connection, for one), the highlight is called by its place: "Word on page 14". Pick the same word again and tap **Highlight**, and it is read again. Or type it yourself: hold the entry in KOReader's list of bookmarks and tap **Edit text**.
- A figure or a part you framed is called "Figure on page 12" or "Part of page 12".
- On a page of an EPUB the highlight has the book's own words, and nothing is sent for them.

A whole page and an image in an EPUB cannot be kept as a highlight. **Save to Note** is grayed out there: copy the answer, or put it in your notebook.

## Its settings

Hold **Select from Page Image** in Quick Actions, and a small panel opens:

- **Read pages as images:** whether [a long-press on the page](#a-long-press-on-the-page) picks from it too. The row is there in a PDF, a DjVu file or a comic.
- **Model:** the model for what you pick from a page ([below](#a-model-of-its-own)).

In the highlight menu, where you keep the button there, hold it and tap **Select from Page Image Settings…**. All of it is also in **Settings → Text Selection → Select from Page Image**.

### A model of its own

What you pick from a page can go to another model than the one you chat with. In the panel tap **Model**, then **Another model…**, and pick one that reads images.

- **It does the whole job,** the reading and the answer, in one request. A small, cheap model is often enough: nearly every one reads printed English well. Arabic with its vowel signs is harder. Claude Haiku 5.5 and Gemini's Flash-Lite models get most of it right and a word wrong now and then; Gemini 3.8 Flash costs a little more and got nearly every word right when we tried it.
- **A chat you start this way stays on it:** your replies go to the same model, unless you change it in the chat's own gear menu.
- **What comes first:** a model you pick for one run or for one chat, and the model an action has of its own, if it reads images.
- **An image you attach to a chat** goes to that chat's model.

The image then goes to that model's provider, and your [privacy settings](Privacy-and-Data) count for that one. **Chat model** in the same list takes you back.

## An image in a chat

In any chat while a book is on the screen, tap the **Attach** chip and then **Select from Page Image…**. Mark what you want as above: after a tap, choose what you mean and tap **Attach**. It goes with your next message, beside whatever else you attach. It works in the Chat/Action window and in a reply, so you can ask about a passage and add the figure it refers to, or attach a second figure to go with the first. What you have typed stays in the box.

The image goes with your typed messages and with the actions that take attachments ([Session controls](Contexts-and-Chat#session-controls-chips)). It can also go with a picture you have drawn: attach a page with a map or a portrait, type what you want and tap **Generate Image** ([Image Generation](Image-Generation#with-something-attached)).

## The image in a saved chat

A chat about a book that you open again later still has its image: the line that names it opens it, and a reply sends it along again. How that works depends on the book:

- **PDF, DjVu, comics and image files:** nothing is stored. The chat remembers the page and your frame, and the image is made again from the book's file, a whole page as well as a part of one.
- **EPUB and its relatives:** where the lines of a page stand depends on your screen and your font, so the page cannot be shown again as it was. A part of a page you framed and an image you tapped are kept as a small copy in the book's own folder (5 to 60 KB as a rule, a photograph more) and are deleted with the chat. A whole page is not kept, and neither is a part you translated or read as text: its words are in the answer.

One book keeps up to 6 MB of these copies; past that the oldest go. A backup holds them too ([Backups and Updates](Backups-and-Updates#where-koassistant-keeps-your-data)).

In a general or library chat, and for an image of another book than the chat's, images last until you close KOReader. When one is gone the chat still names it and the AI still has its own answers about it. KOAssistant tells you that the image itself does not go along, and you can attach it again.

## Models that read images

Nearly every chat model reads images: Claude, Gemini, the GPT models, Grok, Kimi, most of Mistral and Qwen. Reading an image and making one are two different things, so nothing in the settings of [Image Generation](Image-Generation) matters here.

When your model is known to read none (DeepSeek's V4 Pro, for example, or Z.AI's GLM text models), KOAssistant says so before anything is sent:

- **Choose a model for Select from Page Image…** lists the models that read images, your favorites and recent picks first. The one you pick is kept for everything you pick from a page from then on ([A model of its own](#a-model-of-its-own)).
- **Choose another model this time…** has the same list. The pick is for this image; in a chat it becomes the chat's model. For an image you attached to a chat there is only this one, called **Choose another model…**.
- **Send it anyway** sends it to your model all the same, for when a provider has changed a model and KOAssistant does not know it yet. That is remembered for this model; if the provider refuses the image, KOAssistant remembers that too and asks again next time.

For a model nothing is known about (a new one, or a custom provider's whose model list does not mention images) the image is sent, and you see the provider's error if it cannot read it.

A whole page counts for about as much as a few pages of text, a part of a page for less.

## What is sent

- **The image.** Everything in the frame is in it: words, drawings, and what is written or printed on the page. Your highlights, notes and the status bar are not. The first time you send one, a notice says so. When you picked words, other words that stand in the same frame are covered.
- **The lines around it,** when you picked a word, a passage or a formula: they are in the same image, with a box drawn around what you picked, so that the AI knows what it means there (and reads it more reliably). It is told that they are the text around your words, as with text you select, so its answer is about what you picked. The settings for the text around a selection decide how many lines, if any: the dictionary's [Surrounding Context](Dictionary-and-Translation#surrounding-context-of-a-word) for Dictionary and Quick Define, and [the one for your other questions](Contexts-and-Chat#surrounding-context) for the rest. While Surrounding Context is on, a word or a few words take their lines along whatever you run on them, Translate included, since a word alone can mean many things. A longer passage you translate goes without them, unless you turn on Translate's **Include Surrounding Context**. Spoiler protection limits the lines after it in the same way. A passage over two pages always goes without them.
- **The colors of the file,** also on a gray screen, so that the lines of a chart can be told apart.
- **The same image once more,** when you keep something whose words have to be read ([Keeping what you picked](#keeping-what-you-picked)). It goes to the model that answered, and for **Highlight**, **Copy** and **Generate Image** to the one your picks go to.
- **For a picture:** **Change picture…** sends the image and your words to the image model named in its box. **Generate Image** goes on with the words that were read, as with text you select; the text of a whole page is asked for once more when your setting is Ask, since it goes to the provider that draws too.
- **What goes with every request about a passage** goes here too: the book's title and author, your domain and behavior ([What Gets Sent](Privacy-and-Data#what-gets-sent)).

An image of a page counts as **Text around what you tap** in **Settings → Privacy & Data**: on Allow (the default) it goes without a question, on Ask you are asked, with the provider named, and under Never the tool says so and does not open. A book can have its own value. See [Privacy and Data](Privacy-and-Data).

## A whole scanned book

Reading a page or a table this way is quick. For a whole scanned book, give the file a text layer once, on a computer: the free tool [OCRmyPDF](https://ocrmypdf.readthedocs.io/) reads every page and puts the words, invisible, behind the image of the page. The book looks the same, and from then on you can select, look up and search in it in KOReader, and every action works, X-Ray and Recap included. A PDF whose text is damaged (its pages look fine, and no action finds readable text) is helped the same way, with the option `--force-ocr`, which reads every page from its image.

## Related

- [Contexts and Chat](Contexts-and-Chat): highlight actions, the Chat/Action window and its chips.
- [Privacy and Data](Privacy-and-Data): what is sent, what is asked first, and per-book values.
- [Troubleshooting](Troubleshooting): when no text is found in a PDF.
- [Providers and Models](Providers-and-Models): choosing and changing models.
- [Image Generation](Image-Generation): making a picture from a passage.
