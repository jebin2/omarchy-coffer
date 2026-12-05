#!/bin/bash
# Coffer tests. Everything happens in a throwaway folder with its own fake
# home, config, runtime, thumbnail cache and recent-files list: nothing of the
# real user's is read or changed. Usage: tests/run.sh [TMPDIR]
set -uo pipefail

HERE=$(cd "$(dirname "$0")/.." && pwd)
LB=$HERE/bin/coffer
BASE=${1:-${TMPDIR:-/tmp}}
T=$(mktemp -d "$BASE/coffer-test.XXXXXX")
export HOME=$T/home
export COFFER_CONFIG_DIR=$T/config
export COFFER_RUNTIME=$T/run
export COFFER_THUMBNAILS=$HOME/.cache/thumbnails
export COFFER_RECENT=$HOME/.local/share/recently-used.xbel
export COFFER_ALLOW_SYSTEM=1   # the sandbox itself lives under /tmp
export COFFER_NO_NOTIFY=1
mkdir -p "$HOME"/{.cache/thumbnails/normal,.cache/thumbnails/large,.local/share,.config/app,docs}

PASS=0 FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ✓ $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  ✗ $1"; }
check() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }
refute() { local name=$1; shift; if "$@" >/dev/null 2>&1; then bad "$name"; else ok "$name"; fi; }
lb() { "$LB" "$@" </dev/null; }
lbpw() { local pw=$1; shift; printf '%s\n' "$pw" | "$LB" --stdin "$@"; }
mounted() { findmnt -rn --mountpoint "$1" >/dev/null; }
mode() { stat -c %a -- "$1"; }
P1='correct horse battery'
P2='other secret 2'

cleanup() {
  local m
  for m in $(findmnt -rn -o TARGET | grep -F "$T" | sort -r); do fusermount3 -u -z "$m" 2>/dev/null; done
  sleep 0.3
  chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"
}
trap cleanup EXIT

snapshot() { # content + metadata fingerprint of a tree
  (cd "$1" && find . -mindepth 1 ! -name 'Locked - open to unlock.coffer' -printf '%y %m %n %l %P\n' | sort
   cd "$1" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum
   cd "$1" && getfattr -R -d -m user. . 2>/dev/null | grep -v '^$' | sort)
}

echo "== lock an empty folder"
mkdir "$HOME/docs/Empty"
check "lock-folder empty" lbpw "$P1" lock-folder "$HOME/docs/Empty"
check "store exists" test -f "$HOME/docs/.Empty.coffer/gocryptfs.conf"
check "placeholder present" test -f "$HOME/docs/Empty/Locked - open to unlock.coffer"
check "folder is read-only (555)" test "$(mode "$HOME/docs/Empty")" = 555
refute "writing into a locked folder fails" bash -c "echo x > '$HOME/docs/Empty/new.txt'"
check "status says locked" bash -c "'$LB' status | grep -q '^locked .*/Empty$'"

echo "== lock a folder with real content and get it back identical"
D=$HOME/docs/Taxes
mkdir -p "$D/sub dir/deeper"
echo "hello" >"$D/a.txt"
printf 'x%.0s' {1..10} >"$D/sub dir/we ird #1 ü?.txt"
head -c 3000000 /dev/urandom >"$D/big.bin"
: >"$D/empty-file"
ln -s a.txt "$D/link-to-a"
ln "$D/a.txt" "$D/hardlink-a"
chmod 600 "$D/a.txt"; chmod 750 "$D/sub dir"
mkfifo "$D/pipe"
setfattr -n user.colour -v blue "$D/big.bin" 2>/dev/null
long=$(printf 'n%.0s' {1..200}); echo long >"$D/$long"
before=$(snapshot "$D")
check "lock-folder with content (shared password)" lbpw "$P1" lock-folder "$D"
check "only the placeholder is visible" test "$(ls -A "$D")" = "Locked - open to unlock.coffer"
check "the store is private (700), though the folder was 755" test "$(mode "$HOME/docs/.Taxes.coffer")" = 700
refute "file names don't appear in the store" bash -c "find '$HOME/docs/.Taxes.coffer' | grep -Eq 'a.txt|big.bin|we ird|sub dir'"
refute "content doesn't appear in the store" grep -rq hello "$HOME/docs/.Taxes.coffer"
refute "no plain-old copy left" test -e "$HOME/docs/.Taxes.plain-old"

