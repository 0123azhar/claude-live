#!/bin/bash
# Lets an open Claude Code session hold a ClaudeLive call.
#   talk.sh start [< hello]  opens a call in which this session hears and answers everything. A hello is spoken at once
#   talk.sh light < brief    opens a light call: the app's own Claude does the talking and hands work to this session.
#                            The brief is a hello, a line with only ---, then what that Claude should know
#   talk.sh restart          like start, but only if this session ended the last call, never if the person hung up
#   talk.sh ring [light]     rings the person, with the hello as the reason. The call starts only if they press Answer
#   talk.sh say  < text      speaks the text, then waits for what the person says next (light call: for the next job)
#   talk.sh tell < text      speaks the text and returns at once, for a word before or during longer work
#   talk.sh wait             waits again without speaking
#   talk.sh end  < text      speaks the text, then ends the call
# The newest camera picture is in $dir/frame.jpg, except in a light call.
set -euo pipefail
dir="${CLAUDELIVE_DIR:-$HOME/Library/Caches/ClaudeLiveBridge}"
# A copy in the person's own Applications folder comes before the shared one.
app="$HOME/Applications/ClaudeLive.app"
[ -d "$app" ] || app="/Applications/ClaudeLive.app"
# Only this account's processes: someone else on this Mac may be on a call too.
pgrep() { command pgrep -U "$(id -u)" "$@"; }
limit="${CLAUDELIVE_WAIT:-540}" pause=0.1
# In a light call the session waits in the background, for as long as the call lasts.
if [ -f "$dir/brief" ]; then limit="${CLAUDELIVE_WAIT:-86400}" pause=0.5; fi

linked_app() { pgrep -f "MacOS/ClaudeLive .*$(basename "$dir")" | head -1; }
clean() { rm -f "$dir/heard" "$dir/frame.jpg" "$dir/hello" "$dir/brief" "$dir/transcript"; }
input() { local text=""; [ -t 0 ] || IFS= read -r -t 5 -d '' text || true; printf '%s' "$text"; }

new_words() { # prints what this session hasn't read yet, or fails if there is nothing
  local last=0 turn words
  [ -f "$dir/heard" ] || return 1
  if [ -f "$dir/last" ]; then read -r last < "$dir/last"; fi
  # Opened once, since the app replaces the whole file.
  { read -r turn; [ "$turn" -gt "$last" ] && words=$(cat); } < "$dir/heard" || return 1
  echo "$turn" > "$dir/last"
  printf '%s\n' "$words"
}

wait_turn() {
  local pid until=$((SECONDS + limit))
  pid=$(linked_app || true)
  while [ $SECONDS -lt $until ]; do
    if [ -f "$dir/ended" ]; then
      echo "CALL ENDED: $(cat "$dir/ended")"
      if [ -s "$dir/transcript" ]; then echo "What was said:"; cat "$dir/transcript"; fi
      clean; return
    fi
    if new_words; then return; fi
    if ! kill -0 "$pid" 2>/dev/null; then
      [ -f "$dir/ended" ] && continue
      echo "CALL ENDED: the app is closed."; clean; return
    fi
    sleep "$pause"
  done
  echo "NOTHING HEARD for $limit seconds. The call is still open."
}

