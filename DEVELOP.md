# Changing ClaudeLive

The source is in `source/` (a Swift package). `source/Sources/LiveCore` is the tested logic, `source/Sources/ClaudeLive` is the app, and `source/talk.sh` links it to a Claude Code session.

```bash
cd ~/.claude/skills/claude-live/source && swift test && ./build.sh --me
```

- `./build.sh --me` installs in `~/Applications` for this account only, and `talk.sh` prefers that copy. `./build.sh` replaces `/Applications/ClaudeLive.app`, which every account on this Mac shares, and needs an administrator account. Quit the app first.
- After an install macOS asks for the camera and microphone again, because the app is not signed with a developer certificate.
- The installer ends by preparing text recognition and the Mac's own model. It usually takes seconds, and up to two minutes the first time on an account. If it is skipped, the first call does it in the background, and until it is done Claude gets a sharp picture instead of the text.

## Test it without the camera, microphone or speakers

This holds a real call with recordings and a picture. It uses a few thousand tokens, and none with `--bridge`.

```bash
say -o /tmp/q.aiff "What colour is this?"
~/Applications/ClaudeLive.app/Contents/MacOS/ClaudeLive --selftest picture.jpg /tmp/q.aiff
```

- It prints each message as Claude gets it, and fails unless every recording is heard. `over:file` plays one while Claude is speaking, `echo:file` plays Claude's own words, which must be ignored, and a number is a pause in seconds.
- To test the link to a session, make a folder whose name starts with `ClaudeLiveBridge`, put the greeting in a file named `hello` in it (and for a light call the brief in `brief`), and add `--bridge folder` or `--light folder`. Run `talk.sh` with `CLAUDELIVE_DIR` set to that folder. The app must run from a path that contains `MacOS/ClaudeLive`.

## How it saves tokens

- `Look` decides on the Mac whether a message needs a picture. A picture costs ⌈width/28⌉ × ⌈height/28⌉ tokens, now and in every later turn: about 210 for the small size, 1,200 for the sharp one.
- `Eyes` reads print and codes, and describes pictures for a session, with what macOS has built in. The describing model misreads small print, so text always comes from text recognition.
- `VoiceCommand` handles stop, repeat, slower, faster and goodbye without Claude. `StatsNote` tells Claude about the meters only when it matters.
- The prompts in `ClaudeSession` are read again in every turn, so keep them short.

## Other accounts on this Mac

Each person needs their own Claude sign-in: they run `claude` in Terminal once and sign in (`/opt/homebrew/bin/claude` if the short name isn't found). For calls linked to their own Claude Code sessions they also copy the skill, and copy it again after an update of the shared app:

```bash
mkdir -p ~/.claude/skills && cp -R /Applications/ClaudeLive.app/Contents/Resources/claude-live ~/.claude/skills/
```

## When something is wrong

- "Connection to Claude closed" or a sign-in error: have the user run `claude` in a terminal and sign in.
- No sound, or no reaction to speech: check the input and output devices in System Settings → Sound.
- Better voice: System Settings → Accessibility → Read & Speak → system voice → Manage Voices, then pick it in the app.
- To quit the app: `osascript -e 'quit app "ClaudeLive"'`
