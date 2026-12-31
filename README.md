<p align="center">
  <img src="docs/icon.png" width="128" alt="June logo">
</p>

<h1 align="center">June</h1>

<p align="center"><b>Hold a key, say what you need, and June answers out loud.</b></p>

<p align="center">
  <a href="https://github.com/kevintheliao/june/releases/latest"><b>⬇️ Download June for Mac</b></a> · <a href="https://kevintheliao.github.io/june/"><b>🌐 Website</b></a>
</p>

---

Hi! 👋 June is a little voice assistant that lives in your menu bar. Think ChatGPT Skydive, but powered by Claude and open for you to poke around in. (June is its own project, not affiliated with OpenAI or Anthropic.)

<p align="center">
  <img src="docs/listening.png" width="343" alt="June listening, showing your words as you speak"><br>
  <sub>Listening: your words show up as you talk</sub>
</p>

<p align="center">
  <img src="docs/answer.png" width="616" alt="June answering a calendar question"><br>
  <sub>Answering: June reads it out as the text appears (example answer)</sub>
</p>

## ✨ What June can do

- 🎙️ **Listen** when you hold the Option key
- 🗣️ **Talk back** in a natural voice
- 👀 **See your screen** and point at things
- 🌐 **Use Chrome** to look things up or get tasks done
- ☀️ **Brief you** on your day

Your speech is turned into text, and June's voice is made, right on your Mac. Claude does the thinking.

## 🧰 What you need

- An Apple Silicon Mac with macOS 14 or newer
- [Claude Code](https://claude.com/claude-code)
- Your own [Anthropic API key](https://console.anthropic.com/settings/keys) (you pay for what you use)
- The Claude in Chrome extension, if you want June to browse for you

## 🚀 Getting started

1. Download `June.dmg` from [Releases](https://github.com/kevintheliao/june/releases/latest).
2. Drag June into Applications and open it.
3. macOS will stop you the first time, because June isn't notarized by Apple. Go to **System Settings → Privacy & Security** and click **Open Anyway**. You only do this once.
4. Follow the short setup window: microphone, screen access and your API key.

The first launch downloads about 300 MB of speech models, so give it a minute. ☕

> This is an early release. A full conversation in the downloaded app hasn't been tested yet, so if something breaks, please [open an issue](https://github.com/kevintheliao/june/issues).

## 💬 Talking to June

Those are the defaults. You can record any talk key or typing shortcut you like in Settings.

| Do this | To |
|---|---|
| Hold **left Option** | talk |
| Double tap **left Option** | cancel |
| Tap **Option + Space** | type instead |
| Say "new topic" | start fresh |
| Say "open settings" | change voice, model, shortcuts and more |

## 🛠️ Build it yourself

You'll need [Homebrew](https://brew.sh), the Xcode command line tools, and Claude Code signed in (this uses your plan's usage).

    git clone https://github.com/kevintheliao/june ~/June && cd ~/June && ./setup.sh

Keep that folder where it is, since the app runs from it.

## 🔒 Please read this

June runs Claude Code with `--permission-mode auto`. That means it can read files, run commands and use your signed-in browser with few or no prompts. It can also mishear you. Your requests and screenshots are sent to Anthropic, and transcripts are saved in `june.log`.

The daytime email and calendar check is off unless you turn it on.

## 👋 Uninstall

Turn June off under **System Settings → General → Login Items**, quit it, and move it to the Trash. Its data is in `~/Library/Application Support/June`.

If you built it yourself:

    for s in server app check remote; do launchctl bootout gui/$UID/local.june.$s; rm -f ~/Library/LaunchAgents/local.june.$s.plist; done
    rm -rf ~/Applications/June.app

## 🙏 Built with

Python, [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT), kokoro-onnx (MIT), ONNX Runtime (MIT), NumPy (BSD), PortAudio (MIT) and [eSpeak NG](https://github.com/espeak-ng/espeak-ng) (GPL v3). Each keeps its own license. June's own code is [MIT](LICENSE).
