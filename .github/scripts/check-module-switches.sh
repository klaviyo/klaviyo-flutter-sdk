#!/usr/bin/env bash
# Checks which Klaviyo modules ios/klaviyo_flutter_sdk/Package.swift links for
# different Info.plist keys and environment variables. Needs macOS with Xcode.
#
# Usage: check-module-switches.sh   (from the repo root)
set -euo pipefail

plugin="$PWD/ios/klaviyo_flutter_sdk"
work=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$work"' EXIT
unset KLAVIYO_INCLUDE_FORMS KLAVIYO_INCLUDE_LOCATION KLAVIYO_INCLUDE_INBOX
failures=0

# new_app <name> [INFOPLIST_FILE value...]: an app that contains a copy of the manifest
# where Flutter links the plugin.
new_app() {
  app="$work/$1"
  package="$app/ios/Flutter/ephemeral/Packages/.packages/klaviyo_flutter_sdk"
  mkdir -p "$app/ios/Runner.xcodeproj" "$app/ios/Runner" "$package"
  touch "$app/pubspec.yaml"
  cp "$plugin/Package.swift" "$package/"
  shift
  for value in "$@"; do
    printf '\t\t\t\tGENERATE_INFOPLIST_FILE = YES;\n\t\t\t\tINFOPLIST_FILE = %s;\n' "$value"
  done > "$app/ios/Runner.xcodeproj/project.pbxproj"
}

# plist <path under ios/> [key type value]...
plist() {
  local file="$app/ios/$1"
  shift
  plutil -create xml1 "$file"
  while [ $# -gt 0 ]; do
    plutil -insert "KLAVIYO_INCLUDE_$1" "-$2" "$3" "$file"
    shift 3
  done
}

# expect <description> <modules> [VAR=value...]
expect() {
  local description="$1" expected="$2" actual
  shift 2
  actual=$(cd / && env "$@" swift package --manifest-cache none --package-path "$package" dump-package \
    | grep -oE '"Klaviyo(Forms|Location|Inbox)"' | tr -d '"' | sed 's/Klaviyo//' | sort -u | paste -sd, -)
  if [ "$actual" = "$expected" ]; then
    echo "ok: $description"
  else
    echo "FAILED: $description: expected '$expected', got '$actual'"
    failures=$((failures + 1))
  fi
}

new_app stock Runner/Info.plist
expect "no Info.plist" Forms
plist Runner/Info.plist
expect "no keys" Forms
expect "variables only" Inbox,Location KLAVIYO_INCLUDE_FORMS=false KLAVIYO_INCLUDE_LOCATION=true KLAVIYO_INCLUDE_INBOX=true
plist Runner/Info.plist FORMS bool false LOCATION bool true INBOX bool true
expect "boolean keys" Inbox,Location
expect "variables win over keys" Forms KLAVIYO_INCLUDE_FORMS=true KLAVIYO_INCLUDE_LOCATION=false KLAVIYO_INCLUDE_INBOX=false
expect "empty variables fall through to keys" Inbox,Location KLAVIYO_INCLUDE_FORMS= KLAVIYO_INCLUDE_LOCATION= KLAVIYO_INCLUDE_INBOX=
plist Runner/Info.plist FORMS string false LOCATION string true INBOX string YES
expect "string keys" Location
echo "not a plist" > "$app/ios/Runner/Info.plist"
expect "unreadable Info.plist" Forms

new_app flavors '"$(SRCROOT)/Runner/Info-dev.plist"' Runner/Info-prod.plist
plist Runner/Info-dev.plist LOCATION bool true FORMS bool false
plist Runner/Info-prod.plist LOCATION bool false
expect "one flavor true, one false" Location

new_app variable-name '"Runner/Info-$(CONFIGURATION).plist"'
plist Runner/Info-Release.plist INBOX bool true
expect "build variable in the file name" Forms,Inbox

new_app xcconfig
echo 'INFOPLIST_FILE = Runner/Custom.plist' > "$app/ios/Flutter/Release.xcconfig"
plist Runner/Custom.plist LOCATION bool true
expect "path set in an xcconfig" Forms,Location

new_app resolved-path Runner/Info.plist
plist Runner/Info.plist LOCATION bool true
package="$work/pub-cache/klaviyo_flutter_sdk/ios/klaviyo_flutter_sdk"
mkdir -p "$package"
touch "$work/pub-cache/klaviyo_flutter_sdk/pubspec.yaml"
cp "$plugin/Package.swift" "$package/"
expect "manifest outside the app" Forms

[ "$failures" -eq 0 ]
