# Lockbox

Lock any folder on Omarchy with a password. The folder stays where it is; its
files are encrypted with [gocryptfs](https://github.com/rfjakob/gocryptfs) and
only readable while unlocked, not even by root while locked.

Status: early. The `lockbox` command, the password box, the Folio menu and
the watcher and the bar icon work.

Folders lock again on their own: after 10 minutes unused, before every
suspend or hibernate, at logout, and when the screen locks (a folder with a
file still open gets 5 minutes, then is locked anyway).
See [DESIGN.md](DESIGN.md).

## Install

```bash
omarchy plugin add https://github.com/jebin2/omarchy-lockbox.git --enable
~/.config/omarchy/plugins/jebin2.lockbox/bin/lockbox setup
omarchy bar put jebin2.lockbox --section right
omarchy restart shell
```

The restart matters: a running shell doesn't see plugin files added after it
started, and reports the bar icon as "File name case mismatch".

`setup` installs gocryptfs if needed, puts `lockbox` on your PATH, adds the
Folio menu (a Lockbox submenu on every folder with Lock / Unlock and Remove
Lock, and a Locked Folders section in the sidebar), and makes the "Locked - open to unlock" file open the password
box. `lockbox uninstall` takes all that away again and never touches your
locked folders.

## Use

```bash
lockbox lock-folder ~/Documents/Taxes   # encrypt in place and lock
lockbox unlock ~/Documents/Taxes        # or: lockbox unlock --all
lockbox lock ~/Documents/Taxes          # or: lockbox lock --all [--force]
lockbox status
lockbox remove-lock ~/Documents/Taxes   # back to a plain folder
lockbox --help                          # passwd, recovery-key, check, scan, doctor
```

Save the recovery key shown when you lock a folder. Without the password and
that key, the files can't be recovered.

## Tests

```bash
tests/run.sh    # sandboxed: never touches your real folders or settings
```