echo "== wrong password"
refute "unlock with the wrong password fails" lbpw "wrong" unlock "$D"
refute "not mounted after a wrong password" mounted "$D"
check "still 555 after a wrong password" test "$(mode "$D")" = 555

echo "== unlock"
check "unlock from inside the folder says to cd" bash -c "cd '$D' && printf '%s\n' '$P1' | '$LB' --stdin unlock '$D' | grep -q \"run:  cd '$D'\""
lb lock "$D" >/dev/null
check "unlock" lbpw "$P1" unlock "$D"
refute "  no cd hint from outside" bash -c "printf '%s\n' '$P1' | '$LB' --stdin unlock '$D' | grep -q 'cd '"
check "mounted" mounted "$D"
after=$(snapshot "$D")
check "content and metadata identical" test "$before" = "$after"
[[ $before == "$after" ]] || diff <(echo "$before") <(echo "$after") | sed 's/^/      /'

refute "placeholder hidden while unlocked" test -e "$D/Locked - open to unlock.coffer"
check "status says unlocked" bash -c "'$LB' status --json | jq -e '.[] | select(.path==\"$D\") | .state==\"unlocked\"'"
check "new files can be written" bash -c "echo new > '$D/new.txt'"
printf '%s\n' "$P1" >"$T/needle"   # searched for via a file, so the search itself doesn't contain it
check "password not in any process's arguments or environment" bash -c "! grep -qsF -f '$T/needle' /proc/[0-9]*/cmdline /proc/[0-9]*/environ"

echo "== thumbnails and recent files are cleaned on lock"
uri() { python3 -I -c 'import sys,urllib.parse; print("file://"+urllib.parse.quote(sys.argv[1], safe="/!$&'"'"'()*+,;=:@-._~"))' "$1"; }
md5() { printf '%s' "$1" | md5sum | cut -d' ' -f1; }
inside="$D/sub dir/we ird #1 ü?.txt"; outside="$HOME/docs/keep.png"
touch "$HOME/.cache/thumbnails/normal/$(md5 "$(uri "$inside")").png" "$HOME/.cache/thumbnails/large/$(md5 "$(uri "$inside")").png"
touch "$HOME/.cache/thumbnails/normal/$(md5 "$(uri "$outside")").png"
cat >"$COFFER_RECENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0">
  <bookmark href="$(uri "$inside")" added="x"><info/></bookmark>
  <bookmark href="$(uri "$outside")" added="x"><info/></bookmark>
  <bookmark href="$(uri "$D")-sibling/f" added="x"><info/></bookmark>
</xbel>
EOF
check "lock" lb lock "$D"
check "folder 555 again" test "$(mode "$D")" = 555
refute "thumbnails of locked files removed" bash -c "ls '$HOME/.cache/thumbnails/'*/'$(md5 "$(uri "$inside")").png'"
check "other thumbnails kept" test -e "$HOME/.cache/thumbnails/normal/$(md5 "$(uri "$outside")").png"
refute "recent entry for locked file removed" grep -qF "$(uri "$inside")" "$COFFER_RECENT"
check "other recent entries kept" grep -qF "$(uri "$outside")" "$COFFER_RECENT"
check "similarly-named sibling's entry kept" grep -qF "$(uri "$D")-sibling/f" "$COFFER_RECENT"

