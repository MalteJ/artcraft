# Craft apps for macOS 10.15 Catalina (Intel)

Unofficial Catalina builds of five open-source apps by [storytold](https://github.com/storytold):

| App | For |
|---|---|
| [PhotoCraft](https://github.com/storytold/photocraft) | Image editing |
| [DesignCraft](https://github.com/storytold/designcraft) | Page layout |
| [PdfCraft](https://github.com/storytold/pdfcraft) | Reading and editing PDFs |
| [VectorCraft](https://github.com/storytold/vectorcraft) | Vector graphics |
| [FilmCraft](https://github.com/storytold/filmcraft) | Video editing |

The official downloads need macOS 11. This repository contains only build scripts; the sources are
downloaded from upstream during the build. It is not affiliated with or endorsed by the ArtCraft team.

## Install

1. Download **Craft-Installer** from [Releases](../../releases) and unzip it.
2. The first time, open it with **right-click > Open** (it is not notarized by Apple).
3. Pick the apps to install. The installer looks for new versions each time it starts and updates
   the apps with one click; the old version goes to the Trash. It also updates itself.

You can also download an app's `.dmg` from Releases yourself.

Do not use the updater inside the apps. It installs the official version, which needs macOS 11.

## What is different from the official builds

- The minimum macOS version is 10.15 instead of 11.0 (`package.sh` and `Info.plist.in`).
- `shim/screen_capture.c` is linked in. It stands in for two screen-capture functions that
  Catalina does not have; without it the screen color picker crashes.

The app code itself is unchanged. CI checks the architecture, the minimum version and the imported
system functions, and starts each app once on a newer macOS. It cannot test on Catalina itself.

## Build

On GitHub: **Actions > Build Catalina apps > Run workflow**. New upstream releases are also picked
up every Monday; after a release, the workflow commits the versions to `versions.json`.

On a Mac with the Apple command line tools, Rust and `gh`:

```
scripts/build.sh photocraft
scripts/build-installer.sh
```

To release a new installer, raise the number in `installer/VERSION` and push to `main`.

## Credits and licences

The apps are by the ArtCraft team and contributors, licensed MIT OR Apache-2.0. The shim follows an
idea from [craft-catalina](https://github.com/sudo-mk-sandwich/craft-catalina).
