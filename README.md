# June

A voice assistant for your Mac. Hold Option, talk, and it answers out loud. It can see your screen, point at things, and use Chrome.

Speech recognition (whisper.cpp) and the voice (Kokoro) run on your Mac. The thinking is done by Claude through Claude Code.

## Sign-in

June runs the unmodified Claude Code CLI. By default it uses your own Claude Code sign-in. You can instead paste an Anthropic API key in Settings; it is stored in your macOS Keychain. June never reads or handles your claude.ai login. June is not affiliated with or endorsed by Anthropic.

## Download

Get `June.dmg` from Releases and drag June into Applications. You need Claude Code installed and your own Anthropic API key (billed by use). The first launch downloads about 300 MB of speech models.

The build is not notarized yet, so the first time, open System Settings, Privacy & Security, and click Open Anyway.

## Requirements

- Apple Silicon Mac, macOS 14 or later
- [Claude Code](https://claude.com/claude-code), signed in (usage counts against your plan)
- [Homebrew](https://brew.sh) and Xcode command line tools
- For web and email tasks, the Claude in Chrome extension

## Install

    git clone https://github.com/kevintheliao/june ~/June && cd ~/June && ./setup.sh

Keep the folder where you cloned it. The app runs from those files.

## First launch

June asks for microphone and screen access, then says hello using your Mac account name.

## Use

- Hold left Option to talk. Double tap it to cancel. Option+Space, tapped, lets you type.
- Say "new topic" to start a fresh chat, or "open settings".
- Click the menu bar icon to set your name, voice, model, talk key, Gmail accounts and more.

## Read this before installing

June runs Claude Code with `--permission-mode auto`, so it can read files, run commands and use your signed-in browser with few or no prompts. Speech recognition can mishear. Screenshots and your requests are sent to Anthropic. Transcripts are saved in `june.log` in the app folder.

The daytime email and calendar check is off by default.

## Uninstall

    for s in server app check remote; do launchctl bootout gui/$UID/local.june.$s; rm -f ~/Library/LaunchAgents/local.june.$s.plist; done
    rm -rf ~/Applications/June.app

## Third-party software

June.dmg bundles Python, whisper.cpp (MIT), kokoro-onnx (MIT), ONNX Runtime (MIT), NumPy (BSD), PortAudio (MIT) and eSpeak NG (GPL v3, source: https://github.com/espeak-ng/espeak-ng). Each keeps its own license.
