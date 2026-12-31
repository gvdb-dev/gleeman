# Gleeman

An iPhone audiobook player for files you own, built around one thing other players leave out: highlighting what you hear.

> **Status:** on the [App Store](https://apps.apple.com/app/gleeman/id6845535564), free, for iPhones with iOS 26 or later. It also builds and runs from source: `main` holds the version in the App Store, and [`next`](https://github.com/gvdb-dev/gleeman/tree/next) the one being built.

<p>
  <img src="docs/screenshots/library.png" width="250" alt="The library: a book to continue, and a grid of covers with a series shown as a stack">
  <img src="docs/screenshots/player.png" width="250" alt="The player: the cover across the top, a timeline with three marks on it, and a large yellow Mark button">
  <img src="docs/screenshots/marks.png" width="250" alt="The marks for one book: three highlighted passages, each with its time, one with a note">
</p>

The books shown are in the public domain, and their covers were drawn for these pictures.

## Why it exists

I highlight what I read. A line in an ebook takes one touch to keep, and it ends up with my notes. Audiobooks never had that. A sentence worth keeping would go by and it was gone: no words to copy, at best a bookmark with a time on it. That was the largest hole in how I keep what I take from books.

Gleeman was designed to close it. One press keeps the moment in the book's own words, and those words can leave the phone as highlights, like the ones from an ebook.

The rest is the audiobook player I always wanted, made with care for books and for listening: the good ideas from the players I have used, in one place, for files that are mine.

The name is from the Old English *gleoman*, a travelling minstrel who told stories from hall to hall.

## What it is for

- **Highlighting an audiobook.** Press Mark and the place and the last half minute are kept, written out in the book's own words. It works from the lock screen, the Action Button, headphones or the car, so it can be done without looking at the phone.
- **Your own files.** DRM-free M4B, M4A and MP3. Protected files, such as Audible's AAX, will not play.
- **Works alone.** No account, no server, and nothing leaves the phone unless you send it or turn it on.
- **Better with VoxCarrel.** With [VoxCarrel](https://voxcarrel.com) on your Mac, each app does more. See [Gleeman and VoxCarrel](#gleeman-and-voxcarrel).

## What works today

- **Marks.** Press Mark on the screen, on the lock screen, or with the Action Button through the "Mark this" shortcut. Headphones' next track button can make a mark too, if you turn that on. Each mark keeps the words that were spoken, written out on the phone itself, and can be played back, given a note, or binned. Hold a mark to trim it to the line you wanted, a word at a time.
- **Marks that leave the phone.** Send a book's marks as a Markdown note, a spreadsheet, plain text, or a file for VoxCarrel.
- **Read along.** The words follow the voice, with the one being spoken lit. Add the book's EPUB to read its own text. Without one, the words are made from the audio on the iPhone, for books in English. Captions show the words over the cover instead, with the player still in reach.
- **Book maps.** The people in a book and who shares scenes with whom, drawn on the phone as you listen and only as far as you have heard. Add places, things and ideas of your own, link them, and put anything right by hand. For books in English.
- **A page for every book.** Play, your marks, the chapters, the book map and what the book is about, in one place.
- **Coming back to a book.** After a break, "Where was I?" shows where you stopped, and Previously plays you a short recap.
- **Library.** Add files from the Files app, by sharing, or by AirDrop, or link a folder and leave the books where they are. Search by title, author, narrator or series. Books in a series sit together as a stack, in reading order, and the next one is offered when you finish. A folder of numbered files is one book.
- **Listening.** Chapters, speed for one book or for all from 0.5x to 3.5x in 0.05x steps, without pitch distortion, skip back and forward, and a place that is kept for every book. Smart rewind: after a pause it starts a few seconds earlier, further back after a day, never before the chapter begins. Long pauses can be made shorter, without changing the file.
- **Sleep.** A sleep timer that fades out gently, after the minutes you choose or at the end of the chapter. Press play within two minutes of it stopping and the same timer starts again, or shake the phone for more time. At night it can start again by itself, and in the morning a card takes you back to where you last touched the app.
- **Sound.** Even out the volume brings quiet lines up and loud ones down, so a soft narrator carries over road noise. The "Car or noisy room" preset makes the voice clearer, and Louder adds more. Six presets in all, for one book or for all.
- **CarPlay.**

## Gleeman and VoxCarrel

[VoxCarrel](https://voxcarrel.com) is a library manager for the Mac, from the same maker. Gleeman is designed to work without it. Together, each makes the other better.

- **What VoxCarrel gives Gleeman.** Books that arrive in order: one tidy file with its chapters named, its cover and its series, sent from the Mac by AirDrop.
- **What Gleeman gives VoxCarrel.** The highlights an audiobook never had. Marks go to the Mac as a file and join the book's other highlights, beside the ones from its ebook, and from there go on to Markdown, Obsidian or Bear.
- **By itself, with Pro.** The two keep in step over your own network: your books, your place, what you have finished and your marks, with nothing to send by hand.

Gleeman also works with [Audiobookshelf](https://www.audiobookshelf.org) servers.

## What is planned

The [roadmap](https://gleemanapp.com/roadmap/) is on the site, with the [docs](https://gleemanapp.com/docs/).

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

The code here builds a working free app: the player, marks, read along, and sending marks by hand are all in it. The App Store version adds Gleeman Pro, a single purchase with no subscription, which is closed source and kept elsewhere. Pro is for what happens by itself: keeping in step with VoxCarrel or an Audiobookshelf server, and sending marks and listening to Readwise.

## Contributing

Ideas and bug reports are welcome. Please open an issue before starting anything larger than a small fix.

Code contributions require signing the [Contributor Licence Agreement](CLA.md), by a comment on your pull request. You keep your copyright. Gem Global Ventures Pte Ltd may distribute your work under the AGPL and other licences, and commits to publishing every release containing it in full under the AGPL.

## Licence

Released under the [GNU Affero General Public License v3.0](LICENSE). Copyright © 2026 Gem Global Ventures.
