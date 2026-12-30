# Reasoning, Web Search and Text Search

Three ways to make an answer better grounded or better thought through: reasoning (the model thinks before it answers), web search (the model looks things up on the web), and Text Search (the model looks things up in the text you are reading). All three have a page under **Settings → AI Answers**, most have a per-book override, and the Chat/Action window's chips switch web search and Text Search for one chat. What the chat window shows afterwards, the Show Sources and Show Reasoning viewers, is on [Chat Windows](Chat-Windows).

## Reasoning

For complex questions, many models can think through the problem before responding. Reasoning raises latency and token use but can improve results a lot for complex tasks such as deep analysis and nuanced questions.

Reasoning is controlled per model, not by one global switch. Every model has its own nature (some always reason, some cannot, some are off by default, some on) and KOAssistant respects it. Two controls steer it:

1. **All models** (**Settings → AI Answers → Reasoning → All Models**, or the Reasoning tile in Quick Settings): one choice, which every model follows as far as it can.

   | Choice | What a model does |
   |---|---|
   | **Default** | What it does by itself: nothing is asked of it. This is how KOAssistant comes. |
   | **Off where possible** | No reasoning where it can be turned off, otherwise the model's lowest level. |
   | **Low** | Little reasoning. It starts none: a model that reasons only when it is asked to stays as it is. |
   | **Medium**, **High** | That much reasoning, also from a model that reasons only when it is asked to. |
   | **Max** | The most the model has. |

   A model that lacks the level you picked takes the next one below it. One that only knows on and off is turned on by Medium, High and Max. Whatever you pick, nothing claims that a model is off when it is not: the tile and the lists show what each model really does.