# Tells the app how full this session's memory is, from the token counts in its own transcript. Never stops a call.
share_context() {
  local file use
  [ ! -f "$dir/brief" ] || return 0 # the meter then shows the app's own Claude
  file=$(ls "$HOME"/.claude/projects/*/"${CLAUDE_CODE_SESSION_ID:-none}".jsonl 2>/dev/null | head -1) || true
  [ -n "$file" ] || return 0
  use=$(tail -n 400 "$file" | jq -Rr 'fromjson? | select(.type == "assistant" and .isSidechain != true) | .message | select(.usage)
    | .usage as $u | ($u.input_tokens + $u.cache_creation_input_tokens + $u.cache_read_input_tokens + $u.output_tokens) as $n | select($n > 0)
    | "\($n) \(if (.model | test("-4-5|haiku-4")) then 200000 else 1000000 end)"' 2>/dev/null | tail -1) || true
  [ -n "$use" ] || return 0
  echo "$use" > "$dir/context.new" && mv "$dir/context.new" "$dir/context" || true
}

reply() { # number and words, written in one step so the app never sees half a reply
  if [ ! -d "$dir" ] || [ -f "$dir/ended" ]; then wait_turn; exit 0; fi # they hung up meanwhile
  share_context
  { echo "$(cat "$dir/last" 2>/dev/null || echo 0) $1"; cat; } > "$dir/reply.new"
  mv "$dir/reply.new" "$dir/reply"
}

# A call is open if the app belongs to a session that hasn't ended, or has its own Claude running.
in_call() {
  local pid; pid=$(pgrep -d , -f "ClaudeLive.app/Contents/MacOS/ClaudeLive" || true) # the shared and the own copy may both be open
  [ -n "$pid" ] && { pgrep -P "$pid" >/dev/null || { [ -n "$(linked_app || true)" ] && [ ! -f "$dir/ended" ]; }; }
}

quit_app() { # waits up to 5 seconds
  osascript -e 'quit app "ClaudeLive"' >/dev/null 2>&1 || true
  for _ in $(seq 50); do pgrep -f "ClaudeLive.app/Contents/MacOS/ClaudeLive" >/dev/null || return 0; sleep 0.1; done
}

open_app() { # $1: --bridge or --light, $2: the hello, $3: the brief
  if in_call; then echo "A call is already running. End it first."; exit 1; fi
  if pgrep -f "ClaudeLive.app/Contents/MacOS/ClaudeLive" >/dev/null; then quit_app; fi
  rm -rf "$dir"; mkdir -m 700 -p "$dir"
  limit="${CLAUDELIVE_WAIT:-540}" pause=0.1
  if [ -n "$2" ]; then printf '%s\n' "$2" > "$dir/hello"; fi
  if [ "$1" = --light ]; then printf '%s\n' "$3" > "$dir/brief"; fi
  share_context
  open "$app" --args "$1" "$dir"
  for _ in $(seq 50); do [ -z "$(linked_app || true)" ] || break; sleep 0.1; done
}

start_call() { # $1: hello
  open_app --bridge "$1" ""
  # Without a hello the first thing to come is a request to greet them.
  if [ -z "$1" ]; then limit=120; fi
  wait_turn
}

light_call() { # $1: hello, $2: brief
  open_app --light "$1" "$2"
  local until=$((SECONDS + 90))
  while [ $SECONDS -lt $until ]; do
    if [ -f "$dir/ready" ]; then
      echo "LIGHT CALL OPEN. Now run \"talk.sh wait\" in the background and end your turn: it returns when there is a job for you, or when the call has ended."
      return
    fi
    if [ -f "$dir/ended" ] || [ -z "$(linked_app || true)" ]; then wait_turn; exit 1; fi
    sleep 0.1
  done
  echo "STILL CONNECTING. They may need to allow the camera and microphone. Run \"talk.sh wait\" in the background."
}

split_brief() { # sets hello and brief from $1
  hello=$(printf '%s\n' "$1" | awk '/^---$/ { exit } { print }')
  brief=$(printf '%s\n' "$1" | awk 'after { print } /^---$/ { after = 1 }')
}

case "${1:-}" in
  start) start_call "$(input)" ;;
  restart)
    if [ "$(cat "$dir/ended" 2>/dev/null)" != "The call ended." ]; then
      echo "NOT RESTARTED: the person hung up, or the call did not end normally. Start again only if they ask."; exit 1
    fi
    start_call "$(input)" ;;
  light)
    split_brief "$(input)"
    if [ -z "$brief" ]; then echo "NOT STARTED: the brief is missing. Send a hello, a line with only ---, then what the app's Claude should know."; exit 1; fi
    light_call "$hello" "$brief" ;;
  ring)
    if in_call; then echo "NOT RUNG: a call is already open."; exit 1; fi
    split_brief "$(input)"
    if [ "${2:-}" = light ] && [ -z "$brief" ]; then echo "NOT RUNG: the brief is missing."; exit 1; fi
    ( for _ in $(seq 10); do afplay /System/Library/Sounds/Glass.aiff; sleep 1.2; done ) >/dev/null 2>&1 &
    sound=$!; disown $sound
    trap 'kill $sound 2>/dev/null || true' EXIT
    # Return and Esc both decline, so typing can't answer by accident.
    answer=$(osascript - "$(printf '%s' "$hello" | head -c 200)" <<'OSA' 2>/dev/null || true
on run argv
  activate
  set r to display dialog ("Claude is calling." & return & return & item 1 of argv & return & return & "Answering turns on your camera and microphone.") with title "ClaudeLive" buttons {"Decline", "Answer"} default button "Decline" cancel button "Decline" giving up after 30
  if gave up of r then return "missed"
  return button returned of r
end run
OSA
)
    kill $sound 2>/dev/null || true
    case "$answer" in
      Answer) if [ "${2:-}" = light ]; then light_call "$hello" "$brief"; else start_call "$hello"; fi ;;
      missed) echo "NO ANSWER. Leave the message in the chat."; exit 1 ;;
      *) echo "DECLINED. Leave the message in the chat and don't ring again about it."; exit 1 ;;
    esac ;;
  say) reply say; wait_turn ;;
  tell) reply tell; echo "Spoken. Finish with say when you have the rest."; new_words || true ;;
  wait) wait_turn ;;
  end)
    reply end
    out=$(limit=40 wait_turn)
    # The goodbye wasn't spoken, such as when they kept talking. Hang up anyway.
    if in_call; then
      quit_app
      if in_call; then echo "STILL OPEN: ask the person to press End."; exit 1; fi
      clean; echo "The call ended." > "$dir/ended"
      echo "CALL ENDED: closed the app. Their last words: $out"
    else
      printf '%s\n' "$out"
    fi ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
