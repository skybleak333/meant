# How Meant works

## The way of one dictation

```
right ⌥ ─► FocusSnapshot ─► AudioCapture (16 kHz) ─► DictationSession ──────────► Transcript
          (app, window     │                         ├─ Silero VAD: pauses
           title, format)  ├─► RecordingJournal      ├─ PauseSegmenter: cuts at pauses, segments up to 27 s
                           │   (PCM on disk)         ├─ live text every 0.3 s
                           │                         ├─ a pause of 0.4 s: the segment is transcribed ahead of time
                           └─► LevelMeter → wave     └─ RoutedEngine: 21 languages: GigaAM + TinyASR, both transcripts go on
                                                                      other languages: TinyASR

Transcript ─► Rewriter ─► Prompt (rules + the rules of the tool + both transcripts) ─► APIClient ─► the user's AI ─► RewriteResult
                                                                                                                  ├─ the message, as it comes
                                                                                                                  └─ a question, if a word that matters was not made out

RewriteResult ─► panel: edit → ↩ → PasteService (or straight to PasteService if the settings say so)
```

Without a key, or when the service cannot be reached, the user gets their own words. While the user speaks, the speech models load and the connection to the service opens.

## Modules

| Module | What is inside | Depends on |
|---|---|---|
| `MeantCore` (SwiftPM) | The prompt, the client of AI services, downloads | Foundation, CryptoKit |
| `MeantSpeech` (SwiftPM) | Microphone, resampling, VAD, cutting at pauses, GigaAM and TinyASR engines, choice by language, recording log | `CTranscribe.xcframework`, `CTinyASR.xcframework`, AVFoundation |
| `meant-cli` | Runs text, audio files and evaluation sets without the interface | MeantCore, MeantSpeech |
| `Meant.app` | Menu bar, dictation panel, settings, introduction, shortcuts, insertion | SwiftUI, AppKit, Carbon |

## Decisions and reasons

| Decision | Reason |
|---|---|
| **GigaAM Multilingual v2 Q4_K_M through transcribe.cpp** | 21 languages in 0.47 GB. On 60 live podcast recordings 5.2–6.5% of errors against 6.9–7.4% for Whisper turbo, and 0.05 s for a phrase instead of 0.45 s. It cannot tell which language it hears and does not know Ukrainian or the languages of East Asia. |
| **TinyASR as the second opinion and for all other languages** | A pack of 30–40 MB for each group of languages, on the CPU. It replaced Whisper turbo (0.57 GB): together with GigaAM it hears as much on Russian, English and Western European speech and slightly less on Ukrainian, Japanese, Turkish and Chinese. A pack is downloaded when its language is heard for the first time. Its license made Meant GPL. |
| **The speaker's own languages count ten times as much** | The detector takes a short Russian phrase for Belarusian now and then. The languages of the Mac and of the last dictation win unless another one is ten times as likely. |
| **Half a second of silence before the speech** | Without it both recognizers lost the first phrase of a recording now and then. |
| **The user's own AI instead of a model inside** | Meant used to carry Qwen3.5-4B with a drafter: 3.3 GB on disk and several gigabytes of memory for a model that still lost details in long speech. A fine-tuned 2B (1.3 GB) kept 1,100 facts of 1,138 against 1,124 and put technical terms in place of words it did not know. A key takes one paste, needs no memory and gives a much larger model. |
| **The service is known by the key** | `sk-ant-`, `sk-or-`, `sk-proj-` and `AIza` belong to one service each. A bare `sk-` is used by many, so then the user chooses. Meant names the service and waits for a yes before the key is sent anywhere. The check is the list of models: free of charge. |
| **No long reasoning** | Rewriting is waited for. The least reasoning a model allows is asked for (`none`, `minimal` or `low`). Every model turns down other values with a 400, so `APIClient` tries the next one and remembers what worked. |
| **The rules are in the prompt, not in code** | There used to be 2,500 lines that normalized numbers, resolved corrections, checked every fact, asked again and laid out sections: crutches for a small local model. A cloud model does all of it from one page of rules and keeps as many facts, in better words. |
| **Retell, do not summarize** | The message keeps every thought in the order of importance the speaker gave it, and is as long as the thoughts need. Only noise and withdrawn decisions go. Bans are ordinary last sentences: a label such as “Constraints:” came out in the wrong language in one message of twenty. |
| **Every tool has rules of its own** | Claude Code folds long pastes, `/goal` needs a condition that can be checked, Gemini wants the task last. Another format in the panel is another request. |
| **The AI may ask** | The last line `ASK: question \| option \| option` becomes a question in the panel. The answer goes back with the speech. |
| **An addition changes the message, not the speech** | The AI gets the message as the user left it, with what they said after reading it, and is told to keep the rest word for word. Rewriting the whole speech again would lose edits made by hand and reword what was already fine. |
| **Early transcription** | People stop talking before they press the key. A pause of 0.4 s is enough to transcribe the last segment, so nothing is left to do after the stop. |
| **Live text is never animated, only its place** | Animating the text made all of it fade and come back with every new word, 91 times in 14 seconds. Now words appear at once, the panel grows line by line, and what does not fit slides up under the edge. |
| **The panel window covers the screen** | It is transparent, and clicks outside the panel go to the apps below. The panel moves and grows inside it: a window that follows the text or the pointer lags behind them. In the upper half of the screen the panel grows down. |
| **Two transcripts, both shown to the AI** | The recognizers fail in different places: one heard "raid limit", the other "rate limit". The AI gets both texts whole and decides by the meaning. |
| **One key: right ⌥** | Tap to start, tap to finish, tap to insert, or hold and speak. ⌥Space belongs to Gemini, ChatGPT and Raycast; macOS sends a shortcut to every app, and another window takes the focus. The spare shortcut is ⌃⌥M. |
| **⌘V by key code** | Works in any keyboard layout. The clipboard entry is marked `org.nspasteboard.TransientType`, the previous content comes back. Return is never pressed. |
| **`/goal` longer than 800 characters** | "/goal " is typed and the condition pasted separately, otherwise Claude Code folds the whole paste. |
| **Automatic gain for the speech detector** | Silero did not hear a quiet microphone (−42 dB), and the speech was dropped as silence. Now it gets amplified sound with an energy detector next to it. The recognizers always get the original sound. |
| **A recording log on disk** | Sound is written as raw PCM from the first second and deleted after processing. After a crash the menu offers to recover it. |

## Where the data is

| Path | What |
|---|---|
| `~/Library/Application Support/Meant/Models/` | Speech models: GigaAM, the language packs of TinyASR. |
| `~/Library/Application Support/Meant/history.json` | The latest 50 tasks (can be turned off). |
| `~/Library/Application Support/Meant/Recovery/` | Sound of the current dictation until it has been processed. |
| `~/Library/Application Support/Meant/Logs/` | Stages and times without the user's text. |
| macOS keychain, service `app.meant.mac` | API keys, one for each service. |
