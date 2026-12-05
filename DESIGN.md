# Coffer: design

How Coffer works and why it's built this way. The [README](README.md) covers
using it.

## Goal

Lock any existing folder with a password, in place: locked, nobody can read
it; unlocked, it's an ordinary folder for every app. It locks itself again
before the laptop sleeps and when the screen locks, and it survives crashes and
reinstalls without losing files.

Not a goal: protecting a folder *while it's unlocked* from programs running as
you. No design on Linux can do that for a folder in use.

## Threat model

| Threat | Covered |
|---|---|
| Someone at your logged-in laptop, folder locked | Yes |
| Another account on the same machine | Yes: stores 700, FUSE mounts are private to you, working files under `$XDG_RUNTIME_DIR` |
| Root, or someone with your sudo password, folder locked | Yes for the files: no key in memory. They could capture the password at the next unlock |
| Laptop stolen while off, suspended or on the lock screen | Yes: folders lock before suspend/hibernate and on screen lock |
| Backups, sync, search indexers | See only encrypted files and the placeholder |
| Programs running as you, folder unlocked | No (true of any design) |
| Forgotten password | Only the recovery key gets the files back |
| Plaintext from before locking (free space, snapshots) | Partly: see "Locking an existing folder" |

Rejected alternatives:
- **Unix users or groups:** root and sudo bypass them, and the file manager
  runs as you, so it can't be kept out.
- **fscrypt:** not dependable on btrfs.
- **cryfs:** heavier, and hides file sizes at a large cost in speed; not worth
  it here.

## Building blocks

- **gocryptfs:** per-file AES-GCM with encrypted file names, a FUSE filesystem
  that needs no root. `-idle` locks an unused folder, `-passwd` changes the
  password without re-encrypting, `-fsck` checks a store.
- **`bin/coffer`** (bash): the only thing that runs gocryptfs. Everything else
  calls it.
- **Shell plugin** (`Service.qml`, `CofferWidget.qml`): the password card
  and the bar icon, styled like Omarchy's own polkit prompt.
- **Folio plugins** (`folio/`): the Coffer submenu on folders and the Locked
  Folders sidebar section.
- **The watcher** (`omarchy-coffer.service`): locks before sleep and on screen
  lock.

## A locked folder on disk

Locking `~/Documents/Taxes` gives:

```
~/Documents/Taxes/                   the folder you see (555 while locked)
  Locked - open to unlock.coffer     placeholder, hidden by the mount while unlocked
~/Documents/.Taxes.coffer/           gocryptfs store, 700
  gocryptfs.conf                     master key, wrapped with the password (scrypt)
  <encrypted files>
```

- **The store is a hidden sibling.** It stays on the same disk, so locking
  never copies across drives, and moving or backing up the parent takes both.
- **Read-only while locked.** A save into a locked folder fails visibly instead
  of creating an unencrypted file that the next unlock would hide.
- **The placeholder** has its own file type, `application/x-omarchy-coffer`,
  handled by `coffer open`, so opening it from any file manager asks for the
  password.
- **Registry** `~/.config/omarchy-coffer/coffers.json` (600): folder ↔ store,
  the folder's original mode, and the state of any conversion. It's a cache:
  `coffer scan` rebuilds it from the `.*.coffer` stores it finds (only stores
  you own).

## Which folders can be locked

`coffer lock-folder` refuses, with the reason, when the folder is:
- your home folder, a system folder, or one containing either
- inside a locked folder, or containing one (no nesting)
- in an app folder that must be readable at login (`~/.config`, `~/.local`,
  `~/.cache`, `~/.ssh`, `~/.gnupg`, …); `--force-path` overrides
- not yours, a symlink, a mountpoint, on a FUSE filesystem, or a btrfs
  subvolume root
