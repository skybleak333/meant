#!/bin/zsh
# All pictures of docs/screens, light and dark, taken by the app itself. No key and no history of the user gets into them.
# One at a time: only the window in front shows its buttons in colour.
cd "${0:A:h}/.." || exit 1
app=dist/Meant.app/Contents/MacOS/Meant
for scene in onboarding onboarding-permissions onboarding-ai panel-listening panel-composing panel-review panel-review-goal panel-review-question panel-adding panel-review-added menu \
             settings-ai settings-dictation settings-language settings-apps settings-general; do
  for look in light dark; do
    $app --demo $scene --connected --appearance $look --snapshot docs/screens/$scene-$look -AppleLanguages '(en)' >/dev/null 2>&1
  done
done
