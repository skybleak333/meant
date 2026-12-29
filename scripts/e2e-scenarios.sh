#!/bin/zsh
# End-to-end scenarios with the real app and TextEdit. Each prints the log of stages and the final text.
cd "${0:A:h}/.." || exit 1
S=${SCRATCH:-/tmp}
log="$HOME/Library/Application Support/Meant/Logs/events.log"
launch() {   # launch <preview-policy> [manual-mode]
  defaults write app.meant.mac hasSeenIntroduction -bool true
  defaults write app.meant.mac afterDictation "$1"
  if [ -n "$2" ]; then defaults write app.meant.mac autoDetectMode -bool false; defaults write app.meant.mac manualMode "$2"
  else defaults write app.meant.mac autoDetectMode -bool true; fi
  pkill -x Meant; sleep 0.5; mkdir -p "${log:h}"; : > "$log"
  dist/Meant.app/Contents/MacOS/Meant >/dev/null 2>&1 &
  sleep 3
}
textedit() {  # a new document with the text $1 (may be empty)
  osascript -e 'tell application "TextEdit" to activate' -e "tell application \"TextEdit\" to make new document with properties {text:\"$1\"}" >/dev/null
  sleep 1.2
}
waitlog() { for i in {1..150}; do grep -qE "$1" "$log" && return 0; sleep 1; done; return 1; }
result() { sleep 1; echo "--- events"; cat "$log"; echo "--- TextEdit"; osascript -e 'tell application "TextEdit" to get text of document 1'; echo; }

case $1 in
selection)
  launch insert
  textedit "короче нужно поправить баг в логине: после ввода пароля редирект идёт на /home а должен на /dashboard. ну и не трогай регистрацию"
  build/keypress 0 command; sleep 0.4             # ⌘A: select all
  build/keypress 46 control option shift                   # ⌃⌥⇧M: selection → task
  waitlog "inserted|failed|review"; result ;;
goal-long)
  launch insert claudeGoal
  textedit ""
  build/keypress 46 control option; sleep 1
  say -v Samantha -r 185 "$(cat $S/goal-long.txt)"
  sleep 0.8; build/keypress 46 control option
  waitlog "inserted|failed|review"; result ;;
cancel)
  launch insert
  textedit ""
  build/keypress 46 control option; sleep 1
  say -v Milena "Это должно отмениться и ничего не вставить."
  build/keypress 53                                # Esc
  sleep 4; result ;;
push-to-talk)
  launch insert
  textedit ""
  build/keypress 61 option-down; sleep 1           # right ⌥ down
  say -v Milena "Поправь опечатку в заголовке страницы контактов."
  sleep 0.6; build/keypress 61 option-up           # released
  waitlog "inserted|failed|review"; result ;;
preview-enter)
  launch review
  textedit ""
  build/keypress 46 control option; sleep 1
  say -v Milena "Добавь на страницу профиля кнопку выхода. Только не меняй цвета."
  sleep 0.8; build/keypress 46 control option
  waitlog "review"; sleep 1.5
  build/keypress 36 command                        # ⌘↩ inserts
  waitlog "inserted|failed"; result ;;
esac
