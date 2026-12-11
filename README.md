# Gleeman

An iPhone audiobook player for files you own, and for keeping what you heard.

> **Status:** early. It builds and runs from source on an iPhone. It is not in the App Store yet.

<p>
  <img src="docs/screenshots/library.png" width="250" alt="The library: a book to continue, and a grid of covers with a series shown as a stack">
  <img src="docs/screenshots/player.png" width="250" alt="The player: the cover across the top, a timeline with three marks on it, and a large yellow Mark button">
  <img src="docs/screenshots/marks.png" width="250" alt="The marks for one book: three highlighted passages, each with its time, one with a note">
</p>

The books shown are in the public domain, and their covers were drawn for these pictures.

## What it is for

- **Your own files.** DRM-free M4B, M4A and MP3. Protected files, such as Audible's AAX, will not play.
- **One button to keep a moment.** A press saves the place and the last half minute, in the book's own words, so it can be done without looking at the phone.
- **Works alone.** No account, no server, and nothing leaves the phone.

The name is from the Old English *gleoman*, a travelling minstrel who told stories from hall to hall.

## What works today

- **Library.** Add files from the Files app, by sharing, or by AirDrop. Search by title, author, narrator or series. Books in a series sit together as a stack, in reading order.
- **Listening.** Chapters, speed for one book or for all, a sleep timer, skip back and forward, and a place that is kept for every book. After a pause it starts a few seconds earlier.
- **Marks.** Press Mark on the screen, on the lock screen, or with the Action Button through the "Mark this" shortcut. Headphones' next track button can make a mark too, if you turn that on. Each mark keeps the words that were spoken, written out on the phone itself, and can be played back, given a note, or binned.

## What is planned

- Trimming a mark by the word, and exporting marks.
- CarPlay.
- Working with [Audiobookshelf](https://www.audiobookshelf.org) servers and with [VoxCarrel](https://voxcarrel.com), a library manager for the Mac.

## Building it

You need a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The app is for iOS 26 and uses no third-party libraries.

```sh
swift test --package-path GleemanKit
cd App
xcodegen
open Gleeman.xcodeproj
```

The Simulator needs no signing. Note that it cannot write out a mark's words, because it has no speech model.

For a build on a phone, copy `App/Local.example.xcconfig` to `App/Local.xcconfig`, put in your own developer team, and change `bundleIdPrefix` in `App/project.yml` to one of your own.

## How the code is laid out

- `GleemanKit` is a Swift package with everything that can be tested without a phone: the library, importing, places, marks, series and the rules of playback.
- `App` is the SwiftUI app: the player, the screens, the shortcut and the lock screen row.

## Free and Pro

The code here builds a working free app. The App Store version will add a paid Pro part, which is closed source and kept elsewhere.

## Contributing

Ideas and bug reports are welcome. Please open an issue before starting anything larger than a small fix.

Code contributions require signing the [Contributor Licence Agreement](CLA.md), by a comment on your pull request. You keep your copyright. Gem Global Ventures Pte Ltd may distribute your work under the AGPL and other licences, and commits to publishing every release containing it in full under the AGPL.

## Licence

Released under the [GNU Affero General Public License v3.0](LICENSE). Copyright © 2026 Gem Global Ventures.