- in a parent folder other accounts can write to (unless it's sticky): they
  could swap the store or the original while the conversion runs
- holding device files or sockets, or a file some program has open

It asks for confirmation on folders apps save into by themselves
(`~/Downloads`, `~/Desktop`, screenshots, Dropbox), since those saves fail while
locked.

## Locking an existing folder

The risky part, so the original is deleted only after a verified copy, and
every step is recorded in the registry:

1. Checks; free space must cover the folder plus 10%.
2. Password (shared or its own), create the store: `state=creating`.
3. Mount the store on a temporary point in `$XDG_RUNTIME_DIR`, copy in with
   `rsync -aHX`, then compare both ways by checksum and metadata.
4. Make the store 700 (rsync copied the original's mode onto it): `state=copied`.
5. Move the original aside to `.Taxes.plain-old`, create the locked folder
   with its placeholder: `state=swapped`.
6. Delete the original: `state=ok`.

Interrupted before step 5, `coffer doctor` rolls back (the original never
moved); after it, doctor finishes. Remove Lock is the same in reverse: copy
out, verify, swap, delete the store.

**Old plaintext.** Deleting doesn't overwrite: on an SSD the old blocks can
stay in free space until TRIM reuses them, and an earlier btrfs snapshot keeps
the old files. `coffer doctor` warns when snapper covers more than the root
filesystem. With full-disk encryption this only matters on the running
machine. For very sensitive files: lock an empty folder, then move them in.

## Passwords and keys

- **One shared password by default.** Each folder is still its own store with
  its own key; "shared" only means the password opens it. `--own-password`
  gives a folder a different one. `coffer passwd` re-wraps every store the old
  password opens (`gocryptfs -passwd`, no re-encryption).
- **The password only travels over stdin**, from the terminal or the password
  card, straight to gocryptfs: never in argv, the environment, a file or a log.
  Checking a password mounts nothing (`gocryptfs-xray -dumpmasterkey`).
  `ulimit -c 0`, and the service has `LimitCORE=0`.
- **Recovery key:** gocryptfs's master key, shown once when locking in a
  terminal and any time with `coffer recovery-key` (needs the password).

## Unlocking

`fusermount3` refuses a read-only mountpoint. Unlock opens a handle on the
folder, makes it writable, mounts, then makes the folder *underneath* the mount
read-only again through `/proc/self/fd/N`. An idle unmount by gocryptfs itself
then leaves it sealed. gocryptfs is started without the command's lock (fd 9)
and the folder handle (fd 8), or later commands would hang behind it.

A shell that was inside the folder before it unlocked still sees the locked
folder underneath; `coffer unlock` notices and prints the `cd` to run.

## Locking

| Trigger | How |
|---|---|
| Manual | `coffer lock`, the bar, Folio |
| Idle | gocryptfs `-idle` (10 min by default); never with a file open |
| Screen lock | The watcher checks `omarchy-hyprland-session-locked` every 2 s while a folder is unlocked: clean lock; with files open, retry every 30 s and force after 5 min |
| Suspend/hibernate | The watcher holds a logind delay inhibitor, locks everything with force on `PrepareForSleep(true)`, then lets go |
| Logout | The service's `ExecStop` |

- **Only open files block a lock.** Programs that merely stand in the folder (a
  terminal, a file manager showing it) are left on the locked view.
- **Force** sends gocryptfs SIGTERM: it unmounts even with files open, and the
  key is gone with the process. A lazy unmount is only used afterwards, to drop
  a dead mount entry; on its own it would keep the key in memory until the last
  file closed.
- **Before every lock**, thumbnails of the folder's files (md5 of the file URI)
  and its entries in `recently-used.xbel` are removed.

## The watcher

One bash process, about 3 MB:

- `dbus-monitor` on the system bus for logind's `PrepareForSleep`. The bus
  refuses users new-style monitoring, so it falls back to a match rule, which
  still receives broadcast signals (checked on dbus-broker).
- The sleep inhibitor is `systemd-inhibit` around a `cat` reading a pipe the
  watcher holds open: closing the pipe releases it. It's released right after
  locking for sleep, taken again on waking, and retaken if it ever dies.
- Waiting for the next signal times out every 2 s, which is also the clock
  for the screen-lock check. While every folder is locked, a tick starts no
  process: the mount table is read by bash itself.

## The password card

`Service.qml` registers the IPC target `jebin2.coffer` (`unlock`, `lockFolder`,
`removeLock`). `coffer gui` and the placeholder call it with the folder and a
result file:

- The card runs `coffer --stdin ACTION DIR` with an argument list, not a
  shell, and writes the password to its stdin.
- Exit 3 means a wrong password: the card shakes and asks again.
- For long work (locking a big folder), coffer prints a line once the password
  is accepted, and the card closes while the work goes on with progress
  notifications.
- The outcome is written as JSON to the result file, which must be inside
  `$XDG_RUNTIME_DIR/coffer/requests/` with a plain file name; any other path
  from IPC is refused.
- All displayed text is plain text, never rich text.

## Performance

- `coffer status`, which Folio polls every 5 s: one registry read and one
  mount-table read for any number of folders (~50 ms with 20 folders).
  `status --folio` builds Folio's whole answer in the same jq.
- The bar icon reads the registry and `/proc/self/mounts` itself, every 3 s
  while any folder is registered; it starts no processes.
- Locking reports progress only when the percentage changes (rsync prints a
  line per file).
- An unlocked folder's gocryptfs uses about 20–35 MB. Go memory limits trade
  that for 3–8× slower reads and writes, so none is set; the memory goes when
  the folder locks.

## Tests

`tests/run.sh` runs everything in a sandbox: a temporary HOME, its own
registry and runtime folder, a fake screen-lock command, and a file standing in
for logind's signals. It covers locking (odd names, links, hard links,
xattrs, FIFOs, permissions), the refusals, wrong passwords, busy files, idle
locking, the screen-lock and sleep paths, progress, crashes at each
conversion step, scan, Remove Lock, and that the password never appears in a
process's arguments or environment.

## Ideas for later

- Folio showing Lock, Unlock and Remove Lock only where each fits, once Folio
  lets plugins say which items fit which paths
  ([omacom/folio#402](https://github.com/omacom/folio/issues/402)).
- Translations of the bar, the card and the Folio menu.
- A layer that asks for the password when a locked folder itself is opened,
  not only its placeholder.
