# Lightdive · 轻指

[简体中文](README.md) · English · [Apache-2.0](LICENSE)

Control your Mac by voice. By default Lightdive transcribes speech, finds a window and locates controls on your device. When several buttons match, say “second” or click a numbered option. Say “stop” to interrupt a running task.

**0.8.3 development build** · macOS 14 or later · Intel x86_64 · Swift / AppKit / SwiftUI

![Lightdive walkthrough showing a spoken command, numbered choices, the click result and the double-Esc shortcut](docs/guide-en.gif)

## Offline by default, online by choice

The Intel application bundle includes bilingual speech and a local Qwen model. First launch needs neither an account nor a key. Open **Settings → Online**, choose a service, vision model and dictation method, then **Save and enable**. Returning to **Offline** takes effect immediately. The app remembers your selection.

| Service | Connection | Dictation |
| --- | --- | --- |
| OpenAI | API key and a vision model ID | On device, streaming, speech segments, GPT Live |
| DeepSeek | API key and a model supporting vision and tools | On device, DeepSeek speech |
| ChatGPT · Codex CLI | Select the official CLI executable and sign in with ChatGPT in a browser | On device |
| Custom Responses / Chat Completions | Compatible base URL, model ID and key. Loopback servers can use HTTP | On device |

### On-device dictation with online actions

Select Online and On-device speech to retain local hotwords. Lightdive checks for local actions while you speak. Standalone scroll commands, shortcuts and recognized app launches can run as soon as the command is complete, without waiting for cloud classification. For a named button, Lightdive rechecks the current window and the unique native match before acting. Complex tasks still use your configured intent and vision models. For faster Astra responses choose low for both reasoning settings. Short labels stay by the annotated control. Answers and long replies appear in Summary at the top right of the active display. Drag the header to move it, scroll to read, copy the full text or close it. Say “Close summary” or “Repeat answer” to dismiss or recall it.

