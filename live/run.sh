#!/usr/bin/env bash
set -euo pipefail

if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "live tests take over the screen and the mouse, so they only run on a worker of GitHub" >&2
  exit 2
fi

image=$1
out=$2
mkdir -p "$out"
sw_vers

# Behind a locked screen, or a question of macOS, a step would wait for ever.
within() { perl -e 'alarm shift; exec @ARGV or die' "$@"; }

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/naplater.app" /Applications/
mkdir -p "$out/new"
cp -R "$mount/naplater.app" "$out/new/"
hdiutil detach -quiet "$mount"
codesign --verify --strict /Applications/naplater.app
lipo -archs /Applications/naplater.app/Contents/MacOS/naplater
du -sh /Applications/naplater.app
swiftc -swift-version 5 -suppress-warnings live/main.swift -o "$RUNNER_TEMP/driver"

# The first picture can make the system ask whether pictures are allowed, over everything else. A person clicks Allow.
screencapture -x "$out/first.png"
sleep 3
within 30 osascript -e 'tell application "System Events" to tell process "UserNotificationCenter" to click button "Allow" of window 1' || true
sleep 1
screencapture -x "$out/first.png"

status=0
mkdir -p "$out/images"
within 600 "$RUNNER_TEMP/driver" "$out/images" "$image" | tee "$out/images/result.txt" || status=1
for look in light dark; do
  if [ "$look" = dark ]; then
    osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'
    sleep 2
  fi
  mkdir -p "$out/$look"
  defaults delete io.github.umpty.naplater 2> /dev/null || true
  open /Applications/naplater.app
  within 600 "$RUNNER_TEMP/driver" "$out/$look" | tee "$out/$look/result.txt" || status=1
done

open /Applications/naplater.app
sleep 5
process=$(pgrep -x naplater | head -1)
before=$(ps -o time= -p "$process")
sleep 60
echo "processor time before and after 60 idle seconds: $before $(ps -o time= -p "$process")"
echo "memory: $(footprint "$process" 2> /dev/null | grep -m 1 Footprint || ps -o rss= -p "$process")"
if lsof -nP -a -i -p "$process"; then
  echo "it opened a network connection" >&2
  status=1
fi
within 600 "$RUNNER_TEMP/driver" "$out/lock" || status=1
rm -rf "$out/new"
exit "$status"
