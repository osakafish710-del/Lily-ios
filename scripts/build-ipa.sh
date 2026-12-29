#!/bin/zsh
# Hibiki fork: same Release IPA build as upstream Lily, built by CI on push to main.
# Builds a Release .ipa for SideStore, AltStore or Feather, which sign it on
# install; it is signed ad hoc only to carry its entitlements. Releases are built by .github/workflows/release.yml.
#
#   scripts/build-ipa.sh            → build/Lily.ipa
set -euo pipefail
root=${0:A:h:h}
out=$root/build
derived=$out/DerivedData
app=$derived/Build/Products/Release-iphoneos/Lily.app

# The last build's app goes too, or files this one no longer has would stay in it
rm -rf "$out/Payload" "$out/Lily.ipa" "$app" "${app:h}/LilyWidget.appex"
# CI passes the Last.fm keys, a local build keeps its own file.
# The keys are optional: without them the app builds with Last.fm unavailable.
if [[ -n ${CI:-} && -n ${LASTFM_API_KEY:-} && -n ${LASTFM_API_SECRET:-} ]]; then
  # Never left on the runner for a later job to read
  trap 'rm -f "$root/Config/Secrets.xcconfig"' EXIT
  # A cancelled job's signal otherwise skips the trap above
  trap 'exit 1' INT TERM
  printf 'LASTFM_API_KEY = %s\nLASTFM_API_SECRET = %s\n' "$LASTFM_API_KEY" "$LASTFM_API_SECRET" > "$root/Config/Secrets.xcconfig"
fi
# Hibiki's bundled fonts and alternate icon are binaries the push route can't
# carry, so they are fetched and drawn here. Neither may fail the build: a
# missing font falls back to the system face, a missing icon word to the
# gradient alone, and the log says which happened.
python3 "$root/scripts/hibiki-assets.py" || print -u2 "WARNING: hibiki assets step failed, fonts may be missing"
hibiki_iconset="$root/App/Resources/Assets.xcassets/Hibiki.appiconset"
if [[ -f "$out/hibiki-assets/Audiowide-Regular.ttf" ]] && swift "$root/scripts/hibiki-icon.swift" "$out/hibiki-assets/Audiowide-Regular.ttf" "$hibiki_iconset"; then
  :
else
  print -u2 "WARNING: hibiki icon word could not be drawn, using the gradient alone"
  python3 "$root/scripts/hibiki-icon-fallback.py" "$hibiki_iconset"
fi
# Post-processing strips the symbol table, which otherwise names every source
# file and object file by its full path on the build machine.
xcodebuild -project "$root/Lily.xcodeproj" -scheme Lily -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
  DEPLOYMENT_POSTPROCESSING=YES \
  build -quiet

mkdir -p "$out/Payload"
cp -R "$app" "$out/Payload/"
# SideStore takes the App Group from the signature's entitlements, so an unsigned build would lose it, the widget first
codesign --force --sign - --entitlements "$root/Config/Lily.entitlements" \
  "$out/Payload/Lily.app/PlugIns/LilyWidget.appex" "$out/Payload/Lily.app"
if grep -rqaF -e "$HOME" "$out/Payload"; then
  print -u2 "Lily.app still holds paths under $HOME; not packaging it."
  exit 1
fi
# ditto keeps the bundle's symlinks and permissions as an .ipa needs them.
(cd "$out" && ditto -c -k --norsrc --keepParent Payload Lily.ipa)
rm -rf "$out/Payload"

print "Built $out/Lily.ipa ($(du -h "$out/Lily.ipa" | cut -f1))"
