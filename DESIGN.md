# Omarchy Lockbox: design

Status (2026-12-06): CLI, password card (shell plugin), Folio submenu + sidebar, watcher
(omarchy-lockbox.service) and setup/uninstall done; `tests/run.sh` 86/86. Next: bar icon.
v2: **any folder can be locked** (v1 had one fixed `~/Secret`).
Name: **Lockbox** (decided 2026-12-05), plugin id `jebin2.lockbox`, CLI `lockbox`.

## 1. Goal

Right-click any folder in Folio and pick **Lock Folder**, or run `lockbox lock-folder DIR`.
The folder stays where it is, but its contents are now encrypted under a password.

- **Locked:** the folder holds only a placeholder, "🔒 Locked: open to unlock". Nobody
  can read the contents, root included, because no key is in memory.
- **Unlocked:** it's a normal folder again for Folio, the terminal and every app.
- It locks itself again on idle, on screen lock and before suspend.
- It installs on any Omarchy with one command. After a reinstall, `lockbox scan` finds
  every locked folder again. Nothing has to be copied out first, as long as the
  folders themselves come back (from a backup, `/mnt/shared` or a USB drive).

Not a goal: protecting a folder's files *while it's unlocked* from programs running as
you. Nothing on Linux can do that for a folder in use.

## 2. Threat model

