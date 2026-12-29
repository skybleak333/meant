<p align="center"><img src="docs/icon.png" width="112" alt=""></p>

<h1 align="center">Meant</h1>

<p align="center">
  <b>You ramble. Your AI gets a clear task.</b><br>
  Voice to prompt for the Mac: Claude Code, ChatGPT, Codex, Gemini, Cursor.<br>
  Free, open source, native. Any language.
</p>

<p align="center">
  <a href="https://github.com/skybleak333/meant/releases/latest/download/Meant.zip"><b>Download for macOS</b></a>
  &nbsp;·&nbsp; <a href="#install">Install</a>
  &nbsp;·&nbsp; <a href="README.ru.md">По-русски</a>
</p>

<p align="center">
  <a href="https://github.com/skybleak333/meant/releases/latest"><img src="https://img.shields.io/github/v/release/skybleak333/meant?color=6B5CFA&label=release" alt="Latest release"></a>
  <a href="https://github.com/skybleak333/meant/actions/workflows/build.yml"><img src="https://img.shields.io/github/actions/workflow/status/skybleak333/meant/build.yml?branch=main" alt="Build"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-6B5CFA" alt="macOS 26 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-6B5CFA" alt="GPL-3.0"></a>
</p>

<p align="center"><img src="docs/hero.webp" width="760" alt="Tangled speech appears word by word, the fillers and the withdrawn words are crossed out, a clear task comes out"></p>

You think out loud faster than you type. But an AI that gets *“retry three times, no wait, five”* has to guess what you wanted, and a dictation app types every *um* for it.

Meant listens to all of it and writes down **what you meant**: every thought, in your order of importance, without the noise. Tap one key in any app, talk, insert.

## See for yourself

**You say:**

> So, okay, the thing is, people sign up and then they just, like, vanish, right, we get maybe forty percent who never even create a first project. And I keep thinking it is the empty screen, but honestly I am not sure, could be the email thing too. So what I want is, go look at how a few others do it, not just Notion, take maybe something small and scrappy as well, and figure out what actually makes somebody do that first thing. That is the main part, really. Then you can just start changing stuff as you go, you do not have to ask me each time. Oh and keep it friendly, not, you know, corporate. And do not touch the pricing page, Mia is on that.

**Claude Code gets:**

> Around forty percent of people who sign up never create a first project, and they just disappear. I think it's the empty screen, but I'm not sure. It could be the email step too.
>
> Look at how a few other products handle this first step, not only Notion. Include something small and scrappy. The main thing I want to know is what actually makes someone create that first thing.
>
> You can start making changes as you go. You don't need to check with me each time. Keep the tone friendly, not corporate.
>
> Don't touch the pricing page. Mia is working on it.

The doubt is still a doubt, the main thing is still the main thing, and nothing was invented.

**Change your mind in any language.** Only the last decision counts:

| You say | Meant writes |
|---|---|
| I worked two years in a bakery, **no, three years** | I worked three years in a bakery |
| la calefacción lleva una semana sin funcionar, **no, diez días ya** | la calefacción lleva diez días sin funcionar |
| Maximal drei, **nein, vier** Megabyte pro Datei | Maximal vier Megabyte pro Datei |
| Queria que abrisse em três, **não, em dois** segundos | Quero que ele abra em dois segundos |
| 열 명, **아니 열두 명**이고 예산은 삼십만 원 | 12명이 올 거고, 예산은 30만 원이야 |
| 三百字、**いや、五百字**くらいで | 分量は500字くらいで |

<sub>All of these are real answers of Claude Haiku 5.5 from the <a href="eval/results/2026-12-29">test results</a>.</sub>

## How it works

**1. Tap right ⌥ and talk.** Or hold it. The words appear while you speak.

<img src="docs/screens/panel-listening-dark-1.png" width="620" alt="The panel shows live text and the voice">

**2. Tap again.** About a second later the task is there. Edit it, or press Add and say what is missing: *“three attempts after all, not five”*.

<img src="docs/screens/panel-review-dark-1.png" width="620" alt="The finished task with the buttons Add and Insert">

**3. Tap once more.** It lands in the field you were typing in. Meant never presses Return for you.

If a word that matters could not be made out, Meant asks instead of guessing:

<img src="docs/screens/panel-review-question-dark-1.png" width="620" alt="A question with two answers to click">

## Why you will like it

- **It retells, it does not summarize.** Your doubts, your bans, your *“the main thing is…”* all arrive. Only the noise goes.
- **74 languages.** You never say which one. Speak one language and get the task in another if you like.
- **It knows where you type.** A paragraph Claude Code can use, a `/goal` that starts with “Done when…”, a short note for Cursor: each tool gets its own format, chosen by the window in front.
- **Your voice stays on your Mac.** Speech is recognized on the device. Only the text goes to the AI you chose.
- **No account, no subscription, no telemetry.** You bring an API key and pay the service directly: about 40 cents for a thousand dictations.
- **It is small.** A 22 MB native app in Swift, plus about 0.5 GB of speech models. No Electron.
- **Notes too.** Select messy notes in any app, press ⌃⌥⇧M, and they become a task.

