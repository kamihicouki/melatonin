#!/bin/zsh
set -euo pipefail

cd "${0:A:h:h}"
project=Melatonin.xcodeproj
scheme=MelatoninStore

# 現行の開発版を、設定ミスでApp Storeに送らない。
if [[ ! -f "$project/xcshareddata/xcschemes/$scheme.xcscheme" ]]; then
    print -u2 '公開APIのみを使う Mac App Store 専用スキーム MelatoninStore が必要です。'
    exit 1
fi
if [[ "${1:-}" == --check-target ]]; then
    exit 0
fi

: "${APPLE_TEAM_ID:?}" "${APP_STORE_CERTIFICATES_BASE64:?}" "${APP_STORE_CERTIFICATES_PASSWORD:?}" "${APP_STORE_PROFILE_BASE64:?}"
output="${1:A}"
mkdir -p "$output"
temporary=$(mktemp -d "${RUNNER_TEMP:-/tmp}/melatonin-store.XXXXXX")
keychain="$temporary/store.keychain-db"
profile_destination=''
original_keychains=( "${(@f)$(security list-keychains -d user | sed -E 's/^[[:space:]]*"([^"]+)"$/\1/')}" )
cleanup() {
    security list-keychains -d user -s "${original_keychains[@]}" >/dev/null 2>&1 || true
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    if [[ -n "$profile_destination" ]]; then unlink "$profile_destination" || true; fi
    /usr/bin/find "$temporary" -depth -delete
}
trap cleanup EXIT

umask 077
print -rn -- "$APP_STORE_CERTIFICATES_BASE64" | base64 -D > "$temporary/signing.p12"
print -rn -- "$APP_STORE_PROFILE_BASE64" | base64 -D > "$temporary/store.provisionprofile"
security cms -D -i "$temporary/store.provisionprofile" > "$temporary/profile.plist"
profile_name=$(plutil -extract Name raw "$temporary/profile.plist")
profile_uuid=$(plutil -extract UUID raw "$temporary/profile.plist")

profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profiles"
profile_path="$profiles/$profile_uuid.provisionprofile"
if [[ -e "$profile_path" ]]; then
    cmp -s "$temporary/store.provisionprofile" "$profile_path" || exit 1
else
    cp "$temporary/store.provisionprofile" "$profile_path"
    profile_destination="$profile_path"
fi

password=$(openssl rand -hex 24)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$temporary/signing.p12" -k "$keychain" -P "$APP_STORE_CERTIFICATES_PASSWORD" \
    -T /usr/bin/codesign -T /usr/bin/productbuild
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "${original_keychains[@]}"

archive="$temporary/Melatonin.xcarchive"
xcodebuild archive -project "$project" -scheme "$scheme" -configuration Release -destination 'generic/platform=macOS' \
    -archivePath "$archive" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY='Apple Distribution' PROVISIONING_PROFILE_SPECIFIER="$profile_name"

application_path=$(plutil -extract ApplicationProperties.ApplicationPath raw "$archive/Info.plist")
app="$archive/Products/$application_path"
plist="$app/Contents/Info.plist"
executable=$(plutil -extract CFBundleExecutable raw "$plist")
/usr/bin/strings -a "$app/Contents/MacOS/$executable" > "$temporary/symbols.txt"
if /usr/bin/grep -Eq 'DisplayServices(Get|Set)Brightness|/System/Library/PrivateFrameworks/' "$temporary/symbols.txt"; then
    print -u2 '非公開の輝度制御コードが含まれています。'
    exit 1
fi
codesign --verify --strict "$app"
codesign -d --entitlements :- "$app" > "$temporary/entitlements.plist" 2>/dev/null
[[ "$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.app-sandbox" "$temporary/entitlements.plist")" == true ]]

cat > "$temporary/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>installerSigningCertificate</key><string>Mac Installer Distribution</string>
</dict></plist>
PLIST
bundle_id=$(plutil -extract CFBundleIdentifier raw "$plist")
plutil -insert teamID -string "$APPLE_TEAM_ID" "$temporary/export.plist"
plutil -insert provisioningProfiles -json '{}' "$temporary/export.plist"
/usr/libexec/PlistBuddy -c "Add :provisioningProfiles:$bundle_id string $profile_name" "$temporary/export.plist"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$temporary/export.plist" -exportPath "$temporary/export"

packages=( "$temporary"/export/*.pkg(N) )
[[ "${#packages}" == 1 ]]
pkgutil --check-signature "$packages[1]"
cp "$packages[1]" "$output/Melatonin.pkg"
plutil -extract CFBundleShortVersionString raw "$plist" > "$output/version"
plutil -extract CFBundleVersion raw "$plist" > "$output/build"
printf '%s\n' "$bundle_id" > "$output/bundle-id"
