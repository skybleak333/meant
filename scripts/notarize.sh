#!/bin/zsh
# Takes the latest release from GitHub, signs it with your Developer ID, has it notarized by Apple and puts it back.
# The app is still built by GitHub, and the certificate never leaves your Mac.
# Once, to save the access to Apple in the keychain: xcrun notarytool store-credentials meant
set -euo pipefail
cd "${0:A:h}/.."
repo=https://github.com/skybleak333/meant
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

identity=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
[[ -n $identity ]] || { echo "error: no Developer ID Application certificate in the keychain"; exit 1; }
xcrun notarytool history --keychain-profile meant >/dev/null 2>&1 ||
  { echo "error: no access to Apple yet, run: xcrun notarytool store-credentials meant"; exit 1; }

tag=$(basename "$(curl -fsSL -o /dev/null -w '%{url_effective}' $repo/releases/latest)")
curl -fsSL -o "$work/release.zip" "$repo/releases/download/$tag/Meant.zip"
ditto -x -k "$work/release.zip" "$work"
app=$work/Meant.app
echo "signing $tag"
codesign --force --options runtime --timestamp --sign "$identity" "$app/Contents/Frameworks/CTranscribe.framework"
codesign --force --options runtime --timestamp --sign "$identity" --entitlements App/Meant/Resources/Meant.entitlements "$app"
codesign --verify --deep --strict "$app"

echo "waiting for Apple, usually a few minutes"
ditto -c -k --keepParent "$app" "$work/submit.zip"
xcrun notarytool submit "$work/submit.zip" --keychain-profile meant --wait | tee "$work/notary.log" || true
if ! grep -q "status: Accepted" "$work/notary.log"; then
  xcrun notarytool log "$(awk '/^ *id:/ {print $2; exit}' "$work/notary.log")" --keychain-profile meant
  exit 1
fi
xcrun stapler staple "$app"
spctl --assess --type execute "$app"
mkdir -p dist
rm -f dist/Meant.zip
ditto -c -k --keepParent "$app" dist/Meant.zip
echo "notarized: dist/Meant.zip"
[[ ${1:-} == --publish ]] || exit 0

# A commit on top of main with the zip in it, made without touching the working copy.
# .github/workflows/notarized.yml moves the zip to the release and deletes the branch.
export GIT_INDEX_FILE=$work/index
git read-tree origin/main
git update-index --add --cacheinfo "100644,$(git hash-object -w dist/Meant.zip),Meant.zip"
commit=$(git commit-tree "$(git write-tree)" -p origin/main -m "$tag")
git push --force origin "${commit}:refs/heads/notarized"
