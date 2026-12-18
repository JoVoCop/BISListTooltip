# BIS List Tooltip

A World of Warcraft addon for WoW Forever that adds best-in-slot information to item tooltips, from the list you choose.

Hover an item and, if it is on an active list, the tooltip shows which builds want it, with the list author's label and rank (for example "Best - 1/2"). Off Hand entries are tagged "(Off Hand)". Hovering a token shows the lines of the items it can be turned into, each naming its item (for example "Arcane via Manaflare Crown").

## Importing a list

1. Open the list on [bislist.io](https://bislist.io) and copy its import string.
2. In game, type `/blt options` to open the options panel.
3. Paste the string into the import box and press Import.

Built-in lists ship with each release, once the owner has synced them with `tools/sync-builtin.py` before tagging. Imported lists are shared across your account; the lists shown in tooltips are chosen per character. Importing a list your account did not have makes it the active list on that character, or adds it to the lists shown if you already show several.

## Exploring lists

Type `/blt` (or `/blt explore`) to browse a list without leaving the game. Gear that comes from a tier token says which one ("via Corrupted Helm of the Warden"), and searching for a token finds the gear it gives.

Support has been added for EllesmereUI. If Blizzard Skins+ > Window Skins > Third-Party Addons is enabled in EllesmereUI, the explore window will match the styling. Otherwise, it will use the standard Blizzard look.

## Options

* Enabled: at the top, on by default, per character. Turning it off hides BIS lines and guild update popups on that character and greys out the other settings; the chosen lists are kept for when you turn it back on.
* Active lists: a checkbox per list, per character, for which lists the tooltip shows. Each ticked list gets its own heading in the tooltip, separated by a blank line (unless both blank-line options are off). Ticking more than one shows a warning that tooltips can get very long. The last ticked list cannot be unticked; use Enabled to turn BIS lines off.
* Class filter: which classes' lines are shown, per character. Defaults to every class.
* Remove an imported list from the list overview.
* Blank lines before and after the list in the tooltip (both on by default).
* Guild update notices (on by default).

## Guild update notices

If a guildmate also runs the addon and holds a newer version of a list you have, you get one popup. For an imported list it offers the list's web address; for a built-in list it tells you to update the addon through CurseForge. Popups appear once per list version, at most one per list per session, never in combat or an instance.

## Development

* Lua tests (needs `lua5.1`): `lua5.1 tests/run.lua`
* Python tests: `python3 -m unittest discover -s tools -p 'test_*.py' -v`
* Copy the addon into your game: `tools/install-addon.sh "<path to Interface/AddOns>"`
* On Windows: `powershell -ExecutionPolicy Bypass -File tools\install-addon.ps1 "<path to Interface\AddOns>"`. The folder is remembered, so later runs need no argument; then `/reload` in game.

Only the Python 3 standard library is used by the tools.

### Syncing built-in lists

1. `BISLIST_SYNC_KEY=... python3 tools/sync-builtin.py` (optionally `--site URL`). The key must match the site's `ADDON_SYNC_KEY`; the daily workflow reads it from the `BISLIST_SYNC_KEY` repository secret. It rewrites `Data/BuiltinLists.lua` and `Data/Tokens.lua` and prints what was added, removed or updated.
2. Review the diff and run the tests.
3. Add `changelogs/vX.Y.Z.md`.
4. Tag `vX.Y.Z` and push the tag. The release workflow builds the zip, creates the GitHub release and uploads the zip to CurseForge with the changelog; a missing changelog fails it. A tag with `-beta` or `-alpha` in it, such as `v2.0.0-alpha.1`, uses the changelog of the version it leads up to (`changelogs/v2.0.0.md`) and is published as a GitHub pre-release and a CurseForge beta or alpha.

### Daily built-in list sync

The "Sync built-in lists" workflow runs every day and can be started from the Actions tab. It runs `tools/sync-builtin.py` against bislist.io, tests the result, and opens (or updates) an "Update built-in lists" pull request listing what changed; if the lists match main again, it closes that pull request.

The pull request also adds `changelogs/vX.Y.Z.md` for the next patch version. Review it in the pull request and edit it there if you want; later syncs keep an edited changelog and only rewrite their own.

Merging that pull request is the approval: "Release synced lists" tags the version of the newest untagged changelog and runs the release (GitHub and CurseForge). If the merge has no untagged changelog newer than the latest tag, it fails and releases nothing.

The workflow pushes and opens the pull request as a GitHub App, so CI runs on it like on any other pull request. It needs the App's Client ID in the repository variable `SYNC_APP_CLIENT_ID` and its private key in the repository secret `SYNC_APP_PRIVATE_KEY`; the App needs read and write access to contents and pull requests on this repository.

To merge and release without review, set the repository variable `AUTO_MERGE_SYNC` to `true`: the workflow turns on auto-merge for the pull request, and GitHub merges it once the checks the `main` ruleset requires pass, which releases it with the generated changelog. This needs "Allow auto-merge" in the repository settings. Set it to anything else (or delete it) to go back to reviewing each pull request, for example during maintenance; the next sync also cancels a pending auto-merge. `gh workflow disable sync-builtin.yaml` stops the daily sync altogether.

### CurseForge publishing

The release workflow uploads with `tools/publish-curseforge.py`, which needs:

* the repository secret `CURSEFORGE_API_TOKEN`, an API token from the CurseForge account settings (without it the upload is skipped with a notice);
* the repository variable `CURSEFORGE_PROJECT_ID`, the project's numeric id from its CurseForge page;
* the repository variable `CURSEFORGE_GAME_VERSIONS`, the CurseForge game version id(s) the file supports, comma separated. List them with `CURSEFORGE_API_TOKEN=... tools/publish-curseforge.py --list-game-versions Forever`.
