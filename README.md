# Lockbox

Lock any folder on Omarchy with a password. The folder stays where it is; its
files are encrypted with [gocryptfs](https://github.com/rfjakob/gocryptfs) and
only readable while unlocked, not even by root while locked.

Status: early. The `lockbox` command works and is tested; the lock-screen and
suspend watcher, Folio menu and bar panel are still to come. See
[DESIGN.md](DESIGN.md).

## Install (for now)

```bash
sudo pacman -S --needed gocryptfs
ln -s "$PWD/bin/lockbox" ~/.local/bin/lockbox
```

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