echo "== busy files"
lbpw "$P1" unlock "$D" >/dev/null
exec 7<"$D/a.txt"
lb lock "$D" >/dev/null 2>&1; rc=$?
check "lock with an open file reports busy (exit 2)" test "$rc" = 2
check "still unlocked when busy and not forced" mounted "$D"
check "forced lock works" lb lock --force "$D"
refute "gocryptfs process for it is gone" bash -c "pgrep -u $EUID -fx '.*gocryptfs.* -- .*Taxes.coffer $D'"
refute "open file no longer readable" cat <&7
exec 7<&-
check "folder resealed after force" test "$(mode "$D")" = 555
lbpw "$P1" unlock "$D" >/dev/null
(cd "$D/sub dir" && exec sleep 30) & standing=$!
sleep 0.3
check "a process merely standing in it doesn't block locking" lb lock "$D"
refute "  unmounted" mounted "$D"
kill $standing 2>/dev/null; wait $standing 2>/dev/null

echo "== idle lock reseals the folder"
echo "idle=2s" >"$COFFER_CONFIG_DIR/config"
lbpw "$P1" unlock "$D" >/dev/null
sleep 6
refute "unmounted after idle" mounted "$D"
check "still 555 after idle unmount" test "$(mode "$D")" = 555
refute "nothing can be written after idle unmount" bash -c "echo x > '$D/leak.txt'"
rm -f "$COFFER_CONFIG_DIR/config"

echo "== watcher: screen lock"
# The watcher as the service runs it, with a file for logind's signals and
# no real sleep inhibitor.
: >"$T/events"
export COFFER_SCREEN_LOCKED_CMD="test -e $T/screen-locked" COFFER_POLL=0.3 COFFER_GRACE=3 \
  COFFER_EVENTS_CMD="exec tail -n0 -f $T/events" COFFER_NO_INHIBIT=1
"$LB" watch </dev/null >/dev/null 2>&1 & watcher=$!
sleep 0.5
check "one watcher process, plus the listener and the inhibitor's cat" test "$(pgrep -P $watcher | wc -l)" -le 2
lbpw "$P1" unlock "$D" >/dev/null
sleep 1
check "stays unlocked while the screen isn't locked" mounted "$D"
touch "$T/screen-locked"; sleep 1.5
refute "locked once the screen locks" mounted "$D"
lbpw "$P1" unlock "$D" >/dev/null
exec 5<"$D/a.txt"; sleep 1.5
check "with a file open: left unlocked at first" mounted "$D"
sleep 3.5
refute "  forced once the grace period is over" mounted "$D"
exec 5<&-
rm -f "$T/screen-locked"

echo "== watcher: suspend or hibernate"
lbpw "$P1" unlock "$D" >/dev/null
exec 5<"$D/a.txt"; sleep 1
check "unlocked, a file open, screen not locked" mounted "$D"
inh=$(pgrep -P $watcher -x cat)
check "  inhibitor held" test -n "$inh"
printf 'signal … member=PrepareForSleep\n   boolean true\n' >>"$T/events"; sleep 1.5
refute "PrepareForSleep(true): locked even with a file open" mounted "$D"
refute "  inhibitor let go" kill -0 "$inh"
exec 5<&-
printf 'signal … member=PrepareForSleep\n   boolean false\n' >>"$T/events"; sleep 1
check "PrepareForSleep(false): inhibitor taken again" pgrep -P $watcher -x cat
pkill -P $watcher 2>/dev/null; kill $watcher 2>/dev/null; wait $watcher 2>/dev/null
unset COFFER_SCREEN_LOCKED_CMD COFFER_POLL COFFER_GRACE COFFER_EVENTS_CMD COFFER_NO_INHIBIT

