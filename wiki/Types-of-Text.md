# Types of Text

The **Type** says what you are reading: a book, a paper, an article, a manual, a textbook, or a word of your own such as "Sermon". The AI is told that word, and three more things follow from it: what a new X-Ray holds, whether actions treat the text as research, and whether there is anything in it to spoil. As shipped it is **Automatic** for everything; pick one for a single text, for a [group](Book-Groups-and-Series), for a [folder](Book-Settings-and-Book-Hub#folder-settings), or for all of them.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/type-picker.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/type-picker.png" width="360" alt="The Type of one text: Article picked, two words of the reader's own in the list, and what the pick does under the title"></a><br>
<sub>KOAssistant 0.27.0</sub>

## What each Type does

| Type | The AI is told | A new X-Ray holds | Spoiler protection |
|---|---|---|---|
| **Automatic** | the title alone, or what the file says it is ([below](#what-automatic-goes-by)) | the AI decides between fiction and nonfiction | as you set it; off for a paper or an article it finds |
| **Book** | book | the AI decides | as you set it |
| **Fiction** | book | characters, places and the story | as you set it |
| **Nonfiction** | book | people, concepts and the argument | as you set it |
| **Academic book** | academic book | people, concepts and the argument | off |
| **Textbook** | textbook | people, concepts and the argument | off |
| **Paper** | paper | concepts, methods, findings and cited works ([The X-Ray for papers](#the-x-ray-for-papers)) | off |
| **Article** | article | people, concepts and the argument | off |
| **Manual** | manual | people, concepts and the argument | off |
| a word of your own | your word, as you typed it | the AI decides | as you set it |

**The word** stands in front of the title in every request that names the text (`Paper: "…"`). With [Book information](Privacy-and-Data) set to None nothing names the text, and the word stays out too. An action you write yourself can use it with `{type}` ([Template Variables](Template-Variables)).

**The X-Ray.** The Type counts when an X-Ray is built or rebuilt; one you have keeps the kind it was built as. When you pick a Type for the open book and its X-Ray is of another kind, you are offered a rebuild (**Rebuild…** or **Not now**). See [Using X-Ray](Using-X-Ray#type).

**Spoiler protection.** There is nothing to spoil in an academic book, a textbook, a paper, an article or a manual. With one of these picked, the text is not protected, whatever its own row says: the AI is told that it can answer about all of it, [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) may read the whole document, and X-Ray checkpoints are shown as soon as they are built. The row says so: "Spoiler protection: Follow global (On) (off: Type is Paper)". Your stored setting stays as it is, and the Spoiler button of a chat can still turn protection on for that chat. A paper or an article that Automatic [finds by itself](#what-automatic-goes-by) starts without protection too, but there your own **On** counts: set for the text, its group or its folder, it keeps protection on. See [Spoiler Protection](Spoiler-Protection).

**Research.** Actions treat a **Paper** as research, whether you picked it or Automatic found it, and a long text with a DOI too: see [Papers](#papers).

**In lists.** With [Emoji Menu Icons](Actions-and-Menus#emoji--icons) on, the chat history, the artifact browser and a group's hub show the Type before each name: 📖 a book, or a text nothing is known about; 🎓 an academic book; 🎒 a textbook; 🔬 a paper; 📰 an article; 🛠️ a manual; 📃 a word of your own.

## Setting it

- **For the open text:** a long press on the **Domain** button under the text box of a chat about it, or on the **Domain** tile in Quick Settings → **Type: … ▾**. If you change it often, give it a tile of its own: tap the gear of [a panel](Setup-Gestures-and-Panels#arranging-a-panel), then **Add a Tile… → Setting… → Type**. Or Book Settings → **Type**, or the **Type** row of its [Book Hub](Book-Settings-and-Book-Hub#the-book-hub). Or, when you are about to build an X-Ray, the **Type** button of that window. All of them open the same picker.
- **For a group:** Group Settings → **Type**. For books of one kind in a project, or a series.
- **For a folder:** Folder Settings → **Type**. The quick way for a folder of papers or manuals: it counts for what you add later too.
- **For everything:** **Settings → AI Answers → Type**.

The nearest one decides: the text's own, then its group's (when it follows the group), then its folder's, then the default. **Automatic** can be picked too: a text with Automatic of its own goes by its file, whatever its folder or the default says.

**Your own word.** **Custom…** in the picker takes what you type: a sermon, lecture notes, a comic, a court ruling. The AI is told that word as you typed it, in any language. It then stands in the list for other texts. Long-press it there to take it out; a text that has it keeps it.

Under its title the picker says in two or three sentences what the Type in effect does.

## What Automatic goes by

KOAssistant looks at what the file itself says. The first of these that applies decides:

| What the file has | Automatic takes it for | Spoiler protection |
|---|---|---|
| a **DOI** (the number a publisher gives a paper), in a short text | a **paper** | off |
| a DOI in a long text: 100 pages or more in a PDF, 150 in a text that flows, such as an EPUB | an **academic book** | as you set it |
| an **arXiv number**, in the file's name (`2201.11903v6.pdf`) or down the side of the first page, whatever the length | a **paper** | off |
| in a short text, a first page with the heading **Abstract**, or with the cover that JSTOR, SSRN, ResearchGate or HAL puts in front | a **paper** | off |
| a page **saved from the web** with KOReader: a Wikipedia page, an article from Wallabag (or from a plugin that names its files the same way), an item of the news downloader with its date in the name | an **article** | off |
| a **book's number** (an ISBN, or the number of a shop or a library: Amazon, Goodreads, Project Gutenberg and others), or a place in a **series** | a **book** | as you set it |
| none of these | nothing: the AI is told the title alone | as you set it |

The row then reads **Type: Automatic (Paper)**, and the picker says which sign it was.

A sign can mislead, so what you say yourself comes first: a Type picked for the text, its group, its folder or everything stands over whatever the file says, and protection you turned **On** for the text, its group or its folder stays on. A long text with a DOI keeps its protection in any case (a novel from a university press has a DOI too), and the X-Ray for papers always waits for your pick.

Everything is read on the device, and nothing is sent to find out what a text is. The name is enough for a file you have not opened yet. For the rest KOReader has to have opened it once.

### Finding the DOI

KOAssistant looks for the DOI the first time anything asks what the open text is: an action, a chat, its Book Settings.

1. **The kept result**, instant (checked first).
2. **The file's metadata**: the identifier, description and keyword fields (EPUB identifiers, PDF description or keywords).
3. **The file's name**, for an arXiv number.
4. **The first page** (the first three of a text that flows, whose first is often the cover): its text is read on the device, searched for a DOI, an arXiv number and the other signs of a paper, and discarded. This is the most reliable way for PDFs, since publishers print the DOI on page 1. The document has to be open. An EPUB saved from the web is left out, because a DOI in it is that of a work it writes about.

An arXiv number counts as the DOI that arXiv gives the paper: `10.48550/arXiv.2201.11903`.

What was found is kept with the text, so later actions (also from the file browser) have it at once. When the first page holds none, that is kept too: later runs look at the metadata and the name again (a DOI you add to the identifiers or the description is found) and never repeat the search of the page. From the file browser, without the document open, only the kept result, the metadata and the name are checked.

The search runs whatever Type is set, so prompts can always name the DOI: most built-in actions about a text put it on a "DOI:" line, which helps the AI identify the exact paper. Quiz and Suggest from Library do not. On highlights Explain in Context, Analyze in Context, Thematic Connection and AI Wiki do. An action of your own names it with `{doi_clause}` ([Template Variables](Template-Variables)).

**Privacy.** The DOI is a public number, like a web address. Only the DOI itself is kept and sent: no text leaves the device beyond what your privacy settings allow ([Privacy and Data](Privacy-and-Data)).

## Papers

A text whose Type is **Paper**, picked or found by Automatic, is treated as research, and so is a long text with a DOI under Automatic. The Domain button and the Quick Settings tile show a microscope 🔬 in place of 🏛️ then, or "(research)" beside the name when emoji icons are off.

| What changes | How |
|---|---|
| **A research note** | The AI is told that the text is an academic or research paper: it keeps to the text, and when web search is on it checks technical claims, places the paper in its field, and looks up cited works and the DOI. The note goes with every request about the text: actions, your own questions, chats about saved results. |
| **Prompts of their own** | **About** gives a research overview (the question, the contributions, the field, the methods, how it was received), **Find Similar** recommends related academic works, and **X-Ray (Simple)** becomes a research companion. One whose prompt [you wrote yourself](Actions-and-Menus#changing-a-built-ins-prompt) sends yours for a paper too. |
| **Web search** | Actions that otherwise never search follow your web search setting: Document Summary, Document Analysis, Key Arguments, Extract Key Insights, Analyze Notes, and on highlights Thematic Connection (**Web search** on [their page](Actions-and-Menus#an-actions-page) reads **Automatic**). So does the X-Ray for papers. Recap, Main Points, Discussion Questions, Quiz and, on highlights, Summarize and Simplify stay without it, and so does any action you set to **Never**. |

Recap, Key Arguments, Counterarguments, Discussion Questions, Quiz and Reading Guide have words for academic work in their own prompts, which they use for any paper, whatever its Type ([Reading Analysis Actions](Reading-Analysis-Actions)).

General and library chats are never treated as research. An action file of your own can decide for itself, with `research_mode = true` or `research_mode = false`: that comes before the Type ([Actions and Menus](Actions-and-Menus)).

## The X-Ray for papers

With the Type **Paper**, a new X-Ray has seven categories made for research: **Key Concepts**, **Foundations** (the thinking the paper builds on), **Methodology**, **Findings**, **Referenced Works**, **Technical Terms** and **Figures & Data**, then **Current Position** (an X-Ray up to your position) or **Conclusion** (one of the whole document). The prompt tells the AI to fit them to the field, since a physics paper divides differently from a sociology study, and to leave out Figures & Data when a paper has none worth listing.

It is never chosen by itself: only by a Type you picked for the text, its group, its folder or everything. Under Automatic a paper gets the nonfiction X-Ray.

Everything else works as in any X-Ray: the categories, the search, the mentions, AI Wiki, links between entries, sections. The picks for categories, depth and Current State do not apply to it: it always has its whole set.

When you update one, it stays what it is, and so does every other X-Ray: a nonfiction X-Ray stays nonfiction after you pick **Paper**, until you rebuild it. The same holds for an X-Ray (Simple).

## Tips

- **A folder of papers.** Set **Type: Paper** in its Folder Settings once: every paper in it, and every one you add, is told to the AI as one, gets the X-Ray for papers and is not held back by spoiler protection.
- **Good metadata.** Calibre or a reference manager (Zotero, Mendeley) can put the DOI into a document's identifier or description field, and Calibre puts a book's ISBN there. Both tell Automatic what the text is.
- **Give the AI the text.** The AI may not know a paper by its title, so answers from its own knowledge are limited. Allow the text for better ones ([Privacy and Data](Privacy-and-Data)).
- **More reasoning for dense texts.** For short, dense works (papers, academic chapters, technical documents under about 100 pages), more reasoning can improve an X-Ray or a Document Analysis: see [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).

A text, group or folder where Research Mode or a type for new X-Rays was set in an older version keeps that until you pick a Type there; the picker says so.

## Related

- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): the Type beside the other settings of a text, and what a folder can set.
- [Using X-Ray](Using-X-Ray): what the kinds of X-Ray hold, and sections for long texts.
- [Spoiler Protection](Spoiler-Protection): what protection does, and what else turns it off.
- [Prompts, Behaviors and Domains](Prompts-Behaviors-and-Domains): the domain, which says what the AI should know, beside what the text is.
- [Template Variables](Template-Variables): `{type}` and `{doi_clause}` for your own actions.
