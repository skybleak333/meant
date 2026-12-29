#!/bin/zsh
# Memory, CPU and energy of Meant: idle and after a dictation. The speech models leave the memory after ten minutes.
cd "${0:A:h}/.." || exit 1
log="$HOME/Library/Application Support/Meant/Logs/events.log"
defaults write app.meant.mac hasSeenIntroduction -bool true
defaults write app.meant.mac afterDictation insert
defaults write app.meant.mac autoDetectMode -bool true
pkill -x Meant; sleep 0.5; : > "$log"
dist/Meant.app/Contents/MacOS/Meant >/dev/null 2>&1 &
app=$!
sample() {  # sample <label>
  echo "== $1"
  for pid in $app; do
    ps -o pid=,rss=,comm= -p $pid | awk '{n=split($3,a,"/"); printf "  %-14s %6.0f MB", a[n], $2/1024}'
    top -l 2 -s 3 -pid $pid -stats pid,cpu,power | awk '/^PID/{n++} n==2 && $1 ~ /^[0-9]+$/ {printf "   CPU %5s%%   energy %s\n", $2, $3}'
  done
}
sleep 5; sample "idle before the first dictation"
osascript -e 'tell application "TextEdit" to activate' -e 'tell application "TextEdit" to make new document' >/dev/null; sleep 1.2
build/keypress 46 control option; sleep 1
say -v Milena "Поправь опечатку в заголовке страницы контактов."
sleep 0.6; build/keypress 46 control option
for i in {1..60}; do grep -qE "inserted|failed" "$log" && break; sleep 1; done
grep -E "transcribed|rewritten|inserted" "$log"
sleep 10; sample "10 s after a dictation (models in memory)"
kill $app; wait $app 2>/dev/null
