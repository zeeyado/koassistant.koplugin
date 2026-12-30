#!/usr/bin/env python3
"""The translation script's warnings and its requests to Claude (scripts/translate_v2.py).

Run: python3 tests/tools/test_translate_validator.py
(the unit suite runs it through tests/unit/test_translate_validator.lua)

The validator warns when a technical term of the source is missing from the
translation. It tested the term as letters anywhere in the source, and
"capitals" holds "api": in one fill the status table's Warn column went from
7 to 156, with nothing wrong in any of the 149 new ones. The term now counts
only as a word of its own in the source.

Each Sonnet has its own way to think as little as it can, and refuses the
others' with an error: a new default model that keeps the old one's setting
fails every request of a run. No request is sent here.
"""

import importlib.util
import json
import sys
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "translate_v2.py"
spec = importlib.util.spec_from_file_location("translate_v2", SCRIPT)
translate_v2 = importlib.util.module_from_spec(spec)
sys.modules["translate_v2"] = translate_v2
spec.loader.exec_module(translate_v2)
warnings_of = translate_v2.PlaceholderValidator.validate_warnings

failed = 0


def check(name, got, want):
    global failed
    if got != want:
        failed += 1
        print(f"FAIL {name}: got {got!r}, want {want!r}")


TERM = ["Technical term 'API' should be preserved"]

# The six strings that say "capitals", each with a translation that has no
# "API" in it (German here; every language but one warned on them)
NO_TERM = [
    ("capitals only", "nur Großschreibung"),
    ("capitals only (automatic)", "nur Großschreibung (automatisch)"),
    ("Automatic (now capitals only)", "Automatisch (jetzt nur Großschreibung)"),
    ('Capitals only ("%1", not "%2")', 'Nur Großschreibung („%1“, nicht „%2“)'),
    ("Automatic decides from how the book writes the name: its capitals in %1 of %2 counted uses.",
     "Automatisch richtet sich danach, wie das Buch den Namen schreibt: großgeschrieben in %1 von %2 gezählten Stellen."),
    ('Give "%1" the AI\'s names again?[NL]The names you typed or added are deleted, and every name the AI gave it is '
     "matched again, with capitals decided automatically.",
     'Soll „%1“ wieder die Namen der KI bekommen?[NL]Die von Ihnen eingegebenen Namen werden gelöscht, und jeder Name '
     "der KI wird wieder gesucht, die Großschreibung wird automatisch entschieden."),
    # Other words that hold the letters
    ("Rapid answers", "Schnelle Antworten"),
    ("apikeys.lua was not found", "Die Datei wurde nicht gefunden"),
]
for source, translation in NO_TERM:
    check(f"no warning: {source[:40]}", warnings_of(source, translation), [])

# The term as a word of its own still warns when the translation drops it
STILL_WARNS = [
    ("API key", "Schlüssel"),
    ("Enter your API key", "Geben Sie Ihren Schlüssel ein"),
    ("Sent through the API.", "Über die Schnittstelle gesendet."),
    ("Other APIs", "Andere Schnittstellen"),
    ("the api.z.ai address", "die Adresse"),
    ("OpenAI-compatible (API)", "OpenAI-kompatibel"),
]
for source, translation in STILL_WARNS:
    check(f"warns: {source}", warnings_of(source, translation), TERM)

# ... and is satisfied by the term anywhere in the translation, glued or not
KEPT = [
    ("API key", "API-Schlüssel"),
    ("API key", "Clé API"),
    ("API key", "APIキー"),
    ("Other APIs", "Andere APIs"),
    ("the api.z.ai address", "die Adresse api.z.ai"),
]
for source, translation in KEPT:
    check(f"kept: {source} -> {translation}", warnings_of(source, translation), [])

# A provider's name missing is still its own warning
check("provider", warnings_of("Ask Claude", "Frag die KI"), ["Provider 'Claude' should be preserved"])


# What a request asks of each Sonnet, and the text of an answer whose first
# block is thinking
sent = []


class Answer:
    def __init__(self, body):
        self.body = body

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False

    def read(self):
        return json.dumps(self.body).encode("utf-8")


def answer(request, timeout=None):
    sent.append(json.loads(request.data.decode("utf-8")))
    return Answer({
        "content": [{"type": "thinking", "thinking": "", "signature": "x"},
                    {"type": "text", "text": "1. Fermer\n2. Page %1"}],
        "usage": {"input_tokens": 1000, "output_tokens": 3000},
    })


translate_v2.urllib.request.urlopen = answer
LEAST_THINKING = [
    (translate_v2.DEFAULT_ANTHROPIC_MODEL, None, {"effort": "low"}),
    ("claude-sonnet-5-6", None, {"effort": "low"}),
    ("claude-sonnet-5-5", {"type": "between_tools"}, None),
    ("claude-sonnet-5", {"type": "disabled"}, None),
]
for model, thinking, output_config in LEAST_THINKING:
    translator = translate_v2.APITranslator("anthropic", model, "no-key")
    got = translator.translate_strings({7: "Close", 9: "Page %1"}, "fr", log=lambda *_: None, use_spinner=False)
    body = sent[-1]
    check(f"{model}: what is asked", (body["model"], body.get("thinking"), body.get("output_config")),
          (model, thinking, output_config))
    check(f"{model}: the text after the thinking", got, {7: "Fermer", 9: "Page %1"})
check("what a run used", translator.usage_line(), "Used: 1,000 tokens in, 3,000 out")
priced = translate_v2.APITranslator("anthropic", "claude-sonnet-5-6", "no-key")
priced.tokens_in, priced.tokens_out = 1000, 3000
check("what a run cost", priced.usage_line(), "Used: 1,000 tokens in, 3,000 out, about $0.03")
check("the default model has a price", translate_v2.DEFAULT_ANTHROPIC_MODEL in translate_v2.PRICES, True)


# A connection that is lost on the way: what was translated before it is kept.
# Lost at the first request (a key or a setting refused), the language fails.
def lost_after(count):
    asked = []

    def ask(request, timeout=None):
        asked.append(request)
        if len(asked) > count:
            raise OSError("connection lost")
        return answer(request, timeout)
    return ask


translate_v2.time.sleep = lambda *_: None
translate_v2.APITranslator.BATCH_SIZE = 2
FIVE = {1: "Close", 2: "Page %1", 3: "Close", 4: "Page %1", 5: "Close"}
for count, want in ((2, [1, 2, 3, 4]), (1, [1, 2]), (0, "connection lost")):
    translate_v2.urllib.request.urlopen = lost_after(count)
    try:
        got = sorted(translate_v2.APITranslator("anthropic", "claude-sonnet-5-6", "no-key").translate_strings(
            FIVE, "fr", log=lambda *_: None, use_spinner=False))
    except OSError as e:
        got = str(e)
    check(f"lost after {count} requests", got, want)

total = len(NO_TERM) + len(STILL_WARNS) + len(KEPT) + 1 + 2 * len(LEAST_THINKING) + 3 + 3
if failed:
    print(f"{failed} of {total} failed")
    sys.exit(1)
print(f"OK {total} cases")
