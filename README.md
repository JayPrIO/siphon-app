# Siphon

A macOS app that removes other apps along with the files they leave behind, and clears caches that can be safely regenerated.

Homebrew brews things up. Siphon drains what's left.

**Status:** early development. Nothing to install yet.

## Planned

- Uninstall an app and its leftovers across the user and system Library folders
- Detect Homebrew casks, uninstall them through `brew`, then scan for residue
- Clear known-safe caches and logs

## Safety rules

1. Every file shown has a stated reason for being matched.
2. Only certain matches are preselected. Weak name matches never are.
3. Anything another installed app also uses is never preselected.
4. Uninstalled items go to the Trash with a restore record.
5. Only allowlisted, regenerable caches are deleted permanently.
6. Documents, keychain items and iCloud data are never selected by default.
