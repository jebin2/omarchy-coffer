# Coffer for Omarchy

Lock any folder with a password. The folder stays where it is; its files are
encrypted with [gocryptfs](https://github.com/rfjakob/gocryptfs) and can't be
read while it's locked, by anyone, root included, because the key isn't in
memory. Unlocked, it's an ordinary folder for Folio, the terminal and every
app.

- **Any folder, in place.** Right-click it in Folio, pick **Coffer › Lock /
  Unlock**, choose a password. No vault to move files into.
- **Locks itself again:** after 10 minutes unused, before every suspend and
  hibernate, at logout, and when the screen locks.
- **One password for all your locked folders**, or a separate one for any
  folder.
- **A lock in the bar** that opens while any folder is unlocked, with a menu to
  unlock or lock each one, or remove its lock.

## Install

```bash
omarchy plugin add https://github.com/jebin2/omarchy-coffer.git --enable
~/.config/omarchy/plugins/jebin2.coffer/bin/coffer setup
omarchy bar put jebin2.coffer
```

`setup` installs gocryptfs if it's missing (it asks for your password for
that), puts the `coffer` command on your PATH, starts the background watcher
that locks folders before sleep and on screen lock, adds the Folio menu and
sidebar, and makes the placeholder file in a locked folder open the password
box.

In an open Folio, press F5 once to load the new menu.

## Use

**From Folio:** right-click a folder › **Coffer** › **Lock / Unlock**. Locking a
folder the first time encrypts its files in place, with progress in a
notification and in the sidebar. **Remove Lock** turns it back into a plain
folder. The **Locked Folders** section in the sidebar lists them all; click one
to unlock and open it.

**From the bar:** click the lock for a list of your locked folders, each with
two icons: lock or unlock it, and remove its lock (back to a plain folder,
after asking for the password). Point at an icon to see what it does.
Middle-click the lock to lock everything.

**From a locked folder:** it holds a single file, *Locked - open to
unlock.coffer*. Open it from any file manager to get the password box.

**From the terminal:**

```bash
coffer lock-folder ~/Documents/Taxes   # encrypt in place and lock (--own-password: its own password)
coffer unlock ~/Documents/Taxes        # or: coffer unlock --all
coffer lock ~/Documents/Taxes          # or: coffer lock --all; --force locks with files open
coffer status
coffer remove-lock ~/Documents/Taxes   # decrypt back into a plain folder
coffer passwd                          # change the password of every folder that uses it
coffer recovery-key ~/Documents/Taxes  # show the folder's recovery key
coffer doctor                          # finish or undo interrupted work, check the setup
coffer --help                          # check, scan and the rest
```

### Save the recovery key

Every locked folder has a recovery key. Locking from the terminal shows it;
after locking from Folio, run `coffer recovery-key DIR`. Keep it in a password
manager. **If you lose both the password and the recovery key, the files are
gone for good.** Nobody, including this project, can get them back.

### Back up both halves

A locked folder `~/Documents/Taxes` keeps its encrypted files in the hidden
folder next to it, `~/Documents/.Taxes.coffer`. Back up both (most backup
tools copy hidden folders already). After restoring them, or on a new machine,
`coffer scan ~` finds every locked folder again.

## When folders lock

| When | What happens |
|---|---|
| 10 minutes without any use | gocryptfs locks it itself, only if no file is open. Change it with `idle=30m` (or `idle=0` for never) in `~/.config/omarchy-coffer/config` |
| The screen locks | Every folder locks. A folder with a file still open gets 5 minutes, then is locked anyway |
| Suspend or hibernate | Every folder locks first, even with files open |
| Logout | Every folder locks |
| By hand | Bar, Folio or `coffer lock`. With files open it asks first (terminal) or says which apps hold them |

Locking with files open stops that folder's gocryptfs process, so the key
leaves memory at once. Apps with a file open there get errors, and unsaved
changes to those files may be lost.

## How it works

- Locking copies the folder into a new gocryptfs store next to it, compares
  every file by checksum and metadata, and only then deletes the original.
  Each step is recorded: if anything is interrupted, `coffer doctor` finishes
  it or rolls it back, and the original stays intact until the copy is
  verified.
- While locked, the folder is read-only and holds only the placeholder, so a
  save into it fails visibly instead of leaving an unencrypted file behind.
