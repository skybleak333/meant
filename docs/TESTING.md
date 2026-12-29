# How Meant was tested

Updated 29 December 2026. Machine: Apple M6, 32 GB, macOS 27.3.

## Automated tests

`cd Packages/MeantKit && swift test`: 56 tests, all pass. 27 cover the prompt, the answers and the AI services (requests, streams, errors and keys against a fake server), 29 cover the speech (cutting at pauses, early transcription, language choice, a real run on a synthesized phrase).

## Tasks written by Claude

Every case is a rambling dictation with fillers, corrections, bans and doubts. It lists the facts that must stay and the things that must not appear, as regular expressions. A case is clean when every one of them holds. The expressions are strict: “about one time in five” does not match “one out of five”, so some misses are only another wording.

| Set | Haiku 5.5: facts | clean | median | Sonnet 5.6: facts | clean | median |
|---|---|---|---|---|---|---|
| `cases`: 10 languages, all formats | 247 of 249 | 31 of 33 | 1.1 s | 248 of 249 | 32 of 33 | 1.5 s |
| `fresh3`: 12 languages | 174 of 181 | 19 of 24 | 1.6 s | 180 of 181 | 23 of 24 | 1.6 s |
| `chaotic`: long speech without punctuation | 53 of 55 | 3 of 6 | 1.6 s | 54 of 55 | 5 of 6 | 1.6 s |
| `languages-new`: pt, it, ko, ar, hi | 58 of 60 | 8 of 10 | 1.1 s | 59 of 60 | 9 of 10 | 1.1 s |
| `languages`: 8 languages | 298 of 298 | 37 of 40 | 1.1 s | 298 of 298 | 40 of 40 | 1.6 s |
| `voice-ru`, by voice | 76 of 83 | 15 of 20 | 1.0 s | 76 of 83 | 15 of 20 | 1.0 s |
| `voice-ru-new`, by voice | 78 of 82 | 17 of 20 | 1.0 s | 81 of 82 | 19 of 20 | 1.1 s |
| `voice-ru-fresh`, by voice | 84 of 87 | 21 of 24 | 1.0 s | 86 of 87 | 23 of 24 | 1.0 s |
| `additions`: said after reading the task | 49 of 49 | 12 of 12 | 1.0 s | 49 of 49 | 12 of 12 | 1.1 s |
| `retell`: thinking aloud for half a minute | 113 of 115 | 6 of 8 | 1.7 s | 115 of 115 | 8 of 8 | 2.1 s |
| **All** | **1,230 of 1,259** | **169 of 197** | | **1,246 of 1,259** | **186 of 197** | |

Forbidden things: 6 with Haiku, none with Sonnet. The rules were tuned while looking at these sets, so on new speech expect a little less. Two runs of the same rules differ by up to ten facts.

The answers came through Claude Code in print mode with low effort and the messages of Meant (`meant-cli prompts`).

**Retelling instead of summarizing.** The first rules said “the message is nearly always shorter than the dictation”, and long speech came out squeezed: “the main thing is…”, “not only…”, “as you go” were the first to disappear, and with them the direction. Ten private dictations, 170 to 1,700 characters of thinking aloud (not in the repository), were taken apart into thoughts. Another model then marked, without knowing the rules, what had become of each thought in six of them, as an ordinary task and as a goal:

| | Thought kept | Blurred | Changed | Lost |
|---|---|---|---|---|
| Haiku 5.5, old rules | 55% | 20% | 13% | 10% |
| Haiku 5.5, new rules | 82% | 8% | 5% | 2% |
| Sonnet 5.6, new rules | 99% | 0% | 0% | 0% |

The judge was Sonnet 5.6, which may like its own style. Opus 5.6 as the judge is stricter and puts them in the same order: 72% for Haiku and 94% for Sonnet with the new rules. More effort did not help Haiku enough: 84% at medium, with single answers of up to 19 s.

What still goes wrong:

- **A word nobody heard.** “Канбан” recognized as “комбайн” makes sense in the sentence, so the AI believes it.
- **Tangled speech with Haiku.** When a misheard word makes a sentence contradict itself, Haiku often leaves the contradiction, where Sonnet restores the word.
- **A trace of a changed decision** with Haiku: “blue, not green” instead of “blue”, 5 of the 197 cases.
- **A scale left out in a correction.** “Two hundred thousand… no, a hundred and fifty” became 150 once.
- **A currency** is sometimes added to a bare number.

Every input and output: [`eval/results/2026-12-29`](../eval/results/2026-12-29).

## Two small recognizers instead of Whisper

GigaAM Multilingual v2 (0.47 GB) with TinyASR (33 MB for Russian, English and Ukrainian) replaced GigaAM-v4 with Whisper large-v3-turbo (0.83 GB together). The whole pipeline, the same language model, the same recordings (one city name in `languages-holdout` was replaced afterwards):

| Set | Whisper turbo, GigaAM-v4 | TinyASR, GigaAM v2 |
|---|---|---|
| Russian: `voice-ru`, `voice-ru-new` | 152 of 165 facts, 29 of 40 clean | **154 of 165**, 30 of 40 clean |
| German, French, Spanish, Polish | **291 of 303**, 29 of 40 clean | 289 of 303, 24 of 40 clean |
| Ukrainian, Japanese, Turkish, Chinese | **255 of 277**, 23 of 40 clean | 248 of 277, 18 of 40 clean |
| Recognition of one phrase | 2.0–2.6 s | **0.5–1.1 s** |

Word errors on live speech, 60 recordings of the Russian podcast “Podlodka” (3,241 words, different speakers): Whisper turbo 6.9 and 7.4%, GigaAM-v4 5.8 and 7.6%, **GigaAM v2 5.2 and 6.5%**, TinyASR 9.8 and 9.3% (the first number is the test part, the second 40 recordings of the training part; the authors of the models may have trained on this open dataset).

- **Which language is spoken.** 212 recordings in 10 languages, no hint: 1 wrong, and none when the speaker's own languages count ten to twenty times as much. On the first 4 seconds alone: 8 wrong without the preference, 3 to 4 with it.
- **Half a second of silence before the speech.** TinyASR lost the first phrase of one recording completely. With the silence it hears 672 of 745 key words instead of 667; on the podcast nothing is gained (9.8% against 9.5%).

**A lost beginning.** Speech that starts with the very first sample made GigaAM drop up to half of a phrase now and then: 2 of 104 recordings. Half a second of silence in front of it repaired one of them, and when a transcript is much shorter than the other one, the fuller one leads. Both now arrive whole.

## The window

A film of 14 seconds of live speech, every frame measured: the text lost its brightness 91 times before the fix and never after it, also when the text no longer fits. A drag to the top corner and beyond the edge of the screen was filmed too: the panel follows, grows down in the upper half and slides back from outside.

## Not tested

- **A real API key in the whole app.** The way from sound to the task was run with Haiku behind a local address. With real services only the check of a key was tried.
- **GPT and Gemini** on the evaluation sets.
- **A live microphone in a noisy room**, Macs with 8 GB, languages outside the sets.

## Repeat it

```sh
scripts/build-cli.sh -c release
M=Packages/MeantKit/.build/release/meant-cli
export MEANT_API_KEY=…
$M eval eval/cases.json                  # written transcripts
$M eval eval/voice-ru.json --audio       # by voice
$M prompts eval/cases.json               # what the AI gets
dist/Meant.app/Contents/MacOS/Meant --demo dictate --audio speech.wav
dist/Meant.app/Contents/MacOS/Meant --demo panel-long --film 14 --snapshot /tmp/film
```
