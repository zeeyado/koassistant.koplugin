# Actions and Menus

Actions are the buttons that ask the AI something: Explain, Translate, X-Ray and the others, plus any you write yourself. This page covers the page every action has, changing and creating actions, the window a long press on any action's button opens, and where actions appear: the highlight menu, the dictionary window, the Chat/Action windows, the Quick Actions panel, the file browser and gestures.

## Managing actions

An action is a prompt template with settings of its own: it can have its own model, reasoning, web search, behavior and domain, whatever yours are. How its prompt joins the rest of the request is explained in [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains). When you start an action from a Chat/Action window, you can add your own input (a question, more context or a specific request), which is combined with the action's prompt: see [Adding extra instructions to an action](#adding-extra-instructions-to-an-action).

**Settings → Actions & Prompts** holds three rows:

- **Manage Actions**: the Action Manager, below.
- **Manage Behaviors** (select or create AI behavior styles) and **Manage Domains** (create and manage knowledge domains): see [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains).

Which behavior and which domain your requests use, and what your texts are (their Type), is picked under **Settings → AI Answers** ([Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains), [Types of Text](Types-of-Text)).

### The Action Manager

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/actionmanager.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/actionmanager.png" width="360" alt="Manage Actions, page 4: a ★ custom action, X-Ray with the pencil of an edited one, the data marks after each name"></a><br>
<sub>KOAssistant 0.26.0</sub>