echo "== going to sleep (hurry mode)"
lbpw "$P1" unlock "$D" >/dev/null
exec 5<"$D/a.txt"
mkdir -p "$T/work-store" "$COFFER_RUNTIME/convert-test"
printf 'w\n' | gocryptfs -init -q -- "$T/work-store" >/dev/null
printf 'w\n' | gocryptfs -q -- "$T/work-store" "$COFFER_RUNTIME/convert-test" >/dev/null
( exec 9>"$COFFER_RUNTIME/.lock"; flock 9; sleep 30 ) & holder=$!
sleep 0.3
start=$SECONDS
COFFER_URGENT=1 lb lock --all --force >/dev/null 2>&1
check "finishes quickly even while another command holds the lock" test $((SECONDS - start)) -le 6
refute "  folder locked despite an open file" mounted "$D"
refute "  a Lock Folder's temporary mount is closed too" mounted "$COFFER_RUNTIME/convert-test"
exec 5<&-
kill $holder 2>/dev/null; wait $holder 2>/dev/null
rmdir "$COFFER_RUNTIME/convert-test" 2>/dev/null

echo "== progress while locking a big folder"
mkdir -p "$HOME/docs/Big"; head -c 300000000 /dev/urandom >"$HOME/docs/Big/big.bin"
lbpw "$P1" lock-folder "$HOME/docs/Big" >/dev/null 2>&1 & locking=$!
seen_pct="" seen_check=""
for _ in $(seq 150); do
  out=$("$LB" status 2>/dev/null | grep '/Big')
  [[ $out == locking*%\)* ]] && seen_pct=$out
  [[ $out == *"(checking)"* ]] && seen_check=1
  kill -0 $locking 2>/dev/null || break
  sleep 0.1
done
wait $locking
check "status shows a percentage while copying" test -n "$seen_pct"
check "  then that it's checking the copy" test -n "$seen_check"
check "  and plain locked once done" bash -c "'$LB' status | grep -q '^locked .*/Big\$'"
refute "  no progress file left" bash -c "ls '$COFFER_RUNTIME/progress/'*.json"
prog="$COFFER_RUNTIME/progress/$(echo -n "$HOME/docs/Big" | sha256sum | cut -c1-16).json"
echo '{"path":"'"$HOME/docs/Big"'","action":"lock","phase":"copying","percent":42,"pid":'"$$"'}' >"$prog"
check "  sidebar shows the percentage" bash -c "PATH='$(dirname "$LB")':\$PATH '$HERE/folio/coffer-folders/status' | jq -e --arg p '$HOME/docs/Big' '.items[] | select(.id == \$p) | .subtitle == [\"Locking… %1%\", \"42\"]'"
rm -f "$prog"
echo '{"path":"'"$HOME/docs/Big"'","action":"lock","phase":"copying","percent":10,"pid":999999}' >"$COFFER_RUNTIME/progress/stale.json"
mv "$COFFER_RUNTIME/progress/stale.json" "$COFFER_RUNTIME/progress/$(echo -n "$HOME/docs/Big" | sha256sum | cut -c1-16).json"
check "a progress file of a process that's gone is ignored" bash -c "'$LB' status | grep -q '^locked .*/Big\$'"
rm -f "$COFFER_RUNTIME/progress/"*.json

echo "== shared and own passwords"
mkdir "$HOME/docs/Photos" "$HOME/docs/Diary"; echo p >"$HOME/docs/Photos/p.txt"; echo d >"$HOME/docs/Diary/d.txt"
check "second folder with the shared password" lbpw "$P1" lock-folder "$HOME/docs/Photos"
refute "different password without --own-password is refused" lbpw "$P2" lock-folder "$HOME/docs/Diary"
check "  …and leaves the folder untouched" test -f "$HOME/docs/Diary/d.txt" -a ! -e "$HOME/docs/.Diary.coffer"
check "own password with --own-password" lbpw "$P2" lock-folder --own-password "$HOME/docs/Diary"
lbpw "$P1" unlock --all >/dev/null 2>&1; rc=$?
check "unlock --all reports the one it couldn't open" test "$rc" = 1
check "  shared ones unlocked" bash -c "findmnt -rn --mountpoint '$D' && findmnt -rn --mountpoint '$HOME/docs/Photos' && findmnt -rn --mountpoint '$HOME/docs/Empty'"
refute "  own-password one still locked" mounted "$HOME/docs/Diary"
check "lock --all" lb lock --all
refute "  nothing mounted" bash -c "findmnt -rn -o TARGET | grep -F '$T'"