## Your AI, your key

Paste a key and Meant tells you which service it belongs to. The first model in each row is the default.

| Service | Fast, the default | Smarter | The smartest |
|---|---|---|---|
| Claude | Haiku 5.5, **$0.42** | Sonnet 5.6, $8 | Opus 5.6, $17 |
| OpenAI | GPT-6 Luna, **$0.42** | GPT-6.1 Terra, $4 | GPT-6.2 Sol, $8 |
| Gemini | 3.5 Flash-Lite, **$1.50** | 3.8 Flash, $3 | 4 Neon, $12 |

<sub>Estimated price of 1,000 dictations, from the price lists of December 2026.</sub>

OpenRouter works as well, and so does any address with the OpenAI API: Groq, DeepSeek, or Ollama and LM Studio on your own Mac. If you think out loud for minutes at a time, take a smarter model: Sonnet 5.6 loses noticeably less of long, tangled speech.

| What | Where it goes |
|---|---|
| Your voice | Nowhere. It is recognized on your Mac and deleted afterwards. |
| The text and your list of terms | Straight to the AI service you chose, with your key. |
| Your API key | The macOS keychain. |
| Recent tasks | A file on your Mac. You can turn it off. |

**No key?** Meant is still a private offline dictation: it inserts your words as you said them. It does the same when the service cannot be reached, so nothing you said is lost.

## How good is it

197 rambling dictations in 15 languages, 64 of them read aloud. Each one lists the facts that must survive: numbers, names, conditions, bans, doubts.

| | Facts kept | Typical answer |
|---|---|---|
| Claude Haiku 5.5 | **1,230 of 1,259** | 1.0–1.7 s |
| Claude Sonnet 5.6 | **1,246 of 1,259** | 1.0–2.1 s |

The voices were synthetic and the rules were tuned on these sets, so a live voice in a noisy room will do worse. GPT and Gemini have not been measured yet. Read the task before you send it. Every input, every answer and every known weakness: [docs/TESTING.md](docs/TESTING.md).

## Install

You need macOS 26 and a Mac with Apple Silicon.

1. [Download Meant.zip](https://github.com/skybleak333/meant/releases/latest/download/Meant.zip), unzip it, move `Meant.app` to Applications and open it.
2. macOS blocks the first launch, because the app is not notarized by Apple. Open System Settings → Privacy & Security and click **Open Anyway**.
3. Allow the microphone and Accessibility. The second one lets Meant insert text; without it the task goes to the clipboard.
4. Paste an API key, or skip it and dictate plain text.

The interface is in English and Russian. After an update macOS may ask for the permissions again.

## Make it yours

There is very little code between you and the AI. How Meant writes is decided by [one page of plain-English rules](Packages/MeantKit/Sources/MeantCore/Prompt.swift). Change a sentence there and it writes differently.

**It got you wrong?** That is the most useful thing you can send: [what you said, what it wrote, what you meant](https://github.com/skybleak333/meant/issues/new?template=wrong-task.yml). Pull requests are welcome too, and so are new interface languages.

```sh
git clone https://github.com/skybleak333/meant.git && cd meant
scripts/build-app.sh Release          # makes dist/Meant.app
cd Packages/MeantKit && swift test    # runs the tests
```

You need Xcode 26 or later and no Apple developer account.

<details>
<summary>Run the evaluation, change the project, find your way around</summary>

```sh
scripts/build-cli.sh -c release
M=Packages/MeantKit/.build/release/meant-cli
export MEANT_API_KEY=…                             # Claude, OpenAI, Gemini or OpenRouter
$M eval eval/cases.json                            # an evaluation set
$M rewrite --mode claudeCode --text "…"            # one text
$M pipeline speech.wav --realtime                  # one recording
```

The Xcode project is generated from `project.yml`: after changing that file or adding sources, run `xcodegen generate` (`brew install xcodegen`). To keep macOS from asking for permissions after every build, sign with your own certificate, see `App/Signing.xcconfig`.

```
App/Meant/            the app: panel, menu bar, settings, introduction, insertion, shortcuts
Packages/MeantKit/    core (MeantCore), speech (MeantSpeech), meant-cli, tests
Vendor/               tinyasr, transcribe.cpp (arm64)
eval/                 test sets and results
docs/                 architecture, tests, pictures
scripts/              build, icon, pictures, end-to-end checks
```

</details>

[How it works inside](docs/ARCHITECTURE.md) · [How it was tested](docs/TESTING.md) · [Changelog](CHANGELOG.md)

## Thanks

Meant hears you thanks to [GigaAM](https://huggingface.co/ai-sage/GigaAM-Multilingual-v2), [TinyASR](https://github.com/dkaraush/tinyasr), [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) and [Silero VAD](https://github.com/snakers4/silero-vad). Their licenses are in [THIRD_PARTY.md](THIRD_PARTY.md). Meant itself is [GPL-3.0-or-later](LICENSE).

Why the name? *“Three retries. Wait, no, I meant five.”*
