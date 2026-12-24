# Siphon

A small macOS app that removes other apps along with the files they leave behind, and clears caches that can be safely made again.

Homebrew brews things up. Siphon drains what's left.

**Status:** 0.1.0, an early version. Requires macOS 15 or later, on Apple silicon or Intel.

## What it does

- **Uninstall:** finds an app's files across the user and system Library folders, shows why each one matched, and moves what you choose to the Trash.
- **Homebrew:** detects apps installed as casks, asks you to uninstall them through `brew`, checks that they are gone, then looks for residue. Leftovers you have not dealt with stay listed under Unfinished, even after a restart.
- **Clean Up:** clears known-safe caches and old logs. Developer caches are listed but never selected for you.
- **History:** puts removed items back.

## Safety rules

1. Every file shown has a stated reason for being matched.
2. Only certain matches are preselected. Weak name matches never are.
3. Anything another installed app also uses is never preselected.
4. Uninstalled items go to the Trash with a restore record.
5. Only allowlisted caches that can be made again are deleted permanently.
6. App containers that may hold your documents are never preselected. Keychain items and iCloud data are never touched.
7. An app's data is only removed once the app itself is gone.

## Permissions

- **Full Disk Access** lets Siphon see app containers. Without it, the list is incomplete.
- **Control of Finder** is requested the first time something needs an administrator password. Finder asks for the password and moves the files. Siphon never sees it.

## What it cannot remove

- Traces inside macOS records, such as system logs, usage history and backups
- System extensions, which the owning app has to remove

Homebrew deletes apps outright, so History cannot put those back.

## Build

Needs the Xcode Command Line Tools. The full Xcode app is optional.

```bash
Scripts/test.sh       # run the tests
Scripts/package.sh    # build dist/Siphon.dmg
```

Without a Developer ID certificate, the app is signed for local use only, and macOS warns anyone else who downloads it. See `Scripts/package.sh` for signing and notarisation.

`siphon-scan` is a read-only tool for checking what Siphon would find: `swift run siphon-scan "App Name"`.