| Threat | Covered? |
|---|---|
| Someone using your unlocked laptop while the folder is locked | Yes |
| Someone who knows your login/sudo password | Yes (separate password, root can't decrypt) |
| A program running as you, folder locked | Yes |
| Laptop stolen while off | Yes (LUKS full-disk, plus Lockbox) |
| Laptop stolen while suspended or on the lock screen | Yes, because folders lock before suspend and on screen lock |
| A program running as you, folder unlocked | **No** (true of any design) |
| Forgotten password | Only the recovery key saves the data (section 8) |
| **Plaintext left over from *before* locking** an existing folder | **Partly**, see section 6 |

## 3. Building blocks

- **gocryptfs** (Arch `extra`, 2.7.0): per-file AES-GCM, encrypted file names, FUSE,
  no root needed. `-idle` gives auto-unmount, `-passwd` changes the password without
  re-encrypting, `-fsck` checks the store.
- **fuse3**: already installed.
- **An Omarchy shell plugin**: bar icon, a panel listing locked folders, and the
  password box, styled with the theme.
- **A Folio plugin** (Folio 0.8.4 has a documented plugin interface: right-click
  actions, a sidebar section, run commands):
  - "Lock Folder", "Unlock", "Lock Now" and "Remove Lock" in the right-click menu
  - a **Locked Folders** sidebar section; clicking one unlocks it and opens it
- **One systemd user service**, the watcher: locks on screen lock and before suspend.
- **A `lockbox` CLI**: the only thing that touches gocryptfs. Everything else calls it.

Not used: separate user/group permissions (root and sudo bypass them), fscrypt (not
dependable on btrfs), cryfs (heavier, no gain here).

## 4. On-disk layout of a locked folder

Locking `~/Documents/Taxes` gives:

```
~/Documents/Taxes/              the folder you see; a mountpoint
  Locked - open to unlock.lockbox     placeholder (only visible while locked)
~/Documents/.Taxes.lockbox/       encrypted store (gocryptfs cipher dir), mode 700
  gocryptfs.conf                wrapped master key
  <encrypted files...>
```

- **The store sits next to the folder, as a hidden sibling.** It stays on the same
  disk, so locking never copies across drives, and it works on `/mnt/shared` and on
  USB drives. Moving or backing up the parent folder takes both along.
- **While locked, the folder is read-only (`555`).** A download or a save into it
  then fails visibly instead of quietly creating *unencrypted* files that the next
  unlock would hide.
- **The placeholder file is hidden by the mount while unlocked** (gocryptfs
  `-nonempty`). Double-clicking it in Folio opens the unlock box through its own file
  type, `application/x-omarchy-lockbox`, with `lockbox` as the handler. `ls` in a terminal
  shows its name, which says what to do.
  - To verify while building: `-nonempty` together with the `555` → `700` chmod
    dance, and whether Folio notices the mount appear without needing F5.

**Registry** `~/.config/omarchy-lockbox/lockboxes.json`: folder path ↔ store path, plus
per-folder settings. It's only a cache. `lockbox scan PATH…` rebuilds it by finding
`.*.lockbox` folders that contain a `gocryptfs.conf`, so a reinstall or a moved folder
never loses track.

**Settings** `~/.config/omarchy-lockbox/config` (defaults; each folder can override them):
```
idle=10m              # 0 = never
lock_on_screenlock=yes
lock_on_suspend=yes
force=yes             # lock even if files are open (section 7)
```

## 5. Which folders can be locked

`lockbox lock-folder` refuses, with the reason, when the folder is:
- `~` itself, or anything that *contains* home, a system folder or another locked
  folder
- inside another locked folder (no nesting in v1)
- a dot-config/data/cache folder (`~/.config`, `~/.local`, `~/.cache`, `~/.ssh`,
  `~/.gnupg`…): apps and the session need these readable at login. Override with
  `--force-path`.
- not owned by you, on a read-only filesystem, or a mountpoint already
- a btrfs subvolume (gocryptfs works on top of one, but the path checks get messy;
  revisit later)
- in use: any process has its working folder or an open file in it (`fuser`), since
  locking would break it

It **warns** (and needs `--yes`) for folders apps write to on their own (`~/Downloads`,
`~/Desktop`, `~/Pictures/Screenshots`, Dropbox, synced folders), because those writes
will fail while the folder is locked.

## 6. Locking an existing folder (conversion), safely

This is the risky part, so originals are deleted only once a copy is verified, and
each step is recorded so a crash can be resumed or rolled back.

1. Checks (section 5). Free space must be at least the folder's size plus 10%.
2. Ask for a password (twice), then create the store `.<name>.lockbox` and record
   `state=creating` in the registry.
3. Mount the store at a temporary point under `$XDG_RUNTIME_DIR` (RAM, private to you).
4. Copy everything in (`rsync -aHAX`: permissions, links, xattrs), then **verify**
   with a file-by-file checksum comparison.
5. Rename the original folder to `.<name>.plain-old`, create the empty mountpoint and
   placeholder, and move the mount there. Record `state=locked-pending-cleanup`.
6. Delete `.<name>.plain-old`. Record `state=ok`.

`lockbox doctor` finds any lockbox not in `state=ok` and offers to resume or roll back.
Until step 6, the original files are always intact somewhere.

**Honest caveat about old plaintext.** Deleting on btrfs + SSD doesn't overwrite:
- old blocks can stay in free space until TRIM reclaims them
- they can survive in btrfs snapshots

Your disk is LUKS-encrypted, so this matters only to someone with root on the
*running* machine who reads raw free space. Also:
- Snapper here only snapshots `root`, not `@home`, so home isn't snapshotted
  (verified 2026-12-05). `lockbox doctor` checks for snapshots covering the folder and
  warns.
- For truly sensitive files: lock an **empty** folder first, then put the files in.
  The README says so, and the "Lock Folder" dialog says it in one line.

**Remove Lock** (decrypt back to a plain folder) is the same procedure in reverse:
copy out, verify, swap, delete the store.

## 7. Unlocking and locking

**Passwords.** Each folder is its own store with its own key. The open choice (section
12) is *one password shared by all locked folders* or *a password per folder*.
- Either way, the password goes to gocryptfs over **stdin** only: never in argv (`ps`),
  the environment, a file or a log. The service has `LimitCORE=0` and the scripts
  never trace.
- GUI password box: the Omarchy plugin's panel, opened by the placeholder, the
  Folio menu, the sidebar or the bar.
- Terminal: `lockbox unlock DIR` prompts on the tty. A bash `cd` hook offers to unlock
  when you `cd` into a locked folder.

**Lock triggers**
1. **Manual**: Folio's "Lock Now", the bar panel, `lockbox lock DIR`, `lockbox lock --all`,
   or a keybind for lock-all (proposed `Super+Alt+V`).
2. **Idle**: gocryptfs `-idle`, per folder. It unmounts only when nothing is open,
   so it's always safe.
3. **Screen lock**: Omarchy's lock is the shell's `lock` plugin and **fires no hook or
   D-Bus signal** (checked). The watcher polls `omarchy-hyprland-session-locked` every
   2 s. To verify while building: whether a plugin `Service.qml` can see the shell's
   lock state directly, so polling can go.
4. **Suspend**: the watcher holds a logind *delay* inhibitor (as Omarchy's
   `omarchy-sleep-lock.service` does), locks everything on `PrepareForSleep(true)`, and
   only then releases it.

**Busy files** (an app still has a file open in the folder):
- **Lazy unmount (`-z`) is never used.** It keeps the key in memory until the last
  file closes, which only *looks* locked.
- `force=yes`: stop that folder's gocryptfs process. The key is gone immediately.
  Apps holding open files get I/O errors, and their unsaved edits may not save.
- `force=no`: stay unlocked and notify, naming the apps (`fuser -m`).
- A manual lock always asks first.

**After every lock** the folder is cleaned up (section 9), set back to `555`, and the
placeholder reappears.

## 8. Recovery and portability

- Locking a folder shows its gocryptfs **master key** once, with a "Copy" button and a
  plain warning: without the password *or* this key, the files can't be recovered. The
  key can be shown again later (`lockbox recovery-key DIR`, which needs the password).
- **Backups** see only encrypted files plus the placeholder. Back up the hidden
  `.<name>.lockbox` alongside the folder; most tools copy dot-folders by default.
- **Reinstall on another Omarchy:**
  ```
  omarchy plugin add https://github.com/jebin2/omarchy-lockbox.git --enable
  lockbox setup            # gocryptfs (asks sudo once), CLI link, watcher, Folio plugin, file type
  lockbox scan ~ /mnt/shared
  ```
- **Uninstall** removes the plugins, service, link, keybind and file type. It **never
  touches a store**: it lists the locked folders and tells you to "Remove Lock" on any
  you want back as plain folders first.

## 9. Where decrypted information can leak (and what we do)

FUSE never writes plaintext to disk. Other programs can leave traces:

| Trace | Mitigation |
|---|---|
| Thumbnails (`~/.cache/thumbnails`, plus Folio's own cache if it has one; to verify) | Before each lock, delete thumbnails for every file in the folder (thumbnail names are md5 of the file URI) |
| Recent files (`recently-used.xbel`) | Remove entries under the folder on lock |
| Editor swap/undo/backups (nvim) | README, plus an optional nvim autocmd that turns off swap/undo under locked folders |
| Shell history, clipboard history | Documented only |
| Swap / hibernate | Omarchy uses zram (RAM only). `lockbox doctor` warns if hibernation to disk is set up |
| Search/backup tools scanning `~` | They see only the placeholder and encrypted files while locked |

## 10. Phase 2 (optional, later)

The placeholder file + `cd` hook give "prompt on open" for most cases with no extra
filesystem. If opening the folder itself must prompt (not just the placeholder), a
pass-through **gatekeeper FUSE layer** per folder could do it: listing a locked folder
opens the password box. That means more code, a second FUSE hop, and background
scanners triggering prompts. Decide after phase 1 has been in use.

## 11. Test plan (headless, no workspace switching)

All tests run on throwaway folders in a temporary directory, with a test password:
- lock an empty folder, and a folder with files, links, odd names (spaces, `#`,
  unicode, long), permissions and xattrs → unlock → identical (checksums, metadata)
- kill the conversion at each step → `lockbox doctor` resumes or rolls back with no loss
- refusals: home, `~/.config`, nested, in-use, not-owned, too little space
- wrong password → clear error, nothing mounted, folder stays `555` with placeholder
- write into a locked folder fails; placeholder hidden while unlocked
- idle: fires; doesn't fire with a file open
- force lock with an open file → that gocryptfs process is gone (key gone); `force=no` → notification
- suspend path via the watcher's handler directly; screen lock via a faked
  `omarchy-hyprland-session-locked`
- password never in `ps`, `/proc/*/environ` or the journal
- thumbnail/recent cleanup removes only entries under the folder
- Remove Lock round-trip; `scan` after deleting the registry; uninstall keeps stores
- Folio plugin commands run by hand (`FOLIO_PLUGIN_DIR=… ./cmd | jq`);
  `omarchy plugin validate` and `omarchy agent look plugin` for the panel

## 12. Learned while building the CLI (2026-12-05)

- fusermount3 refuses a read-only mountpoint. Unlock opens a handle to the folder,
  makes it writable, mounts, then makes the folder *underneath* read-only again
  through `/proc/self/fd/N`. So an idle unmount by gocryptfs itself leaves it sealed.
- The background gocryptfs inherits open handles. It must not inherit the command
  lock (fd 9) or the folder handle (fd 8), or later commands hang.
- SIGTERM to gocryptfs unmounts even with files open, and the process (and key) are
  gone at once. Lazy unmount is used only afterwards, to drop a dead mount entry.
- The shared password needs no flag: a password "belongs" to whichever stores it
  opens (checked with `gocryptfs-xray -dumpmasterkey`, which mounts nothing).
- ACLs aren't carried over (gocryptfs needs `-acl` for them). Revisit if ever needed.
- Inside a mount, a folder shows the store's mode (700), not its original mode. The
  original is restored by Remove Lock.

## 13. Decisions (accepted 2026-12-05)

1. **Passwords:** one shared password for all locked folders by default; any folder
   can be given its own (`lockbox lock-folder --own-password`). Each folder is still a
   separate store with its own key; changing the shared password re-wraps every store
   that uses it (`gocryptfs -passwd`, no re-encryption).
2. **Busy files:**
   - **Suspend:** force, always. A closed lid is the stolen-laptop case.
   - **Screen lock:** first a clean lock. If files are busy, notify; if the screen is
     still locked **5 min later**, force. A quick coffee break doesn't kill an
     editor, but a laptop left locked doesn't keep keys in memory for long.
   - **Manual:** asks.
3. **Idle:** 10 min with no activity in that folder.
4. **Name: Lockbox.** "Vault" clashes with 1Password and HashiCorp. It's one plain
   word like Perch and Folio, and says what it does. CLI `lockbox`, plugin id
   `jebin2.lockbox`, repo `jebin2/omarchy-lockbox`, store `.<name>.lockbox`.
5. **Public repo**, like the other plugins: nothing in it is private, and security
   code benefits from being readable. Submit to the marketplace only after about a
   week of own daily use.
6. **Phase 2 gatekeeper: later**, only if the placeholder + `cd` hook prove not enough.