- Unlocking mounts the decrypted view over the folder (FUSE, as you, no root).
  Other accounts can't see into the mount, root included.
- Before locking, Coffer removes thumbnails of the folder's files and their
  entries in the recent files list.
- The watcher is one small systemd user service (`omarchy-coffer.service`,
  about 3 MB). It holds a logind sleep delay so folders lock before the
  system sleeps, and checks the screen lock every 2 seconds without starting
  any program while every folder is locked.

[DESIGN.md](DESIGN.md) has the details and the reasons behind them.

## Security

**What Coffer protects:** a locked folder's contents and file names, against
anyone who gets your files without your Coffer password. That includes
someone using your logged-in laptop, another account on it, root, a stolen
laptop (also while suspended, since folders lock before sleep), and backups
or sync services, which only ever see encrypted files.

**What it doesn't:**

- **A folder while it's unlocked.** Any program running as you can read it,
  as with any encryption that you open to use.
- **Your password, if your account is already compromised.** Malware running
  as you, or someone with root or sudo, can't read a *locked* folder, but they
  could capture the password the next time you type it.
- **The size and shape of the folder.** The store shows roughly how many files
  there are and how big they are, and the folder's own name stays visible.
  File names and contents are encrypted.
- **Copies from before you locked it.** Locking deletes the original files,
  but on an SSD the old blocks can stay in free space until TRIM reuses them,
  and a btrfs snapshot taken earlier still holds the old files (`coffer doctor`
  warns when snapper is set up beyond the root filesystem). With full-disk
  encryption (Omarchy's default) that only matters on the running machine.
  For very sensitive files, lock an *empty* folder first, then move the files
  in.
- **Copies apps make on their own**, such as editor swap or backup files, shell
  history or clipboard history.

How it's built to be safe:

- The password goes to gocryptfs over a pipe only: never on a command line,
  in the environment, in a file or in a log. Core dumps are off.
- Everything Coffer creates is private to you: its settings, the encrypted
  stores (700), and its working files under `$XDG_RUNTIME_DIR`. It refuses to
  run without a private runtime folder, and refuses to lock a folder whose
  parent other accounts can write to.
- No root, no sudoers rule, no network. `setup` uses sudo only to install
  gocryptfs with pacman.
- The test suite (`tests/run.sh`) checks these in a sandbox, including that
  the password never shows up in process lists or the environment.

Found a security problem? See [SECURITY.md](SECURITY.md).

## Requirements

- Omarchy with its Quickshell bar (built and tested on Omarchy 4.6)
- `gocryptfs` (installed by `setup`), `fuse3`, `rsync`, `jq`, `python3`; on
  Omarchy everything except gocryptfs is already installed
- Optional: [Folio](https://github.com/omacom/folio) 0.8.4 or newer for the
  right-click menu and the sidebar. Without it, use the bar, the terminal and
  the placeholder file.
- Folders on a normal Linux filesystem (ext4, btrfs, xfs…). FUSE filesystems
  and btrfs subvolume roots can't be locked; your home folder, system folders
  and app folders such as `~/.config` are refused too.

## Uninstall

1. For every folder you want back as a plain folder: **Remove Lock** in
   Folio, or `coffer remove-lock DIR`.
2. Then:

   ```bash
   coffer uninstall
   omarchy plugin remove jebin2.coffer
   ```

`coffer uninstall` removes the watcher, the Folio menu, the file type and the
`coffer` command. **It never touches a locked folder or its store**: it lists
any that are left, so you can reinstall later and still open them. The list of
locked folders stays in `~/.config/omarchy-coffer/`; delete it once no locked
folders are left.

## Troubleshooting

| Problem | Fix |
|---|---|
| Something was interrupted (power cut, crash) | `coffer doctor` |
| The terminal still shows only the placeholder after unlocking | It was inside the folder before it unlocked: `cd` back in (`coffer unlock` prints the command) |
| "files in it are open in: …" | Close those apps, or `coffer lock --force DIR` |
| No Coffer menu in Folio | Press F5 in Folio |
| The bar icon shows "File name case mismatch" | `omarchy restart shell` |
| A locked folder is missing after a reinstall | `coffer scan ~` (add other places, such as `/mnt/data`) |

## Tests

```bash
tests/run.sh    # about 2 minutes; sandboxed, never touches your folders or settings
```

## License

[MIT](LICENSE). Coffer runs gocryptfs, a separate program under its own MIT
license.
