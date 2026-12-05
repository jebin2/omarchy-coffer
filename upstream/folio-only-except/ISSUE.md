<!-- FILED 2026-12-06 as https://github.com/omacom/folio/issues/402 -->

# Plugin submenus: offer an entry only for the paths it fits

A plugin's submenu (`"to": "items"`) offers every item on every selection that
passes the action's `types`, `under`, `files` and `single`. A plugin can't
say that an entry fits some files or folders and not others, even when its
poll knows exactly which.

**Use case**

A plugin that locks folders with a password (gocryptfs) adds a **Lockbox**
submenu on folders. Its poll already knows every locked folder and whether it
is open. What fits each folder:

| Folder | Entries that fit |
| --- | --- |
| a plain folder | Lock |
| a locked folder | Unlock, Remove Lock |
| a locked folder that's open | Lock, Remove Lock |

Today all of them show on every folder, so a locked folder offers Lock and a
plain one offers Unlock and Remove Lock, and the plugin can only answer
"Already locked" after the click. Other plugins fit the same pattern: a sync
plugin offering Pause only on synced folders, a Git plugin offering Pull only
in repositories it knows, a mounting plugin offering Unmount only on what it
mounted.

**Possible shape**

Two optional keys on a poll's items, each a list of paths (`~` works):

```json
{"items": [
  {"id": "lock",   "name": "Lock",        "except": ["~/Taxes"]},
  {"id": "unlock", "name": "Unlock",      "only":   ["~/Taxes"]},
  {"id": "remove", "name": "Remove Lock", "only":   ["~/Taxes", "~/Diary"]}
]}
```

- `only`: the item is offered in the plugin's submenus for these paths alone
  (an empty list: nowhere).
- `except`: offered for any path but these.
- With several items selected, every one of them must fit.
- Items without either key behave as today, so existing plugins are unchanged.
  Sections and views list items as before; only submenus read the keys.
- It follows the polls like everything else, and Folio already polls again
  after one of the plugin's actions finishes, so the menu follows what an
  action just did.

I have a small implementation with docs and a test (about 30 lines in
`plugins.cpp`/`plugins.h`) and can open a pull request if this shape works
for you.
