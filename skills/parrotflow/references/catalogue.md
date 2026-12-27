# What ParrotFlow can do

One row per area: what it does, where it is set, what it costs per dictation,
the default, and what a user might ask. The detail is in the reference named
in the last column.

## Dictating

| Area | What it does | Key | Cost | Default | A user might ask | More |
|---|---|---|---|---|---|---|
| Hotkey | The key held (or tapped) to dictate | `hotkey.key`, `hotkey.mode` | none | right ⌘, hold to talk | "Use F5 and toggle" | settings |
| Tap gestures | Tap brings the pill back; tap, wait for the panel, then hold to speak an edit | `hotkey.press_delay_seconds` | none | 0.18 s, bare modifiers only | "How do I edit what I just said?" | settings |
| Microphone | Which mic records, best first | `audio.microphones` | none | the system input | "Always use my desk mic" | settings |
| Languages | Which languages it detects between | `transcription.languages` | none | `[en, fr]` | "I only speak English" | settings |
| Where text goes | Paste into the app, or copy only | `transcription.insert_mode` | none | paste | "Just put it on my clipboard" | settings |
| Second decode | Recovers words a decode skipped | `audio.second_opinion` | ~100 ms | on | "Make it a bit faster" | settings |
| Cancel | ⎋ while recording stops it, nothing written | — | none | on | "I said the wrong thing" | settings |
| Sounds | A chime when the mic opens and when text lands | `feedback.sound`, `feedback.sound_volume` | none | on, volume 0.3 | "Turn the sounds off" | settings |
| Listening pill | The pill on screen while the mic is open | `feedback.overlay` | none | on | "Hide the pill while I talk" | settings |

## What it writes

| Area | What it does | Key | Cost | Default | A user might ask | More |
|---|---|---|---|---|---|---|
| Sentence repair | Removes a full stop a pause put mid-sentence, and the capital after it. English and French | `sentence_repair` | a script run, plus the parse and the readings | in the pipeline, first | "It breaks my sentences in two" | rewrites |
| Vocabulary | Writes names it was taught, checked against the sentence | `vocabulary.yaml`, `transcription.vocabulary` | none | on | "It never spells Tasmeen right" | vocabulary |
| Screen spelling | Spells a word the way the screen shows it | `transcription.context_spelling` | none on the path | on | "Write the variable name as it is in my code" | context |
| Fillers | Deletes um, uh, euh | `transforms` `fillers`, `fillers_fr`; `lists` | none | in the pipeline | "Keep my ums" | rewrites |
| Dates and times | "March third at ten fifteen" → March 3 at 10:15 | `dates_en`, `dates_fr` | 30–100 ms | English only | "Make French dates work" | rewrites |
| Numbers | "two hundred forty-three" → 243 | `numbers_en`, `numbers_fr` | 30–100 ms | English only | "Write numbers as digits in French" | rewrites |
| Money | "twenty dollars" → $20 | `money_en`, `money_fr` | 30–100 ms | English only | "Euros too" | rewrites |
| AI model names | "Quinn 3.52 billion" → Qwen 3.5 2B. English and French | `model_names` | under 1 ms in the warm worker | in the pipeline | "Write Gemma 3 1B, not Gemma 31B" | rewrites |
| Disfluency | Repeats, false starts, words you took back and empty "you know": "Tuesday, no sorry, Wednesday" → "Wednesday" | `disfluency` | about 45 ms in English, 120 ms in French with a cut; 40–100 ms plus the parse with the rules | on | "Stop removing my repetitions" | rewrites |
| Fit to the field | A space after "Done.", no capital or full stop mid-sentence, read from the field by the input step. In a terminal, inside a TUI's input box, it only removes a full stop a pause put mid-sentence. In a bare shell it does not run | `join` | 2–4 ms in the warm worker | in the pipeline, last | "It glues my sentence to the last one" | rewrites |
| Your own rules | A word, symbol, pattern, link or format | `transforms`, `transcription.pipeline` | none to ~1.5 s | none | "When I say arrow, write →" | rewrites |
| Per-app rules | A step that runs only in some apps. A chip cannot be limited to an app | `app:` on a step | none | none | "Only in my terminal" | rewrites |
| Formatting into Slack | Lists, bold and links arrive formatted | — | none | Slack only | "Bullets in Slack" | rewrites |

## After a dictation

