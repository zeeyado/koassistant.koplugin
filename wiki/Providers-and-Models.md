# Providers and Models

KOAssistant works with 36 built-in AI providers and with any OpenAI-compatible service you add yourself. This page lists the providers and what each can do, what is free, how to use a subscription instead of API credits, how API keys work, and how to choose, add and rank models.

## Supported providers

KOAssistant has **36 built-in providers**: a **curated set** the maintainer tests with real keys and automated probes, and a **community set** (marked `*` in the plugin and *Docs-based* below) implemented from provider documentation. You can add any number of custom OpenAI-compatible providers yourself ([Custom providers](#custom-providers)). OpenAI is listed twice: once for API keys, once for the ChatGPT-subscription login. The name in brackets is the provider's id, which `apikeys.lua` (for its key) and `custom_models.lua` use. Please test and give feedback: fixes are quickly implemented.

| Provider | Description | Status | Get API key |
|----------|-------------|--------|-------------|
| **Anthropic** (`anthropic`) | Claude models (primary focus). Claude Max and Team plans include monthly API credits ([how](#claude-max-and-team-api-credits)) | Tested | [console.anthropic.com](https://console.anthropic.com/) |
| **OpenAI** (`openai`) | GPT models | Tested | [platform.openai.com](https://platform.openai.com/) |
| **OpenAI Subscription** (`openai_codex`) | GPT models through your ChatGPT plan's Codex access (device login; no API key, no API credits; unofficial). [More](#openai-subscription) | Tested | [Getting Started, Option C](Getting-Started#option-c-openai-subscription-device-login) |
| **DeepSeek** (`deepseek`) | Cost-effective reasoning models | Tested | [platform.deepseek.com](https://platform.deepseek.com/) |
| **Gemini** (`gemini`) | Google's Gemini models | Tested | [aistudio.google.com](https://aistudio.google.com/) |
| **Ollama** (`ollama`) | Local models (no API key needed) | Tested | [ollama.ai](https://ollama.ai/) |
| **Groq** (`groq`) | Extremely fast inference; free tier | Tested | [console.groq.com](https://console.groq.com/) |
| **Fireworks** (`fireworks`) | Fast inference for open models; Text Search supported | Tested | [fireworks.ai](https://fireworks.ai/) |
| **SambaNova** (`sambanova`) | Fast inference; the advertised free tier (3 models, 20 requests a day) now needs a card ([Free tiers](#free-tiers)) | Docs-based* | [cloud.sambanova.ai](https://cloud.sambanova.ai/) |
| **Together** (`together`) | 200+ open source models | Tested | [api.together.xyz](https://api.together.xyz/) |
| **Mistral** (`mistral`) | European provider; prepaid credit ([Free tiers](#free-tiers)) | Tested | [console.mistral.ai](https://console.mistral.ai/) |
| **xAI** (`xai`) | Grok models, up to 1M context | Tested | [console.x.ai](https://console.x.ai/) |
| **OpenRouter** (`openrouter`) | Meta-provider, 500+ models ([Meta-providers](#meta-providers)) | Tested | [openrouter.ai](https://openrouter.ai/) |
| **Requesty** (`requesty`) | OpenAI-compatible model router | Docs-based* | [requesty.ai](https://requesty.ai/) |
| **Amazon Bedrock** (`bedrock`) | AWS-hosted models (Claude, Nova, Llama, Mistral, DeepSeek, Qwen and more) through the Converse API; a Bedrock API key, not an AWS access key, and a region setting on its page; answers arrive whole (no streaming yet); contributed in PR #113 | Docs-based* | [console.aws.amazon.com/bedrock](https://console.aws.amazon.com/bedrock/) |
| **Cohere** (`cohere`) | Command models | Tested | [dashboard.cohere.com](https://dashboard.cohere.com/) |
| **Qwen** (`qwen`) | Alibaba's Qwen models | Tested | [modelstudio.console.alibabacloud.com](https://modelstudio.console.alibabacloud.com/) (international; the China console differs) |
| **Kimi** (`kimi`) | Moonshot models | Tested | [platform.kimi.ai](https://platform.kimi.ai/) (international; platform.moonshot.cn for the China region setting) |
| **Doubao** (`doubao`) | ByteDance Volcano Engine | Docs-based* | [console.volcengine.com](https://console.volcengine.com/) |
| **Z.AI** (`zai`) | GLM models, free tier available | Tested | [z.ai](https://z.ai/) |
| **Perplexity** (`perplexity`) | Sonar plus other companies' models (GPT, Claude, Gemini, Grok), each answering with Perplexity's web search and citations | Tested | [perplexity.ai](https://www.perplexity.ai/settings/api) |
| **NVIDIA** (`nvidia`) | Nemotron family and hosted open models; generous free tier, no card. No Text Search on the listed models since NVIDIA retired the one that could do it (2026-09-01); **no web search** (NVIDIA's API provides none) | Tested | [build.nvidia.com](https://build.nvidia.com/) |
| **Cerebras** (`cerebras`) | Very fast open-model inference (hosts gpt-oss) | Docs-based* | [cloud.cerebras.ai](https://cloud.cerebras.ai/) |
| **MiniMax** (`minimax`) | MiniMax M-series models | Docs-based* | [platform.minimax.io](https://platform.minimax.io/) |
| **DeepInfra** (`deepinfra`) | Many open models, low prices | Docs-based* | [deepinfra.com](https://deepinfra.com/) |
| **Novita AI** (`novita`) | Open-model marketplace | Docs-based* | [novita.ai](https://novita.ai/) |
| **Hyperbolic** (`hyperbolic`) | Open-model host | Docs-based* | [app.hyperbolic.ai](https://app.hyperbolic.ai/) |
| **Nebius Token Factory** (`nebius`) | Open-model host | Docs-based* | [tokenfactory.nebius.com](https://tokenfactory.nebius.com/) |
| **Chutes** (`chutes`) | Decentralized GPU marketplace | Docs-based* | [chutes.ai](https://chutes.ai/) |
| **Featherless** (`featherless`) | Huge open-model catalog | Docs-based* | [featherless.ai](https://featherless.ai/) |
| **Vercel AI Gateway** (`vercel`) | 200+ models behind one key | Docs-based* | [vercel.com](https://vercel.com/) |
| **TrustedRouter** (`trustedrouter`) | Gateway to many makers' models behind one key | Docs-based* | [trustedrouter.com](https://trustedrouter.com/console/api-keys) |
| **AI API (aiapi.network)** (`aiapi_network`) | Models of several makers behind one key; prepaid credit | Docs-based* | [aiapi.network](https://aiapi.network/keys) |
| **NanoGPT** (`nanogpt`) | 500+ models behind one key; prepaid credit or a monthly plan ([more](#nanogpt-pro)) | Tested | [nano-gpt.com](https://nano-gpt.com/) |
| **OpenCode Zen** (`opencode`) | Pay-as-you-go credit; open-weight models (GLM, DeepSeek, Kimi, MiniMax, Qwen). GPT, Claude and Gemini through OpenCode are not supported yet (they use other endpoints). Sends the conversation header OpenCode requires | Tested | [opencode.ai/auth](https://opencode.ai/auth) |
| **OpenCode Go** (`opencode_go`) | The monthly subscription with its own model list. Same account key as Zen, entered separately under `opencode_go` ([more](#opencode-go)) | Tested | [opencode.ai/docs/go](https://opencode.ai/docs/go/) |
| **A2Agent** (`a2agent`) | Paid gateway to Chinese models (DeepSeek, GLM, Kimi, Qwen, MiniMax) behind one key | Tested | [a2agent.me](https://a2agent.me/) |

## Tested and docs-based providers

*Tested* providers are covered by the maintainer's own API keys and automated probe and test tooling. *Docs-based* providers are implemented from their official documentation and user reports. They should work the same way, but the maintainer holds no key for them, so regressions can go unnoticed until someone reports them (fixes are quick once reported).

In the plugin, a docs-based provider carries a `*` after its name, and the first row of **Settings → Model & Keys → Providers & Keys → Add Provider…** explains the mark when you tap it. The community hosts' built-in model lists are short seed lists: see [Fetching and testing models](#fetching-and-testing-models).

You can help promote a docs-based provider to tested:

- **Test and report:** try it and open an [issue](https://github.com/zeeyado/koassistant.koplugin/issues) with what worked and what didn't (a screenshot of any error message is gold).
- **Donate a test key:** send a limited-spend, revocable API key to the contact email on the maintainer's GitHub profile. It only needs a few cents of quota to join the automated probe battery, and you can revoke it at any time. Live probing is exactly what promotes a provider into the tested set.

## What each provider can do

- **Web search:** Anthropic, Gemini, OpenAI, OpenAI Subscription, xAI, Perplexity, OpenRouter, Z.AI, Qwen and DeepSeek (`deepseek-flash`). Other providers ignore the setting and answer without searching. How each one searches, and how much: [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).
- **Text Search** (the AI looks things up in the text you are reading and answers from the passages it finds): Gemini, Anthropic, Amazon Bedrock (the probed ids: DeepSeek V3.2, the Nova family, Claude Sonnet 4.6, Mistral Large 3, gpt-oss-20b, Gemma 3 4B, MiniMax M2.1, Nemotron Nano 3), OpenAI (API or Subscription), OpenRouter, DeepSeek, Mistral, Groq, xAI, Fireworks, Together, Qwen, Kimi, OpenCode Zen, OpenCode Go, A2Agent, NanoGPT (its listed models) and Ollama (models whose server reports tool support). Every provider marked `*`, NanoGPT's other models and custom providers can use it for a model that the provider's own list says takes tools, that **Test Model** has seen use one, or that `custom_models.lua` grants them. It is on as shipped, with [a few exceptions](Reasoning-Web-Search-and-Text-Search#turning-text-search-on-or-off); the **Text** chip turns it on or off for one chat. See [Text Search](Reasoning-Web-Search-and-Text-Search#text-search).
- **Reading images** (asking about a diagram, a table or a scanned page: [Select from Page Image](Select-from-Page-Image)) depends on the model rather than the provider, and nearly every chat model does. KOAssistant says so when the one you use does not, and lists the ones that do ([Models that read images](Select-from-Page-Image#models-that-read-images)). What you pick from a page can also have [a model of its own](Select-from-Page-Image#a-model-of-its-own), a small, cheap one for example.
- **Image generation:** OpenAI, xAI, Gemini, OpenRouter and Replicate are the tested ones (Replicate's token draws images only: it has a row under **Settings → Model & Keys → Providers & Keys**, and it is never a chat provider). Any other provider you have set up whose server makes images (a custom one, or a hosted service such as Z.AI or NanoGPT) draws when you pick it for that. See [Image Generation](Image-Generation).
- **Reasoning** depends on the model rather than the provider. The choice for all models and the one for a single model are on [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search); the models that cannot turn it off are listed under [Provider quirks](#provider-quirks).

## Free tiers

Several providers offer free tiers for testing or budget-conscious use. The details below were verified in mid-August 2026 unless a row gives another date. Free tiers change often, so treat the numbers as indicative and check the provider's own limits page for the current state.

| Provider | Free tier |
|----------|-----------|
| **Groq** | Nearly all models free, no card needed. Limits are per model: roughly 30 requests/min and 6-30K tokens/min (about 30 requests and 8,000 tokens a minute on the gpt-oss models), up to ~14K requests/day on small models, and shared across your whole account. Groq counts the answer budget a request asks for against the per-minute limit before running it; KOAssistant learns your plan's limit from Groq's replies and sizes its requests to fit (v0.22.0+; earlier versions were refused on the free plan), so expect short answers and roughly one request per minute on the 8K-token models. A question that is looked up in the text takes a few requests and [waits for the next minute](Reasoning-Web-Search-and-Text-Search#what-you-see-of-a-text-search) between them. Also hosts OpenAI's open-weight `gpt-oss-120b` and `gpt-oss-20b` on the free tier |
| **OpenAI (ChatGPT account)** | The **OpenAI Subscription** provider works with a **free ChatGPT account** (verified August 2026): no API key, no card; sign in with a device code and chat on your account's quota. Experimental and unofficial, and the free-account limits are not documented, so expect them to be modest. Setup: [Getting Started, Option C](Getting-Started#option-c-openai-subscription-device-login); device code access must be enabled for your ChatGPT account (the verification page at `auth.openai.com/codex/device` explains how). Models served on a free account: the Luna models, `gpt-6-luna` (the default; checked December 2026) and `gpt-5.6-luna` (checked October 2026). The Terra, Sol and Astra models need a paid plan (Plus and up), and a free account's request for one, the plugin's flagship pick `gpt-6.1-sol` included, is refused with an error that says so |
| **Gemini** | Gemini 4 Hydrogen (`gemini-4-hydrogen`, the plugin default) and the Flash and Flash-Lite class models free (`gemini-3.8-flash`, the flash-lite variants, and on older accounts the 2.5-flash family), no card needed. Per-model daily limits are LOW on Hydrogen and the newest flashes (20 requests a day), with more room on Flash-Lite (500 on `gemini-3.5-flash-lite`; all seen in December 2026). Pro models (removed from the free tier April 2026), Gemini 4 Carbon and Gemini 4 Neon are paid-only. **The 2.5 family is unavailable on new Google accounts** (roughly mid-2026 onward): requests return "no longer available to new users", even with paid credits. **Web search (grounding) does not work on free keys**: such a request fails instantly with a "quota exceeded" 429 while plain requests work. Turn it off (the error dialog offers a one-tap retry without it) or add paid credits, which lift this limit (verified). **Text Search works on them** (checked December 2026 with Gemini 4 Hydrogen and Gemini 3.1 Flash-Lite); should Google refuse it, as it did at times in August with Gemini 3 models, KOAssistant answers without it. A question that is looked up in the text takes three or four of the day's requests. The older way out, a 2.5 model, is gone: Google is retiring 2.5 Flash and Pro, and a pick of either is now sent as a 3.x model. Caution: enabling billing on the Google Cloud project removes the free tier for that project, so keep your free key on a project without billing. Going paid is its own maze: new billed projects use prepaid credits bought inside Google AI Studio (minimum $10; Google Cloud trial credits explicitly do NOT apply), and AI Studio access may require age verification in the EEA. If AI Studio cannot create the key itself, create the project in the Cloud Console first, then create the key in AI Studio against that project |
| **NVIDIA** | Joining the free NVIDIA Developer Program needs only an email (**no credit card, no identity check**) and grants ~1,000 inference credits (up to 5,000 on request). Hosts NVIDIA's own Nemotron family plus a few open models (Step 5 preview). NVIDIA retires hosted models on short notice: a batch including Llama 3.1 went end-of-life on 2026-08-26, `gpt-oss-120b`, MiniMax M3 and Nemotron 3 Nano followed on 2026-09-01, `gpt-oss-20b` on 2026-11-18, and Mistral Large 4 on 2026-12-15. Get a key at [build.nvidia.com](https://build.nvidia.com/): profile menu, then Settings, then API Keys (the key starts with `nvapi-`). Caveat: NVIDIA's public model catalog lists far more models than it actually serves, so KOAssistant ships a hand-verified list rather than the full catalog; prefer the listed models over the others that **All Models at NVIDIA…** shows |
| **Ollama** | Completely free (runs locally on your hardware) |
| **Mistral** | No free API allowance any more (read 2026-12-08): Mistral's Free mode covers only its own apps, and API use needs pay-as-you-go, which is prepaid: you buy credit first, the monthly invoice is paid from it, and requests stop when it runs out (no subscription). Mistral Small 4 is open-weight (Apache 2.0), so you can also run it yourself through Ollama. |
| **OpenRouter** | `:free` model variants (rotating roster: DeepSeek, Llama, `gpt-oss` and more): 20 requests/min and 50 requests/day account-wide. A one-time $10 credit purchase permanently raises that to 1,000 requests/day |
| **Z.AI** | GLM-4.7-Flash free (genuinely free, not trial credits); 1 concurrent request, ~1,000 requests/day |
| **SambaNova** | The advertised free tier (3 models at 20 requests/day) no longer works card-free: new accounts get "a payment method is required" on every API call until a card is added (verified August 2026). Treat it as paid-with-trial rather than free |

> **Note:** some providers widely described as "free" online are actually time-limited trials. Cerebras, for example, offers $5 in credits that expire after 30 days, not a persistent free tier. When in doubt, check whether the allowance renews.

**Best for testing:** Groq (fast free inference, no card), Gemini (free Flash models, no card), Ollama (no API key needed).

Already paying for ChatGPT? Use your plan here instead of API credits. On Claude Max or Team? Your plan includes monthly API credits. Both are in the next section.

## Using a subscription instead of API credits

If you already pay for an AI subscription, you may be able to use it in KOAssistant instead of buying API credits.

### OpenAI Subscription

**Available now.** Sign in with a device code and chat on your ChatGPT account's quota instead of API billing. It works with paid plans **and free ChatGPT accounts** (verified August 2026), and needs no API key. Connect it in **Settings → Model & Keys → Providers & Keys → Add Provider…**: under **Makers of Models** tap **OpenAI Subscription**, then **Connect** ([Getting Started, Option C](Getting-Started#option-c-openai-subscription-device-login) has the steps). Device code access must be enabled for your ChatGPT account; the verification page at `auth.openai.com/codex/device` explains how.

This is an unofficial integration: KOAssistant identifies itself honestly, and it may stop working if OpenAI changes the Codex service. Free-account limits are not documented, so expect them to be modest.

- **Models.** The list holds `gpt-6-luna` (the default), `gpt-6.1-sol`, `gpt-6-astra`, `gpt-6.1-terra`, `gpt-6-sol` and `gpt-5.6-luna`. Which of them answer depends on your ChatGPT plan. Every plan, free accounts included, serves the Luna models. The Terra, Sol and Astra models need a paid plan (Plus and up, December 2026). On a free account such a request is refused, and the error says that your plan does not include the model and which models every plan serves.
- **Speed tiers.** Fast and fastest: `gpt-6-luna`, which every plan serves (the previous fastest pick, `gpt-5.4-mini`, was retired from the Codex backend on August 31, so that tier had been refused since). Standard: `gpt-6-luna` too. Flagship: `gpt-6.1-sol`, which needs a paid plan. Frontier: `gpt-6-astra`, opt-in as everywhere, also paid.
- **Retired models.** The GPT-5.4 models (gone from Codex on 2026-08-31), `gpt-5.5` (OpenAI's retirement date for it on Codex was October 14) and `gpt-5.6-terra` (it leaves Codex on December 23, 2026) left the list. A saved pick of one of them moves to `gpt-6-luna`, which every plan serves, with a notice.
- The subscription has no model list to fetch, and **Test Model** sends it one short message in place of the whole [test](#fetching-and-testing-models).
- Consumer data-handling policies differ from the API platform's: see [Privacy and Data](Privacy-and-Data).

### OpenCode Go

**Available now.** OpenCode's monthly subscription has its own model list and is a built-in provider (see the [table](#supported-providers)). Enter your OpenCode account key under `opencode_go`: the same key as OpenCode Zen, entered separately. GPT, Claude and Gemini through OpenCode are not supported yet. One model in its list, `deepseek-v4-pro` (hosted in China), answers only after you opt in to it in the OpenCode console; `deepseek-v4.1-flash`, new in Go's catalog in place of `deepseek-v4-flash`, is listed unverified. The two `muse-spark` models have left Go's catalog: a setting that names one is sent as `kimi-k3`.

### NanoGPT Pro

**Available now, not tried with a plan yet.** NanoGPT's monthly plan ($12 a month in December 2026) covers most of its open models (GLM, DeepSeek, Kimi, MiniMax, Qwen and more) up to a weekly limit, and NanoGPT lets other apps use it. Enter your key under **NanoGPT** (see the [table](#supported-providers)): one key serves the plan and prepaid credit. Of the four models KOAssistant lists, the default (`z-ai/glm-5.4`, which uses up the plan's limit twice as fast) and `z-ai/glm-5.3-flash` are in the plan, and the two Claude models are not. Models outside the plan, such as Claude, GPT and Gemini, are paid from your NanoGPT balance; a key you set to **Subscription only** at NanoGPT refuses them instead. With a plan, **All Models at NanoGPT…** lists only what the plan covers, unless you turn on **Also show paid models** at NanoGPT. The same key also makes [images](Image-Generation#another-provider-you-already-use).

### Claude Max and Team API credits

**Available now.** Claude Max and Team plans include monthly API credits: Max 5x gets $100 a month, Max 20x $200, and Team plans $20 per Standard seat and $100 per Premium seat (pooled, at most $500 a month). **Pro and Free plans are not included.** This is the regular Claude API with your own key, so KOAssistant uses it like any Anthropic key:

1. On claude.ai in a web browser (not the app), open your **Settings**, then **Billing** (Team: **Organization settings**, then **Billing**, as Owner or Primary Owner), and choose **Link organization** under **API credits**. Pick an existing Claude Console organization or create one; sign in to the Console with the same email.
2. In that organization on [console.anthropic.com](https://console.anthropic.com/), create an API key and enter it as your Anthropic key ([Getting Started](Getting-Started)). No card is needed.

The credits arrive each billing month, are spent before any credits you bought, and expire at the end of the month (no rollover). When they run out, requests stop until the next month unless the organization has bought credits or turned on auto-reload. New subscribers can claim after seven days on the plan. Details: [Anthropic's help article](https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-and-team-plans).

### Not planned

- **Not planned: signing in with a Claude (Anthropic), Google or GitHub Copilot subscription.** These providers ban third-party subscription use and enforce it server-side, so supporting them would require actively impersonating their official clients. That is out of scope permanently (barring a policy change on their side). Claude Max and Team plans can use their monthly API credits instead (above).

## Choosing a provider and model

**Settings → Model & Keys → Model** is one row for both: it reads "Model: claude-sonnet-5-6 (Anthropic)", or whatever you use. Tap it for the providers you have set up, then a provider for its models. **Tap a model to use it**, its provider with it. Opening a provider changes nothing.

- Every provider you have set up is listed: those with a key, the OpenAI Subscription once you are signed in, Ollama, and [your own servers](#custom-providers). The one in use is always there. One whose key is missing says "(no key)" and asks for it when you pick a model of it; **Cancel** leaves that for later.
- For a provider that is not there, tap the last row, [Providers & Keys…](#providers--keys).
- The Provider and Model buttons of the Quick Settings panel show the same lists as short panels ([Setup, Gestures and Panels](Setup-Gestures-and-Panels)). There a tap on a provider puts it in use at once, with its [default model](#default-models).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/provider-model-hub.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/provider-model-hub.png" width="360" alt="The providers you have set up, one of them a server of your own, and Providers & Keys below them"></a><br>
<sub>KOAssistant 0.26.0</sub>

### A provider's models

- Models you added come first (★), then the built-in list in its order. ♥ marks a [favorite](#favorite-models); "· fast", "· ultrafast" and the other tier names mark the models the [speed tiers](#model-speed-tiers) use, your own tier picks included; "(default)" marks the provider's [default](#default-models), "(original default)" the one it had before you set your own. A long list opens on the page with the model in use.
- **Long-press a model** for its window:
  - **♥ Add to Favorites** or **Remove from Favorites** ([Favorite models](#favorite-models)).
  - **Set as Default for** its provider, or **Remove as Default for** it ([Default models](#default-models)).
  - **Tier**: the [speed tiers](#model-speed-tiers) that use this model. Tap it to tick others.
  - **About This Model…**: what KOAssistant knows about it, and who says so ([About This Model](#about-this-model)).
  - **Test Model**: finds out what it can do and how to ask it ([Fetching and testing models](#fetching-and-testing-models)).
  - **Remove from List**, on a model you added.
- The last row, **All Models at Anthropic…** (or whichever provider it is), reads the list the provider has today ([Fetching and testing models](#fetching-and-testing-models)).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model-menu.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model-menu.png" width="360" alt="Anthropic's models: the tier of each, a ♥ favorite and the default"></a><br>
<sub>KOAssistant 0.26.0</sub>

### Providers & Keys

**Settings → Model & Keys → Providers & Keys** lists the providers you have set up and says how: "key set", "2 keys", "signed in", or the address of a server. A key that only draws pictures (Replicate's) says "pictures only". Tap a provider for its page:

- **API Key: set** (**API Keys: 2** when there are several): enter a key, add one, switch between them ([API keys](#api-keys)). The OpenAI Subscription has **Signed In…** in its place, and Ollama its **Server** and its **Context Window** ([Ollama](#ollama)).
- **Models**: the same list as above, with two rows more: **Add Model by Name…** and **Remove All Added Models (N)…** ([Custom models](#custom-models)).
- **Tier Models**: which of its models each speed tier uses ([Model speed tiers](#model-speed-tiers)).
- **Region** and **Search Engine**, on the few providers that have them ([Provider settings](#provider-settings)).
- **Forget Refused Settings (N)…**, only while KOAssistant remembers a setting that one of its models refused ([When a provider refuses a setting](#when-a-provider-refuses-a-setting)).
- On a server of your own: its **Name** and **Address**, **API Key Required** and **Remove Provider…** ([Custom providers](#custom-providers)).

### Adding a provider

**Settings → Model & Keys → Providers & Keys → Add Provider…** has every provider that is not on that list yet, in three groups. (The one in use is always on the list, so a new KOAssistant has Anthropic there without a key: tap it, then **API Key**.)

| Group | What it is | For example |
|-------|------------|-------------|
| **Makers of Models** | Companies that serve the models they make | Anthropic, OpenAI, Gemini, DeepSeek, Mistral |
| **Many Makers Through One Key** | Services that pass your request on to one of many makers | OpenRouter, Perplexity, NanoGPT, OpenCode Zen |
| **Hosts of Open Models** | Services that run models anybody may run | Groq, Together, Fireworks, NVIDIA |

1. Open a group and tap the provider.
2. Enter its key and tap **Save** ([API keys](#api-keys)). The OpenAI Subscription asks you to sign in instead.
3. You are back on the list, at the provider's new row. The first key you enter also puts its provider in use; for a later one, pick a model of it under **Settings → Model & Keys → Model**.

A `*` after the name means that KOAssistant has not tested this provider; the first row says what that means for you. **Your Own Server or Service…**, above the groups, adds one that is not in them ([Custom providers](#custom-providers)).

### Ollama

Ollama runs on a computer of yours and needs no key, so it is always in the lists. On its page (**Settings → Model & Keys → Providers & Keys**, then **Ollama**), beside **Tier Models**:

- **Server** manages several servers: "This device (localhost:11434)" plus any you add with **Add server...** (an address such as `192.168.1.20:11434`, and an optional name). The machine must serve Ollama on the network, not just on localhost; the port is usually 11434. Tap a server to switch to it: its installed models are read, and the model you last used there comes back. Hold a saved server to rename or remove it. An address set for Ollama in `configuration.lua` has its own row there, and it is the server in use until you pick another one.
- **Context Window** decides how big a window KOAssistant asks Ollama for. The default, **Server decides**, sends no size, so your Modelfile or `OLLAMA_CONTEXT_LENGTH` stays in charge (Ollama's own default is 4096 tokens). **Fit to request, max 8K** up to **Fit to request, max 128K** size the window to each request, never above the cap you pick; Ollama reserves memory for whatever it is given, so a large window on a large model can push it onto the CPU or stop it loading. KOAssistant checks the model's effective window before sending an oversized prompt and warns rather than letting Ollama silently cut the text, and it reports a request that comes back cut.
- **Models** lists what is installed on the server in use, not a built-in list: tap **Refresh Installed Models** with the server running to read it (switching servers reads it too). A model you added by hand or had selected that the server does not have is marked "(not installed)". If the default `llama4` is not installed, the first installed model is the default. Picking a model reads its capabilities from the server (tool support, which [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) needs).

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/ollama-servers.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/ollama-servers.png" width="360" alt="Ollama servers: this device and a second computer, and Add server…"></a><br>
<sub>KOAssistant 0.26.0</sub>

## API keys

You can enter keys in the app, with no file editing ([Getting Started](Getting-Started) also shows the `apikeys.lua` route). A provider you have not set up yet is under **Settings → Model & Keys → Providers & Keys → Add Provider…** ([Adding a provider](#adding-a-provider)). For one that is on the list, tap it and then **API Key**: with a key there already this opens the [key manager](#multiple-keys-per-provider), where you add another key, rename one or delete it. Keys entered in the app take priority over keys in the file.

- **From a file…** in the box for a key reads it from a text file on the reader, so nobody has to type one: a `.txt`, the rich text a Mac's TextEdit saves (`.rtf`), a note with several keys (it asks which one, by the name in front of each) or an `apikeys.lua` from another device. Long-press the file in the list, then **Choose**; the key stands in the dialog, and **Save** keeps it. The file stays as it is and is not needed afterwards.
- A pasted key is cleaned: spaces and line breaks anywhere in it, and invisible characters, are removed, and the confirmation says how many. Placeholders left from the sample file (such as `YOUR_GEMINI_API_KEY`) are ignored. The key you save becomes the one in use. While the box is empty, a gray note says where to get a key for this provider, that **From a file…** spares typing it, and to check the start of a key copied in KOReader, whose selection can leave out a key's first few characters ([Troubleshooting](Troubleshooting#api-key-not-valid)).
- Your first key also puts its provider in use.
- **OpenAI Subscription** has no key: **Sign In…** (or **Signed In…**) on its page opens a Connect / Disconnect dialog (device login with your ChatGPT plan: [OpenAI Subscription](#openai-subscription)).

### Multiple keys per provider

You can store more than one key for the same provider (a free Gemini key and a paid one, or a personal key and a spending-capped one) and switch between them without editing files:

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/api-key-manager.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/api-key-manager.png" width="360" alt="Gemini's key manager: a named key added in the app and one from apikeys.lua"></a><br>
<sub>KOAssistant 0.26.0</sub>

- The key manager opens from **API Key** on the provider's page (**API Keys: 2** once there are two). "Gemini API keys (tap to use, hold to manage)" lists every key you have for that provider, masked (`AIz...x3Fq`), each labeled with where it came from (added in app, or apikeys.lua); ● marks the one in use.
- **Tap a key to use it.** The switch applies from the next request, everywhere (chat, provider tests, image generation).
- **Hold a key** to rename or delete it. Keys from `apikeys.lua` are changed by editing that file instead.
- **Add API key...** adds another key and makes it the one in use (tap another key to switch back). Give keys names like "free" or "paid" so the list stays readable.
- In `apikeys.lua`, several keys are written as a list of named entries:

```lua
gemini = {
    { key = "KEY1", alias = "free" },
    { key = "KEY2", alias = "paid" },
},
```

Until you pick one, the first key is used (keys added in the app first, then the file's). If the key in use is deleted, the first key is used again.

## Custom providers

You can add a server or a service that is not in the lists, as long as it speaks OpenAI's format: a program on a computer at home, or a company's service. One whose server also has the OpenAI images API (LocalAI, some gateways) can make your images too: [Image Generation](Image-Generation#your-own-server-localai-a-gateway).

### Local servers

1. Go to **Settings → Model & Keys → Providers & Keys → Add Provider…** and tap **Your Own Server or Service…**.
2. Pick your program:

   | Program | Default port | Notes |
   |---------|-------------|-------|
   | LM Studio | 1234 | Popular GUI, drag-and-drop models |
   | llama.cpp | 8080 | Fast CLI server (llama-server) |
   | Jan | 1337 | Desktop app, easy setup |
   | vLLM | 8000 | Production-grade serving |
   | KoboldCpp | 5001 | Optimized for creative writing |
   | LocalAI | 8080 | Drop-in OpenAI replacement |

3. Its name and address are filled in (`http://localhost:<port>/v1/chat/completions`). Where it runs on another computer, put that computer's address in place of `localhost`.
4. Add a model's name if you know it, tap **Add**, and you're ready. Without one, open its models and tap **All Models at LM Studio…** (or whatever you named it): they are read from the server.

No API key is asked for with these programs. Running models locally keeps your data on your hardware: see [Privacy and Data](Privacy-and-Data).

### Other endpoints

1. In the same list, tap **Another Server or Service…** below the programs.
2. Fill in:
   - **Name:** what it is called in your lists (e.g. "My Service").
   - **Address:** as the service gives it, short or whole. `https://api.example.com`, `https://api.example.com/v1` and `https://api.example.com/v1/chat/completions` all lead to the same place, and so does `192.168.1.20:1234` for a computer at home. Without `http://` or `https://` in front, a number address, a computer's bare name (`desktop:1234`) and a name that ends in `.local` are reached over http, everything else over https.
   - **Model:** optional; the one it starts with.
3. It is on the list now. Tap it there and enter its key under **API Key**, or turn **API Key Required** off when it needs none.

A service whose chat address has another path needs that path. Where the path ends in a version, `/chat/completions` is added to it: type `https://example.com/openai/v1`, say. Any other path is used exactly as you type it, so type all of it: `https://example.com/api/chat/completions`, or `https://example.com/my-model/invocations` where a service ends its address some other way.

Custom providers are for services with their own model catalog that use the OpenAI-compatible format. A proxy or relay that speaks a built-in provider's own API (an Anthropic-compatible endpoint for Anthropic, say) is not a custom provider: point that built-in provider at it with `provider_settings` in `configuration.lua` ([Advanced Configuration and Development](Advanced-Configuration-and-Development)).

### Managing custom providers

- A server of your own has a page like every other provider: **Settings → Model & Keys → Providers & Keys**, then its name.
  - **Name** and **Address**: tap to change them; the model it starts with is in the same box.
  - **API Key Required**: off for a server that takes requests without a key.
  - **Models**: **All Models at** it reads what the server has, **Add Model by Name…** takes one you type, and a long press on a model has **Test Model**, which finds out what the model can do and how to ask it ([Fetching and testing models](#fetching-and-testing-models)).
  - **Remove Provider…**: also removes the models you added there and its API key.
- A custom provider's id is `custom_` followed by its name in lowercase, spaces turned into underscores and other punctuation dropped (LM Studio is `custom_lm_studio`); `custom_models.lua` uses it.
- Tips:
  - For Ollama's OpenAI-compatible mode, the address is `localhost:11434`; **All Models at** it then lists your local models with no key.
  - For a custom provider with no default model, the first model you add becomes its default.
  - What your server's own model list says about a model (its reasoning levels, tools, images, the longest answer) is read and used by itself ([Custom models](#custom-models)); there is nothing to set up.

### Regional providers

Some providers can't ship as presets because signup or auth is restricted. **SiliconFlow**, **Baidu Qianfan** and **iFlytek** require mainland-China phone or business verification; **Tencent Hunyuan** has no clean international self-serve (use a rehost that carries it); **ModelScope**'s free endpoint has reliability issues; **Yandex** has no confirmed international signup; and **Sber GigaChat**'s rotating-token auth doesn't fit the custom-provider slot at all. If you *do* have working access to one of these through an OpenAI-compatible endpoint, the setup above works: please share a working config in an [issue](https://github.com/zeeyado/koassistant.koplugin/issues) so others benefit.

## Fetching and testing models

Most built-in providers ship a full model list. The community hosts (Cerebras, MiniMax, DeepInfra, Novita AI, Hyperbolic, Nebius Token Factory, Chutes, Featherless, Vercel AI Gateway, TrustedRouter, AI API (aiapi.network) and Amazon Bedrock) ship only a *seed* list ([Current default models](#current-default-models)), and NanoGPT lists four of its several hundred models. Two things fill the gap once the provider has its key ([Adding a provider](#adding-a-provider)):

- **All Models at Groq…** (or whichever provider it is), under the provider's models, reads its live model list into a picker. Tap a model to add it to your list (✓ marks the ones you already have). Many lists also say what each model takes (whether its reasoning can be turned off, its effort levels, tools, the longest answer). KOAssistant keeps that for the models you add, and for the ones you already have there that it has not tested itself ([Custom models](#custom-models)). **Filter models...** narrows a long list (the picker shows the first 30), and **Add all (N)** appears when 20 or fewer are listed. Every provider has it except the OpenAI Subscription, which has no model list, and Ollama, whose list is what is installed (**Refresh Installed Models**). Gemini needs a key to list its models. While the list is fetched a waiting message shows the seconds; tap it to stop.
- **Test Model** tries a model and finds out how to ask it. **Settings → Model & Keys → Test Model** tests the model in use; a long press on any other model, in any list of models, has the same row. It sends a few small requests (up to twenty for a model KOAssistant does not know) one after the other and judges each by the answer, since many servers accept a setting they do not know and ignore it. A message names what is being tried and counts the seconds; as soon as the model has answered once, it says so. Tap it to stop: what was found until then is shown, and what its finished parts found is kept. The test ends on the [model's page](#about-this-model), which says how it went above its rows. It tries:
  - **Answers:** whether an answer comes, and in a form KOAssistant can read. If not, the test ends here: a message says why, in the provider's own words where it gives any, with **Change Key…** (or **Add Key…**) and **Try Again**. A key you change there is tested at once.
  - **Streaming:** whether an answer can arrive piece by piece. The page names it only when it cannot.
  - **Reasoning:** whether the model reasons by itself or only when it is asked to, whether that can be turned off, and its levels. It tries the different ways servers are told, one after the other. Left out for a model you added on a provider without the `*`, whose way is known, and for one your `custom_models.lua` already describes.
  - **Text Search:** whether the model asks for a tool and then uses what the tool found, which is what [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) does. Some models take tools only while they do not reason (OpenAI's newer ones, added as a server of your own), and some servers lose a lookup that arrives piece by piece. The model's page then says "looks things up before the answer": KOAssistant searches the text [first](Reasoning-Web-Search-and-Text-Search#the-search-in-detail), and the answer reasons as usual. Left out for the providers that cannot have it.
  - **Longest Answer:** the most the model writes in one answer, or how much the text and the answer may take together (its **Context Window**), where the server names one of them.
  - **Images:** whether the model can read a word in a small image.

  What it found is kept for that model by itself, and every later request to it goes by it: Off turns its reasoning off in the way that server understands, the reasoning rows show its levels, Text Search is offered or not, no answer is asked to be longer than it can be. Test it again after the provider changed something: the new findings take the place of the old ones. For a model on KOAssistant's own list that we tested ourselves, only **Answers**, **Streaming** and **Text Search** are tried, and its settings stay as they are.

  The test costs what as many short questions cost: a cent or less with most models, a few cents with the most expensive ones. The page also names what the test could not tell, for example because the server was busy (it is waited for once, up to a minute); a tap on that row says why.
- **Every provider can be tested.** The [Setup Wizard](Setup-Gestures-and-Panels) offers it too once a provider is connected. On Anthropic, Gemini, Ollama and Amazon Bedrock, whose formats are their own, only **Answers** and **Text Search** are tried, and on Cohere and Perplexity only **Answers**. The OpenAI Subscription is asked one short question. The test goes where your requests go (a custom endpoint from `configuration.lua`, the Ollama server in use, your Z.AI, Qwen or Kimi region, your Bedrock region).

Two catalogs list more than they serve: prefer NVIDIA's listed models over ids fetched from it, and on OpenCode the GPT, Claude and Gemini ids fail (they use other endpoints).

## About This Model

Every model has a page: what KOAssistant knows about it and goes by when it sends it something, and who says so. **Long-press the model in any list of models and tap About This Model…** For the model in use, a long press on the Model tile of the Quick Settings panel has the same row. A [test](#fetching-and-testing-models) ends on this page.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model-page.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model-page.png" width="360" alt="The page of a model on a server at home: seven rows, each with a value and, under it, who says so"></a><br>
<sub>KOAssistant 0.27.0</sub>

A tap on a row explains it.

| Row | What it says |
|-----|--------------|
| **Context Window** | How much the model takes in at once: the text it is sent, the chat so far and its answer. Where the size is known, KOAssistant warns before it sends a longer text. On [Ollama](#ollama) it is the size you set, or the one your server gave the model last. |
| **Longest Answer** | The longest answer the model can write at once, with what it thinks before it. |
| **Reasoning** | Its levels, and whether it "can be turned off", is "always on" or comes "only when asked" ([Reasoning](Reasoning-Web-Search-and-Text-Search#reasoning)). |
| **Text Search** | Whether the model can look things up in the open book ([Text Search](Reasoning-Web-Search-and-Text-Search#text-search)). |
| **Images** | Whether it reads images, which [Select from Page Image](Select-from-Page-Image) needs. |
| **Temperature** | "accepted", "accepted, up to 1.0", "fixed at 1.0" or "not accepted". |
| **Web Search** | Whether it can search the web ([Web search](Reasoning-Web-Search-and-Text-Search#web-search)). |

The line under a value names who says so, and the day where it is known. What stands first here counts first:

- **set in custom_models.lua**: your own file ([Custom models](#custom-models)).
- **learned from a refused request**: the provider refused something KOAssistant had sent ([When a provider refuses a setting](#when-a-provider-refuses-a-setting)).
- **your test**: [Test Model](#fetching-and-testing-models) found it out.
- **OpenRouter's model list** (or whichever provider it is): what the provider itself says about the model.
- **tested by KOAssistant** or **KOAssistant's own list** for a model KOAssistant lists and has tried, **Vercel AI Gateway's documentation** for one of a provider marked `*`.
- **assumed from similar models**: nobody has tried it.

"partly assumed" after a name means that something is left open there and KOAssistant fills it in, for example where a list says that a model has levels of reasoning and not which ones. A tap on the row says what.

Where one of the first three says something else than what comes after it, the line names both ("your test, 2026-12-28; OpenRouter's model list: does not read them"). A value that nobody names reads "not known", and the line says what KOAssistant does then.

The page changes no setting. Its menu (☰) has **Test Model** and, for a model KOAssistant has not tested, **Update from OpenRouter's Model List** (or whichever provider it is), which reads again what the provider says about it: for example after you gave the model a larger context window on a server of your own.

## Custom models

Add models not in the built-in list, for any provider (built-in or custom).

- **From the provider's own list:** tap **All Models at Groq…** (or whichever provider it is) under its models and pick from it ([Fetching and testing models](#fetching-and-testing-models)).
- **By its name:** open the provider's page (**Settings → Model & Keys → Providers & Keys**, then the provider), tap **Models**, then **Add Model by Name…**. Enter the name exactly as your provider writes it. The model is added and picked at once.

What holds for the models you added:

- Custom models are **saved per provider** and persist across sessions. They appear first in the provider's models, with a ★ in front.
- Duplicates are detected and refused, and stray spaces around the id are trimmed. Use the exact model ID from your provider's documentation.
- To take one away, long-press it and tap **Remove from List**; **Remove All Added Models (N)…**, under **Models** on the provider's page, takes them all. Removing the model in use returns the provider to its default.
- A custom model uses the same request path as the listed ones, streaming included. What else it can do (reasoning controls, Text Search, web search) depends on what KOAssistant knows about the id. In this order:
  - **What you set** in `custom_models.lua` (below) always comes first.
  - **What a refused request taught.** When a provider refuses a setting KOAssistant sent to a model, KOAssistant remembers it for that model, and it counts before everything below ([When a provider refuses a setting](#when-a-provider-refuses-a-setting)).
  - **What Test Model found out.** For a model KOAssistant has not tested, [the test](#fetching-and-testing-models) tries what the model does, and that counts before what its provider says.
  - **What the provider says about the model.** Many providers list more than names: whether a model's reasoning can be turned off, which effort levels it has, whether it takes tools, images and a temperature, how long an answer may be, how much text fits. For a model KOAssistant has not tested, it reads that and sends the model accordingly: where a model always reasons, an action's Off and **Off where possible** give its lowest effort; Text Search is offered where the model takes tools; an answer is never asked to be longer than the model allows.
    - **Where:** your custom providers, the providers marked `*` (Amazon Bedrock aside; the models KOAssistant lists for them included, as it never tested those), and models that are not on KOAssistant's list on Anthropic, OpenRouter, OpenCode Zen and OpenCode Go.
    - **When:** when you pick the model (one or two small requests to that provider, with your key, while Wi-Fi is on; a short notice says "Model capabilities detected"), by itself after the model's first answer, and every time you open **All Models at** the provider. It is never read while you wait for an answer.
    - **How a model is told to reason or not** differs between servers. On a provider marked `*` KOAssistant goes by the provider's documentation, on your own server by the most common way (`reasoning_effort`, with "none" for Off); nobody has tried these, so a setting that is refused there is [left out](#when-a-provider-refuses-a-setting), and **Test Model** finds the way that works.
    - A list that names its models and says nothing more changes nothing. The models KOAssistant tested keep the settings it tested for them. On Ollama, KOAssistant asks your server about a model whenever you pick one.
  - **Where the provider says nothing about the model:** on Anthropic only a dated version counts as the listed model, and any other Claude id that is not on the list (a model newer than your KOAssistant) is sent what every recent Claude accepts: reasoning always on, with an action's Off and **Off where possible** as its lowest effort, Text Search, and no temperature. On the other providers an id that starts like a known model (a dated version, for example) is treated like it.

**Advanced: custom_models.lua.** For finer control than the in-app picker gives you, copy `custom_models.lua.sample` to `custom_models.lua` in the plugin folder. It lets you grant or deny capabilities (tools, web search, thinking, reading images) for any model by id prefix, declare a reasoning profile for models KOAssistant doesn't already know, set parameter constraints (forced values such as temperature 1.0, which apply on every provider) and output caps, and place models into speed tiers, all without waiting for a plugin update. It also covers custom-provider models (target them with the `custom_<name>` provider id) and says how their requests turn reasoning on and off (six ways, each shown in the sample). Your entries win over the built-in lists and over what providers report, and updates keep the file. The full format: [Advanced Configuration and Development](Advanced-Configuration-and-Development).

## When a provider refuses a setting

KOAssistant sends each model the settings it knows the model takes. What it knows can be wrong: a model you added that nothing describes, a provider's list that promises more than the model keeps, or a provider that changed a model's rules after your KOAssistant was released. The provider then refuses the request and names the setting. KOAssistant reads that, sends the request again once as the model takes it, and remembers it for that model:

- **Reasoning that cannot be turned off:** Off (an action's, the Quick Answer preset's, **Off where possible** for all models) gives the model's lowest effort from then on, and the model's reasoning rows no longer offer Off.
- **A reasoning level the model lacks:** the nearest level it has is sent.
- **No reasoning setting at all:** none is sent.
- **The required lookup of Text Search** (where the text is searched [before the answer](Reasoning-Web-Search-and-Text-Search#the-search-in-detail), each round requires the model to call a tool): the model is asked without the requirement and decides for itself whether to search.
- **A temperature:** it is left out.
- **The tools [Text Search](Reasoning-Web-Search-and-Text-Search#text-search) works with:** your message is answered without a search, and the model is not offered one from then on (its chip reads **Text N/A**).
- **The running count of the newest Claude models' thinking** ([Viewing the reasoning](Reasoning-Web-Search-and-Text-Search#what-each-model-can-do)): it is left out, and the window keeps its waiting dots until the answer starts.
- **A lookup sent back without its reasoning.** Some models that reason while they search the text want that reasoning back, together with what the lookup found. It is sent along from then on.

A short line at the top of the screen says what changed, once ("This model always reasons: Off now sends its lowest level."); the last two change no answer and go without a line. Every later request to that model is right the first time, after a restart too. A request is sent again at most once for each of these settings; a second refusal of the same kind, and a refusal that names none of them, is shown as the provider wrote it.

On your own server, and on a provider marked `*`, one more thing is tried, because [how a model is told to reason](#custom-models) is not tested there. A request with a reasoning setting that is refused in other words ("Bad request"), or refused again, goes out once more without that setting. If it is answered, the model is sent none from then on, and the line says so ("This model takes no reasoning setting: none is sent now."). If it is refused too, you see the provider's words and nothing is remembered.

A message that could search the text gets one more chance: when the provider refuses it and does not say why, it is asked once without the search. If that is answered, a line says "The search was refused, so this answer is without it." Nothing is remembered for good, as the reason is not known: a search you turned on yourself is tried again with your next message. When such a refusal comes after something was looked up, the answer is written from what was found. The key, the account, a busy server and a limit that says when it ends are shown as they are.

An image is not sent again: a model that refuses one is remembered as reading none, and KOAssistant asks before the next ([Models that read images](Select-from-Page-Image#models-that-read-images)).

What was learned stays on your device, is kept for the exact model id, and counts for the models on KOAssistant's own list too. Only your own `custom_models.lua` comes before it. To see it or undo it, open the provider's page (**Settings → Model & Keys → Providers & Keys**, then the provider): **Forget Refused Settings (N)…** is there while something is remembered. It lists each model with what it refused and asks before it forgets; after **Forget** the next request tries the settings again. The [page of a model](#about-this-model) names what was learned too.

## Favorite models

Long-press a model in any model list (**Settings → Model & Keys → Model**, the Quick Settings model button, **More models…** in an action's long press, **Another Model…** on an action's page, the tier screens) and tap **♥ Add to Favorites** or **Remove from Favorites**. ♥ marks a favorite (★ marks a model you added). Favorites take the first model buttons in the long press of every action and of **Send**, in the order you added them (there are up to three model buttons: your favorites, then your recent picks, then your provider's fast model). **More models…** lists all of them first, and the model button (first in the highlight menu by default; the dictionary window can show it too) switches between them. The long press of an action and the model button are on [Actions and Menus](Actions-and-Menus#a-long-press-on-an-action).

**From inside a chat:** the chat window's gear and the Reply box's gear start with the chat's model. Its list has two tabs: a pick under **For this chat** is that chat's model alone and your own model stays; a pick under **Global** is your model from now on, and the chat follows it ([Chat Windows](Chat-Windows#the-gear-menu)).

## Default models

Every provider comes with a default model, and you can set another one of its models in its place.

**To set your default:** open the provider's models (**Settings → Model & Keys → Model**, then the provider), **long-press** any of them (built-in or added) and tap **Set as Default for** the provider.

**How defaults work:**
- The default is marked "(default)": the first model in the built-in list, until you set another by long-press.
- Once you have set one, the model the provider came with is marked "(original default)".
- When a provider is selected without a model being picked (the Quick Settings provider list does this), its default is used.

**To clear your default:** long-press it and tap **Remove as Default for** the provider. The provider goes back to its original default.

### Current default models

The first model in each provider's list is its default. These tables are generated from the plugin's model lists (`koassistant/request/model_lists.lua`) when the page is published, so they match the code. "Also listed" is the rest of the built-in list in the menu's order; the routers list a few ids, and [All Models at …](#fetching-and-testing-models) shows the whole catalog.

<!-- generated: defaults -->
| Provider | Default | Also listed |
|----------|---------|-------------|
| **Anthropic** | `claude-sonnet-5-6` | `claude-opus-5-6`, `claude-fable-5-2`, `claude-haiku-5-5`, `claude-sonnet-5-5`, `claude-opus-5-5`, `claude-fable-5-1` |
| **OpenAI** | `gpt-6.1-terra` | `gpt-6.2-sol`, `gpt-6.3-astra`, `gpt-6-luna`, `gpt-5.6-terra`, `gpt-6.1-sol`, `gpt-6.2-astra`, `gpt-5.6-luna` |
| **OpenAI Subscription** | `gpt-6-luna` | `gpt-6.1-sol`, `gpt-6-astra`, `gpt-6.1-terra`, `gpt-6-sol`, `gpt-5.6-luna` |
| **DeepSeek** | `deepseek-flash` | `deepseek-v4-pro` |
| **Gemini** | `gemini-4-hydrogen` | `gemini-4-carbon`, `gemini-4-neon`, `gemini-3.5-flash-lite`, `gemini-3.8-flash`, `gemini-3.1-flash-lite` |
| **Groq** | `openai/gpt-oss-120b` | `openai/gpt-oss-20b`, `qwen/qwen3.8-27b` |
| **Mistral** | `mistral-large-4` | `mistral-large-latest`, `mistral-medium-latest`, `mistral-small-latest`, `ministral-14b-latest`, `ministral-8b-latest`, `ministral-3b-latest` |
| **xAI** | `grok-4.7` | `grok-4.6`, `grok-4.5`, `grok-4.3`, `grok-4.20-0309-non-reasoning`, `grok-4.20-0309-reasoning` |
| **OpenRouter** | `anthropic/claude-sonnet-5.6` | `anthropic/claude-opus-5.6`, `anthropic/claude-fable-5.2`, `anthropic/claude-haiku-5.5`, `anthropic/claude-sonnet-5.5`, `anthropic/claude-opus-5.5`, `anthropic/claude-fable-5.1`, `openai/gpt-6.1-terra`, `openai/gpt-6.2-sol` and 35 more |
| **Perplexity** | `perplexity/sonar` | `openai/gpt-6-luna`, `openai/gpt-6.2-sol`, `openai/gpt-6.1-sol`, `openai/gpt-6.1-terra`, `anthropic/claude-sonnet-5-6`, `anthropic/claude-sonnet-5-5`, `anthropic/claude-haiku-5-5`, `google/gemini-3.8-flash` and 2 more |
| **Z.AI** | `glm-5.2` | `glm-5.4`, `glm-5.3`, `glm-5.3-flash`, `glm-5.3-flashx`, `glm-5.1`, `glm-5`, `glm-5-turbo`, `glm-4.7` and 1 more |
| **Cohere** | `command-a-plus-05-2026` | `command-a-reasoning-08-2025`, `command-r7b-12-2024` |
| **Kimi** | `kimi-k3` | `kimi-k3.1-pro`, `kimi-k3.1-pro-highspeed` |
| **Qwen** | `qwen4-max` | `qwen3.8-flash`, `qwen3.8-max`, `deepseek-v4.1-flash-1017`, `kimi-k3.1-pro` |
| **Ollama** | `llama4` | `llama3.3`, `llama3.3:70b`, `llama3.2`, `llama3.2:3b`, `qwen3.5`, `qwen3`, `qwen3:8b`, `qwen3:32b` and 12 more |
| **Fireworks** | `accounts/fireworks/models/deepseek-v4p1-flash` | `accounts/fireworks/models/glm-5p3`, `accounts/fireworks/models/glm-5p3-flash`, `accounts/fireworks/models/kimi-k3p1-pro`, `accounts/fireworks/models/kimi-k3`, `accounts/fireworks/models/minimax-m3p1-flash`, `accounts/fireworks/models/minimax-m3`, `accounts/fireworks/models/qwen3p8-max` |
| **NVIDIA** | `nvidia/nemotron-3.5-super-vl-120b-a12b` | `nvidia/nemotron-3-ultra-550b-a55b`, `nvidia/nemotron-3.5-bolt-e4b`, `nvidia/nemotron-3-nano-omni-30b-a3b-reasoning`, `stepfun-ai/step-5-preview` |
| **OpenCode Zen** | `deepseek-v4.1-flash` | `deepseek-v4-pro`, `glm-5.3-flash`, `glm-5.3`, `kimi-k3`, `qwen3.8-flash`, `minimax-m3`, `qwen3.6-plus`, `mistral-large-4` |
| **OpenCode Go** | `kimi-k3` | `hy4`, `longcat-2.5`, `minimax-m3`, `glm-5.3-flash`, `glm-5.3`, `mimo-v2.6-pro`, `mimo-v2.6-flash`, `hy4-flash` and 5 more |
| **A2Agent** | `deepseek-v4.1-flash-1017` | `deepseek-v4-flash`, `deepseek-v4-pro`, `deepseek-v4.1-flash`, `glm-5.3`, `glm-5.3-flash`, `kimi-k3`, `qwen4-max`, `qwen3.8-max` and 4 more |
| **Together** | `deepseek-ai/DeepSeek-V4.1-Flash-1017` | `zai-org/GLM-5.2`, `moonshotai/Kimi-K3.1-Pro`, `deepseek-ai/DeepSeek-V4.1-Flash` |
| **NanoGPT** | `z-ai/glm-5.4` | `z-ai/glm-5.3-flash`, `anthropic/claude-haiku-5.5`, `anthropic/claude-sonnet-5.6` |
<!-- /generated: defaults -->

A few of these ids come with conditions:

- **OpenAI Subscription:** the Terra, Sol and Astra models need a paid ChatGPT plan; a free account is refused with a note saying so.
- **Gemini:** `gemini-4-hydrogen` is the default since December 2026 and answers on a free key; `gemini-4-carbon` and `gemini-4-neon` are paid only. `gemini-3.6-flash` left the list (Google still serves it, so a saved pick of it stays). `gemini-4-argon` left the list (Google answers it with Carbon from December 15, 2026): a saved pick of it is sent as `gemini-4-carbon`. The 2.5 models left the list (Google serves them only to accounts that used them before, and is retiring them): a saved pick of `gemini-2.5-pro` is sent as `gemini-3.8-flash` and one of `gemini-2.5-flash` as `gemini-3.5-flash-lite`. Since 2026-10-08 Google answers `gemini-3.7-flash` with 3.8 Flash and `gemini-3.5-flash` with 3.6 Flash, so a setting that names either moves to `gemini-3.8-flash`, with a one-time note.
- **Ollama:** the menu lists the models installed on your server, not this list. `llama4` is the default when it is installed, otherwise your server's first installed model.
- **OpenCode Zen:** the list holds the open-weight models a new workspace serves (October 2026). The OpenCode console's Models tab decides which models a workspace may use, and a model switched off there answers "Model access is disabled"; on a new workspace the older versions are off, so `deepseek-v4-flash` (the previous default), `glm-5.2`, `glm-5.1`, `minimax-m2.7`, `minimax-m2.5`, `qwen3.5-plus` and `qwen3.8-max` left the list. A saved default moves to `deepseek-v4.1-flash` with a one-time note; a model you picked yourself keeps working where it is enabled, and **All Models at OpenCode Zen…** lists what your workspace serves.
- **OpenCode Go:** `deepseek-v4-pro` needs an opt-in at the OpenCode console, and `deepseek-v4.1-flash`, which took the place of `deepseek-v4-flash` in Go's catalog, was not verified by a request (the maintainer has no Go subscription). A saved pick of `deepseek-v4-flash` or `deepseek-v4-flash-vision-exp` moves to `deepseek-v4.1-flash` with a one-time note. The two `muse-spark` contributor models left Go's catalog in December 2026: a saved pick of one moves to `kimi-k3`, the default.

The community hosts ship short built-in lists (the first id is the default). Some of these ids were never confirmed with a request, since the maintainer has no key for these providers; if the first request fails, fetch the live list.

<!-- generated: community -->
| Provider | Built-in list |
|----------|---------------|
| **SambaNova** | `gpt-oss-120b`, `GLM-5.3`, `MiniMax-M3.1-Flash`, `gemma-4-31B-it` |
| **Requesty** | `openai/gpt-6-luna`, `openai/gpt-5.5`, `openai/gpt-5.4`, `anthropic/claude-sonnet-5-6`, `anthropic/claude-opus-5-6`, `anthropic/claude-fable-5.2`, `anthropic/claude-haiku-5-5`, `anthropic/claude-sonnet-5-5` and 5 more |
| **Doubao** | `doubao-seed-2-1-pro-260915`, `doubao-seed-2-2-turbo-261215`, `doubao-seed-2-1-lite-260915` |
| **Cerebras** | `gpt-oss-120b`, `qwen-3.8-27b` |
| **MiniMax** | `MiniMax-M3`, `MiniMax-M4`, `MiniMax-M3.1-Flash` |
| **DeepInfra** | `deepseek-ai/DeepSeek-V4.1-Flash`, `deepseek-ai/DeepSeek-V4-Pro`, `zai-org/GLM-5.4`, `meta-llama/Llama-3.3-70B-Instruct-Turbo` |
| **Novita AI** | `deepseek/deepseek-v4.1-flash`, `deepseek/deepseek-v4-pro`, `zai-org/glm-5.4` |
| **Hyperbolic** | `deepseek-v4.1-flash`, `glm-5.3-flash` |
| **Nebius Token Factory** | `deepseek-ai/DeepSeek-V4.1-Flash-1017`, `zai-org/GLM-5.4`, `zai-org/GLM-5.3-Flash` |
| **Chutes** | `deepseek-ai/DeepSeek-V4.1-Flash-1214-TEE`, `Qwen/Qwen3.8-27B-TEE`, `zai-org/GLM-5.4` |
| **Featherless** | `Qwen/Qwen3.8-27B`, `deepseek-ai/DeepSeek-V4.1-Flash-1214`, `Qwen/Qwen3-32B` |
| **Vercel AI Gateway** | `openai/gpt-6-luna`, `anthropic/claude-sonnet-5.6`, `anthropic/claude-haiku-5.5`, `deepseek/deepseek-v4.1-flash`, `openai/gpt-5.5`, `anthropic/claude-sonnet-5` |
| **TrustedRouter** | `deepseek/deepseek-v4.1-flash`, `anthropic/claude-sonnet-5.6` |
| **AI API (aiapi.network)** | `glm-5.3-flash`, `glm-5.4` |
| **Amazon Bedrock** | `deepseek.v3.2`, `openai.gpt-oss-120b-1:0`, `openai.gpt-oss-20b-1:0`, `amazon.nova-pro-v1:0`, `global.amazon.nova-2-lite-v1:0`, `amazon.nova-micro-v1:0`, `global.anthropic.claude-sonnet-5-6`, `global.anthropic.claude-sonnet-5` and 7 more |
<!-- /generated: community -->

> **Note:** OpenRouter, Requesty, Together, Fireworks and SambaNova use provider-prefixed or vendor-specific model IDs (`anthropic/claude-sonnet-5.6` on OpenRouter, `deepseek-ai/DeepSeek-V4.1-Flash-1017` on Together); see the provider's own catalog for exact strings, or tap **All Models at** the provider under its models. The routers spell the same model differently: `anthropic/claude-sonnet-5.6` and `x-ai/grok-4.3` on OpenRouter, `anthropic/claude-sonnet-5-6` and `xai/grok-4.3` on Requesty. Fireworks ids live under `accounts/fireworks/models/` and write a version's dots as "p" (`glm-5p3` is GLM-5.3).

### When a default changes

- **A model you picked stays**, also after it leaves the list, as long as the provider still serves it. Claude Haiku 4.5, Sonnet 4.6 and Opus 4.8, and GPT-5.6 Sol, GPT-5.5 and the three GPT-5.4 models on the OpenAI API left the picker in v0.24.0, Claude Sonnet 5 and Opus 5 in v0.27.0; they keep working if you picked them.
- **If you never picked a model** for a provider, you move to its new default at the next start, with a one-time note.
- **A model the provider no longer serves** moves to its replacement even if you picked it, with a one-time note, and tiered actions use models that answer. A favorite, a model pinned to an action or a tier, or a preferred default that still names it is sent as the replacement too. Examples: Perplexity's old Sonar ids (to `perplexity/sonar`), the OpenAI Subscription's GPT-5.4 models, `gpt-5.5` and `gpt-5.6-terra`, Mistral's Magistral and Codestral, and models retired on NVIDIA, Groq (Compound, Compound Mini), Fireworks, Together, OpenCode Zen and OpenCode Go.

## Model speed tiers

Beyond your single default model, KOAssistant ranks each provider's models into five speed and cost tiers:

| Tier | Meaning |
|------|---------|
| **Frontier** | Most capable premium models: expensive, and used only when you ask for this tier |
| **Flagship** | The provider's most capable general-purpose model |
| **Standard** | Balanced performance and cost |
| **Fast** | Optimized for speed and lower cost |
| **Ultrafast** | Smallest and cheapest models for basic tasks |

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model-tiers.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/model-tiers.png" width="360" alt="Anthropic's model tiers: a model for each, Fast set to a pick of your own"></a><br>
<sub>KOAssistant 0.26.0</sub>

What uses them:

- **Actions with a speed hint.** Translate, Quick Define and Quick Explain use the fast model of your current provider. Only the model changes; the prompt and the other settings stay. You can give any action such a speed: **Model → Fast** on its page ([Actions and Menus](Actions-and-Menus#an-actions-page)), and **Settings → Model & Keys → Faster Models for Quick Actions** (on by default) turns speed hints off everywhere.
- **The Quick Answer preset's Model** (in **Settings → AI Answers → Quick Answer**). **Fastest for provider** takes the first of ultrafast, fast, standard and flagship that the provider has; a tier mode uses that tier ([Contexts and Chat](Contexts-and-Chat)).
- **The fast-model button** in the long press of an action.

A named tier is exact: when your provider has no model for it, the request keeps your current model. Tiers never switch providers, except through a global pin (below). Frontier is never chosen automatically.

**Tier Models** on a provider's page (**Settings → Model & Keys → Providers & Keys**, then the provider) remaps that provider's tiers to your preferred models. Each row shows a tier and its model ("Fast: claude-haiku-5-5", with "(custom)" when it is your pick); a tier's list offers **Default** (the built-in pick) and the provider's models, built-in and custom; **Reset all tiers to defaults** undoes your picks, and **About tiers** explains. The other way round, a long press on a model has **Tier**, where you tick the tiers that are to use it. Your picks win over `custom_models.lua`, which wins over the built-in picks, and the model list's tier tags follow them.

For a pin that overrides the tier system everywhere (not just one provider), **Settings → Model & Keys → Tier Models (Global)** locks a tier to one specific provider and model for every tier-hinted request. A pin applies only when an action or Quick Answer asks for a speed tier, and only to that request; normal chats and the models you pick are never affected. Each tier reads "Follow active provider" (the default) or the pinned provider and model, and **Clear all pins** removes them. An unusable pin (missing key) is ignored automatically. A provider's **Tier Models** names the global pins that outrank it.

Meta-routers (OpenRouter, Requesty, OpenCode Zen, OpenCode Go, A2Agent, NanoGPT, Perplexity) ship without curated tier placements, because a router ladder would hop vendors on a speed hint; so do Cerebras, MiniMax, DeepInfra, Novita AI, Hyperbolic, Nebius Token Factory, Chutes, Featherless, Vercel AI Gateway, TrustedRouter and AI API (aiapi.network). You can add your own with **Tier Models** or `custom_models.lua`, custom providers included.

### Current tier picks

The built-in picks, generated from the plugin's tier table when the page is published. An empty Frontier cell means the provider has no frontier-class model; a provider without a row has no curated placements (the routers and the community hosts, as above).

<!-- generated: tiers -->
| Provider | Frontier | Flagship | Standard | Fast | Ultrafast |
|----------|----------|----------|----------|------|-----------|
| **Anthropic** | `claude-fable-5-2` | `claude-opus-5-6` | `claude-sonnet-5-6` | `claude-haiku-5-5` | `claude-haiku-5-5` |
| **OpenAI** | `gpt-6.3-astra` | `gpt-6.2-sol` | `gpt-6.1-terra` | `gpt-6-luna` | `gpt-6-luna` |
| **OpenAI Subscription** | `gpt-6-astra` | `gpt-6.1-sol` | `gpt-6-luna` | `gpt-6-luna` | `gpt-6-luna` |
| **DeepSeek** |  | `deepseek-v4-pro` | `deepseek-flash` | `deepseek-flash` | `deepseek-flash` |
| **Gemini** | `gemini-4-carbon` | `gemini-4-hydrogen` | `gemini-4-hydrogen` | `gemini-3.5-flash-lite` | `gemini-3.5-flash-lite` |
| **Groq** |  | `openai/gpt-oss-120b` | `openai/gpt-oss-120b` | `openai/gpt-oss-20b` | `openai/gpt-oss-20b` |
| **Mistral** |  | `mistral-large-4` | `mistral-large-4` | `ministral-14b-latest` | `ministral-3b-latest` |
| **xAI** |  | `grok-4.7` | `grok-4.20-0309-non-reasoning` | `grok-4.20-0309-non-reasoning` | `grok-4.20-0309-non-reasoning` |
| **Z.AI** |  | `glm-5.4` | `glm-5` | `glm-5-turbo` | `glm-4.7-flash` |
| **Cohere** |  | `command-a-plus-05-2026` | `command-a-plus-05-2026` | `command-r7b-12-2024` | `command-r7b-12-2024` |
| **Kimi** |  | `kimi-k3.1-pro` | `kimi-k3` | `kimi-k3` | `kimi-k3` |
| **Qwen** |  | `qwen4-max` | `qwen3.8-flash` | `qwen3.8-flash` | `qwen3.8-flash` |
| **Ollama** |  | `llama4` | `llama3.3` | `llama3.2:3b` | `tinyllama` |
| **Fireworks** |  | `accounts/fireworks/models/glm-5p3` | `accounts/fireworks/models/deepseek-v4p1-flash` | `accounts/fireworks/models/deepseek-v4p1-flash` | `accounts/fireworks/models/deepseek-v4p1-flash` |
| **NVIDIA** |  | `nvidia/nemotron-3-ultra-550b-a55b` | `nvidia/nemotron-3.5-super-vl-120b-a12b` | `nvidia/nemotron-3.5-bolt-e4b` | `nvidia/nemotron-3.5-bolt-e4b` |
| **Together** |  | `zai-org/GLM-5.2` | `deepseek-ai/DeepSeek-V4.1-Flash-1017` | `deepseek-ai/DeepSeek-V4.1-Flash-1017` | `deepseek-ai/DeepSeek-V4.1-Flash-1017` |
| **SambaNova** |  | `gpt-oss-120b` | `gpt-oss-120b` | `gpt-oss-120b` | `gpt-oss-120b` |
| **Doubao** |  | `doubao-seed-2-1-pro-260915` | `doubao-seed-2-1-pro-260915` | `doubao-seed-2-1-lite-260915` | `doubao-seed-2-1-lite-260915` |
<!-- /generated: tiers -->

- **Claude Haiku 5.5** is Anthropic's fast and fastest model, so Translate, Quick Define and Quick Explain run on it when they use the faster model, still with reasoning off. It reads up to 1M tokens (Haiku 4.5: 200K) and costs $0.10 / $0.50 per million tokens, five times that for a request whose prompt passes 100K tokens.
- **`gpt-6-luna`**, the cheapest OpenAI model, is the fast and fastest pick of OpenAI (it replaced GPT-5.6 Luna and GPT-5.4 nano) and of the OpenAI Subscription.
- The Anthropic, OpenAI and OpenAI Subscription model lists read in this order: the default, then the flagship, frontier and fast picks, then one previous version per line.
- Ollama's picks are model names your server may not have installed; point them at installed models with **Tier Models** on its page.

## Provider settings

A few providers have a setting of their own. It stands on the provider's page: **Settings → Model & Keys → Providers & Keys**, then the provider.

- **Region of Z.AI:** International (`api.z.ai`, the default) or China (`open.bigmodel.cn`). The same API key works on both.
- **Search Engine of Z.AI:** the engine Z.AI's web search uses: Jina (international, the default), Bing (international), or Quark, Sogou, Pro and Basic (Chinese web). The international engines return much better sources for non-Chinese queries.
- **Region of Qwen:** International (Singapore, the default), China (Beijing) or US (Virginia). Keys are region-specific and not interchangeable.
- **Region of Kimi:** International (`api.moonshot.ai`, the default) or China (`api.moonshot.cn`). Keys are not interchangeable between the two platforms.
- **Region of Amazon Bedrock:** the AWS region whose Bedrock runtime answers (US East (N. Virginia) by default, 13 others). A key works in the region it was made for, and a model must be enabled there. A `base_url` in `configuration.lua` overrides it.

Set the region to the one your key was made for. When one of these four providers refuses your key, the error names the region the request went to. **All Models at** the provider and **Test Model** follow the region and name it too.

**Settings → Model & Keys → Content Filter** is one setting for all providers: Least strict (the default) or Provider default. Some providers let a request loosen their content filter, which can block an answer about a violent or sexual passage in a book (the reply then arrives empty, with the reason named) or refuse a picture of one. Least strict asks for the loosest filter each of them offers: Gemini's four adjustable filter categories off, for answers and pictures; OpenAI's low moderation, for pictures; and on Replicate a listed model's highest tolerance, or its safety checker off. Provider default sends none of this. The other providers have no such setting, and what a provider always blocks stays blocked. The same row is under **Settings → Images** ([Image Generation](Image-Generation#choosing-the-provider-and-model)).

## Provider quirks

What KOAssistant does differently per provider, mostly on its own. When the current model accepts only one temperature or none, **Settings → AI Answers → Temperature** says so ("fixed by this model" or "ignored by this model").

- **Amazon Bedrock:** the Converse API with a Bedrock API key as the bearer (not an AWS access key); answers arrive whole (no streaming yet); the reasoning settings do not reach it; consecutive messages of one role are folded into one turn, which Converse requires; **All Models at Amazon Bedrock…** reads the control plane of the region set.
- **Anthropic:** temperature capped at 1.0; adaptive or extended thinking forces it to exactly 1.0. Claude Opus 4.7, 4.8, 5, 5.5 and 5.6, Sonnet 5, 5.5 and 5.6, Fable 5, 5.1 and 5.2 and Haiku 5.5 reject all sampling parameters (temperature is stripped entirely). Sonnet 5.5 cannot switch thinking fully off, so Off sends Anthropic's lowest setting, which does not think on ordinary questions. Sonnet and Opus 5.6 and 5.5 and Fable 5.1 and 5.2 refuse a forced tool call, so Text Search asks them without the force (here and through OpenRouter). Prompt caching is automatic and gives up to 90% savings on repeated context ([Artifacts and Caching](Artifacts-and-Caching#prompt-caching)).
- **OpenAI:** GPT-5.x and GPT-6 models accept only temperature 1.0; newer models use `max_completion_tokens`. **Native web search** rides the Responses API (`/v1/responses`) for capable models; Chat Completions has no native search, so a web-search request on an unsupported model simply runs without it. GPT-6 models reason by default.
- **Gemini:** uses the "model" role instead of "assistant"; thinking uses the camelCase REST format: 2.5 models use `thinkingBudget` (0 = off, -1 = dynamic, 128-24576 = specific), 3.x models and the Gemini 4 models (Carbon, Neon, Hydrogen) use `thinkingLevel` and get no temperature (Google deprecated sampling parameters for Gemini 3, and Gemini 4 ignores them). Web search uses Google Search grounding (on free keys web search does not work, nor does Text Search with 3.x models: [Free tiers](#free-tiers)). Streaming may arrive in larger chunks than with other providers (cosmetic). Google's adjustable content filters are off for KOAssistant's requests by default, so that book passages are not blocked (**Settings → Model & Keys → Content Filter**).
- **Ollama:** local only; NDJSON streaming (not SSE). For a server on another machine, add it with the **Server** row on Ollama's page ([Ollama](#ollama)), or set the endpoint in `configuration.lua`.
- **OpenRouter:** requires an HTTP-Referer header (handled automatically); web search uses OpenRouter's own Exa integration via the `:online` suffix ([Meta-providers](#meta-providers)).
- **Requesty:** OpenAI-compatible model router; uses `provider/model` naming (e.g. `openai/gpt-6-luna`); its default was `openai/gpt-4o-mini` until OpenAI announced its shutdown for January 14, 2027, and a setting that names it moves to `openai/gpt-6-luna`, the replacement OpenAI names; sends optional HTTP-Referer and X-Title headers (handled automatically).
- **A2Agent:** gateway to DeepSeek, GLM, Kimi, Qwen and MiniMax models; reasoning follows each model's own settings (GLM models always reason, so **Off where possible** gives their lowest level); no web search; Text Search on every listed model (its Qwen models refuse a forced tool call while they reason, so Text Search asks them without the force).
- **NanoGPT:** uses `company/model` naming (e.g. `z-ai/glm-5.4`). The reasoning settings reach the listed models; the two GLM models and Claude Sonnet 5.6 always reason, so **Off where possible** gives them their lowest level. GLM 5.3 Flash, the cheapest of them, reasons for a long time when left to itself (often ten to thirty seconds before the answer starts, now and then several minutes); with Low picked for it under **Settings → AI Answers → Reasoning → By Model** the answer starts in a second or two. Claude Sonnet 5.6 reads no pictures there. A model you add yourself is sent no reasoning setting: many that can reason are listed twice, and the ID that ends in `:thinking` thinks before it answers. The highest temperature GLM 5.3 Flash takes there is 1.0. No web search.
- **Cohere:** uses the v2/chat endpoint with a different response format. X-Rays work on Cohere, Command R7B and Command A included: KOAssistant knows each model's output limit and retries once at the limit Cohere names.
- **DeepSeek:** `deepseek-flash` (DeepSeek's new name for the V4 flash model; `deepseek-v4-flash` still works) and `deepseek-v4-pro` both support a `thinking` toggle (on by default); 1M context with up to 384K output; controlled by the reasoning stance or a per-model override ([Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search)). Text Search runs with thinking off (DeepSeek refuses its forced lookups while thinking). Web search is DeepSeek's own and works on `deepseek-flash` (under its old name too), not on `deepseek-v4-pro`; with thinking on, a search is DeepSeek's deeper, slower kind ([Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search)).
- **xAI:** Grok models (4.5, 4.6 and 4.7: 500K context; 4.3 and 4.20: 1M); native **live web search** rides the Responses API (`/v1/responses`) for capable Grok models; the reasoning toggle is baked into some slugs (`grok-4.20-...-reasoning` vs `-non-reasoning`); Grok 4.5, 4.6 and 4.7 cannot turn reasoning off.
- **Z.AI:** regional endpoints ([Provider settings](#provider-settings)); GLM-4.7 and later think through the `thinking` param (on by default; it must be explicitly disabled), and the temperature is sent as 1.0 while they think. GLM-5.x is the current flagship generation, and GLM-5.3 and GLM-5.4 always think (it cannot be turned off). Web search uses a chat-wire tool with a pickable engine; no Text Search.
- **Qwen:** Qwen4-Max and the 3.8 and 3.5 models reason by default; **Off where possible** and an action's reasoning off turn it off (`enable_thinking=false`), and Text Search works on every listed model, with reasoning off during the lookups. `qwen3.5-plus` left the list ahead of its retirement on January 19, 2027: a setting that names it moves to `qwen3.8-flash`, the replacement Qwen names, with a one-time note. `qwen3.5-flash` left it too: Qwen stops selling it to new accounts on December 30, 2026 and takes it offline on March 1, 2027, and an account that already uses it keeps a saved pick of it until then. `qwen3.8-flash` is now the Standard, Fast and Ultrafast pick. A setting that names `qwen3-max` or `qwen3-coder-plus` moves to `qwen3.8-max`, and `qwen-turbo` to `qwen3.8-flash`, with a one-time note. Web search uses DashScope's own search, which reports no sources, so Show Sources stays empty. A temperature of 2.0 is sent as 1.9 (DashScope refuses 2.0). Keys are tied to their region ([Provider settings](#provider-settings)).
- **Kimi:** `kimi-k3` accepts only temperature 1 while it thinks, so that is what it gets, and no temperature when reasoning is off. A saved pick of `kimi-k2.6` (which Moonshot retires in late December 2026), `kimi-k2.6-thinking` or `kimi-k2-turbo-preview` is sent as `kimi-k3`. Keys are tied to their platform ([Provider settings](#provider-settings)).
- **NVIDIA:** no web search (NVIDIA's API provides none); no Text Search on the listed models since NVIDIA retired the one that could do it (2026-09-01); answers from its Nemotron models run up to 32,768 tokens by default. NVIDIA retires hosted models on short notice, and its catalog lists more models than it serves ([Free tiers](#free-tiers)): `openai/gpt-oss-20b`, the fast pick until then, ended on November 18, 2026, and a setting that names it is sent as `nvidia/nemotron-3.5-bolt-e4b`.
- **Fireworks:** ids live under `accounts/fireworks/models/` with a version's dots written as "p"; GLM-5.3 cannot turn reasoning off there, so Off gives it its lowest level.
- **Doubao:** Volcano Engine may require a date-suffixed snapshot or endpoint id; check the exact string in its console.
- **OpenCode Zen and OpenCode Go:** both send the conversation header OpenCode requires (`x-opencode-session`, carrying the chat's id). One account key works for both, entered under `opencode` and `opencode_go`. GPT, Claude and Gemini ids use other OpenCode endpoints and are not supported yet. Qwen 3.8 Flash, and on Go also Qwen 3.8 Max and 3.7 Plus, refuse a forced tool call while they reason, so Text Search asks them without the force.
- **Perplexity:** runs on Perplexity's Agent API. Perplexity serves its own Sonar model and other companies' models (GPT, Claude, Gemini, Grok and more) on one key; the model list holds a few of them, with `perplexity/sonar` as the default, and **All Models at Perplexity…** lists the rest. Web search is on by default here. With web search on, the model answers inside Perplexity's `fast` search preset, so it searches and cites its sources, as picking a model in Perplexity's own app does; with web search off it answers without a search. The answer's sources list only what it cites; **Show Sources** lists everything found. A setting that still names an old Sonar model (`sonar`, `sonar-pro`, `sonar-reasoning-pro`, `sonar-deep-research`) moves to `perplexity/sonar`, with a one-time note. Perplexity's research presets (`low`, `medium`, `high`, which pick their own model) are not in the list but still work if typed in as a custom model; a preset always searches, so with web search off the request goes to `perplexity/sonar` without a search instead. Web search is reported as used only when results came back. Two Grok models (`xai/grok-4.20-reasoning` and `xai/grok-4.20-multi-agent`) refuse the preset's settings, so they answer on their own and search only when they decide to. **Test Model** checks that it answers, and nothing more.
- **Models that cannot turn reasoning off:** **Off where possible** and the Quick chip give them their lowest level instead. Among them: GPT-6.3 Astra, GPT-6.2 Sol and Astra, GPT-6.1 Sol and GPT-6 Astra, Claude Sonnet 5.6, Opus 5.6, Opus 5.5, Fable 5 and Fable 5.2, the Gemini 4 models, Gemini 3.8 Flash, 3.6 Flash and 3.1 Pro, GLM-5.3, GLM-5.4 and Grok 4.5 to 4.7; through Fireworks, GLM-5.3; through OpenRouter, Claude Sonnet and Opus 5.6 and 5.5, Fable 5 and Fable 5.2, GPT-6.3 Astra, GPT-6.2 Sol and Astra, the Gemini 4 models, Grok 4.6, Qwen3.8 Max and gpt-oss; through Requesty, Claude Fable 5 and Sonnet and Opus 5.6 and 5.5. Reasoning from models that end their thinking with a bare `</think>` (Qwen3 Thinking, DeepSeek R1 on some hosts) goes to the reasoning view, not the answer. Per-model details: [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search).

## Meta-providers

**OpenRouter** is a "meta-provider" that routes requests to 500+ different backend providers (Anthropic, OpenAI, Google, xAI, Perplexity and others). This architecture has implications. (KOAssistant treats Requesty, OpenCode Zen, OpenCode Go, A2Agent, NanoGPT and Perplexity as routers too, without curated speed tiers; the notes below are about OpenRouter.)

**What OpenRouter normalizes (consistent for KOAssistant):**
- **Response format:** always OpenAI-compatible (`choices[0].message.content`).
- **Web search:** with the `:online` suffix, OpenRouter uses its **own Exa search** integration, not the underlying provider's. Web search detection via `url_citation` annotations works consistently.
- **Error format:** standardized error responses.

**What varies (backend differences KOAssistant can't control):**
- **Streaming behavior:** providers send chunks at different rates and sizes. Some stream smoothly, others may appear choppy or "flashing".
- **Response latency:** backend providers have different speeds.
- **Model-specific quirks:** some models (Perplexity's, for example) return structured data that may need special handling.

**Troubleshooting OpenRouter:**
- If streaming appears choppy or unusual, it's likely the backend provider's characteristic, not a KOAssistant bug.
- Try a different underlying model (switch from `x-ai/grok-4.3` to `anthropic/claude-sonnet-5.6`, for example).
- If web search causes trouble with a model, turn it off for that chat (the Web chip).
- Perplexity models through OpenRouter work but may stream differently.

**Why one handler works:** KOAssistant uses a single OpenRouter handler because the response format is consistent. The streaming variability is cosmetic and doesn't affect the final response.

## Related

- [Getting Started](Getting-Started): install, add your first key, connect the OpenAI Subscription.
- [Reasoning, Web Search and Text Search](Reasoning-Web-Search-and-Text-Search): reasoning per model, how each provider searches the web, Text Search.
- [Privacy and Data](Privacy-and-Data): what a provider receives, trusted providers and local processing.
- [Advanced Configuration and Development](Advanced-Configuration-and-Development): custom endpoints in `configuration.lua` and the full `custom_models.lua` format.
- [Actions and Menus](Actions-and-Menus): the long press that runs an action once with another model, and the model button.
- [Settings Reference](Settings-Reference): every row of the Model & Keys and Advanced menus.
