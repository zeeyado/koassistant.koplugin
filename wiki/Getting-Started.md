# Getting Started

Get KOAssistant working in about five minutes: install the plugin, restart KOReader, add an API key and run your first action. After that, [Setup, Gestures and Panels](Setup-Gestures-and-Panels) covers the next ten minutes.

## 1. Install the Plugin

Download `koassistant.koplugin.zip` from the latest [release](https://github.com/zeeyado/koassistant.koplugin/releases/latest) (under Assets). To run the latest code from the main branch instead, use Code → Download ZIP on the repository page, or clone it:

```bash
git clone https://github.com/zeeyado/koassistant.koplugin
```

Extract or copy the `koassistant.koplugin` folder into KOReader's plugins folder:

| Platform | Plugins folder |
|----------|----------------|
| Kobo | `/mnt/onboard/.adds/koreader/plugins/` |
| Kindle | `/mnt/us/koreader/plugins/` (the `koreader` folder at the root of the USB drive) |
| Android | `/sdcard/koreader/plugins/` |
| macOS | `~/Library/Application Support/koreader/plugins/` |
| Linux | `~/.config/koreader/plugins/` |

The folder must be named exactly `koassistant.koplugin`, with no nested folder inside it: remove `-main` or a similar suffix if you downloaded the ZIP from the main branch. The result looks like this:

```
koreader
└── plugins
    └── koassistant.koplugin
        ├── _meta.lua
        ├── main.lua
        └── ...
```

> **Tip:** when you install from the main branch by hand, you can delete folders such as `screenshots/`, `tests/` and `wiki/` to save space. Release ZIPs leave them out.

> **This is the only time you install by hand.** After this, KOAssistant updates itself: when a new version is available, you see its release notes with an **Update Now** button. One tap handles everything (download, install, keeping your settings). See [Backups and Updates](Backups-and-Updates).

**Alternative:** [Storefront](https://github.com/ultimatejimmy/storefront.koplugin) or the [App Store plugin](https://github.com/omer-faruq/appstore.koplugin) install KOAssistant from inside KOReader, from releases or from the latest main branch code, with no computer.

## 2. Restart KOReader

KOReader loads plugins when it starts, so restart it once. KOAssistant's menu is then the first row of KOReader's Tools menu: **Tools → KOAssistant**. In this wiki, "Settings" means this menu, so **Settings → Model & Keys → Providers & Keys** means Tools → KOAssistant, its page Model & Keys, and there the row Providers & Keys. To find a row by a word of its name, use **Settings → Search Settings**.

The first time you open KOAssistant (its menu, or one of its actions), the [Setup Wizard](Setup-Gestures-and-Panels#setup-wizard) asks seven short questions: your provider and its key, what may be sent to it, your language, what a long press on a word brings up, a gesture for its two panels, whether your data is backed up automatically, and its icons. You can skip each one or go back to the one before, and the window for the key says where to get one. After an update it checks only what changed.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/setup-wizard.gif" width="360" alt="KOAssistant is tapped in KOReader's Tools menu and the Setup Wizard asks its seven questions: the provider and its key, privacy, the language, a long press on a word, a gesture for the two panels, the automatic backup, the icons. After the restart a tap on the corner opens Quick Actions"></a><br>
<sub>The Setup Wizard, from KOReader's menu to the panel on a corner. KOAssistant 0.27.0</sub>

## 3. Get an API Key

You need an API key from at least one AI provider, or a ChatGPT account ([Option C](#option-c-openai-subscription-device-login)). Some places to start:

| Provider | Cost | Where to get a key |
|----------|------|--------------------|
| Gemini | Free tier (Hydrogen and Flash models) | [aistudio.google.com](https://aistudio.google.com/) |
| Groq | Free tier | [console.groq.com](https://console.groq.com/) |
| Ollama | Free, runs on your own computer | [ollama.com](https://ollama.com/) |
| Anthropic | Pay per use | [console.anthropic.com](https://console.anthropic.com/) |
| OpenAI | Pay per use | [platform.openai.com](https://platform.openai.com/) |
| OpenAI Subscription | Your ChatGPT plan (free accounts included), no key | [Option C](#option-c-openai-subscription-device-login) below |

KOAssistant has 35 built-in providers; [Providers and Models](Providers-and-Models) lists them all with links to get keys.

**Free options in brief:** Groq and Gemini need no card, Ollama needs no key at all, and a free ChatGPT account works through OpenAI Subscription (device login, experimental). OpenRouter, Z.AI and NVIDIA have free allowances too; free tiers change often, and [Providers and Models](Providers-and-Models) has the current limits.

**Already paying?** A ChatGPT plan works here instead of API credits ([Option C](#option-c-openai-subscription-device-login)). A Claude Max or Team plan includes monthly Claude API credits that work here; [Providers and Models](Providers-and-Models) says how to claim them.

## 4. Add Your Key

There are three ways. Use whichever suits you.

### Option A: In Settings

1. Go to **Settings → Model & Keys → Providers & Keys**. If your provider is on the list (Anthropic is, from the start), tap it, then **API Key**. If not, tap **Add Provider…**, open **Makers of Models** (OpenAI, Gemini, DeepSeek and others) or one of the groups below it, and tap it there.
2. The window says where to get a key. Type it, paste it, or let the window read it from a file:
   - **From a file** (the easy way, a key is long): on a computer, save the key in a text file and copy that file to the reader, next to your books. Tap **From a file…**, long-press the file, then **Choose**: the key stands in the window. A file with several keys asks which one.
   - **Pasted from a file opened in KOReader:** start the hold on the key's first character, or its first few characters can be left out ([Troubleshooting](Troubleshooting#api-key-not-valid)).
3. Tap **Save**. KOAssistant keeps the key, so the file can go, and the provider is on the list of those you have set up. Saved keys are shown masked: only their first and last few characters.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/key-from-a-file.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/key-from-a-file.gif" width="360" alt="Add Provider…, its group and a provider are tapped, then From a file…; a text file is long-pressed and chosen, its key stands in the window, and Save puts the provider on the list"></a><br>
<sub>A key read from a text file. KOAssistant 0.27.0</sub>

Your first key also puts its provider in use, so you can start.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/api-keys-menu.png"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/api-keys-menu.png" width="360" alt="Providers & Keys: the providers that are set up, each with how, and Add Provider… below them"></a><br>
<sub>KOAssistant 0.26.0</sub>

### Option B: In apikeys.lua

In the plugin folder, make a copy of `apikeys.lua.sample` named `apikeys.lua`:

```bash
cp apikeys.lua.sample apikeys.lua
```

Edit `apikeys.lua` and add your API key(s):

```lua
return {
    anthropic = "your-key-here",  -- console.anthropic.com
    openai = "",                  -- platform.openai.com
    -- See apikeys.lua.sample for all 35 providers
}
```

Restart KOReader after editing the file: KOAssistant reads it once per session. Updates keep the file. With the file in place before KOAssistant's first start, the [Setup Wizard](Setup-Gestures-and-Panels#setup-wizard) uses the provider your key is for. Later, choose the provider of a key you add in the **Model** row of the KOAssistant menu (or the Provider tile of [Quick Settings](Setup-Gestures-and-Panels#quick-settings)).

> **Note:** keys entered in Settings take priority over keys in the file. Lists of providers show only the ones you have set up (and Ollama, which needs no key), so they stay short. A provider with a key from `apikeys.lua` is among them, and **API Key** on its page says where each key comes from. You can also keep several keys for one provider (for example a free and a paid one) and switch between them; see [Providers and Models](Providers-and-Models).

### Option C: OpenAI Subscription (Device Login)

Works with any ChatGPT account that has Codex access, **including free accounts** (verified August 2026; free-account limits are undocumented, expect them to be modest). Device code access must be enabled for your ChatGPT account: the verification page at `https://auth.openai.com/codex/device` explains how to enable it if it isn't yet.

1. Go to **Settings → Model & Keys → Providers & Keys → Add Provider…**, open **Makers of Models**, tap **OpenAI Subscription**, then tap **Connect**.
2. KOAssistant shows an OpenAI verification URL and a one-time code. It never tries to open a browser on the e-reader. Open the URL on another device and enter the code (it expires in 15 minutes).
3. Return to KOReader and tap **Check authorization**.

This is separate from the OpenAI API-key provider and does not use API credits.

KOAssistant stores the login's access and refresh tokens in its settings and never displays or logs them. They are left out of a backup unless you select **API Keys** in **Settings → Backup, Sync & Reset → Create Backup**. Resetting API keys (**Settings → Backup, Sync & Reset → Reset Settings... → Custom reset...**, then **API keys**) disconnects the subscription, and so does **Disconnect** on the OpenAI Subscription screen. Subscription access depends on OpenAI's Codex backend and on what your ChatGPT account includes, so the available models and how the service behaves may change.

## 5. Try It Out

Open a book, select a passage (long-press and drag), and in the highlight menu tap a KOAssistant action such as **Explain** or **Translate (KOA)**. "(KOA)" marks a KOAssistant button whose name one of KOReader's own buttons has too, such as Translate.

<a href="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/first-answer.gif"><img src="https://raw.githubusercontent.com/zeeyado/koassistant.koplugin/main/screenshots/wiki/first-answer.gif" width="360" alt="A passage is selected, Quick Explain tapped in the highlight menu, and the explanation appears in a small popup under it"></a><br>
<sub>KOAssistant 0.27.0</sub>

That's it: you're up and running. To check a key without opening a book, **Settings → Model & Keys → Test Model** tries the model in use with a few small requests and says what works.

## 6. Choose What You Share (Optional)

Your highlights, notes, notebook, the book's text, your library scan and your reading statistics are not sent unasked: the first time an action wants one of them, KOAssistant shows what it is about to send and to whom, and you answer **Allow once** or **Allow for this book**. **Settings → Privacy & Data** holds one value per kind (Ask, Allow or Never); [Privacy and Data](Privacy-and-Data) explains every option.

> **Quick option:** in **Settings → Privacy & Data → Preset**, **Allow everything** sends every kind without a question, book text included (X-Ray needs it, for one; it raises token costs). **Block everything** is the other end.

## What Next

- **Set up the panels and gestures:** [Setup, Gestures and Panels](Setup-Gestures-and-Panels) has the Setup Wizard, a checklist for your first ten minutes, the Quick Settings and Quick Actions panels, and gestures.
- **Learn the ways to ask:** [Contexts and Chat](Contexts-and-Chat) covers highlights, a whole book, your library, and general chats.
- **Explore X-Ray:** [Using X-Ray](Using-X-Ray) builds a browsable guide to your book.
- **Prefer a minimal footprint?** KOAssistant is designed to stay out of your way. Its main menu is one row in KOReader's Tools menu, and every default integration (file browser buttons, highlight menu items, the dictionary window, gesture actions) can be turned off in **Settings → Menus & Buttons**; see [Actions and Menus](Actions-and-Menus). Use only what you need.
- **Look something up:** [Settings Reference](Settings-Reference) lists every row of the menu.

## Related

- [Setup, Gestures and Panels](Setup-Gestures-and-Panels): the wizard, the panels, gestures and bypass modes.
- [Privacy and Data](Privacy-and-Data): what is sent to the AI and how to control it.
- [Providers and Models](Providers-and-Models): every provider, free tiers, subscriptions and multiple keys.
- [Backups and Updates](Backups-and-Updates): how KOAssistant updates itself and keeps your settings.
- [Troubleshooting](Troubleshooting): API key errors, missing emoji and other first-run problems.
