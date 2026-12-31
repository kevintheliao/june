#!/bin/bash
# First-time setup on a new Mac: tools, Python packages, speech models, then the app.
set -e
cd "$(dirname "$0")"
command -v brew >/dev/null || { echo "Install Homebrew first: https://brew.sh"; exit 1; }
command -v swiftc >/dev/null || { echo "Run: xcode-select --install"; exit 1; }
command -v claude >/dev/null || { echo "Install Claude Code and sign in first: https://claude.com/claude-code"; exit 1; }
brew install whisper-cpp ical-buddy python@3.12
[ -d tts-env ] || "$(brew --prefix python@3.12)/bin/python3.12" -m venv tts-env
tts-env/bin/python -m pip install -q -r requirements.txt
mkdir -p models
get() { [ -f "models/$1" ] || { curl -fL --progress-bar -o "models/$1.part" "$2/$1" && mv "models/$1.part" "models/$1"; }; }
K=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0
get ggml-small.en-q5_1.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main
get kokoro-v1.0.int8.onnx $K
get voices-v1.0.bin $K
./install.sh
echo "Done. Click the June icon in the menu bar to set your name. Allow microphone and screen recording when asked."