| Area | What it does | Key | Cost | Default | A user might ask | More |
|---|---|---|---|---|---|---|
| The pill's chips | A letter runs a transform on what was just said, in any app | `feedback.correct_offer`, `offer:`, `key:` | only when pressed | `V` vocabulary, `G` grammar, `S` Slack | "Add a chip to shorten text" | rewrites |
| Grammar | Fixes grammar on `G` | `transforms` `grammar` | ~1.5 s, needs a model | on the pill | "Fix my grammar" | models |
| Slack mentions | Names → @handles on `S`. The roster is in `transforms/slack_mentions/slack_mentions.py` | `slack_mentions` | 30–100 ms | roster empty | "Tag people in Slack" | rewrites |
| PR links | "PR 123" → a link to your repository | `github_refs` | none | defined, not on | "Link my pull requests" | rewrites |
| Confidence colours | Colours each word by how sure the decoder was | `feedback.confidence` | none | off | "Which words does it struggle with?" | settings |
| Low-confidence warning | An amber pill, and a reflex Return held | `feedback.low_confidence` | none | on | "Stop holding my Enter key" | settings |

## Talking to it

| Area | What it does | Key | Cost | Default | A user might ask | More |
|---|---|---|---|---|---|---|
| Spoken commands | "hey parrot, make that a list" | `transcription.activation_phrases` | ~1.5 s, needs a model | `[hey parrot]` | "Change the wake phrase" | spoken-commands |
| Mid-sentence commands | "… by the way parrot, format that name" | `transcription.activation_phrases` | ~1.5 s | needs a second phrase | "Edit while I talk" | spoken-commands |
| Catch-all | Any instruction no transform covers | `commands.catch_all` | ~1.5 s | the default model | "Only allow my own commands" | spoken-commands |
| Undo | "hey parrot, undo" | — | none | on | "How do I take that back?" | spoken-commands |
| Spelling a name | "hey parrot, Tasmin spells T A S M E E N" | `commands.spelling` | ~1.5 s | the default model | "Teach it a name by voice" | spoken-commands |

## Hearing your coding agent

| Area | What it does | Key | Cost | Default | A user might ask | More |
|---|---|---|---|---|---|---|
| Agent voice | Speaks what Claude Code, Codex and mini-swe-agent do, and a spoken version of each answer, as long as the answer needs. Its four prompts are files in `voice/` you can replace. The menu bar pauses it for an hour, until tomorrow or until you resume; after a pause, it goes one session at a time: on Resume the window comes to the front (a pause that runs out moves no window) and its missed answers become one summary. Skip on its pill, or ⌃⌥S, moves to the next answer; during a catch-up it ends that session's update, and Next update, or ⌃⌥S again, goes to the next session. It pauses on its own while another app uses the mic | `voice.enabled`, `voice.agents`, `voice.local_voices`, `voice.speech`, `voice.pause_key`, `voice.skip_key`, `voice.pause_during_calls`, `voice.catch_up` | none per dictation; with a model, calls for progress lines, answers and reminders; `speech` is a request per sentence | off; `enabled: true` turns it on for Claude Code, one of six voices per session on this Mac | "Read me Codex's answers too" | settings |

## Models

| Area | What it does | Key | Cost | Default | A user might ask | More |
|---|---|---|---|---|---|---|
| Local model | Ollama, on this Mac | `models` | RAM; 1.5 s warm, 6.7 s cold | none | "Use my Ollama" | models |
| Cloud model | OpenAI, Anthropic, or a compatible endpoint | `models`, keychain | sends text off the Mac | none | "Use GPT for spelling" | models |
| Which model does what | Per transform, router, spelling, catch-all | `model:`, `commands` | — | the default | "Keep the router local" | models |

## Looking at what happened

| Area | What it does | Key | Cost | Default | A user might ask | More |
|---|---|---|---|---|---|---|
| Log | Every skipped step and every model rewrite | `logging.text` | none | on | "Why did that not run?" | diagnose |
| Trace | One JSON line per dictation, words and timings | — | none | always on | "What does each step cost?" | diagnose |
| Timeline | Where each dictation spent its time | `logging.spans` | none | on | "Why was that slow?" | diagnose |
| Recordings | Keep each clip on disk | `logging.audio` | disk | off | "Keep my recordings" | settings |
| Updates | Offers a new release, and how long to wait first | `updates.after_days` | a request to GitHub | 0 days | "Wait a week before updating" | settings |
| Config upgrade | Upgrades an older `config.yaml` at launch, after a backup. `--upgrade-config` previews it | `version` | none | on | "What did the update change in my config?" | settings |
| Appearance | Theme and accent colour of the pill | `feedback.theme`, `feedback.primary_color` | none | follows macOS | "Make it green" | settings |
