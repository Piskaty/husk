#!/usr/bin/env zsh
set -euo pipefail

REPO="${HUSK_GITHUB_REPO:-Piskaty/husk}"
INSTALL_DIR="/Applications"
APP_NAME="Husk.app"
TMP_DIR="$(mktemp -d /tmp/husk-install-XXXXXX)"

cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

if [[ -e "$INSTALL_DIR/$APP_NAME" || -L "$INSTALL_DIR/$APP_NAME" ]]; then
  echo "Husk is already installed. Use Husk → Check for Updates… to update in place."
  exit 1
fi

echo "▸ Checking latest Husk release from github.com/$REPO..."
RELEASE_JSON="$(curl --proto "=https" --proto-redir "=https" -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/$REPO/releases/latest")"

TAG_NAME="$(printf '%s' "$RELEASE_JSON" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')"
ZIP_URL="$(printf '%s' "$RELEASE_JSON" | /usr/bin/python3 -c '
import json, sys
data = json.load(sys.stdin)
assets = data.get("assets", [])
expected = "Husk-" + data["tag_name"].lstrip("v") + "-macos-arm64.zip"
zips = [a["browser_download_url"] for a in assets if a.get("name") == expected]
print(zips[0] if zips else "")
')"

if [[ -z "$ZIP_URL" ]]; then
  echo "✗ Could not find a .zip release archive in $REPO ($TAG_NAME)."
  exit 1
fi

echo "▸ Downloading Husk $TAG_NAME..."
curl --proto '=https' --proto-redir '=https' -fL --progress-bar "$ZIP_URL" -o "$TMP_DIR/Husk.zip"
curl --proto '=https' --proto-redir '=https' -fsSL "$ZIP_URL.sig" -o "$TMP_DIR/Husk.zip.sig"

echo "▸ Verifying release signature..."
/usr/bin/swift - "$TMP_DIR/Husk.zip" <<'SWIFT'
import CryptoKit
import Foundation

let archive = URL(fileURLWithPath: CommandLine.arguments[1])
let text = try String(contentsOf: archive.appendingPathExtension("sig"), encoding: .utf8)
guard let bytes = Data(base64Encoded: "uGF8YCWlDXzBpsDwjQlk48PxFdhUHB3RPUF/uhSiNaM="),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes),
      let signature = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let payload = try? Data(contentsOf: archive, options: .mappedIfSafe),
      key.isValidSignature(signature, for: payload) else {
    FileHandle.standardError.write(Data("Invalid Husk release signature. Installation stopped.\n".utf8))
    exit(1)
}
SWIFT

echo "▸ Extracting to $INSTALL_DIR/$APP_NAME..."
ditto -x -k "$TMP_DIR/Husk.zip" "$TMP_DIR/extracted"

if [[ ! -d "$TMP_DIR/extracted/$APP_NAME" ]]; then
  echo "✗ Expected $APP_NAME inside archive."
  exit 1
fi

/usr/bin/codesign --verify --deep --strict "$TMP_DIR/extracted/$APP_NAME"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$TMP_DIR/extracted/$APP_NAME/Contents/Info.plist")" == "com.stabil.husk" ]]
/bin/mv -n "$TMP_DIR/extracted/$APP_NAME" "$INSTALL_DIR/"
[[ ! -e "$TMP_DIR/extracted/$APP_NAME" ]]

echo "✓ Installed Husk $TAG_NAME to $INSTALL_DIR/$APP_NAME"
echo "▸ Launching Husk..."
open "$INSTALL_DIR/$APP_NAME"
