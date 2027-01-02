#!/usr/bin/env bash
# The packaged application with a lid, a battery and a lock made of files, under the real launchd and with the real call
# to the kernel. With the password of the user, and FileVault on, it also tries the real lock.
set -uo pipefail

if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "this changes how the Mac sleeps, so it only runs on a worker of GitHub or in a virtual Mac" >&2
  exit 2
fi

image=$1
out=$2
password=${3:-}
work=$(mktemp -d)
export NAPLATER_STAGE=/tmp/naplater-stage
support="$HOME/Library/Application Support/Naplater"
job=gui/$(id -u)/io.github.umpty.naplater.lid
naplater=/Applications/naplater.app/Contents/MacOS/naplater
wrong=0
mkdir -p "$out" "$NAPLATER_STAGE"

check() {
  if [ "$2" = 0 ]; then echo "ok   $1"; else
    echo "FAIL $1: ${3:-}"
    wrong=$((wrong + 1))
  fi
}
wait_for() { # seconds, command
  local limit=$((SECONDS + $1))
  shift
  until "$@"; do
    [ $SECONDS -lt $limit ] || return 1
    sleep 0.1
  done
}
last() { tail -1 "$NAPLATER_STAGE/record" 2> /dev/null | cut -d ' ' -f 2-; }
is_held() { [ "$(last)" = hold ]; }
is_let_go() { [ "$(last)" = "let go" ] || [ "$(last)" = sleep ]; }
sleeps() { [ "$(last)" = sleep ]; }
is_gone() { ! pgrep -x naplater-lid > /dev/null && ! launchctl print "$job" > /dev/null 2>&1; }
is_clean() { is_gone && [ -z "$(find "$support" -name '*lid*' 2> /dev/null)" ]; }
is_off() { ! pgrep -x naplater > /dev/null; }
stage() { for name in "$@"; do echo "${name#*=}" > "$NAPLATER_STAGE/${name%%=*}"; done; }
# macOS tells the guard about a real lid. A made one cannot, so the guard gets a signal.
look() { pkill -USR1 -x naplater-lid; }
unstage() { for name in "$@"; do rm -f "$NAPLATER_STAGE/$name"; done; }
install() {
  cp -R "$work/naplater.app" /Applications/ || exit 1
  unstage closed battery unused locked real record
}
remove() {
  "$naplater" off > /dev/null
  pkill -x naplater
  wait_for 10 is_off
  rm -rf /Applications/naplater.app
}
hold() { # further words for the command
  "$naplater" on --lid > "$work/said" 2>&1
  wait_for 20 is_held || echo "it does not hold: $(cat "$work/said")"
}

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image" || exit 1
cp -R "$mount/naplater.app" "$work/"
hdiutil detach -quiet "$mount"
# In place of a library that the program needs anyway, and passes on. The hardened runtime takes no other way.
recorder=/tmp/recorder.dylib
replaced=/usr/lib/libobjc.A.dylib
clang -dynamiclib -framework IOKit -framework CoreFoundation -framework CoreGraphics \
  -framework OpenDirectory -Wl,-reexport_library,"$(xcrun --show-sdk-path)/usr/lib/libobjc.A.tbd" -compatibility_version 300 \
  -install_name "$recorder" Tests/recorder/recorder.c -o "$recorder" || exit 1
program="$work/naplater.app/Contents/MacOS/naplater"
lipo -thin "$(uname -m)" "$program" -output "$program.one" && mv "$program.one" "$program"
install_name_tool -change "$replaced" "$recorder" "$program" 2> /dev/null || exit 1
otool -L "$program" | grep -q "$recorder" || exit 1
codesign --force --sign - "$work/naplater.app" 2> /dev/null || exit 1
pkill -x naplater
wait_for 10 is_off
rm -rf /Applications/naplater.app

echo "== killed and removed"
for way in "naplater" "naplater naplater-lid"; do
  good=0
  for _ in $(seq 20); do
    install
    hold
    WAY=$way sh -c 'for name in $WAY; do pkill -9 -x $name; done; rm -rf /Applications/naplater.app'
    if wait_for 20 is_let_go && wait_for 20 is_clean; then good=$((good + 1)); else last; fi
  done
  check "$way killed and the application removed, $good of 20 let go" $((20 - good))
