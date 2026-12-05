<!-- DRAFT, not opened yet (issue #402 filed 2026-12-06; open the PR once the design is agreed). Repo: omacom/folio, branch plugin-items-only-except
     (patch: 0001-plugin-items-only-except.patch). Review before opening. -->

# Let a plugin offer a submenu entry only for the paths it fits

A plugin's submenu offers every item on every selection that passes the
action's conditions, so a plugin that knows how each file or folder stands
can't leave out the entries that don't fit it. A folder-locking plugin, for
example, offers Unlock on plain folders and Lock on locked ones, and can only
answer after the click.

This adds two optional keys to a poll's items:

- `only`: paths the item is offered for in the plugin's submenus, and no
  others (an empty list offers it nowhere);
- `except`: paths it is left out for, offering it for every other.

`~` works in both, and paths are compared cleaned, so `~/Taxes/` and
`~/Taxes` are the same. With several items selected, every one must fit. A
submenu left with no items doesn't show, as before. Items without the keys
behave as they always have, and sections and views list items as before.

### Changes
- `src/plugins.h`: `Item` gets `std::optional<QStringList> only, except`
  (absent and empty differ: an empty `only` offers the item nowhere).
- `src/plugins.cpp`: `parseOutput()` reads both keys, expanding `~` and
  cleaning paths; `actionsFor()` offers a submenu's items only where
  `offered()` says they fit every selected path.
- `docs/plugins.md`: both keys in the items table, and the `to` row says
  which items a submenu offers.
- `tests/test_plugins.cpp`: `pluginSubmenusOfferItemsOnlyWhereTheyFit`
  covers `only`, `except`, an empty `only`, a trailing slash, mixed
  selections, and the submenu going when nothing fits.

### Testing
- `test_plugins`: 39 passed, 0 failed (offscreen).
- The new test fails without the change: a plain folder was offered all four
  items instead of Lock.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