**Settings → Actions & Prompts → Manage Actions** lists every action under what it works on: Selected text, A book, Library (several books), General chat, and Selected text or a book for an action of both. An action of another pair, such as Generate Image for a book and the general chat, stands under the first of the two. Under a one-line legend at the top, **+ Add Action** makes a new one ([Creating actions](#creating-actions)). It can have a tile of its own on a panel as well ([Arranging a panel](Setup-Gestures-and-Panels#arranging-a-panel)).

- **Tap** an action to turn it on or off (☑ / ☐). Turning off the built-in actions you don't use gives cleaner action menus.
- **Hold** an action for [its page](#an-actions-page): everything about it, and where you change it.

The names carry markers:

- **★** your own action, editable; **★ … (file)** an action from `custom_actions.lua` ([File-based actions](#file-based-actions))
- **✎** (a pencil) a built-in action you edited
- **[reading]** needs an open book, so the file browser doesn't offer it
- **[gesture]** is in KOReader's own list of what a gesture can do ([Gestures for actions](Setup-Gestures-and-Panels#gestures-for-actions))
- **Action indicators** (Settings → Menus & Buttons → Emoji & Icons → Emoji Action Indicators, on by default): marks after the name for what a tap on the action will use, with your settings as they are (📄 the book's text, 🔍 a search of the text, 🔖 highlights, 📝 notes, 🌐 web search, ⚡ the Quick preset and the rest). An action that asks you whether to send the text or search it shows both, 📄🔍; one that starts at once shows the one it takes. A kind of data set to Never is not marked. A mark crossed out says that the action needs this and cannot have it now: the book's text set to Never, or web search when your model has none. An action has the same marks here as in the menus. The legend is on [Privacy and Data](Privacy-and-Data#seeing-what-an-action-uses).

The lists that place actions in a menu (Highlight Menu Buttons and the others) mark their entries their own way: **✓** and a position number for the entries in that menu, **★** your own action, **◆** an action from `custom_actions.lua`, and **(dynamic)** for an entry that shows only when it applies (Look up in X-Ray when the book has an X-Ray, the file browser's Chat History and View Artifacts buttons for books that have some).

### An action's page

Hold an action in Manage Actions, or long-press its button and tap **Edit…**, for its page: the name of each setting at the left, its value at the right. A tap on a row changes it, and the change counts at once: a row that says **Yes** or **No** turns to the other, any other opens a list. Only what you type has a **Save**. The **×** leads back to where you opened the page.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/action_page.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/action_page.png" width="360" alt="The page of Explain, a built-in action: its settings in one list, gray where the action has no value of its own, a pencil before the one that was edited"></a>
<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/action_page_own.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/action_page_own.png" width="360" alt="The page of an action of the reader's own: the same list, with its name, what it works on and its prompt"></a><br>
<sub>KOAssistant 0.27.0</sub>

- **Not set** (gray): the action has no value of its own here, so yours counts, as it does everywhere else.
- **A black value is the action's own**, whatever your settings are.
- **The gray name of a page** (**X-Ray Settings**, **Image Settings**, **Translate Settings**, **Dictionary Settings**): this is set on that page, and a tap leads there.
- **✎ before a row** (a pencil): you edited this on a built-in action. In the list behind the row, "(default)" marks the value it came with, and the last line, **Reset to Default**, puts this one setting back (a second tap does it for a row that says Yes or No). What you did not edit follows when an update of KOAssistant improves the action.

| Row | What you decide there |
|---|---|
| **Turned on** | An action that is off is in no menu. |
| **Name**, **Description**, **Works on** | Your own actions only: what the button says, a line about it for yourself, and what the action is about: **Selected text**, **A book**, **Library (several books)** or **General chat**. |
| **Prompt** | What the AI is asked. A tap opens the text to change it; a built-in's default prompt stays a tap away, to read or to put back ([Changing a built-in's prompt](#changing-a-built-ins-prompt)). |
| **In menus** | Which menus have its button, with a tick for each one that can ([Where actions appear](#where-actions-appear)). |
| **Gesture** | For an action about a book and for a general one: the gestures that start it. A tap gives it one or takes one away, at once ([Gestures for actions](Setup-Gestures-and-Panels#gestures-for-actions)). |
| **Answer opens in** | For selected text: **Chat window**, **Dictionary window** (with the dictionary's buttons), **Small dictionary window**, or **Translate window** (the language and the original text one tap away). |
| **Uses Minimal Popup** | For selected text: with **Yes** the answer comes in the small popup at your selection first, and a tap on it there opens the window of the row above. It is the same choice as in Settings → Minimal Popup → Actions Using Minimal Popup ([Chat Windows](Chat-Windows#minimal-popup)). **Yes, but off in Settings** says that **Minimal Popup View** is off there, so no answer comes in it. |
| **Dictionary action** | For selected text: **Yes** for an action that is about one word. Your [Dictionary settings](Dictionary-and-Translation#dictionary-actions) then say how much of the text around the word goes along, what a note or a copy takes of the answer, and whether its answers are saved as chats. This row decides that, not the window its answer opens in. Quick Define, Dictionary and Deep Analysis come that way. |

**HOW IT ANSWERS**

| Row | What you can pick |
|---|---|
| **Model** | **Not set** (your model), a speed, one of your ♥ favorites, or **Another Model…**: every provider you have a key for, your own servers too. The speeds are the ones your provider has a model for, out of Ultrafast, Fast, Standard, Flagship and Frontier, each with the model it means now: **Fast (claude-haiku-5-5)**, for example. A speed goes along when you change your provider; a model you pinned to it in Settings → Model & Keys → Tier Models (Global) is used, and Settings → Model & Keys → Faster Models for Quick Actions turns all of them off ([Providers and Models](Providers-and-Models#model-speed-tiers)). |
| **Reasoning** | How long the model thinks before it answers: **Not set**, **Off**, **Low**, **Medium** or **High** for whichever provider answers, or **By provider…** for a value of its own for each ([Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search)). |
| **Web search** | **Not set** (your setting counts: this book's own, the window's Web button), **On** or **Off**. Off is off in every run. Some built-ins come with **Automatic** instead: off, except for a [paper](Types-of-Text#papers), or for an answer made without the book's text, where your setting counts. The list says which of the two it is for that action. |
| **Behavior** | **Not set** (yours), **None**, any [behavior](Prompts-Behaviors-and-Domains), or **Custom…**, typed in. |
| **Domain** | **Not set** (yours, or this book's own), **None**, or one domain. |
| **Takes Quick Answer** | Whether the ⚡ chip, **With Quick Answer** in a long press and Quick Answer On by Default reach this action. **No** for an action that saves a result (X-Ray, Summary and the like): a short answer would break what it saves. |

An action you once gave a temperature has a **Temperature** row as well: change it, take it away again (**Not set**), or, for a built-in, **Reset to Default**. X-Ray has **Longest answer**, the limit it sends.

**WHAT IT MAY USE BY ITSELF**

These rows are permissions. **Yes** means that the action may use this, if Settings → Privacy & Data allows it too, for all books or for one ([Privacy and Data](Privacy-and-Data#double-gating-for-custom-actions)). **No** means that it never does so by itself.

**What you add yourself is another matter.** What you put in with the **Attach** chip goes along although the rows say **No**: Summarize has **Book text: No**, and still gets the chapter you attach to it. For an action on selected text, so does the part of the book you pick with the **Ctx** chip or [send with every request](Contexts-and-Chat#send-with-every-request), unless the action takes the book's text itself or its **Surrounding Context** says **No**. Three kinds of action leave out all of it: one that saves its answer with the book, a dictionary action, and one whose answer opens in the translate window. A tap on the heading says which it is for this action.

| Row | What you decide there |
|---|---|
| **Title and author** | For selected text: whether the work is named. An action about a book names it by itself. |
| **Background note** | Your note about the book ([Background](Prompts-Behaviors-and-Domains#the-per-book-background)). Its domain has no say in this. |
| **Surrounding Context** | For selected text: the text around the passage. How much of it is your setting's to say ([Surrounding context](Contexts-and-Chat#surrounding-context)), and **None** there is none for every action: the row then says **Yes, but off in Settings**. **No** by default for an action that takes the book's text through the scope and source popup. Translate and the built-in dictionary actions have a setting of their own, which the row names and opens (**Translate Settings**, **Dictionary Settings**); a dictionary action of yours takes as much as the Dictionary settings say. |
| **Book text** | **No** (while a part of the text goes along [with every request](Contexts-and-Chat#send-with-every-request), the row says so: **No (goes along: Current chapter)**). **Yes**: a tap on the action sends it at once. **Ask every time**: a tap opens the [scope and source popup](Contexts-and-Chat#source-selection), where you say which part, and whether to send it, search it or take a saved summary. For selected text you can keep a pick there ([Always run like this](Contexts-and-Chat#always-run-like-this)); the row then says what a tap takes, and **Source** in its window changes it. |
| **Highlights**, **Notes**, **Notebook** | Your notes bring the highlights along. |
| **Library Scan**, **Reading statistics** | For actions about your library. |
| **Saved results** | Shows when the prompt names one: the book's saved summary, analysis or X-Ray. |

**A Yes needs a place in the prompt,** or nothing would be sent. So the page asks before it turns something on that the prompt does not name: **Add it** puts the place for it at the prompt's end, **Cancel** leaves all as it was. It works the other way round too: a placeholder you put into the prompt switches its row on, and a line says so. Where a **Yes** sends nothing, gray words say why: **Yes, but not in its prompt**, **Yes, but Never in Privacy & Data** or **Yes, but off in Settings**.

**☰** at the top left has **Duplicate**, **Reset All to Default…** (for a built-in, once you have edited it; it asks first) or **Delete…** (for your own), and Quick Settings.

An action from `custom_actions.lua` has the same page, but its settings are changed in the file: there you can turn it on or off and pick its menus, and a tap on anything else offers a copy you can change. KOAssistant's own buttons (Look up in X-Ray, Generate Image, the model button and the others) have a page too: what they do, and their menus.

### The footer and the menu button

- **Restore Defaults**, at the bottom, resets everything about actions ([Resetting actions and menus](#resetting-actions-and-menus)). **Import** and **Export** are not available yet.
- The **☰** button at the top left jumps to the other lists of what stands where (Highlight Menu Buttons, Dictionary Window Buttons, Selection Menu Buttons, Chat/Action Window Buttons, Toolbar Buttons, Window Buttons, Panels, File Browser Buttons) and holds the resets. Every one of those lists has the same ☰ menu, with the list you are in greyed out and **Reset to defaults** for that list (for a panel, in its **Arrange Tiles…**). Where the list is one of actions it also has **New Action…**: the action you make there stands on that list at once ([Creating actions](#creating-actions)).

### Actions in the Chat/Action window

The Chat/Action window has a list of its own, with its own order, for each thing it can be about: **A book**, **A book that is not open**, **Selected text**, **An X-Ray entry**, **Library (several books)** and **General chat**. Open Settings → Menus & Buttons → Chat/Action Window → Chat/Action Window Buttons, pick one of them, then tap an action to show or hide it and hold one to move it (the list of a general chat can't be reordered there). The same choice is in the ☰ menu of every action list, and the window's own gear → **Choose and Sort Actions…** opens the list it shows. The default lists are in [Contexts and Chat](Contexts-and-Chat#actions-in-the-chataction-window).

## A long press on an action

Long-press an action's button and a small window opens, the same one wherever the button stands: in the highlight menu, the dictionary window, a panel, a Chat/Action window, the file browser's long-press menu, the menu of [Select from Page Image](Select-from-Page-Image#what-you-can-do-with-it), or the menu a text selection gets inside a window. It changes nothing by itself: look, and tap **Close**.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/long_press_action.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/long_press_action.png" width="360" alt="A long press on Explain in the highlight menu: what it does in one sentence, the ways to run it once, then Move, Remove from Menu and Edit…"></a><br>
<sub>KOAssistant 0.27.0</sub>

From top to bottom it has:

- **The action's name and one sentence**, what it does. The whole description is on [its page](#an-actions-page). For an action a gesture starts, the gesture stands there too.
- **Does not use: …**, only when you have something on that this action does not use: your domain, Web Search, Quick Answer or, in a Chat/Action window, what you attached ([more](#what-an-action-takes-of-your-settings)).
- Under **Run once:**, the ways to run it another way this one time.
- Under a double line, what **changes it for good**.

It also opens on a grayed-out button (a library selection action before you add books, for example), without the buttons that run it.

**Run it once another way.** These buttons run the action this one time with a change, and change no setting:

- **With domain: …**, with your [domain](Prompts-Behaviors-and-Domains) by its name, for an action that leaves your domain out or has one of its own, while you have one: the answer is given from your domain.
- **With AI** or **With Google Translate**, for Translate alone: whichever is not your **Translate With** setting, for this one translation ([Dictionary and Translation](Dictionary-and-Translation#translate-with-google-instead-of-ai)).
- **With Quick Answer**, or **Without Quick Answer** where Quick is already on, for an action that takes it (among the built-ins: Explain, Quick Explain, ELI5, Elaborate and Explain in Context). See [Contexts and Chat](Contexts-and-Chat#quick-answer-and-its-preset).
- **Without book information**, or **With book information** where None is in effect (the book's own level, Settings → Privacy & Data → Book information, or the dialog's **Send book information** switch), for any action that names the book (a book action, or a highlight action that sends the book information or names the title; the artifact builders included; not Translate, Quick Define, Dictionary, Deep Analysis or Grammar, which never do): nothing that names the book goes with that one run, or the title and author do. Not offered for the actions that answer from what the AI knows about the book, which cannot run without the title, nor for X-Ray, which is built and updated by many requests where this choice is for one: set Book information for that book instead ([Privacy and Data](Privacy-and-Data#what-gets-sent)).
- Up to three model buttons: your favorite models first, then the models you picked lately through **More models…** (newest first), then your provider's fast model while a spot is free. A model whose provider has no API key, or the model a plain tap would use anyway, is left out.
- **Without reasoning**, when the action would reason, its model can turn reasoning off, and the action doesn't set reasoning itself.
- **With Web Search** or **Without Web Search**, when the model can search. An action that does not search by itself, one on **Never** included, can search this one time; one on **Always** has neither button, nor has Read as Text, nor a translation by Google.
- **More models…**: any model you have a key for. It opens on the models of the provider a tap would use, with **Other provider…** at the top and your favorites after it. A model you pick there joins your recent picks (the five latest are kept).
- **Open the X-Ray popup…**, for X-Ray alone, where a tap opens the X-Ray itself ([The X-Ray popup](Using-X-Ray#the-x-ray-popup)): the popup with its update, version and section rows. It stands just above the double line.
- **Scope and source…**, for an action on selected text that has [that popup](Contexts-and-Chat#source-selection) (Explain in Context, Analyze in Context, Thematic Connection, and any you gave it) while a tap on it runs with a source you [kept](Contexts-and-Chat#always-run-like-this): the popup, for this one run. It stands just above the double line.

Only the buttons that would change something appear. With emoji icons on, they carry the chips' icons (🏛️ domain, ⚡ Quick, 🤖 models, 🧠 reasoning, 🌐 web) and 🔒 for the book information. In a Chat/Action window they run on top of that window's chips.

The action's other settings still apply: one that turns reasoning off or always searches keeps that; only a model you pick overrides a model pinned on the action. Artifact actions (summaries, recaps, the quiz, AI Wiki) get the model buttons and the book information button only, X-Ray the model buttons alone (its form asks about the book information), and the pick carries through their View / Update / Redo popup (for X-Ray, the X-Ray popup) to the run that tap starts, section X-Rays and section summaries included (checkpoint builds and automatic updates keep your default model); on AI Wiki it writes a new entry, which replaces the saved one once it succeeds. Replies in the chat that opens stay on the picked model, a chat you resume later keeps it, and the next action you run uses your defaults again.

**Change it for good.** Under the double line:

- **Source: … ▾**, for the actions with the scope and source popup: what a tap takes of the text, for this book or for all books. **Ask every time**, the default, opens their popup; the others run at once ([Contexts and Chat](Contexts-and-Chat#always-run-like-this)).
- **The settings of what it runs**, for an action that has some: **X-Ray Settings…** for X-Ray ([its window](Using-X-Ray#the-x-ray-settings-window)), **Translate Settings…** for Translate, **Dictionary Settings…** for the dictionary actions, and likewise for the quiz, web search, pictures, notebooks and your library. Recap has its one setting there: **Recap Reminder**. Closing the settings comes back to this window.
- **Move** opens the list of that menu, on this button, with the arrows that move it. Closing the list brings the menu back in its new order. A panel has [its own way](Setup-Gestures-and-Panels#arranging-a-panel).
- **Remove from Menu** (**from Window**, **from Panel**) takes the button off the place it stands in, and nothing else: the action stays in your other menus. A button in a window that lists it only for now (**Show More Actions…**) has **Add to this window** instead.
- **Gesture…** gives the action a gesture or takes one away, at once, for an action about a book or a general one ([Gestures for actions](Setup-Gestures-and-Panels#gestures-for-actions)).
- **Edit…** opens [the action's page](#an-actions-page): its prompt, all its settings, and the other menus it can stand in. **Duplicate** and **Reset All to Default…** are there, behind **☰**. Closing the page comes back to where you were.

### What an action takes of your settings

The chips of a Chat/Action window (your domain, Web, Text, Quick, Ctx, Attach, Spoiler Protection) describe the message you type. An action takes a chip, or the setting behind it when you start the action somewhere else, only where its own definition leaves that open. On [its page](#an-actions-page) **Not set** leaves it to you, and a black value is the action's own. (A chip that reads **OFF\*** was turned off by Quick. Only an action that takes Quick goes by that; the others go by the chip's own value.)

- **Most actions on selected text** take your domain, the text around the selection, what you attached and Spoiler Protection. Explain takes Quick as well, and never searches the web.
- **Some do a thing whatever you set.** Fact Check always searches the web.
- **An action with a domain of its own** (the **Domain** row of its page) uses that one, whatever yours is.
- **An action that saves a result** (X-Ray, Summary and the like) never takes Quick.
- **Text Search is for a typed message.** The actions that can search the text themselves (Explain in Context, Analyze in Context, and an action on selected text whose page says **Ask every time**) ask you when they start, or take the source you kept for them, whatever the chip says.
- **Translate** sends the selected words and nothing else. A [dictionary action](Dictionary-and-Translation#dictionary-actions), Quick Define for one, sends the sentence around the word as **Settings → Dictionary → Surrounding Context** says, not as Ctx does.

When you have something on that the action does not use, its long press says so: "Does not use: Domain (History), Web Search". To have one of them this once, tap **With domain: History** or **With Web Search** there. To change it for good, open its page (**Edit…**): **Domain**, **Web search**, **Takes Quick Answer** and what it may use.

### The other buttons

- **Look up in X-Ray** and **Generate Image** have the same window without the ways to run them. Generate Image's choices are all in the popup its tap opens (a note or your own words, X-Ray entries, what you attached, the style and the rest: [Image Generation](Image-Generation)), as an action's with a scope popup are.
- **The model button** and **the Quick Answer button** have the window of their setting ([the model button](#the-model-button), [the Quick Answer button](#the-quick-answer-button)).
- **The buttons of the toolbar**, under the box where you type, have a window each with what you can set there: [Contexts and Chat](Contexts-and-Chat#session-controls-chips). A long press on **Send** offers the model buttons, **Without reasoning** and **More models…** for that message and the rest of the chat.
- **The tiles of a panel** that are no actions: [Setup, Gestures and Panels](Setup-Gestures-and-Panels#a-long-press-on-a-tile).

To make a model a favorite, long-press it in any model list; ♥ marks favorites ([Providers and Models](Providers-and-Models#favorite-models)).

## Tuning built-in actions

Don't like how a built-in action behaves? Change its settings or its prompt, or make a copy and leave the original as it is.

- **Its page** (hold it in Manage Actions, or long-press its button and tap **Edit…**) changes the action itself: its [prompt](#changing-a-built-ins-prompt), its model, reasoning, web search, behavior, domain, the window its answer opens in, what it may use. The action then has a pencil in Manage Actions, and so does each row you edited. **Reset to Default**, the last line in the list behind such a row, takes back that one setting; **☰ → Reset All to Default…** takes back all of them, a prompt you wrote included. Its menus stay as they are. What you did not edit keeps following new releases.
- **Duplicate** (☰ on its page) saves a copy at once as your own action, named "Explain Copy" for Explain (then "Explain Copy (2)" and so on), and opens the copy's page. The copy keeps the prompt and all the settings of the page, the [scope and source popup](Contexts-and-Chat#source-selection) included, and how the original handles spoilers and the language of its answer. Its places in the menus and saving the result as an artifact stay with the original: a copy answers in a chat. A copy that should start at once instead of asking: set **Book text** on its page to **Yes**. X-Ray and KOAssistant's own buttons have no Duplicate.

**Common tweaks:**

1. **Action too verbose?** Elaborate gives you walls of text, for example. On its page, tap **Prompt** and add "Keep the response under 150 words". To compare it with the original, do that in a copy (**☰ → Duplicate**).
2. **A different model for one action?** Quick Define lookups are slow with your main model, for example. On its page, set **Model** to **Fast**: the action keeps your provider and takes its fast model. Translate, Quick Define and Quick Explain come that way. For one model and no other, pick a favorite there or **Another Model…**. Different actions benefit from different models:
   - fast, cheap models for Dictionary, Quick Define and Translate (speed matters, the task is simple);
   - standard models for Explain, Summarize and ELI5 (balanced quality and cost);
   - reasoning models for Deep Analysis, Key Arguments and academic tasks (complex thinking). Deep Analysis turns reasoning off for itself; set its **Reasoning** to **Not set**, or to a level, to let the model reason.

   For example claude-haiku-5-5, gpt-6-luna or llama3.2:3b for lookups; claude-sonnet-5-6, gpt-6.1-terra or llama3.3 for general use; claude-opus-5-6, gpt-6.2-sol or deepseek-v4-pro for analysis.
3. **An action without the domain?** A translation action you created gives unexpected results because of your domain, for example: domain context can alter the style and register of a translation. Set its **Domain** to **None**. Translate, Dictionary, Quick Define, Deep Analysis and Grammar already skip the domain. The other way round works too: to give your domain to a built-in that leaves it out (Fact Check on a specialist text, for example), set its **Domain** to **Not set** ([the full list](Prompts-Behaviors-and-Domains)).
4. **Compare approaches.** Duplicate an action several times with different prompts, name the copies "Explain (brief)", "Explain (detailed)" and "Explain (ELI5)", and test which works best for your reading.

**Quick workflow:**

1. Hold an action in Manage Actions.
2. To keep the original beside yours, make a copy first (**☰ → Duplicate**).
3. Change the prompt, the settings or the model on the page.
4. Test it in the web inspector ([Advanced Configuration and Development](Advanced-Configuration-and-Development#the-request-inspector)).
5. Use it on your e-reader when satisfied.

### Changing a built-in's prompt

Tap **Prompt** on the action's page: its default prompt stands in the box. Change a sentence or write your own, and tap **Save**. The row then says **Edited**.

- **Insert...** puts a placeholder where the cursor stands ([Template Variables](Template-Variables)). Those the default prompt has and your text does not come first. A placeholder that needs something of the book or of yours switches that on under **WHAT IT MAY USE BY ITSELF**, and a line says so.
- **Default Prompt** shows the text the action comes with, and **Use Default Prompt** under it puts that back into the box (gray while it already stands there). Tap **Save**, and the row says **Default** again.
- **A long prompt** opens at its first line. The row under the buttons puts the keyboard away (its first button) so that more of the text shows, finds a word (**Find**) and jumps to the start or the end or a screen up or down (the arrows); a drag over the text scrolls it too. The boxes for a behavior's and a domain's text work the same way.
- **An update never touches your text.** When a new version of KOAssistant changes the default prompt, the row says **Edited (new default available)** until you have looked at it.
- **Your text is the whole prompt.** Some actions have a second text by default: About, Find Similar and X-Ray (Simple) for a [paper](Types-of-Text#papers), and Recap to bring a saved Recap up to date. With a prompt of yours, yours is used there too.
- **Your language still counts.** A built-in you tap still ends its request with a line that names your answer language ([Languages](Languages)), unless your text names a language itself ("Explain it in simple German").
- **So does spoiler protection.** Recap, Reading Guide and X-Ray (Simple) keep to your position in the book by their own words; with a text of yours they get the [reminder](Spoiler-Protection) other actions get.

Two prompts are special. The quiz asks its questions one by one, so its prompt has to keep `{quiz_instructions}`, which tells the AI how to write them down; Save says so when it is missing. X-Ray's is put together from your [X-Ray settings](Using-X-Ray) and can only be read.

**Reset All to Default…** and the resets [at the end of this page](#resetting-actions-and-menus) throw your text away for good. A copy made before keeps it.

## Creating actions

Tap **+ Add Action** at the top of Manage Actions. Or start from the menu it is for: **New Action…** is behind the **☰** of every list of actions (Highlight Menu Buttons, Dictionary Window Buttons, a Chat/Action window's list and the others, under **Settings → Menus & Buttons**).

1. **Its name and what it works on.** The name is what its button says. **Works on** decides where the action can appear and what it receives by itself: **Selected text** (the selection, with the book's title and author unless you take them away later), **A book** (the title and author), **Library (several books)** (the list of the selected books and their number) or **General chat** (nothing by itself).
2. **Its prompt**, on the whole screen. **Insert...** puts a placeholder where the cursor stands ([Template Variables](Template-Variables) lists them all). A placeholder that needs something of the book or of yours, such as `{highlights_section}`, switches that on under **WHAT IT MAY USE BY ITSELF**, and a line says so.
3. **Create** saves the action, turned on and marked ★, and opens [its page](#an-actions-page). It is in no menu yet: tick the ones you want under **In menus**. One you made with **New Action…** is in that menu already, and one made from the dictionary window's list is a [dictionary action](Dictionary-and-Translation#dictionary-actions) as well. Everything else on the page is ready to use as it is.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/own-action.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/own-action.gif" width="360" alt="KOAssistant's settings, Actions &amp; Prompts, Manage Actions, + Add Action, a name and a prompt typed, the new action's page and Highlight menu ticked under In menus; then a passage is selected, the new button tapped, and its answer arrives"></a><br>
<sub>An action made, put in the highlight menu and used. KOAssistant 0.27.0</sub>

**Changing it later:** hold it in Manage Actions, or long-press its button and tap **Edit…**. A change on the page writes that one setting and leaves the others as they were, ones no row shows included (a requirement set in a file, for instance). **Cancel** in the prompt's window asks first when you have changed the text.

## Tips for custom actions

Every placeholder you can use, with the privacy setting behind it, is listed in [Template Variables](Template-Variables).

- **Skip the domain for linguistic tasks.** Translation, grammar checking and dictionary lookups work better without domain context shaping the output. Set **Domain** to **None** for these, unless the text you translate would benefit from the context a domain adds.
- **For an answer in one language, whatever yours are, name it in the prompt**, in words or with `{translation_language}` or `{dictionary_language}`: a language the prompt asks for comes before your own. In `custom_actions.lua`, `skip_language_instruction` leaves yours out altogether.
- **Put task-specific instructions in the action prompt**, not in the behavior. Behavior applies globally; action prompts are specific. Use a standard behavior and a detailed action prompt for most custom actions.
- **Experiment with domains:** run the same action with and without a domain to see what works for you. Some actions benefit from domain context (analysis, explanation), others don't (translation, grammar).
- **Test before deploying:** the web inspector lets you try different combinations of settings and shows exactly what is sent to the AI, before you use an action on your e-reader ([Advanced Configuration and Development](Advanced-Configuration-and-Development#the-request-inspector)).
- **Reading mode and the file browser:** what the file browser hides is decided by an action's *flags*, not by its placeholders. An action hides there when it sets `use_book_text`, `use_page_text`, `use_reading_stats`, `source_selection` or `requires_open_book`, the things that need a live document. `{highlights}`, `{annotations}` and `{notebook}` map to flags that are read from the book's saved data on disk, so those actions stay available from the file browser on purpose; `{reading_progress}` has a fallback on disk too. In the app a prompt with `{book_text_section}`, `{full_document_section}` or `{document_context_section}` sets **Book text** to **Yes** when you save it; in `custom_actions.lua` a placeholder never switches the book's text on, so set `use_book_text` yourself. The Action Manager marks the actions that need an open book with `[reading]`. Highlight actions always need an open book (you can't highlight without one).
- **Document caches:** three caches are available as placeholders: `{summary_cache_section}`, `{xray_cache_section}` and `{analyze_cache_section}`. In the app a prompt that names one switches it on (**Saved results** on the action's page); in `custom_actions.lua` set the matching flag yourself, `use_summary_cache`, `use_xray_cache` or `use_analyze_cache`. A cache built from book text is read only while text extraction is allowed, and `use_book_text` is not required (setting it hides the action from the file browser). The **summary cache** is the main one for custom actions: a neutral, comprehensive representation of the document, made to be reused. The **X-Ray cache** is useful as supplementary context (a structured reference of characters and concepts). The **analyze cache** is more specialized: it is an opinionated analysis, so avoid using it as the input of another analysis (you'd be analyzing an analysis, a game of telephone where each layer loses nuance). Cache placeholders disappear when empty, so including them is always safe. Two patterns:
  - **Replace:** use `{summary_cache_section}` instead of the raw book text to save tokens on long books. Or choose at every run between the text, a search of it, the summary and AI knowledge: **Book text → Ask every time** on the action's page (in a file: `source_selection`, `use_book_text`, `smart_retrieval` and `use_summary_cache` on `true`), with `{document_context_section}` in the prompt, the one placeholder that takes whatever was picked.
  - **Supplement:** add a cache as bonus context beside other data, for example `{xray_cache_section}` in a custom action, so the AI has the character and concept reference when one exists. The placeholder vanishes when there is no cache, so there is no downside.

  The **Attach** chip in the Chat/Action window also attaches the open book's text or a part of it, a notebook, entries of the book's X-Ray, a saved artifact, a chat, a file, a note or a picture from the page to a chat on the fly, so you can pull one book's cached artifact into a chat about another (comparing an X-Ray across the volumes of a series, for example): see [Contexts and Chat](Contexts-and-Chat#session-controls-chips).
- **Surrounding context:** an action on selected text gets the text around the passage by itself, as much as your setting says, unless **Surrounding Context** on its page says **No**. Put `{surrounding_context_section}` into the prompt to say where in it that text stands. It is read from the page each time, at most 2000 characters. The mode (sentence, paragraph or a character count) comes from Settings → AI Answers → Surrounding Context, together with its direction and amount. A book can have its own mode (Book Settings), and the Ctx chip changes the mode, amount and direction for one chat. A [dictionary action](Dictionary-and-Translation#dictionary-actions) takes the sentence of the looked-up word instead, by Settings → Dictionary: where `{context_section}` stands in the prompt, else at the prompt's end.

## File-based actions

For more control, write actions in `custom_actions.lua`, in the plugin's folder (`koassistant.koplugin`, next to `custom_actions.lua.sample`). Updates keep the file ([Backups and Updates](Backups-and-Updates)).

```lua
return {
    {
        text = "Grammar Check",
        context = "highlight",
        behavior_override = "You are a grammar expert. Be precise and analytical.",
        prompt = "Check grammar: {highlighted_text}"
    },
    {
        text = "Discussion Questions",
        context = "book",
        prompt = "Generate 5 discussion questions for '{title}'{author_clause}."
    },
    {
        text = "Series Order",
        context = "library",
        prompt = "What's the reading order for these books?\n\n{books_list}"
    },
}
```

Every entry needs:

- `text`: the button label.
- `context`: `"highlight"`, `"book"`, `"library"` or `"general"`. `"both"` puts the action in the highlight and book contexts; `"highlight+general"`, `"book+general"` and `"both+general"` add the general context. Any other value, or no `context` at all, skips that action, with a line in the log (KOReader's crash.log); the other actions still load.
- `prompt`: the instruction, with placeholders ([Template Variables](Template-Variables)).

Good to know:

- In the app these actions show as ★ … (file). Their page shows their settings and changes none of them (it says so and offers a copy); **Duplicate** turns one into an action of your own that you can change.
- Give an entry a name of its own with `id = "news"` (letters, digits and underscores, starting with a letter) and it keeps its on/off state, its places in the menus and its gestures wherever it stands in the file, and a repeating action keeps finding its earlier results (`{previous_results_section}`) after you rename it. An entry without an `id` is known by its position in the file: add such entries at the end, because inserting or removing one shifts the on/off state and the menu placements of the entries after it. Adding an `id` to an entry you already use makes it a new action for the menus once: put it back where you had it. Two entries cannot share an `id`, and one that is a built-in action's id (a line left in a copied definition) is ignored: such an entry stays known by its position.
- If the file has an error, none of its actions load. The first time you use KOAssistant after a start, a notice names the error with its line; the file's actions stay out of the menus until it is fixed, and their places in the menus are kept.
- `enabled` is **ignored in file-based actions**. The loader overwrites it from the Action Manager's own enable/disable state on every load, so a value written here has no effect. Disable the action in Manage Actions instead.

**Optional fields.** Model and behavior:

- `behavior_variant`: a preset behavior by ID, such as `"standard"`, `"mini"`, `"full"`, `"gpt_style_standard"`, `"perplexity_style_full"`, `"reader_assistant"` or `"none"`. The IDs are the names of the behavior files ([Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains)).
- `behavior_override`: custom behavior text (overrides the variant).
- `provider`: force a specific provider (`"anthropic"`, `"openai"` and so on).
- `model`: force a specific model of that provider. It needs `provider` beside it: a `model` line alone does nothing.
- `model_tier`: a speed hint, `"fastest"` or a tier name such as `"fast"`. The action uses a faster model of the same provider; explicit provider and model pins win. Settings → Model & Keys → Faster Models for Quick Actions turns the whole mechanism off.
- `temperature`: override the global temperature (0.0 to 2.0).
- `api_params`: raw parameters merged into the request, such as `{ temperature = 0.7, max_tokens = 1500 }`; the only route to `max_tokens`.
- `reasoning_config`: per-provider reasoning settings ([below](#per-provider-reasoning)).
- `extended_thinking`: legacy, `"off"` to disable and `"on"` to enable reasoning; read when `reasoning_config` is not set.
- `thinking_budget`: legacy, the token budget when `extended_thinking = "on"` (1024 to 32000).

What the request includes:

- `domain`: force a specific domain by ID (overrides the per-book and global domain). The **Domain** row of an action's page sets it too.
- `research_mode`: `true` or `false` says whether this action treats the text as research, ahead of the text's Type and of a DOI ([Types of Text](Types-of-Text#papers)).
- `enable_web_search`: `true` forces web search on for this action, `false` off in every run; unset, a run follows the chat's Web chip, then the book's own setting, then the global one.
- `include_book_context`: send the book's title and author with a highlight action, as far as Settings → Privacy & Data → Book information allows (at None nothing names the book).
- `skip_language_instruction`: leave the language instruction out of the system message (default off; Translate and Dictionary set it, since the target language is in their prompt).
- `skip_domain`: leave the domain out of the system message (default off; Translate, the dictionary actions and the other built-ins listed on [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains) set it).
- `skip_background`: `true` leaves out the per-book Background note (your standing note about the book), `false` sends it. In an action that says nothing about it, `skip_domain` leaves the note out too.
- `skip_spoiler`: `true` leaves the action out of spoiler protection's reminder (an action's page has no row for it). The artifact, translation and dictionary actions do this, since their scope or their prompt handles spoilers ([Spoiler Protection](Spoiler-Protection)). The highlights and notes an action takes stop at the reader's page either way ([Your highlights and notes](Spoiler-Protection#your-highlights-and-notes)).

Data the action may use. The sensitive flags are double-gated: they need the global setting too, and a placeholder never switches them on ([Privacy and Data](Privacy-and-Data#double-gating-for-custom-actions)).

- `use_book_text`: allow text extraction for this action. It is a permission gate and also needs the book's text allowed (**Settings → Privacy & Data → Book text**, or your answer when it asks); the placeholders trigger the extraction: `{book_text_section}` extracts up to your position, `{full_document_section}` the whole document, `{document_context_section}` what is picked in the popup of `source_selection`.
- `use_highlights`: include the book's highlights (text only, no notes). Needs highlights or notes allowed.
- `use_annotations`: include annotations (highlights with your notes). Needs notes allowed.
- `use_notebook`: include the book's KOAssistant notebook. Needs the notebook allowed.
- `use_library`: include the library catalog (`{library_section}`). Needs Library Scan allowed plus a folder ticked for the run (triple-gated).
- `use_advanced_stats`: include reading engagement groups (`{deep_reads}`, `{stalled}`, `{recently_finished}`, `{briefly_started}` and their section forms) and per-book engagement labels in library output. Needs reading statistics allowed and this flag. Used by the library scan actions Next Read, Discover New, Analyze Library and Challenge My Taste.
- `use_summary_cache` / `use_xray_cache` / `use_analyze_cache`: let the matching document cache placeholder resolve (double-gated; see [Document caches](#tips-for-custom-actions) above). On an action's page: **Saved results**.
- `use_reading_progress`: include the reading position (`{reading_progress}`, `{progress_decimal}`, `{time_since_last_read}`). Needs Reading position on.
- `use_reading_stats`: chapter information (`{chapter_title}`, `{chapters_read}`, `{page_number}`). Needs Reading position on; inferred from those placeholders.
- `use_surrounding_context`: the text around a highlight (**Surrounding Context** on an action's page). It goes along when this is unset, as much as the Surrounding Context setting says, or the Dictionary settings for a dictionary action. `false` leaves it out; `true`, or the `{surrounding_context}` placeholder, takes it also beside `{document_context_section}` or `source_selection`, where it stays out otherwise. While the setting is on None, none goes along with any action.
- `use_page_text`: include the text of the visible page (`{page_text_section}`). A single page, so no text-extraction gate; inferred from the placeholder.

Blocking:

- `requires`: requirements that block the action when unmet: `{"book_text"}`, `{"highlights"}`, `{"library"}`. The message names the gate (per-action or global) that is the problem, with your `blocked_hint` when set ([Privacy and Data](Privacy-and-Data#when-an-action-is-blocked)).
- `blocked_hint`: the suggestion shown when the action is blocked, for example `"Or use X-Ray (Simple) for an overview based on AI knowledge."`.

Results and display:

- `description`: the text shown when the action is long-pressed in the managers and menus.
- `use_response_caching`: store the result as a per-action artifact, with the View / Update / Redo popup ([Artifacts and Caching](Artifacts-and-Caching)).
- `update_prompt`: the prompt used when an artifact is updated incrementally rather than regenerated.
- `cache_as_xray`, `cache_as_analyze`, `cache_as_summary`: save the result to the X-Ray, document analysis or document summary cache, for other actions to reference.
- `storage_key`: `"__SKIP__"` keeps this action's chats from being saved (the artifact actions use it).
- `compact_view` / `dictionary_view` / `translate_view` / `minimal_buttons`: the view of the response window.
- `dictionary_action`: `true` for an action that is about one word (**Dictionary action** on an action's page): the Dictionary settings say how much of the text around the word goes along, what a note or a copy takes of the answer, and whether its answers are saved as chats ([Dictionary actions](Dictionary-and-Translation#dictionary-actions)). An action with `compact_view` or `dictionary_view` counts as one unless it says `dictionary_action = false`.

Choices at run time:

- `source_selection`: show a scope and source popup (**Ask every time** on an action's page), so the reader picks what feeds `{document_context_section}` at run time: the text with `use_book_text`, a cached summary with `use_summary_cache`, AI knowledge, plus scope rows ("Up to current position (NN%)", "From section…", "Pick section range…"; highlight actions get them too). A highlight action's popup opens wherever the action is tapped (the highlight menu, the dictionary window, the Chat/Action window), until the reader keeps a pick for it (**Always run like this**, [Contexts and Chat](Contexts-and-Chat#always-run-like-this)). A row the action cannot use (the flag is missing, or the prompt has no place for it) is gray with the reason, and an action with nothing to pick runs at once. With spoiler protection on, the popup pre-selects "Up to current position" and asks before running a scope that reaches past your position ([Contexts and Chat](Contexts-and-Chat#source-selection)). **Run in background** stands beside **Run** there, except for an action shown as a dictionary entry ([Background tasks](Chat-Windows#background-tasks)).
- `smart_retrieval`: the AI looks up only the passages it needs instead of receiving the whole document. On a **highlight** action with `source_selection` it is the "Search the text" row in the source popup: grayed with the reason when [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) can't run there, pre-selected when it can. Where there is no such popup (a highlight action without `source_selection`, a book or a library action) there is no row: the flag makes a directly tapped action gather passages silently where the book's text is set to Allow, and its button shows 🔍 there. Explain in Context and Analyze in Context use it, and **Ask every time** on an action's page switches it on for an action on selected text.
- `accept_quick_answer`: opt the action into the Quick Answer posture (a short answer, reasoning, web search and Text Search off, plus whatever else the preset includes). Launched from the Chat/Action window it follows the Quick Answer chip; launched directly (highlight menu, dictionary window, gesture, Quick Actions) it follows your per-book or global Quick Answer default. Never applies to an action that saves a result, whatever the flag says. **Takes Quick Answer** on an action's page sets it for your own actions and for built-ins.

### Per-provider reasoning

`reasoning_config` is the top reasoning layer: it wins over what you set for all models and for one model ([Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search)).

```lua
reasoning_config = {
    anthropic = { effort = "high" },    -- low/medium/high (+ xhigh/max on Opus and Sonnet 5)
    openai = { effort = "medium" },     -- low/medium/high/xhigh
    gemini = { level = "high" },        -- minimal/low/medium/high (Gemini 3)
    deepseek = "off",                   -- binary providers: true (on) or "off"
}
-- reasoning_config = "off"                -- force off for all providers
-- reasoning_config = { default = "off" }  -- default for providers not listed above
-- reasoning_config = { default = { effort = "low" } }  -- one level for every provider: low, medium or high
```

Built-in actions such as Translate, Quick Define, Dictionary and Summarize use `reasoning_config = "off"`.

See `custom_actions.lua.sample` for more examples.

## Where actions appear

| Place | Actions it takes | Add or remove | Order |
|---|---|---|---|
| Highlight menu | Actions on selected text | **In menus → Highlight menu**, or a long-press in the menu | Settings → Menus & Buttons → Highlight Menu → Highlight Menu Buttons |
| KOReader's dictionary window | Actions on selected text | **In menus → Dictionary window**, or a long-press on a button there | Settings → Menus & Buttons → Dictionary Window → Dictionary Window Buttons |
| Selection menu (text selected inside a window) | Actions on selected text that need nothing typed | **In menus → Selection menu**, or a long-press in the menu to remove one | Settings → Text Selection → Text Selection in Windows → Selection Menu Buttons |
| Chat/Action window | For each thing it can be about, a list of its own | **In menus → Chat/Action**, **X-Ray Chat**, **Book Chat/Action** (also for a book that is not open), **Library Chat/Action** or **General Chat/Action**; a long-press in the dialog, or its gear → **Choose and Sort Actions…** | Settings → Menus & Buttons → Chat/Action Window → Chat/Action Window Buttons |
| Panels: Quick Settings, Quick Actions, [your own](Setup-Gestures-and-Panels#a-panel-of-your-own) | Book and general actions | **In menus** and the panel's name, the panel's gear → **Add a Tile…**, or a long-press on the panel to remove one | **Move** in a long-press on the panel, or its gear → **Arrange Tiles…** |
| File browser long-press menu | Book actions that need no open book | **In menus → File browser**, or a long-press in that menu | Settings → Menus & Buttons → File Browser → File Browser Buttons |
| Gestures | Book and general actions | **Gesture** on the action's page, **Gesture…** in a long-press on a panel, or Settings → Menus & Buttons → Gestures | |

- **In menus** is a row of the action's [page](#an-actions-page). It lists the menus that can have this action, and says "none while it is off" for an action that is turned off.
- An action whose prompt needs typed input (`{user_input}`) can't go in the highlight menu or the dictionary window.
- To make a new action for one of these lists, open the list and tap **☰ → New Action…** ([Creating actions](#creating-actions)).
- Changes to the highlight menu, the dictionary window and the file browser show the next time that menu opens. Action gestures are covered in [Setup, Gestures and Panels](Setup-Gestures-and-Panels#gestures-for-actions).

## The highlight menu's buttons

Add the highlight actions you use most to KOReader's highlight popup, for faster access.

**Default actions** (included on fresh installs):

1. **Switch model**: the [model button](#the-model-button), showing your model.
2. **Translate**: instant translation of the selected text.
3. **Explain**: an explanation of the passage.
4. **Quick Explain**: a two-or-three-sentence explanation, usually landing in the Minimal Popup.
5. **Summarize**: the passage condensed to its essential points.
6. **Quick Define**: a short definition of the selected word.
7. **Dictionary**: a fuller dictionary-style entry.
8. **Look up in X-Ray**: a local search of the book's X-Ray (only when the book has one; [Using X-Ray](Using-X-Ray)).
9. **Generate Image**: an illustration of the passage ([Image Generation](Image-Generation)).
10. **Chat/Action**: a window for a question of your own about the passage, or any other action ([Contexts and Chat](Contexts-and-Chat#highlight-mode)).

Propagation runs one way. A built-in that gains a default placement **is** injected into an existing install's menu at its default position on the next read, unless that install removed it before (removals are remembered). A built-in that *loses* its default placement stays where it is; only ids that no longer resolve at all are pruned.

**Other built-in actions you can add:** Simplify, ELI5, Elaborate, Connect, Connect (With Notes), Fact Check, AI Wiki, Grammar, Counterpoint, Explain in Context, Analyze in Context, Thematic Connection, Current Context, Deep Analysis.

**Adding more actions:**

1. Go to Manage Actions.
2. Hold any highlight action.
3. Tap **In menus** and tick **Highlight menu**.
4. The change takes effect the next time the highlight menu opens (no restart needed).

In the highlight menu, KOAssistant's buttons sit among KOReader's own. A button whose name KOReader has too ends with "(KOA)": "Translate (KOA)" beside KOReader's Translate, "Dictionary (KOA)" beside its Dictionary; the others read "Explain", "Quick Explain" and so on. Which buttons carry the mark is yours to say: **Settings → Menus & Buttons → Highlight Menu → (KOA) Mark** keeps it only on the ones whose name KOReader has too (the default), on every KOAssistant button, or on none. The dictionary window and the file browser have their own row, and the Setup Wizard's Button marks step sets all three at once: [Setup, Gestures and Panels](Setup-Gestures-and-Panels#setup-wizard). Long-press any of them for what it does, to run it once another way, to move it or take it off: [A long press on an action](#a-long-press-on-an-action).

**Managing the menu:**

- Settings → Menus & Buttons → Highlight Menu → Highlight Menu Buttons lists every highlight action; ✓ and a number mark the ones in the menu, in order (up to 32 shown).
- Tap an action to add it to the menu or remove it; hold one that is in the menu to move it up or down.
- Default actions can be removed (they won't come back on their own).
- Five entries are buttons rather than actions. Two are in the menu by default: **Switch model** ([below](#the-model-button)), the first, and **Chat/Action**, the last, which opens the [Chat/Action window](Contexts-and-Chat#the-chataction-window) on your selection. Three are there to add: **Quick Answer** turns short, fast answers on or off ([below](#the-quick-answer-button)), **Select from Page Image** shows the page with a frame around your selection, to send an image of it ([Select from Page Image](Select-from-Page-Image)), and **Add to Notebook** saves the selected text straight to this book's notebook ([Saving to a notebook](Conversations-Notebooks-and-Export#saving-to-a-notebook)).
- What you add goes to the end of the actions: before Chat/Action, as long as that is last.
- Freeform chat is always available through the **Send** button of the Chat/Action window.

Changes take effect the next time the highlight menu opens.

### The model button

The first KOAssistant button of the highlight menu shows your model: 🤖 and its name, or "Model: …" without emoji icons. It is on by default, as the **Switch model** entry of Settings → Menus & Buttons → Highlight Menu → Highlight Menu Buttons: tap it there to remove it, hold it to move it like any other entry (added back, it goes first).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model_button_list.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model_button_list.png" width="360" alt="The model button tapped: two ♥ favorite models and More models…"></a><br>
<sub>KOAssistant 0.26.0</sub>

- **Tap** the button for your [favorite models](Providers-and-Models#favorite-models) (♥) and your recent picks, then **More models…** (with neither yet, the full model picker opens at once). A pick changes your model, the button and the marks beside the actions update, and the menu and your selection stay open, so the next action you tap runs on it. Long-press a model in that list to add it to or remove it from your favorites.
- Actions with a model of their own keep it. To run one action once on another model, long-press the action instead.
- **Long-press** the button itself for the provider, the reasoning and your API keys, and for **Move** and **Remove from Menu**, which change its place.
- **Dictionary Window Buttons** has the same entry for the dictionary window (off there by default; to try another model on one lookup, long-press the action instead).
- Turning off **Show Actions** hides the button with the rest of KOAssistant's action buttons.

### The Quick Answer button

Tick **Quick Answer** in Settings → Menus & Buttons → Highlight Menu → Highlight Menu Buttons to have the [Quick Answer](Contexts-and-Chat#quick-answer-and-its-preset) switch in the highlight menu, right after the model button (hold it in the list to move it). The button reads "⚡ Quick Answer: On" or "⚡ Quick Answer: Off", without the ⚡ where emoji icons are off. It is the same switch as the Quick Answer tile in Quick Settings.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/quick_answer_button.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/quick_answer_button.png" width="360" alt="The highlight menu with the Quick Answer button turned on, after the model button: Explain and Quick Explain carry its ⚡ mark"></a><br>
<sub>KOAssistant 0.27.0</sub>

- **Tap** it to turn Quick Answer on or off. The menu and your selection stay open, so the next action you tap already goes by it, and the marks beside the actions update.
- **What it changes:** in the default menu, Explain and Quick Explain; also ELI5, Elaborate, Explain in Context and your own actions that take the Quick preset, once they are in the menu. The other actions run as usual. New chats start with their ⚡ Quick chip on or off, as the button says.
- **"(book)"** after the value means that this book has a value of its own: a tap turns that one over, and your other books stay as they are. With **"(group)"** or **"(folder)"** the value is its group's or its folder's: a tap then opens the window of a long press, where you can give this book its own.
- **Long-press** it to turn Quick Answer on or off for this book or for all books. **What It Turns Off…** there has what Quick changes; **Move** and **Remove from Menu** change the button's place.

> **Prefer a cleaner menu?** Turn off **Settings → Menus & Buttons → Highlight Menu → Show Actions**: of KOAssistant's buttons only **Chat/Action** is left (and **Add to Notebook**, if you added it). To take KOAssistant out of the highlight menu altogether, untick those two in Highlight Menu Buttons as well.

## Menus & Buttons

**Settings → Menus & Buttons** has a page for each place where KOAssistant puts buttons into KOReader's menus and into its own windows. Which *actions* appear in a place is set in its action list here, or on the action's own page (hold it in the Action Manager).

### Highlight Menu

- **Highlight Menu Buttons**: which buttons appear, and their order (up to 32 shown). Defaults, in order: Switch model, Translate, Explain, Quick Explain, Simplify, Quick Define, Dictionary, Summarize, Look up in X-Ray (only when the book has an X-Ray), Generate Image, and **Chat/Action**, which opens [its window](Contexts-and-Chat#the-chataction-window). Three more buttons are there to add: **Quick Answer**, the switch for short, fast answers ([The Quick Answer button](#the-quick-answer-button)), **Select from Page Image**, which shows the page with a frame around your selection, to send an image of a scanned page, a table, a formula or a figure ([Select from Page Image](Select-from-Page-Image)), and **Add to Notebook**, which saves the selected text straight to this book's notebook. See [Highlight menu actions](#the-highlight-menus-buttons).
- **Show Actions** (on): your actions (Explain, Translate and the rest of Highlight Menu Buttons), with the model button, Quick Answer and Select from Page Image. Turned off, only **Chat/Action** and **Add to Notebook** are left in the menu, as far as they are ticked in the list above. Takes effect the next time the menu opens.
- **(KOA) Mark** (Only names KOReader has too): which of KOAssistant's buttons end with "(KOA)", to tell them apart from KOReader's own. **Only names KOReader has too** marks only a button whose name one of KOReader's own buttons has as well, such as Translate and Dictionary; Explain and the rest read without the mark. **Every KOAssistant button** marks all of them. **Never** marks none.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/highlight_menu_manager.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/highlight_menu_manager.png" width="360" alt="Highlight Menu Buttons: what is in the highlight menu, ticked and numbered in order, Chat/Action last, and below it what can be added"></a><br>
<sub>KOAssistant 0.27.0</sub>

### Dictionary Window

KOReader's dictionary window, with the buttons KOAssistant adds to it.

- **Dictionary Window Buttons**: which actions appear and their order, custom ones, the model button and the **Chat** button included (Chat opens the Chat/Action window on the whole entry the window shows, and is the one button KOReader's Wikipedia window gets: [Chat Windows](Chat-Windows#chataction-on-selected-words)). The dictionary actions themselves are in [Dictionary and Translation](Dictionary-and-Translation).
- **Show KOAssistant Buttons** (on): KOAssistant's buttons in KOReader's dictionary window.
- **Show +Note** (on): the **+Note** button, which keeps the dictionary's own definition as a note on the word you looked up in a book ([Dictionary and Translation](Dictionary-and-Translation#keeping-a-definition-from-koreaders-dictionary)).
- **(KOA) Mark** (Only names KOReader has too): the same choice for KOReader's dictionary and Wikipedia windows; takes effect on the next lookup. Under **Only names KOReader has too** the **Chat** button keeps its mark as well, since it stands among KOReader's own buttons.

### Chat/Action Window

The window you type in, in every context.

- **Chat/Action Window Buttons**: pick what the window is about (a book, a book that is not open, selected text, an X-Ray entry, your library, a general chat), then show, hide and move its action buttons ([Actions in the Chat/Action window](#actions-in-the-chataction-window)).
- **Toolbar Buttons**: the row right under the text field: which chips it shows, and the order of its buttons, **Send** included. The same list is in the Chat/Action window's gear menu and the Reply box's (**Toolbar Buttons…**): see [Contexts and Chat](Contexts-and-Chat#your-own-toolbar).
- **Show View Artifacts button** (on): the **View Artifacts** button in the Chat/Action window of a book or of selected text, for books that have artifacts.
- **Show Group button** (on): the **Group** button, for books in a group.

### File Browser

The long-press menu of a book or a folder in the file browser. A change shows the next time the menu opens.

- **File Browser Buttons**: the menu's buttons in one list, in the order they have there; tap one to show or hide it. KOAssistant's own come first, all of them on by default: **Chat/Action**, **Notebook**, **Chat History** and **View Artifacts** (each for books that have some), **Book Hub** ([Book Settings and Book Hub](Book-Settings-and-Book-Hub)), **Book Settings** and **Buttons for folders**. Below them stand the actions: the ones with a tick are in the menu (About is the only one by default); hold one of those to move it.
- **Show KOAssistant Buttons** (on): all of these buttons, in one switch.
- **Show buttons for folders** (on): a long press on a folder offers **Folder Settings**, for every book in it ([Folder Settings](Book-Settings-and-Book-Hub#folder-settings)), and **New group from folder…**, or **Group Hub** when a group keeps in sync with that folder ([Book Groups and Series](Book-Groups-and-Series#keeping-a-group-in-sync)).
- **Notebook button only for books with notebooks** (on): turn it off to start a notebook from the file browser.
- **(KOA) Mark** (Only names KOReader has too): the same choice for this menu. Under it, the buttons whose name alone reads like one of KOReader's own keep the mark as well: **About**, **Book Hub** and **Book Settings** on a book, **Folder Settings** and **New group from folder…** (or **Group Hub**) on a folder.

### Panels

**All Panels…** opens the page with Quick Settings, Quick Actions and the panels you made: tap one to open it, hold it to add tiles, to sort or align them or to give it a gesture. **New Panel…** makes another one. Settings, actions and functions can stand on any of them: [Arranging a panel](Setup-Gestures-and-Panels#arranging-a-panel), [A panel of your own](Setup-Gestures-and-Panels#a-panel-of-your-own).

### Window Buttons

- **Chat Window Buttons**: which buttons stand on the row under an answer in the chat window, and in which order. A list like the action lists: tap a button to tick it, hold a ticked one to move it, and the ☰ icon leads to the other lists and holds **Reset to defaults**. What is not ticked is a row of the window's **More…** menu, except the Markdown switch and **Hide Highlighted Text**, which are in its gear menu. The list is in the gear menu too. See [Chat Windows](Chat-Windows#your-own-row).
- **Artifact Window Buttons**: the same for artifact windows: summaries, recaps, pinned answers, AI Wiki entries, an X-Ray's Full View, notebooks. One list for all of them; a button shows where the artifact has it. See [Artifacts and Caching](Artifacts-and-Caching#the-artifact-window).
- **Translate Window Buttons**: the same for the window a translation opens in. See [Dictionary and Translation](Dictionary-and-Translation#the-translate-window).
- **Image Window Buttons**: the same for a generated image on the whole screen. See [Image Generation](Image-Generation#the-gallery).
- **Minimal Popup Buttons**: the same for the row of buttons under KOReader's own dictionary in the Minimal Popup. That row is off until you turn it on, at the foot of this list or with **Settings → Dictionary → KOReader's Dictionary → Buttons in the Popup**. See [Dictionary and Translation](Dictionary-and-Translation#a-row-of-buttons).
- **Button Rows** (One): one row with every other button under More…, or two rows, in the chat window, in artifact windows and in the translate window. A generated image and the Minimal Popup always have one row.
- **Button Icons** (on): icons in place of words on the buttons of all these windows, the Minimal Popup's row included. The window an answer arrives in has words either way. They are KOReader's own icons, so nothing has to be installed.

### Emoji & Icons

**Settings → Menus & Buttons → Emoji & Icons** has four switches. The three for emojis are on; turn them off here, or with **No emojis** in the [Setup Wizard](Setup-Gestures-and-Panels#setup-wizard). Nothing has to be installed for them: KOReader has no emoji font, so KOAssistant lends it its own while it runs, straight from the plugin's folder. An emoji font you have checked under KOReader's **Additional UI fallback fonts** goes before it. If you see empty boxes: [Troubleshooting](Troubleshooting#emojis-show-as-empty-boxes).

- **Emoji Menu Icons**: emoji in the plugin's menus and buttons. The settings menu (🤖 Model & Keys, 💬 Answer Windows, 📖 Reading & Library, 🔒 Privacy & Data and the others); chat history (💬 general, 📚 library, 🏷️ on tags); the names of texts there, in the artifact browser and in a group's hub, by what each text [is](Types-of-Text#what-each-type-does) (📖 a book, 🔬 a paper, 📰 an article and so on); the notebook browser (📓); the X-Ray browser's categories (👥 Characters, 🌍 Locations, 💭 Themes, 📖 Lexicon, 📅 Timeline, 📍 Current State or Current Position, 🏁 Conclusion and more), which is where the icons help most; the chat window where its buttons have words (🏷️ Tag, 📌 / ⭐ Pin / Star) and the Reply box chips (🌐 Web, 🔍 Text, ⚡ Quick, 📎 Attach); and the streaming window (🔍 Searching the web, 🔗 Found). Translate, the two bypasses, Continue Last Chat and the buttons that swap Quick Settings for Quick Actions and back, for which no emoji fits, have one of KOReader's own icons in the same place.
- **Emoji Panel Icons**: icons on the tiles of the panels (🤖 Model, 🎭 Behavior, 🌍 Language and so on). A setting you added has the icon of its page in Settings, one of [KOReader's own functions](Setup-Gestures-and-Panels#koreaders-own-functions-on-a-panel) a small tablet; an action has none there.
- **Emoji Action Indicators**: marks after action names showing what a tap on the action will use (📄 the book's text, 🔍 a search of the text, 🌐 web search and the rest), crossed out where the action needs something it cannot have now; the legend is on [Privacy and Data](Privacy-and-Data#seeing-what-an-action-uses). It does not depend on Emoji Menu Icons: have either or both.
- **Button Icons**: the switch of the window buttons, above.

### Gestures

To give an action a gesture, tap **Gesture** on [its page](#an-actions-page); a tile of a panel, hold it and tap **Gesture…**; the panel itself, tap its gear and **Gesture…**. **Settings → Menus & Buttons → Gestures…** has them all: it lists everything of KOAssistant's that can have one, with the gestures it has now, and offers any KOReader gesture, showing what holds a gesture that is already in use. More in [Setup, Gestures and Panels](Setup-Gestures-and-Panels#gestures).

An action you ticked for **KOReader's gesture list** (**In menus** on its page) stands in that list, from which KOReader's gestures, profiles and QuickMenus pick, as long as **Settings → Advanced → Show Actions in KOReader's Gesture List** is on (it is by default). An action that has a gesture is there either way, and so are the panels, the chats and pages, and the two bypasses.

**Restarts:** ticking **KOReader's gesture list** for an action and **Settings → Advanced → Show Actions in KOReader's Gesture List** need a KOReader restart, since that list is filled when KOReader starts. Giving something a gesture (**Gesture** on an action's page, **Gesture…**, or **Settings → Menus & Buttons → Gestures**) does not, while KOReader's gesture plugin is loaded. File browser, highlight menu and dictionary window changes take effect the next time the menu opens.

## Text selection in windows

What you can do with text you select inside a window, and the menu that opens for it, are described on [Chat Windows](Chat-Windows#selecting-text-in-a-window). **Settings → Text Selection → Text Selection in Windows** has its three settings:

- **Selection Menu Buttons**: which actions that menu offers as rows, and in which order, in KOAssistant's windows and, with **Selection Menu in KOReader's Windows** on, in KOReader's. It is a list like the Highlight Menu's: tap an action to tick it, hold a ticked one to move it, and the ☰ icon leads to the other lists and holds **Reset to defaults**. Until you add or remove an action, the list follows the Minimal Popup's own actions with Translate first (Translate, Quick Define, Quick Explain and Simplify by default); its first row, **Follow the Minimal Popup's actions**, shows that and takes you back there. The second row, **Follow the highlight menu's actions**, makes the menu offer what your highlight menu holds instead, in the highlight menu's order. Left out are Switch model and the other buttons that are no actions, Generate Image and an action that needs something typed; Look up in X-Ray keeps the row of its own that this menu has. A change in the highlight menu then shows here at once. Moving a row keeps it following: the order is yours, and what is in the menu is still the followed list. With neither row ticked the list is your own, and Translate is a row like the others: move it or take it off. Going back to a followed list drops your own selection and order for this menu, so it asks first. A long press on a row of the selection menu itself opens [the action's window](#a-long-press-on-an-action), with **Move** and **Remove from Menu**. **Chat/Action** is a row of the list too, last until you move it: it is no action but opens the Chat/Action window on the selected words ([Chat Windows](Chat-Windows#chataction-on-selected-words)). Its tick is a switch of its own, on by default, so turning it off or on never changes whether the list follows the Minimal Popup's.
- **Surrounding Context**: how much of a window's own text goes along with a chat or an action about words selected in it: **Whole text when short, else the paragraph** (the default; short is up to 8,000 characters, and up to 2,000 for a footnote, which is the book's own text), **Whole text** (whatever its length), **Paragraph**, **Sentence** or **Nothing**. It is the window's counterpart of [the text around a selection](Contexts-and-Chat#surrounding-context) in the book: an action takes it where it would take the text around a selection in the book (Translate takes none unless its own **Include Surrounding Context** is on; the dictionary actions take the words' sentence as your Dictionary settings say). The Ctx chip of the Chat/Action window changes it for one chat, and a long-press on that chip changes this setting. See [Chat Windows](Chat-Windows#what-an-action-is-given-in-a-window).
- **Selection Menu in KOReader's Windows** (off; the Setup Wizard's Selection menu topic recommends it, and an update asks once): dictionary lookup and KOAssistant's selection menu for text you select in KOReader's own windows: its dictionary window, its text viewers and its footnote popups (a book's footnotes, and popups other plugins show the same way). A change applies to the next window you open. A single word goes to the dictionary; a long-press on a word, or a selection of several words, opens the menu with Copy, Dictionary, Translate and your quick actions. Text in those windows is then also selected as in KOAssistant's own: in a line that mixes Arabic and English the word under your finger is the one taken. See [Chat Windows](Chat-Windows#selecting-text-in-a-window).

## The first rows of the KOAssistant menu

The KOAssistant menu (Tools → KOAssistant) starts with rows that open something:

- **Quick Settings**: opens the Quick Settings panel, as its gesture does (the menu closes).
- **Quick Actions** (with a book open): opens the Quick Actions panel, as its gesture does. Both panels: [Setup, Gestures and Panels](Setup-Gestures-and-Panels#quick-panels).
- **Book Chat/Action** (with a book open): a conversation about the current book, or a book action ([Contexts and Chat](Contexts-and-Chat#bookdocument-mode)).
- **Book Hub** (with a book open): the current book's hub, with its artifacts, chats, notebook, group and settings in one view ([Book Settings and Book Hub](Book-Settings-and-Book-Hub)).
- **General Chat/Action**: a context-free conversation, or a general action ([Contexts and Chat](Contexts-and-Chat#general-chat)).
- **Library Chat/Action**: the library dialog with scan-based and selection-based actions. The scan-based ones (Next Read, Discover New, Analyze Library, Challenge My Taste) need Library Scan not set to Never and a folder ticked under the dialog's **Library Scan ▾** (your library folders start ticked); on Ask a run asks first, naming the folders; the selection-based ones (Compare, Recommend and the others) need books you add under **Items ▾** ([Contexts and Chat](Contexts-and-Chat#library-mode)).
- **Chat History**: your saved conversations ([Conversations, Notebooks and Export](Conversations-Notebooks-and-Export)).
- **Browse Notebooks**: the Notebook Manager, with every notebook.
- **Browse Artifacts**: the Artifact Browser, with every cached artifact ([Artifacts and Caching](Artifacts-and-Caching)).
- **Groups**: the Groups list, one row per group ([Book Groups and Series](Book-Groups-and-Series)).
- **Search Settings**: find a setting by a word of its name; the results say where each row is and can take you there ([Troubleshooting](Troubleshooting#i-cannot-find-a-setting)).

## Adding extra instructions to an action

An action started from a gesture, a panel or the highlight menu runs at once with its own prompt. To add context, or to focus the AI on one aspect:

1. Skip the direct button (the gesture or the highlight menu's action button).
2. Open the Chat/Action window instead: in the highlight menu, tap **Chat/Action**; for a book, Book Chat/Action.
3. Type your extra instructions in the text field (for example "esp. focus on X aspect").
4. Tap the action.

Your typed text is combined with the action's prompt template; a prompt can also place it exactly where it wants with `{user_input}` ([Template Variables](Template-Variables)). To run an action once with another model or without reasoning instead, long-press it ([A long press on an action](#a-long-press-on-an-action)).

## Resetting actions and menus

- **Restore Defaults** (the footer of Manage Actions) deletes the actions you created in the app, reverts every change to built-in actions (prompts you wrote for them included), turns all actions back on, and resets every action list and the tiles of both panels. Actions in `custom_actions.lua` stay, since they live in the file.
- The **☰** menu of Manage Actions resets one part at a time:
  - **Reset custom actions** deletes the actions you created; built-in actions and their edits stay.
  - **Reset action edits** reverts your changes to built-in actions, prompts included, and turns disabled actions back on; your own actions stay.
  - **Reset action menus…** offers Reset Highlight Menu Buttons, Reset Dictionary Window Buttons, Reset Selection Menu Buttons, Reset File Browser Buttons, Reset Quick Settings, Reset Quick Actions, Reset Chat/Action Window Buttons (for all that the window can be about, but not for a general chat) and Reset All Menus. Your actions stay.
- Every action list's ☰ menu has **Reset to defaults** for that list alone.
- **Settings → Backup, Sync & Reset → Reset Settings... → Quick: Actions only** resets the same as Restore Defaults and keeps everything else: your settings, API keys, custom behaviors and domains, custom providers and models, gesture registrations and chat history ([Backups and Updates](Backups-and-Updates)).

## Related

- [Contexts and Chat](Contexts-and-Chat): the Chat/Action window, its chips, and the actions each context offers.
- [Template Variables](Template-Variables): every placeholder an action prompt can use.
- [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains): how an action's prompt joins the request, and the behaviors and domains it can use.
- [Privacy and Data](Privacy-and-Data): the settings behind **WHAT IT MAY USE BY ITSELF**.
- [Setup, Gestures and Panels](Setup-Gestures-and-Panels): the Quick Actions and Quick Settings panels, gestures and bypass modes.
- [Providers and Models](Providers-and-Models): favorites, tiers and the models an action can pin.