2. **One model** (**Settings → AI Answers → Reasoning → By Model**): pick a provider, then a model, then set it: **Follow global** (what All Models says), **Model API default** (the model's own behaviour whatever All Models says), **Off** where supported, or **On** or a level (effort or budget), depending on the model. Only configurable models are listed, and each row shows your setting and what it resolves to ("Follow global → High").

The Reasoning tile in Quick Settings shows the effective state for the current model ("Default", "Off", "High") and opens a window with two tabs: **For this model** (its own controls, with an "Other models…" browser) and **Global** (the choice for all models). It opens on the one that counts now: For this model once you picked something for that model, else Global. A long press on the tile has the same window behind its first row, and **Other Models…** under it.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/reasoning_popup.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/reasoning_popup.png" width="300" alt="The Reasoning window on the model's own tab: the levels this model takes"></a> <a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/reasoning-per-model.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/reasoning-per-model.png" width="300" alt="By Model: Anthropic's models, each following what all models have"></a><br>
<sub>KOAssistant 0.26.0</sub>

**Quick Answer.** The Chat/Action window's Quick chip applies the Quick Answer preset, which turns reasoning off for that chat by default (its **Turn Reasoning Off** under **Settings → AI Answers → Quick Answer**); what you set for all models and for one model is untouched ([Contexts and Chat](Contexts-and-Chat)).

**Precedence**, highest first: a per-action setting; a choice for this chat or run (**Without reasoning** from a long press on Send or on an action, or the Quick Answer preset's reasoning-off while Quick is on); the choice for that model; the choice for all models; the model's own default. Any action can have a level of its own (Manage Actions → hold the action → **Reasoning**: Off, Low, Medium or High for whichever provider answers, or **By provider…**), and several built-ins (Translate, Quick Define, Dictionary, Summarize, X-Ray) force it off because the task gains nothing from it ([Actions and Menus](Actions-and-Menus)). A level a model does not have (an action set to Extra High running on a model that stops at High) is sent as the nearest level below it, or as the model's lowest when none is below. A model that refuses the reasoning setting it was sent (an Off it cannot take, a level it lacks) is sent the request again once without it, and KOAssistant remembers that for the model ([Providers and Models](Providers-and-Models#when-a-provider-refuses-a-setting)).

### What each model can do

| Model family | Nature | Control |
|---|---|---|
| Claude Sonnet 5.5 | adaptive, on by default (thinks on harder questions) | Off (Anthropic's lowest setting) / effort low to max, xhigh included |
| Claude Sonnet 5, Opus 5, Haiku 5.5 | adaptive, on by default | Off / effort low to max, xhigh included |
| Claude Opus 5.6, Sonnet 5.6, Opus 5.5 | adaptive, on by default | effort low to max, xhigh included; cannot be fully disabled (Off gives the lowest effort) |
| Claude Fable 5.1 | adaptive, off by default (thinks when asked) | Off / effort low to max, xhigh included |
| Claude Fable 5.2, Fable 5 | adaptive, always on | effort low to max, xhigh included; cannot be fully disabled |
| Claude Opus 4.8 / 4.7 | adaptive, off by default | Off / effort low to max, xhigh included |
| Claude Opus 4.6, Sonnet 4.6 | adaptive, off by default | Off / effort low, medium, high and max (no xhigh) |
| A Claude model on Anthropic newer than KOAssistant's list (one you [added yourself](Providers-and-Models#custom-models)) | as Anthropic's own model list describes it; where that says nothing, treated as the newest kind of Claude: adaptive, on by default | the levels Anthropic lists for it, and Off only where Anthropic says its thinking can be turned off; otherwise effort low to max, xhigh included, and no Off (an action's Off, the Quick Answer preset's and **Off where possible** give its lowest effort) |
| A model on OpenRouter, OpenCode Zen or OpenCode Go that is not on KOAssistant's list (one you [added yourself](Providers-and-Models#custom-models)) | as the provider's own model list describes it | the levels the provider lists for it; Off only where the provider says its reasoning can be turned off (otherwise Off gives its lowest effort) |
| A model on a server of your own, or on a provider marked `*` | [as its model list describes it](Providers-and-Models#custom-models); where that says nothing, no control | the levels listed for it; Off unless the list or a refusal says it cannot stop (then Off gives its lowest effort) |
| Gemini 4 (Carbon, Neon, Hydrogen), Gemini 3 (3.8 / 3.6 flash, 3.1 pro) | thinks by default | effort low to high (Neon and Hydrogen also xhigh, 3.6 flash also minimal); cannot be fully disabled |
| Gemini 3 flash-lite (3.5, 3.1) | off by default | Off / effort minimal to high |
| OpenAI GPT-6 sol / luna | reasons by default | Off / effort low to xhigh |
| OpenAI GPT-6.3 astra, GPT-6.2 sol / astra, GPT-6.1 sol, GPT-6 astra | reasons by default | effort low to xhigh; cannot be fully disabled |
| OpenAI GPT-6.1 terra (the default), GPT-5.6 terra, GPT-5.6 family | reasons by default (medium) | Off / effort low to xhigh |
| OpenAI GPT-5.4 family | off by default (gated) | Off / effort low to xhigh |
| OpenAI GPT-5.5 | reasons by default | effort low / medium / high; cannot be fully disabled |
| DeepSeek V4 and Flash, Z.AI GLM-4.7 to 5.2 | thinks by default | On / Off |
| Z.AI GLM-5.4 and the GLM-5.3 family | always thinks | no control |
| Qwen4-Max, Qwen 3.8 / 3.7 / 3.5 (the Qwen provider) | reasons by default | Off / On |
| xAI Grok 4.7, 4.6, 4.5 | reasons by default | effort minimal to xhigh; cannot be fully disabled |
| xAI Grok 4.3 | reasons by default | Off / effort low / medium / high |
| xAI Grok 4.20 reasoning | always reasons | no control |
| Groq gpt-oss | always reason | effort only, low / medium / high |
| Together's DeepSeek V4.1 Flash, GLM-5.2, Kimi K3.1 Pro | reason by default | Off / effort minimal to max (the plain DeepSeek V4.1 Flash: low, high, xhigh, max) |
| Groq Qwen 3.8 27B | off by default | Off / effort low / medium / high |
| Fireworks models | reason by default | Off / effort (GLM-5.3: effort only) |
| Mistral Large 4 | thinks by default | effort low / medium / high, no Off |
| Kimi K3 | thinks by default | On / Off |
| Kimi K3.1 Pro | always thinks | no control |
| Cohere's reasoning models (Command A Reasoning) | think by default | no control |
| NVIDIA Step 5 preview and the Nemotron 3 and 3.5 models | reason by default | Off / effort low / medium / high |
| NVIDIA Nemotron 3.5 Bolt | does not reason | no control |
| A2Agent DeepSeek-V4.1-Flash, MiniMax-M3.1-Flash | reason by default | Off / effort (MiniMax: effort only) |
| NanoGPT's listed models (GLM 5.3 Flash, GLM 5.4, Claude Haiku 5.5, Claude Sonnet 5.6) | reason by default | effort (Haiku: Off too) |

Temperature is forced to 1.0 where a model's reasoning requires it (Claude adaptive and extended thinking, Z.AI thinking). Sonnet 5.6, Opus 5.6, Sonnet 5.5, Opus 5.5, Haiku 5.5, Opus 5, Fable 5.2, Fable 5.1, Fable 5, Sonnet 5, Opus 4.8 and Opus 4.7 reject sampling parameters outright, and Google deprecated them for every Gemini 3 and Gemini 4 model, so those requests carry none (nor do the requests of a Claude model newer than the list); **Settings → AI Answers → Temperature** says "ignored by this model" for them.

**Viewing the reasoning.** When a model returns its thinking (Anthropic, Gemini, DeepSeek, Z.AI, Mistral, Kimi, Qwen, Cohere, OpenRouter, NanoGPT, and the `<think>`-tag models on Groq, Together, Fireworks, SambaNova, Ollama and Perplexity), it is captured: the answer ends with the link **Reasoning**, and a tap opens it. **Show Reasoning**, under **More…** in the chat window, has every answer's. On OpenAI, which keeps its reasoning hidden, the link names the effort that was asked for instead ("Reasoning (high)"), and dictionary windows leave the link out. **Settings → Answer Windows → Links Under Answers → Reasoning** turns it off ([Chat Windows](Chat-Windows#show-sources-and-show-reasoning)).

**While the answer is on its way,** the streaming window shows the reasoning as it arrives, in italics under the heading **Thinking:**, and the answer then takes its place. **Answer now**, beside **Stop**, asks the model to answer without the rest of it, for this one answer ([Chat Windows](Chat-Windows#streaming)). For a book with [spoiler protection](Spoiler-Protection#the-models-thinking) on, it stays hidden until you tap. Claude Sonnet 5.6, Claude Opus 5.6 and Claude models newer than KOAssistant's list hand over the summary of their reasoning only when they are done thinking. With Anthropic as the provider, the window says until then how much they have thought ("Thinking: about 1,250 tokens so far"), and **Show Reasoning** has the summary once the answer is there. Through OpenRouter or another service there is no such count: the window keeps its waiting dots until the answer starts. On these models an action with reasoning off (and **Off where possible** for all models) shows no reasoning at all, and its answer starts a little sooner: they still reason a little, and an artifact's **About this result…** counts it under the tokens ("thinking").

**Room to think.** What a model thinks counts in the longest answer KOAssistant asks for (32,768 tokens on most models, 16,384 on one it knows nothing of). At the two highest effort levels, Extra High and Max, a Claude model can use nearly all of that on one hard question, and its answer would stop after a few lines. With Anthropic as the provider and streaming on, an answer at these two levels may therefore be as long as the model allows, 128,000 tokens on the current ones. Most answers stay far below that. A hard question at Max can take several minutes, and an answer that used all of it would cost about $2.60 on Opus 5.6.

## Web search

Supported providers can search the web and use current information in their answers.

| Provider | Mechanism | Notes |
|---|---|---|
| **Anthropic** | the web search tool | all models; Search Depth sets the maximum number of searches (2 / 5 / 10) |
| **OpenAI** | native web search (the Responses API) | GPT-5 and newer models; Search Depth sets the search context size |
| **OpenAI Subscription** | native web search (Responses through the Codex backend) | the same models and Search Depth; which models answer depends on the ChatGPT plan |
| **Gemini** | Google Search grounding | search-grounding-capable models; the search count is automatic. **Free-tier keys: grounding is rejected** (Gemini 3.x and 4 Hydrogen alike) (an instant "quota exceeded" error even when plain requests work): switch provider or add paid credits (confirmed to lift the limit); a 2.5 Flash or Pro pick no longer helps, since Google is retiring those models and such a pick is sent as a 3.x model. The error dialog offers "Try again without web search" |
| **xAI** | the web search tool (the Responses API) | Grok-4 models; search decided automatically |
| **OpenRouter** | Exa search through the `:online` suffix | every model (about $0.007 per searched request); Search Depth sets the result count (3 on Light, the provider default on Standard, 10 on Thorough) |
| **Z.AI** | the `web_search` tool on the chat wire | all models; results return with links and titles; the engine is pickable (**Settings → Model & Keys → Providers & Keys → Z.AI → Search Engine**; the API's own default returns poor sources for non-Chinese queries) |
| **Qwen** | DashScope `enable_search` | all models; the provider injects results on its side and reports no sources, so Show Sources has nothing to list |
| **DeepSeek** | DeepSeek's own web search | `deepseek-flash` only (DeepSeek refuses it on `deepseek-v4-pro`, where the Web chip reads "Web N/A"). Your reasoning setting picks the kind of search: with reasoning off a quick search, with reasoning on (DeepSeek's default) a deeper one that searches and opens pages over several steps, slower and with more tokens. The answer's text carries no source marks: the sources are under Show Sources. The results count as input tokens (about 4,000 for a quick search). The lookups of Text Search do not search the web (DeepSeek refuses the two in one request); the answer that follows them can |
| **Perplexity** | Perplexity's own search (the Agent API): the model answers inside Perplexity's fast search preset | on by default (the Web chip starts on); turned off per chat or per book, the model answers without a search; Search Depth sets the search context size |

Other providers ignore web search and answer normally.

**How it works.** Set the global default with **Settings → AI Answers → Web Search → Enable Web Search** (off by default), or toggle it for one chat with the **Web** chip. While it is on the AI can search during its answer; during streaming a "Searching the web..." line shows (with a 🔍 prefix when emoji icons are on), any prose written before the search stays visible followed by an inline "[Searched the web]" marker, and the finished answer ends with the link **Sources** and their number, which opens the queries and the web pages (**Settings → Answer Windows → Links Under Answers → Web Search** turns it off). They are kept with the chat: **Show Sources**, under **More…** in the chat window, has every answer's, the lookups in the text included.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/fact-check.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/fact-check.gif" width="360" alt="A claim about alphabets is selected and Fact Check tapped: the window names the search and the sites it found, the answer gives each claim a verdict with its evidence, and a tap on Sources at its end lists the pages the search found"></a><br>
<sub>Fact Check, an action that always searches, on a claim in a book of theory. KOAssistant 0.27.0</sub>

**Search Depth** (**Settings → AI Answers → Web Search → Search Depth**, grayed while Enable Web Search is off): **Light** (fewest searches, fastest and cheapest), **Standard** (the provider's defaults) or **Thorough** (most searches and context, slower and costlier). It maps to each provider's own control where one exists: Anthropic's maximum searches, the search context size on OpenAI (API and Subscription) and Perplexity, OpenRouter's result count, Z.AI's result count and snippet size; on Thorough, Qwen searches on every request; Gemini, xAI and DeepSeek decide on their own (on DeepSeek the depth of a search follows your reasoning setting, as the table says). Per book: hold the Web chip or the **Web Search** tile of Quick Settings and use the **Search Depth** row there, or Book Settings → Chat behavior → **Web search depth**.

**Layering**, highest first: an action's own flag; the chat's Web chip; the per-book override; the global default. The Web chip's tap changes the current chat only; its hold opens the For-this-book / Global picker, which also leads to this whole screen (**All Settings…**). With **Settings → Menus & Buttons → Emoji & Icons → Emoji Action Indicators** on, an action shows 🌐 wherever a tap on it can search: because the action always searches, or because it follows the setting and search is on for that book. A crossed-out 🌐 stands on an action that always searches when your provider or model cannot ([the marks](Privacy-and-Data#seeing-what-an-action-uses)). The reply window carries the same chip ("Web N/A" when the provider or the model cannot search), and a long press on its Send replies with another model or without reasoning.

**Per-action setting.** The row **Web search** of [an action's page](Actions-and-Menus#an-actions-page) says what the action does: **Not set** (your setting counts), **On** (the built-in News Update comes that way, to fetch news even when search is otherwise off) or **Off**, which holds in every run. Some built-ins come with **Automatic**: they do not search, but for a [paper](Types-of-Text#papers) they follow your setting, so its claims and cited works can be looked up when search is on (Document Summary and Key Arguments, for example), and so they do when they run with **AI knowledge only** as their source. For a single run, the action's [long press](Actions-and-Menus#a-long-press-on-an-action) has **With Web Search** or **Without Web Search**. In `custom_actions.lua` the setting is `enable_web_search`: `true`, `false`, or unset to follow yours.

Best for questions about current events, recent developments, fact-checking and research topics. Web search raises token use and may add latency; Perplexity searches by default, but its Web toggle genuinely turns search off for a chat or a book. OpenRouter routes to many backends with their own streaming behaviour: if streaming turns choppy with search on, turn search off for that chat ([Providers and Models](Providers-and-Models)).

## Text Search

**The AI can search the text you are reading and read what it needs**: it looks for words, reads the pages around them and checks the table of contents, then answers with real page references. It is [on as shipped](#turning-text-search-on-or-off), and you are asked before anything of the text goes out. (It is no search box for you: KOReader has its own. Here the AI does the searching.)

- **Where it works:** in chats about the open book, replies included. The actions that can search (Explain in Context, Analyze in Context, and any you gave their popup) offer it [there](#search-the-text-as-an-actions-source), whether it is on or off. It can also look up [a scene for a picture](Image-Generation#a-scene-from-the-book). The other actions are sent the text they need.
- **When it helps:** when the answer stands somewhere else in the text. Who was this again? Where was that said? What does this passage go back to? When you know the part it stands in, or want all of it read, send the text yourself: with the [Scope chip](Contexts-and-Chat#session-controls-chips), in a reply with [Attach → Book text…](Chat-Windows#replying), or [with every request](Contexts-and-Chat#send-with-every-request).
- **What it sends:** the passages it read, so it works on a long book too and costs a fraction of what the whole text costs. A short text is sent whole ([its settings](#the-settings-of-text-search)). With spoiler protection on it reads up to your page.
- **What to expect:** a better answer, no proof. In a test of December 2026 (Claude Haiku 5.5, a small model, on four books) the answers to typed questions held about a quarter of the facts that mattered when the model had only the title, and more than four fifths with the search. A question cost a quarter of a cent instead of less than a tenth of one, and the answer came about four seconds later. An explanation of a passage was as complete as one made from the whole text up to that page, for less than a tenth of the price. How much is found depends on the model: with three other small models it was between six and nine tenths. Either way a model now and then misread what it had in front of it, so look the passage up where it matters: **Show Sources** lists every lookup with its pages.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/smart_retrieval_source.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/smart_retrieval_source.png" width="360" alt="Explain in Context's popup: Search the text chosen as the source"></a><br>
<sub>KOAssistant 0.26.0</sub>

### Turning Text Search on or off

It is on as shipped, and the AI decides at each message, your replies included, whether it needs something from the text. A message that needs nothing from it is answered at once, in one request. That request is some 1,500 to 2,000 tokens longer than with the search off, because it says what can be searched: about 0.02 cents with Claude Haiku 5.5 and 0.8 cents with Claude Opus 5.6, and much less for the later messages of a chat where the provider caches prompts. A question it looks something up for takes three or four requests, which matters on a free key that allows only so many a day ([free tiers](Providers-and-Models#free-tiers)).

- **For all chats:** **Settings → AI Answers → Text Search → Enable Text Search**, or the **Text Search** tile in Quick Settings.
- **For one chat:** the **Text** chip in the Chat/Action window's toolbar and in the Reply box (**Text ON** or **Text OFF**; a 🔍 with emoji icons on). It is there in every chat about the open book, and a tap turns the search on or off for that chat.
- **For one book:** a long press on the chip or on the tile opens a window with **For this book** and **Global**. It has the search depth and the size of texts read whole as well, and **All Settings…** opens the settings screen. The same values are in Book Settings → Chat behavior.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/text_search_picker.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/text_search_picker.png" width="360" alt="A long press on Text Search: what it is, For this book or Global, how much it may look up, the size of texts read whole, All Settings…"></a><br>
<sub>KOAssistant 0.27.0</sub>

A chat follows these settings, a book's own value before the global one, until you tap its chip; from then on the chip decides for that chat.

**Where it stays off until you turn it on yourself:**

- **In a chat that has all of the text already,** or all of it up to your page while [spoiler protection](Spoiler-Protection) is on: you [sent it along](Contexts-and-Chat#send-with-every-request), or an action took it. Nothing is left to look up, and your replies cost less where the provider [caches prompts](Artifacts-and-Caching#prompt-caching). Once you have read on, the search is on again by itself.
- **With Kimi and the Qwen provider, with a model that looks things up only without reasoning** ([Test Model](Providers-and-Models#fetching-and-testing-models) says so)**, and with most providers while web search is on.** The search is a step of its own there, [before the answer](#the-search-in-detail), and every message would take one more request, needed or not.
- **On a server of your own** (Ollama, LM Studio and the like), unless it is known to give the model a context window of 16K or more. Many give it 4K when nothing else is set (Ollama does on a computer with less than 24 GB of graphics memory), which the search and what it finds would not fit in. With Ollama, set [Context window](Providers-and-Models#ollama) to **Fit to request, max 16K** or more, and the search is on by itself; Ollama's cloud models have it on anyway.
- **For an hour, with a model on which it has just failed.** An answer that looked things up took more than your plan allows ([what happens before that](#what-you-see-of-a-text-search)), or the provider refused a message that could search and [answered it without](Providers-and-Models#when-a-provider-refuses-a-setting).

The chip of a chat then reads **Text OFF**, and a long press on it says why. A tap turns it on for that chat. To have it on there in every chat, tap **On** in that window, even where it is marked already.

### Search the text as an action's source

Explain in Context and Analyze in Context offer **Search the text** as a source in their scope and source popup, beside Send the text, Summary and AI knowledge only. So does an action on selected text that you gave this popup, with **Book text → Ask every time** on [its page](Actions-and-Menus#an-actions-page). The AI then looks up what your passage rests on, and answers from what it found. The page you are on and some 5,000 characters before your passage always go along (where you picked a part of the text, only when your passage stands in it), so the lookups are spent on what stands further back: the people, events and ideas the passage goes back to.

It is the picked row when the search can run, and grayed with the reason when it cannot (an unsupported provider, book text set to Never). The search runs on the model the answer comes from: an action's own model, or one you pick in its long press, does the searching too. It is picked whatever the Text chip says, which is for what you type. Only Quick changes that: while it is on, an action that takes it starts on Send the text (the preset's Text search off). "Full document" lets the AI look through the whole book, "Up to current position" stops it where you are, and a section, a range of sections or "From section…" keeps it to that part: nothing before or after it is searched, read or listed (a section runs from its heading to the next one, wherever on a page the two stand). With Emoji Action Indicators on, the action's button shows 📄🔍: you pick one of the two in the popup.

The popup opens wherever the action is tapped (the highlight menu, the dictionary window, a Chat/Action window), so a search starts only after your **Run**; with book text on Ask, Run asks first and the search follows your answer. To search every time without the popup, set **Always run like this** above Run to **In this book** or **In all books**: a tap on that action then searches at once ([Contexts and Chat](Contexts-and-Chat#always-run-like-this)).

### The settings of Text Search

All under **Settings → AI Answers → Text Search**.

- **Source for Each Action…** (**Settings → AI Answers → Text Search → Source for Each Action…**): what a tap on Explain in Context, Analyze in Context and Thematic Connection takes of the text. As shipped each of them asks; pick a source and a tap on that action runs at once ([Contexts and Chat](Contexts-and-Chat#always-run-like-this)).
- **Send with Every Request** (**Settings → AI Answers → Text Search → Send with Every Request**): a part of the text that goes along by itself with each chat you start about the book and each action on selected text: the current chapter, all up to your position, or the full document. As shipped it is Nothing ([Contexts and Chat](Contexts-and-Chat#send-with-every-request)).
- **Search Depth** (**Settings → AI Answers → Text Search → Search Depth**) is how much the AI may look up for one question: **Light** (4 lookups in 2 rounds), **Standard** (8 lookups in 6 rounds) or **Thorough** (16 lookups in 10 rounds, with more text passed on). After each round the model is told how many lookups and rounds it has left, so it plans its searches from broad to narrow instead of being cut off in the middle.
- **Read Short Texts Whole** (**Settings → AI Answers → Text Search → Read Short Texts Whole**): when the readable text (up to your position while spoiler protection is on, or the part you picked for an action) is no longer than this, the AI gets it in one piece instead of searching it. Off, Small (16,000 characters), Medium (64,000, the default) or Large (128,000); Arabic, Cyrillic or CJK text counts two to three bytes per character. A novella, a short story or the first chapters of a long book are then covered in full. The AI gets it when it first wants something from the text, and the chat keeps it: it goes with each later message, and providers that cache prompts charge the repeats at a fraction. (Where the search comes [before the answer](#the-search-in-detail), it goes with every question.) When the model's known limits cannot take it (a per-minute allowance met earlier in the session, a small context window), the text is searched instead. Off means always search.

The link under an answer and **Show Lookups (debug)** are below, under [What you see](#what-you-see-of-a-text-search).

### What Text Search needs

- **An open book, article or document,** in a chat about it: the messages and replies you type, in book and highlight chats. It does not run in general, library or X-Ray chats, or for a message that carries the text itself (a pick of the Scope chip, attached book text, or what goes [with every request](Contexts-and-Chat#send-with-every-request), unless that is the chapter alone). An action's own request is given what the action takes; your replies after it follow the **Text** chip of the Reply box, as in any other chat. In a chat about a book that is not open there is nothing it could search, and neither is there in a scan or a comic, whose pages are pictures.
- **Your permission to send the book's text** ([Privacy and Data](Privacy-and-Data)). On Ask your message goes out at once, and you are asked when the AI first wants to look something up; a message that needs nothing from the text asks nothing. **Allow once** holds for this chat, **Allow for this book** keeps your answer, and with **Continue without** the AI answers that message from what it knows, and says where it matters that it has not read the text. (Where the search comes [before the answer](#the-search-in-detail), the Send asks.) A trusted provider follows its own column, and a book's own **Book text** row (Book Settings → Privacy & Data) wins either way.
- **A provider and a model that can use tools.** The chip reads **Text N/A** when yours cannot, and a tap says why. The [list of providers](#the-search-in-detail) is below; **Test Model** finds out for a model that is not on it. A message is never lost over it: when a provider refuses one because of the search, it is answered without, and a line says so ([Providers and Models](Providers-and-Models#when-a-provider-refuses-a-setting)).

**It stops at your page.** With [Spoiler Protection](Spoiler-Protection) on (the default) the search can read only up to your current page, in code and not only by request, so the AI cannot read ahead. With it off it can read the whole document, which research papers, non-fiction and finished books want. With **Settings → Privacy & Data → Reading position** off the search still ends there, and no result says which page you are on.

### What you see of a text search

**While the AI searches,** the window of the answer says so under the heading **Searching the text:**, with a line for each lookup: what it looked for and on which pages that stands, or which pages it read. The pages are [the ones an answer names](Contexts-and-Chat#page-numbers-in-answers): the number printed on a PDF's page, for example, not KOReader's count. It can look several times, reading what came back before it looks further. Then it writes its answer in the same window, and you read along as with any other answer. **Stop**, **Background** and **Answer now** stand under it from the start; **Answer now** ends the search, and the answer is written from what was found by then ([Chat Windows](Chat-Windows#streaming)).

**When your plan's minute is used up in the middle of an answer** (small and free plans allow so much a minute), the answer waits for the next one, for a minute at most each time and about three minutes in all. A message says for how long; a tap on it stops. What was found so far is kept, and the search goes on after each wait. After the last one the answer is written from what was found, or says that it was not found. If your plan refuses that too, the error says so, and a search you didn't turn on yourself [stays off with that model for an hour](#turning-text-search-on-or-off): **Try again** then asks without it. On such a plan a search can also end before its lookups are used up: once what was found nearly fills a whole minute, the answer is written from that.

**The chat remembers what was found.** Your next questions in it get the passages along, so "say that again, shorter" needs no new search, and a further question starts from what is already there. This lasts until you close the chat. One you open again from the history has its questions and answers, and the AI searches again when it needs the text.

**After a search** the answer ends with the link **Text search (3)**, the number of lookups, or **Whole text** when a short text was sent whole (**Settings → Answer Windows → Links Under Answers → Text Search**, on by default). A tap shows what it looked for, where that stands and which pages it read; **Show Sources**, under **More…** in the chat window, has every answer's. **Settings → Advanced → Debug → Show Lookups (debug)** adds the lookups, their raw results and the token usage to each answer; leave it off for clean answers, the raw results can hold passages of the book.

### The search in detail

**The three tools.** The AI gets `search_text` (word search: the exact phrase first, then every word, then most words of a longer query; the text's very common words are not required; whole-word hits before hits inside longer words; when nothing of that kind is there, other forms of the words, then the words spread over neighbouring sentences, then the rarest word alone; 12 best hits per query, each with its whole sentence, and the exact total; it does not mend a misspelt name), `read_around` (a page window around a hit or a page) and `toc` (the table of contents, filterable by level and title). Every search runs in a background process, so the screen stays live and Stop cancels; in a long EPUB it uses KOReader's own document search. Before the first lookup the AI sees a short outline of the contents and how far it may read (with the book's text on Ask, once you have allowed it). The search and the extraction run on your device; only the AI's own tool requests and the bounded excerpts it asks for go to the provider. Every result tells the AI what it could not reach (caps, the spoiler limit, hidden sections); the answer mentions a part of the book that was out of reach only where it matters, and never describes the lookups themselves.

**Providers:** Gemini, Claude (Anthropic), OpenAI (API or Subscription), Amazon Bedrock (the models the contributor probed: [Providers and Models](Providers-and-Models)) and OpenRouter, plus DeepSeek, Mistral, Groq, xAI, Fireworks, Together, Qwen, Kimi, OpenCode Zen, OpenCode Go, A2Agent and NanoGPT on tool-capable models, and Ollama locally (what a local model can do is asked of your server whenever you pick the model, so pick it once before the Text chip can be turned on). A custom provider, and a provider marked `*`, can use Text Search for a model that its own model list says takes tools, or that **Test Model** has seen use one ([Providers and Models](Providers-and-Models#custom-models)). With a provider or model that cannot use tools the chat is a normal one.

**Searching on the way to the answer, or before it.** As a rule the AI searches while it works on its answer, in one go, and decides for each question whether it needs to. For some requests the search comes first, in a small window of its own (with **Stop** and **Answer now**), and the answer is written after it:

- with **web search on**, unless the provider is Anthropic, OpenAI (API or Subscription) or xAI. Those can search the text and the web for the same answer; with the others the text is searched first, and the web while the answer is written;
- with **Kimi and the Qwen provider**, whose models would have to stop reasoning. Reasoning is off during the search, and the answer after it reasons as usual;
- with a model of which [**Test Model**](Providers-and-Models#fetching-and-testing-models) found that it looks things up only without reasoning: the same;
- for [a scene of a picture](Image-Generation#a-scene-from-the-book).

Each of your messages then takes one request more, whether it needs the text or not. In such a search each round requires the model to look something up or to say that it is done. A model that refuses the requirement is asked again once without it, and without it from then on ([Providers and Models](Providers-and-Models#when-a-provider-refuses-a-setting)).

## Related

- [Chat Windows](Chat-Windows): the links at an answer's end, Show Sources, Show Reasoning.
- [Contexts and Chat](Contexts-and-Chat): the Web, Text and Quick chips.
- [Providers and Models](Providers-and-Models): which models each provider offers.
- [Book Settings and Book Hub](Book-Settings-and-Book-Hub): the per-book rows for Text Search, its depth, the read-whole size and web search.
- [Artifacts and Caching](Artifacts-and-Caching): the summary as a cheaper source, context windows and costs.
