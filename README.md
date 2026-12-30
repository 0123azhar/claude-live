# ClaudeLive

A Mac app for hands-free calls with Claude. You talk, Claude answers out loud, and Claude sees still pictures from your camera. It can continue the Claude Code session you are already in.

Claude models take text and images only. The Mac turns speech into text, picks still pictures and reads replies aloud. It is not continuous video or native audio.

## Requirements

- macOS 26 or later
- Swift (Xcode or its command line tools)
- Claude Code, installed and signed in. Calls count towards your Claude plan.

## Install

The skill and `talk.sh` expect this repository at `~/.claude/skills/claude-live`:

```bash
git clone https://github.com/0123azhar/claude-live.git ~/.claude/skills/claude-live
```

```bash
cd ~/.claude/skills/claude-live/source && ./build.sh --me
```

This installs the app in `~/Applications`. macOS asks for camera and microphone access on the first call.

## Use

In Claude Code, ask to start a call. To call without a session, open the app and press **Start**. Say "goodbye" or press **End** to hang up.

## More

- [SKILL.md](SKILL.md): how Claude runs a call
- [DEVELOP.md](DEVELOP.md): changing, testing and troubleshooting

## License

[MIT](LICENSE)