done

echo "== nothing left that could let go"
install
hold
sh -c 'pkill -9 -x naplater; pkill -9 -x naplater-lid; rm -rf /Applications/naplater.app "$0"' "$support"
sleep 5
is_let_go
echo "     without its files it let go by itself: $?"
cp -R "$work/naplater.app" /Applications/
: > "$NAPLATER_STAGE/record"
open /Applications/naplater.app
wait_for 20 is_let_go
check "installing again repairs it" $? "$(last)"
wait_for 20 is_clean
check "and leaves no job" $?
remove

echo "== a guard that nobody wants"
install
stage locked=0
hold
stage closed=
sleep 3
is_held
check "closed and locked it holds" $? "$(last)"
pkill -TERM -x naplater-lid
sleep 1
pkill -9 -x naplater-lid
wait_for 20 is_clean
check "ended and killed it does not come back" $?
sleep 10
is_let_go
check "and does not hold" $? "$(last)"
"$naplater" status
unstage closed
hold
launchctl kill SIGSTOP "$job"
"$naplater" off
wait_for 45 is_clean
check "off ends a guard that hangs" $?
is_let_go || [ "$(last)" = hold ] && check "the application lets go itself" "$(is_let_go; echo $?)" "$(last)"

echo "== on again at once"
stage locked=0 closed=
hold
stage battery=5
wait_for 10 is_let_go
stage battery=80
"$naplater" on --lid
sleep 8
is_held
check "it holds again" $? "$(cat "$NAPLATER_STAGE/record")"
unstage closed
"$naplater" off
wait_for 20 is_clean
check "off leaves nothing" $?

echo "== an account that may have no password"
for state in open unencrypted; do
  stage locked=0 "$state="
  "$naplater" on --lid
  check "$state: it promises nothing" "$(($? == 1 ? 0 : 1))"
  wait_for 20 is_held
  stage closed=
  look
  wait_for 20 sleeps
  check "$state: a closed Mac sleeps" $? "$(last)"
  wait_for 20 is_clean
  unstage closed "$state"
done

echo "== unlocked while closed"
stage locked=0 closed= unused=5
hold
sleep 6
unstage locked
sleep 60
is_held
check "whoever works goes on" $? "$(last)"
stage unused=200
wait_for 40 sleeps
check "a Mac that nobody uses and that does not lock sleeps" $? "$(last)"
wait_for 20 is_clean
check "and leaves nothing" $?
remove

quit() {
  osascript -e 'tell application "naplater" to quit' > /dev/null 2>&1
  wait_for 10 is_off
}
none_left() {
  pkill -9 -x naplater-lid
  launchctl bootout "$job" > /dev/null 2>&1
  rm -rf "$support"
}

echo "== quitting"
for state in frozen running; do
  install
  hold
  [ $state = frozen ] && pkill -STOP -x naplater-lid
  : > "$NAPLATER_STAGE/record"
  quit
  check "$state: naplater quits" $?
  wait_for 10 is_let_go
  check "$state: it lets go of the lid within ten seconds" $? "$(last)"
  none_left
  remove
done
install
open /Applications/naplater.app
wait_for 20 pgrep -x naplater
sleep 5
: > "$NAPLATER_STAGE/record"
quit
check "unused: naplater quits" $?
sleep 15
# Quitting always lets go once, as turning off does. A second call would be the one for a lid that was held.
[ "$(wc -l < "$NAPLATER_STAGE/record" | tr -d ' ')" = 1 ]
check "unused: it lets go once and no more" $? "$(cat "$NAPLATER_STAGE/record")"
remove

