# ParrotFlow on a server

This runs ParrotFlow away from a Mac: for one person on Windows or Linux, for a
team, or behind a web page. You send a sound and get back the text the Mac app
would write.

It is the released app's own code, v0.21.0, built on Linux. Only what runs the
models is replaced, because Core ML and MLX exist on Apple computers only.

On 96 public and synthetic recordings, English and French, against the app on a Mac:

| | |
|---|---|
| Same final text | 90 of 96 |
| Words heard differently | 7 of 1,632 |
| Final text when the words heard are the same | 90 of 90 the same |
| Final text on 20 typed sentences with a team vocabulary | 20 of 20 the same |

## Put it on Modal

Modal bills by the second and turns the server off when nobody uses it. You need
a [Modal](https://modal.com) account and [uv](https://docs.astral.sh/uv/).

```bash
uvx modal setup
export PARROTFLOW_KEYS="$(openssl rand -hex 24)"
echo "$PARROTFLOW_KEYS"
uvx modal deploy server/modal_app.py
```

Run it from the root of this repository. The first deploy takes about 8 minutes.
It prints the address. Keep the key: every call needs it.

Try it:

```bash
curl -H "Authorization: Bearer $PARROTFLOW_KEYS" --data-binary @sound.wav https://ADDRESS/api/hear
```

The sound is 16 kHz, mono, 16-bit, as WAV or bare samples.

## Put it anywhere else

Any machine with Docker, 6 GB of free memory and an x86 processor:

```bash
docker build -f server/Dockerfile -t parrotflow-server .
docker run -p 8000:8000 -e PARROTFLOW_KEYS="$PARROTFLOW_KEYS" parrotflow-server
```

Put HTTPS in front of it before it leaves your network.

## One person, a team, a company

| | Do this |
|---|---|
| **One person** | One key. Your own `config.yaml` and `vocabulary.yaml` |
| **A team** | One key per person, separated by commas, so one can be taken back. One shared vocabulary |
| **A company** | Your own Modal account or your own machine, so the sound stays with you. One name per department, each with its settings |

Settings are the app's own files. Put them in a folder and name it:

```bash
PARROTFLOW_SETTINGS=./our-settings PARROTFLOW_NAME=sales \
  uvx modal deploy server/modal_app.py
```

With Docker, use `-v ./our-settings:/config:ro`. With no folder, the app's
default settings are used.

| Variable | What it does | Default |
|---|---|---|
| `PARROTFLOW_KEYS` | The keys that are let in, separated by commas | none, required |
| `PARROTFLOW_OPEN` | `1` lets anyone in. Set the limits below too | off |
| `PARROTFLOW_ORIGINS` | Web pages that may call it, such as `https://example.com` | none |
| `PARROTFLOW_PER_MINUTE`, `_PER_HOUR` | Dictations per visitor | no limit |
| `PARROTFLOW_PER_DAY` | Dictations for everyone together | no limit |
| `PARROTFLOW_LONGEST` | Longest sound, in seconds | 120 |
| `PARROTFLOW_LOG` | `1` keeps the app's log. It can hold dictated words | off |

On Modal only:

| Variable | What it does | Default |
|---|---|---|
| `PARROTFLOW_NAME` | Name of the deployment | `parrotflow` |
| `PARROTFLOW_SETTINGS` | Folder with your settings | none |
| `PARROTFLOW_PAGE` | Folder with a web page. `server/page` is a small one to try | none |
| `PARROTFLOW_REGION` | `eu`, `us` or `ap`. Keeps the work there, for 15 % more | Modal chooses |
| `PARROTFLOW_STAY` | Seconds it stays on after the last call | 60 |
| `PARROTFLOW_MOST` | Most servers at once | 2 |
| `PARROTFLOW_PARAKEET` | `int8` needs less memory and hears a few more words differently | `app` |

Set a monthly budget in Modal's settings before you share an address.

## Calls

| Call | Send | Get |
|---|---|---|
| `POST /api/hear` | a sound | `heard`, `final`, `language`, `ms` |
| `POST /api/text` | `{"text": "…"}` | the same |
| `GET /api/wake` | nothing | `ready`, once the models are loaded |

Call `/api/wake` when your page opens, and say that the app is waking up. It is
only slow the first time.

## Speed and cost on Modal

Measured on the Europe deployment from France, in December 2026. Prices are from
[modal.com/pricing](https://modal.com/pricing) on 27 December 2026.

| | Time |
|---|---|
| First wake after a deploy | 12 to 17 s |
| Later wakes | 0.4 to 10 s |
| A short sentence, sent and answered | 1.1 to 1.6 s |
| A dictation of about 17 s | 4 to 6 s |

| | Cost |
|---|---|
| Nobody uses it | $0 |
| One dictation on its own, with the wake and 60 s of waiting | about $0.004 |
| An hour of steady use | $0.15 to $0.25 |
| Never turned off | $100 to $120 a month |

These are worked out from the prices, not read from a bill. Modal's free plan
includes $30 of compute a month, which is about 7,000 dictations on their own.

## What is different from the Mac app

- It cannot see your screen, so names on it do not help, and nothing is fitted to
  the text around the caret.
- It does not learn from your corrections.
- Vocabulary works by spelling, by the pronunciations you list, and by sound with
  `espeak-ng`. The app's other sound model, CharsiuG2P, is not here, so a term it
  alone would find is missed.
- The language is guessed by a small table, not by Apple's. They agreed on 7,500
  of 7,505 test sentences.
- A few words are heard differently. The models hold the same numbers, but the two
  processors round differently.
- It is slower. A short sentence takes 0.2 s on an M-series Mac.

It keeps no sound and no text.

## How it is made

- `assemble.py` takes the app's sources at one version, and FluidAudio's Parakeet
  code at the version that release was built with.
- `Modules/` and `Shims/` stand in for Apple's frameworks, with ONNX Runtime and
  llama.cpp behind them.
- `models.py` fetches the public models at pinned versions. `parakeet.py` puts the
  Mac model's numbers into the ONNX one.
- `web.py` is the HTTP side. `modal_app.py` is Modal's.

For another version of the app, build with `--build-arg APP=v0.22.0`. The build
stops if that version needs something this has not been checked with.

## Credits

[Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA (CC BY 4.0),
its [Core ML](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) and
[ONNX](https://huggingface.co/istupakov/parakeet-tdt-0.6b-v3-onnx) versions,
[FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0),
[Qwen3](https://huggingface.co/Qwen/Qwen3-1.7B-Base) (Apache 2.0),
[Silero VAD](https://github.com/snakers4/silero-vad) (MIT),
[eSpeak NG](https://github.com/espeak-ng/espeak-ng) (GPL-3.0, run as a separate program),
[ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) and
[llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT).
The language table was counted on [Tatoeba](https://tatoeba.org) (CC BY 2.0).