On-device dictation automatically uses [VoxLock](https://k2-fsa.github.io/sherpa/onnx/speech-enhancement/voxlock.html) and CAM++ to reduce competing voices. Start speaking normally. The first roughly three seconds of clear speech form an in-memory reference. Stop and restart listening to learn a new voice. Another speaker starting first, short speech or overlapping voices can still cause mistakes or missing words. This cannot verify identity. You can disable it under Microphone and shortcuts.

### Talk while sharing a display

Under **Settings → Online**, choose an OpenAI speech connection with GPT Live access, then select **GPT Live** for dictation. Turn on **Share screen continuously**, pick a display and choose **Save and enable**. Video starts off. You can choose different providers for speech and vision.

<p align="center"><img src="docs/live-en.png" alt="Lightdive settings showing continuous screen sharing and cloud voice intent detection" width="484"></p>

- A red camera on the waveform indicates that the selected display and microphone audio are going to OpenAI while listening. Notifications and other apps can appear. Right-click and select **Stop screen sharing** to keep voice only. Press Esc twice to stop both.
- **Cloud voice intent detection** checks whether you are addressing the assistant, have finished speaking and need a plan. Try saying “Open”, pause and add “Notes”. Incomplete phrases wait up to four more seconds by default. Push-to-talk and pending answers can proceed directly.
- With local dictation, intent detection shares text. The visual task model can still receive window images during execution. See [data flow and costs](docs/online.md#english).

Dictation stays on the Mac by default. **Save and test sample** sends a generated red circle and a color question and reports the answer and time. The sample test accesses no desktop images and executes no model actions. Check that the model identifies a red circle. Provider charges can apply.

[Execution, compatibility and privacy](docs/online.md#english) · [Online execution](Sources/OnlinePilot.swift) · [Streaming protocol](Sources/OnlineWire.swift)

### Answers beside the target

Say “Circle Save” to locate a button without pressing it. Use “Clear marks”, “Restore marks” or “Repeat answer”. Right-click the waveform to copy or recall a reply. The overlay lets clicks pass through to the original window.

![Lightdive overlay and floating reply on a sample note](docs/marks-en.png)

[SayHand feature coverage and differences](docs/feature-map.md#english)

### Follow the demo

1. [Build and start Lightdive](#build-on-an-intel-mac). From the project directory, run `open Tests/Workbench.en.html` to open the English practice page.
2. Enter a note title and click **Save note**. Two **Select** buttons will appear.
3. Say **“Click Select”**. When Lightdive offers two numbered choices, say **“Second”**. The button on the right will darken and the result will show **Right**.
4. Press **Esc** twice to pause listening. Click the waveform to resume. The translucent dark background stays the same. Dark dots stay still until the microphone is active. Green bars move while Lightdive listens, including during a task.

The animation shows the actual Lightdive overlay with simulated input. The practice page keeps your entries in the current tab.

## Try a command

| Task | Example |
| --- | --- |
| Open an app | Open TextEdit |
| Find a control | Click Save |
| Target another app | Click Save in Notes in the background |
| Scroll a window | Scroll down in Notes in the background |
| Wait for a visible label | Wait for Ready then click Continue |
| Choose a result | Option two |
| Hold and release a key | Hold left arrow for 2 seconds, or say “hold right arrow” and then “release” |
| Track a shape | Track the red ball for 3 seconds |

Replace example app and button names with ones actually available on your Mac. Menus, settings and permission descriptions are available in English and Simplified Chinese. Complex messaging commands and some dynamic feedback still use Chinese.

## New in 0.6.0

- Say **“Last task status”** to check the last recorded step. The overlay shows the result. Enable spoken feedback to hear it. Progress survives a restart while the local log is available. Pending commands stay in memory for the current session.
- Say **“Resume last task”** when Lightdive offers to continue after a missing control appears. It looks for the control again in the original window and skips earlier steps. Try it on the [practice page](Tests/Workbench.html) using “点击保存便签，然后点击收藏便签”. Click “加载下一步” when prompted, then resume. Both counters should read 1.
- After you pick a result, Lightdive follows a unique name and item type when the list moves. It also remembers which conversation was first when it located the requested row. Duplicate names may still need a new selection.
- Where the app exposes outgoing messages, Lightdive compares visible copies before and after sending. It waits for new evidence when an identical message already exists. An uncertain send is never automatically repeated. A local send receipt cannot establish delivery or read status.

## Listening and acting in parallel

Try “打开备忘录，然后向下滚动” (“Open Notes, then scroll down”). Once the first clause names an application and stays stable for about 230 ms after the connector, Lightdive can open it while you continue speaking. It prepares the target window for the next step. Clicking, typing and sending still use the complete instruction. A correction or stop can cancel pending work. An app already opened may stay in front.

ScreenCaptureKit streams the target window during relevant commands. Vision can start reading text while you speak. Only the newest waiting frame is kept. A fresh capture must match the window identity, geometry and image bytes to reuse an OCR result. Screen updates can trigger an earlier check, but the final control state or receipt still determines success. Streams end on completion, cancellation or a window change. Idle listening alone does not start screen capture.

Motion tracking requests up to 30 frames per second. OCR runs on demand. Performance depends on hardware, screen updates and app response times. Single-frame capture remains available when streaming fails. With Screen Recording permission, run `lightdive.app/Contents/MacOS/lightdive --check-window-stream` to test only the app’s own animated label.

## Pauses and hotwords

Clear, short local commands can finish early. Incomplete phrases, message follow-ups and uncertain targets keep the configured pause, about **1.5 seconds** by default. Pause briefly between “Open” and “TextEdit” and the timer starts over when you resume. Wait until the command is submitted before giving a separate instruction. Adjust **Pause before acting** in Settings from 0.6 to 3 seconds. After the decoder confirms an endpoint, Lightdive credits silence already observed in the microphone stream. In a noisy room it uses decoder timing. At the fastest setting, a single character gets about 0.3 seconds of extra time to avoid splitting a word. A standalone “stop” skips the extra wait.

**Learn contact and group names automatically** is on by default. During a screen read, control lookup or recipient selection, Lightdive reuses OCR and Accessibility results to learn conversation list titles, verified thread titles and explicitly identified contact or group search results. It skips message previews, bodies and drafts. Learning needs no scheduled screen captures or separate vocabulary download.

The last 128 distinct names stay on this Mac across restarts. Group counts and decorative symbols are stripped. The speech pack skips names it cannot encode. Updates take effect at an utterance boundary. In **Settings → Offline hotwords and app names**, review, remove or clear learned names. Removed names may be learned again. Switching this feature off pauses both learning and use of these names while keeping manual hotwords active.

You can also add your own names and terms. Lightdive derives offline hotwords from the names and display titles of installed apps, including product names in multiword titles. Boosting makes a word more likely and can still produce recognition errors.

Lightdive compares app names, individual words, spellings and pronunciations, then checks Spotlight when needed. Browser candidates come from local web handlers. Correct a Chinese app command on the next turn with “我说的是” (“I meant”) followed by the app name. Choose by number when several apps match. Once the corrected or selected app opens, Lightdive remembers that choice on this Mac and uses it to rank similar pronunciations. Edit or remove mappings in Settings. App name corrections leave dictation, search terms and message bodies unchanged.

For page navigation, Lightdive compares the request with current window labels. The local model can select a visible label when direct matching fails. It can make mistakes. During the session, an explicit choice among the same labels in the same app can be reused at the current location. Starting a new session clears page choices. Model predictions are never saved as preferences.

## Build on an Intel Mac

Install Xcode Command Line Tools, Go 1.22 or later, Python 3 and Git. The build verifies and compiles Opus, then creates a standalone WebRTC helper. The installed app requires neither Go nor Python. The initial dependency setup uses the network. Model weights and precompiled libraries are excluded from this repository.

1. Download and extract [X-ASR](https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2) under `~/Models`, keeping the directory name. It should contain `encoder.int8.onnx`, `decoder.onnx`, `joiner.int8.onnx` and `tokens.txt`.
2. Download a single-file quantization of [Qwen2.5-1.5B-Instruct GGUF](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF), such as Q4_K_M. Save it as `~/Models/Qwen.gguf` or adjust the environment variable below.
3. Run these commands. The bootstrap script verifies the SHA-256 hashes of the dependency archives and builds the CPU inference library locally.

```bash
git clone https://github.com/ambzhang/lightdive.git
cd lightdive
python3 Tools/bootstrap.py

export LIGHTCUE_SPEECH_DIR="$HOME/Models/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05"
export LIGHTCUE_QWEN_MODEL="$HOME/Models/Qwen.gguf"
bash build.sh
open lightdive.app
```

The first build downloads and verifies VoxLock 1.2 and CAM++ weights. For offline builds set LIGHTDIVE_VOXLOCK_DIR to a folder containing [the three model files](Tools/build-voice-focus.sh).

The build produces an ad hoc signed app for local use. Right-click the waveform to open Settings. Microphone access enables dictation, Accessibility allows interaction with other apps, and Screen Recording lets Lightdive read the target window. macOS may request permissions again after a rebuild.

<p align="center">
  <img src="docs/settings-en.png" alt="English Lightdive settings showing Microphone, Accessibility and Screen Recording granted" width="484">
</p>

| Shortcut | Action |
| --- | --- |
| Control + Option + Space | Show or hide the overlay |
| Control + Option + M | Start or pause listening |
| Control + Option + . | Stop the task |
| Esc twice | Stop the task and pause listening |

## Background mouse

An app-specific click can use a window that is already open in the background. An explicit “open” command still brings the app forward. If several windows or controls match, choose a number. Lightdive checks the selected window again before dispatch. An explicit background request reports a missing window if the app has none available.

Lightdive first tries the Accessibility action `AXPress`. For custom controls it can use Vision OCR, plus/minus shape detection or color matching and send mouse events directly to the target process. Feedback distinguishes a button response, a visual change and an unverified event. A changed image alone cannot confirm message delivery.

If the target moves or resizes before dispatch, Lightdive locates the control again in the same window and process, up to twice. Cancellation after a mouse-down still releases the button. An unchanged image never triggers a repeat click.

Targeted clicks use Apple's undocumented `CGEventSetWindowLocation` interface. Behavior can vary across OS versions and apps. Background scrolling is experimental. An app may activate itself or ignore an event. Ball tracking and sustained key presses are independent primitives. Autonomous gameplay is still out of scope for this build.

## Privacy and real actions

Offline mode processes speech, OCR and intent locally. Online mode sends the task, conversation context, preferences and task window images to your provider. Cloud dictation sends audio. GPT Live continuously sends microphone audio while listening, along with a full display when screen sharing is enabled. Web searches, messages and other actions can still use the target app’s network connection. Speech recognition can make mistakes. Commands may send messages or delete content immediately. Stopping a task does not undo completed actions.

Local logs in `~/Library/Logs/LightCue/` contain step metadata, app identifiers, match counts and timings. Keep personal logs, account details and chat screenshots out of public issues.

## Tests and source

```bash
bash check-local.sh
python3 Tests/OnlineMock.py
.build/local-tests --live
.build/local-tests --ocr
.build/local-tests --speed
.build/local-tests --automation
.build/local-tests --background-practice
bash Tests/voice-replay.sh
python3 Tests/PauseReplay.py
bash test.sh
```

You can also run `lightdive.app/Contents/MacOS/lightdive --check-background-mouse` after building. The self-check sends 24 single clicks, one double click, one right click and two opposite scrolls to its own covered child window. It checks event order, locations, press and release pairs, scroll distance, the covering panel, foreground app and pointer movement. Keep the pointer still and avoid switching apps during the check.

Speech replay uses the macOS Tingting voice. The final command builds compatibility tests separately and runs a loopback mock server.

- [Speech input](Sources/OfflineSpeech.swift) · [Task runner](Sources/Pilot.swift) · [English commands](Sources/CommandsEN.swift)
- [Background mouse](Sources/WindowMouse.swift) · [Visual tracking](Sources/LiveTargets.swift) · [Regression tests](Tests/AutomationChecks.swift)

Lightdive is licensed under [Apache-2.0](LICENSE). Retain applicable copyright and license notices and identify modified files when redistributing. See [third-party components](THIRD_PARTY.md) and [NOTICE](NOTICE) for separate licenses.