if [ -n "$password" ]; then
  echo "== the real lock"
  user=$(id -un)
  # The checks before turned the display off, and macOS keeps the time that counted then until it is on again.
  caffeinate -u -t 5
  sleep 3
  # Whatever the checks before left, the Mac is unlocked and its display is on when this one begins.
  osascript -e "tell application \"System Events\" to keystroke \"$password\"" \
    -e 'tell application "System Events" to key code 36'
  sleep 4
  sysadminctl -screenLock immediate -password "$password"
  unlock() {
    caffeinate -u -t 5
    sleep 3
    osascript -e "tell application \"System Events\" to keystroke \"$password\"" \
      -e 'tell application "System Events" to key code 36'
    sleep 4
  }
  major=$(sw_vers -productVersion | cut -d. -f1)

  # A lock that somebody made by hand proves that a real lock is recognised, whatever the display does.
  install
  stage real=
  "$naplater" on --lid
  osascript -e 'tell application "System Events" to keystroke "q" using {control down, command down}'
  sleep 3
  : > "$NAPLATER_STAGE/record"
  stage closed=
  look
  sleep 20
  is_held
  check "a lock by hand is recognised and held" $? "$(cat "$NAPLATER_STAGE/record")"
  remove
  unlock

  install
  stage real=
  "$naplater" on --lid
  check "at once it promises" $?
  : > "$NAPLATER_STAGE/record"
  stage closed=
  look
  sleep 20
  is_held
  held=$?
  if [ $held = 0 ]; then
    check "it locks and holds" 0
    echo "     outcome: it locks and holds"
  else
    # What the menu says tells a lock that failed from an answer of macOS that came too late.
    status=$("$naplater" status --json 2>&1 | tr '\n' '|')
    echo "     menu: $status"
    python3 -c 'import ctypes,time;c=ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices");c.CGSessionCopyCurrentDictionary.restype=ctypes.c_void_p;f=ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation");f.CFCopyDescription.restype=ctypes.c_void_p;f.CFStringGetCStringPtr.restype=ctypes.c_char_p;d=c.CGSessionCopyCurrentDictionary();s=f.CFCopyDescription(ctypes.c_void_p(d));b=ctypes.create_string_buffer(4000);f.CFStringGetCString(ctypes.c_void_p(s),b,4000,0x08000100);print("     session:",b.value.decode().replace("\n"," "),"now",int(time.time()))' 2>&1 | tail -2
    pmset -g assertions | grep -E "UserIsActive|PreventUserIdleDisplaySleep|NoDisplaySleep" | head -5
    log show --last 2m --info --predicate 'subsystem == "io.github.umpty.naplater"' | tail -15
    # On 15 a virtual Mac did not lock when its display went off. The one other result that is right there is that the
    # Mac is let go and goes to sleep, with nothing left. Anything else is a failure, also on 15.
    if [ "$major" = 15 ] && wait_for 20 sleeps && [[ $status == *'"state":"off"'* ]] \
      && [[ $status == *'"lid":"Mac did not lock'* ]] && wait_for 20 is_clean; then
      check "it does not lock, so the Mac sleeps and nothing is left" 0
      echo "     outcome: Mac did not lock (macOS 15)"
    else
      check "it locks and holds" 1 "$(cat "$NAPLATER_STAGE/record")"
    fi
  fi
  sysadminctl -screenLock off -password "$password"
  sleep 15
  is_held
  echo "     held after the setting was changed: $?"
  caffeinate -u -t 5
  sleep 3
  osascript -e "tell application \"System Events\" to keystroke \"$password\"" \
    -e 'tell application "System Events" to key code 36'
  sleep 4
  screencapture -x "$out/unlocked.png"
  echo "     waiting until it was not used for two minutes"
  wait_for 200 sleeps
  check "unlocked, unused and without a lock it sleeps" $? "$(cat "$NAPLATER_STAGE/record")"
  remove
  sysadminctl -screenLock immediate -password "$password"
  dscl . -passwd "/Users/$user" "$password" "" 2> /dev/null
  check "FileVault takes no account without a password" "$(($? != 0 ? 0 : 1))"
  dscl . -readpl "/Users/$user" accountPolicyData failedLoginCount
fi

rm -rf "$work" "$NAPLATER_STAGE" "$recorder"
[ "$wrong" = 0 ] && echo "all right" || echo "$wrong wrong"
exit $((wrong > 0))
