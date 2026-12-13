<div align="center">

<img src="assets/husk-icon.png" width="80" height="80" alt="" />

# Husk

**Find old caches, archived logs and files left behind by Mac apps you’ve removed.**

[Download Husk 2.0.0](https://github.com/Piskaty/husk/releases/tag/v2.0.0) · [What’s new](CHANGELOG.md)

macOS 14+ · Apple silicon · Technical preview

</div>

![Husk groups suggested caches by app and keeps leftovers and logs separate.](assets/husk-cleanup.png)

*Sample scan · [First launch](assets/husk-welcome.png) · [App Leftovers](assets/husk-leftovers.png)*

## Get started

**Already using Husk?** Choose **Husk → Check for Updates… → Update & Relaunch**. Your saved folders, exclusions and history carry over.

**New to Husk?** Download the [disk image](https://github.com/Piskaty/husk/releases/download/v2.0.0/Husk-2.0.0-macos-arm64.dmg) and drag Husk into Applications. This preview is ad hoc signed and hasn’t been notarized by Apple. The [release](https://github.com/Piskaty/husk/releases/tag/v2.0.0) also includes the ZIP, its detached signature and checksums.

## Scan, review, undo

1. **Scan** checks supported caches and logs on your Mac for files idle for at least 30 days.
2. **Review** shows what each app can rebuild and what it might need to download again. **App Leftovers** groups files from apps macOS can’t locate. These start unchecked, since a copy could still be on a disconnected drive.
3. **Move to Trash** moves only what you select. Restore a file or a whole cleanup from **History** until you empty Trash. That’s when space becomes available.

App cleanup checks [specific layouts](Sources/DevCleanerCore/Scanner/AppFileScanner.swift) under `~/Library/Caches` and `~/Library/Logs`. It leaves documents, settings and app bundles alone. Choose **Always Keep** to exclude an app or path.

## Developer tools

Turn on **Settings → Show Developer** for build folders, package caches, Git worktrees and Docker storage. Irreversible tool commands require separate confirmation.

<details>
<summary>Build from source</summary>

With Swift 6 installed, run this from the repository root.

```zsh
./scripts/build-app.sh --release --run
```

The app builds at `dist/Husk.app`. Run `swift test` with Xcode to check the scanner, cleanup safeguards, recovery and updater.

</details>