echo "== refusals"
mkdir -p "$HOME/.config/app/data" "$HOME/docs/Outer/inner" "$HOME/docs/Busy"
refute "home folder" lbpw "$P1" lock-folder "$HOME"
refute "a folder in .config" lbpw "$P1" lock-folder "$HOME/.config/app"
refute "inside a locked folder" lbpw "$P1" lock-folder "$D/sub dir"
refute "folder containing a locked folder" lbpw "$P1" lock-folder "$HOME/docs"
refute "already locked" lbpw "$P1" lock-folder "$D"
(cd "$HOME/docs/Busy" && exec sleep 30) & busy=$!
sleep 0.3
kill $busy 2>/dev/null; wait $busy 2>/dev/null
echo data >"$HOME/docs/Busy/f"; exec 6<"$HOME/docs/Busy/f"
refute "folder with an open file" lbpw "$P1" lock-folder "$HOME/docs/Busy"
exec 6<&-
python3 -I -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$HOME/docs/Outer/inner/sock"
refute "folder with a socket" lbpw "$P1" lock-folder "$HOME/docs/Outer"
refute "Downloads without --yes" bash -c "mkdir -p '$HOME/Downloads' && printf '%s\n' '$P1' | '$LB' --stdin lock-folder '$HOME/Downloads'"
mkdir -p "$HOME/shared/Plans" "$HOME/sticky/Plans"; chmod 775 "$HOME/shared"; chmod 1777 "$HOME/sticky"
refute "a parent folder other accounts can write to" lbpw "$P1" lock-folder "$HOME/shared/Plans"
check "  but a sticky one is fine" lbpw "$P1" lock-folder "$HOME/sticky/Plans"
lb lock --all >/dev/null 2>&1

echo "== the runtime folder must be our own and private"
refute "no XDG_RUNTIME_DIR and no COFFER_RUNTIME" env -u COFFER_RUNTIME -u XDG_RUNTIME_DIR "$LB" status
mkdir -p "$T/open-run"; chmod 755 "$T/open-run"
refute "a runtime folder others can read" env COFFER_RUNTIME="$T/open-run" "$LB" status
ln -s "$COFFER_RUNTIME" "$T/link-run"
refute "a runtime folder that is a link" env COFFER_RUNTIME="$T/link-run" "$LB" status
check "  our own private one works" lb status

echo "== password change"
check "passwd changes every folder using the shared password" bash -c "printf '%s\n%s\n' '$P1' 'brand new 3' | '$LB' --stdin passwd"
refute "old password no longer works" lbpw "$P1" unlock "$HOME/docs/Photos"
check "new password works on both" bash -c "printf 'brand new 3\n' | '$LB' --stdin unlock '$HOME/docs/Photos' && printf 'brand new 3\n' | '$LB' --stdin unlock '$D'"
check "own-password folder untouched by it" lbpw "$P2" unlock "$HOME/docs/Diary"
lb lock --all >/dev/null
P1='brand new 3'

echo "== recovery key and check"
check "recovery-key prints a key" bash -c "printf '%s\n' '$P1' | '$LB' --stdin recovery-key '$D' | grep -Eq '[0-9a-f]{8}'"
refute "recovery-key with the wrong password" lbpw "nope" recovery-key "$D"
check "check (fsck)" lbpw "$P1" check "$D"

echo "== doctor makes an open store private again"
chmod 755 "$HOME/docs/.Taxes.coffer"
lb doctor >/dev/null 2>&1
check "store back to 700" test "$(mode "$HOME/docs/.Taxes.coffer")" = 700

echo "== interrupted locking is recovered by doctor"
mkdir "$HOME/docs/Crash1" "$HOME/docs/Crash2"; echo one >"$HOME/docs/Crash1/f"; echo two >"$HOME/docs/Crash2/f"
COFFER_TEST_FAIL_AT=copied lbpw "$P1" lock-folder "$HOME/docs/Crash1" >/dev/null 2>&1
check "crash after copy: original still intact" test "$(cat "$HOME/docs/Crash1/f")" = one
lb doctor >/dev/null 2>&1
check "  doctor rolled back (no store, not registered)" bash -c "! test -e '$HOME/docs/.Crash1.coffer' && ! '$LB' status | grep -q Crash1"
check "  original still intact" test "$(cat "$HOME/docs/Crash1/f")" = one
COFFER_TEST_FAIL_AT=swapped lbpw "$P1" lock-folder "$HOME/docs/Crash2" >/dev/null 2>&1
check "crash after swap: plain copy still kept aside" test -f "$HOME/docs/.Crash2.plain-old/f"
lb doctor >/dev/null 2>&1
check "  doctor finished it (plain copy gone, locked)" bash -c "! test -e '$HOME/docs/.Crash2.plain-old' && '$LB' status | grep -q '^locked .*/Crash2$'"
check "  content survives" bash -c "printf '%s\n' '$P1' | '$LB' --stdin unlock '$HOME/docs/Crash2' && test \"\$(cat '$HOME/docs/Crash2/f')\" = two"
lb lock --all >/dev/null

echo "== scan after losing the registry (reinstall)"
rm -f "$COFFER_CONFIG_DIR/coffers.json"
check "scan finds them again" bash -c "'$LB' scan '$HOME' | grep -q '7 new'"
check "  and they unlock" lbpw "$P1" unlock "$D"
lb lock --all >/dev/null

echo "== remove the lock"
check "remove-lock" lbpw "$P1" remove-lock "$D"
check "  plain folder with identical content" test "$before" = "$(snapshot "$D" | grep -v 'new.txt')"
check "  original folder mode restored" test "$(mode "$D")" = 755
refute "  store deleted" test -e "$HOME/docs/.Taxes.coffer"
refute "  no longer registered" bash -c "'$LB' status | grep -q Taxes"
COFFER_TEST_FAIL_AT=removing lbpw "$P1" remove-lock "$HOME/docs/Photos" >/dev/null 2>&1
lb doctor >/dev/null 2>&1
check "interrupted remove-lock finished by doctor" bash -c "test -f '$HOME/docs/Photos/p.txt' && ! test -e '$HOME/docs/.Photos.coffer' && ! '$LB' status | grep -q Photos"

echo "== names the mount table escapes (space, backslash)"
SP="$HOME/docs/My Notes \\ 2"
mkdir -p "$SP" && echo hi >"$SP/n.txt"
check "lock-folder with a space and a backslash" lbpw "$P1" lock-folder "$SP"
check "  status says locked" bash -c "'$LB' status --json | jq -e --arg p \"\$1\" '.[] | select(.path == \$p and .state == \"locked\")'" _ "$SP"
check "  unlock" lbpw "$P1" unlock "$SP"
check "  status says unlocked" bash -c "'$LB' status --json | jq -e --arg p \"\$1\" '.[] | select(.path == \$p and .state == \"unlocked\")'" _ "$SP"
check "  unlock again: already unlocked" bash -c "printf '%s\n' '$P1' | '$LB' --stdin unlock \"\$1\" | grep -q 'Already unlocked'" _ "$SP"
check "  lock" lb lock "$SP"
refute "  not mounted" mounted "$SP"

echo "== lock --all re-seals a locked folder whose mode was changed"
chmod 755 "$SP"
check "lock --all" lb lock --all
check "  back to 555" test "$(mode "$SP")" = 555

echo
echo "passed $PASS, failed $FAIL"
(( FAIL == 0 ))
