import GleemanKit
import SwiftUI

/// One short page.
struct SettingsScreen: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("skipBack") private var skipBack = 30.0
    @AppStorage("skipForward") private var skipForward = 30.0
    @AppStorage("defaultSpeed") private var defaultSpeed = 1.0
    @AppStorage("sleepDefault") private var sleepDefault = 30
    @AppStorage("sleepAtNight") private var sleepAtNight = false
    @AppStorage("nightHours") private var nightHours = NightHours.usual.saved
    @AppStorage("shakeForSleep") private var shakeForSleep = true
    @AppStorage("shortenPauses") private var shortenPauses = false
    @AppStorage("headsetSkips") private var headsetSkips = false
    @AppStorage("wholeBookLine") private var wholeBookLine = false
    @AppStorage("readAlongButton") private var readAlongButton = true
    @AppStorage("restartEarlier") private var restartEarlier = true
    @AppStorage("evenVolume") private var evenVolume = false
    @AppStorage("louder") private var louder = false
    @AppStorage("whenBookEnds") private var whenBookEnds = WhenBookEnds.stop.rawValue
    @AppStorage("keepStarted") private var keepStarted = true
    @AppStorage("freeFinished") private var freeFinished = true
    @AppStorage("coverDepth") private var coverDepth = true
    @State private var tipsAgain = false
    @State private var linking = false
    @State private var unlinking: LinkedFolder?
    @AppStorage("markLength") private var markLength = 30.0
    @AppStorage("markSound") private var markSound = true
    @AppStorage("nextTrackMarks") private var nextTrackMarks = false
    @AppStorage("lockScreenMark") private var lockScreenMark = true
    @AppStorage("markButton") private var markButton = "large"
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("listeningCard") private var listeningCard = true
    @AppStorage("quill") private var quill = true
    @AppStorage("quillName") private var quillName = "Quill"
    @State private var allSound = Settings.sounds.all.preset
    @State private var query = ""
    @State private var advanced = false
    @State private var detailedLog = Settings.detailedLog
    @State private var bytes: Int64?
    @State private var all: (file: URL?, marks: Int, books: Int) = (nil, 0, 0)

    private let lengths = [10.0, 15, 20, 30, 45, 60]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search settings", text: $query).autocorrectionDisabled()
                }
                .font(.system(size: 17)).padding(.horizontal, 14).frame(height: 44).background(Theme.field, in: .capsule)
                .padding(.bottom, 22)

                group("Listening", [
                    ("Skip back", AnyView(choice("Skip back", $skipBack, lengths) { "\(Int($0)) s" }), nil),
                    ("Skip forward", AnyView(choice("Skip forward", $skipForward, lengths) { "\(Int($0)) s" }), "Hold either skip button to change chapter."),
                    ("Back and next on headphones", AnyView(choice("Back and next on headphones", $headsetSkips, [false, true]) { $0 ? "Skip" : "Change chapter" }), headsetNote),
                    ("Timeline shows", AnyView(choice("Timeline shows", $wholeBookLine, [false, true]) { $0 ? "Whole book" : "Chapter" }), nil),
                    ("Read along button", AnyView(toggle("Read along button", $readAlongButton)), "Off, the words are still made for your marks."),
                    ("Shorten long pauses", AnyView(toggle("Shorten long pauses", $shortenPauses).onChange(of: shortenPauses) { model.player.pausesChanged() }), "The rhythm stays. The file is not changed."),
                    ("Speed for new books", AnyView(choice("Speed for new books", $defaultSpeed, [0.8, 1, 1.1, 1.2, 1.25, 1.5, 1.75, 2]) { Words.speed($0) }), nil),
                    ("When a book ends", AnyView(choice("When a book ends", $whenBookEnds, WhenBookEnds.allCases.map(\.rawValue), short: { WhenBookEnds(saved: $0).short }) { WhenBookEnds(saved: $0).name }.onChange(of: whenBookEnds) {
                        // One already lined up is let go of too.
                        if WhenBookEnds(saved: whenBookEnds) == .stop {
                            model.playingOn.stay(why: "setting")
                            model.playingOn.forget()
                        }
                    }), "The next one can start by itself."),
                    ("Sound for all books", AnyView(choice("Sound for all books", $allSound, SoundPreset.allCases.filter { $0 != .custom || allSound == .custom }) { $0.name }.onChange(of: allSound) {
                        guard allSound != Settings.sounds.all.preset else { return }
                        var sounds = Settings.sounds
                        sounds.all = Sound(allSound)
                        Settings.sounds = sounds
                        model.player.soundSettingsChanged()
                    }), "A book can have its own, chosen on the player."),
                    ("Even out the volume", AnyView(toggle("Even out the volume", $evenVolume).onChange(of: evenVolume) { model.player.soundSettingsChanged() }), "Quiet parts are turned up and loud ones down. The file is not changed."),
                    ("Louder", AnyView(toggle("Louder", $louder).onChange(of: louder) { model.player.soundSettingsChanged() }), "For when full volume is not enough. The loudest moments are held back."),
                    ("Smart rewind", AnyView(toggle("Smart rewind", $restartEarlier)), "After a pause, start a few seconds earlier, more after a day."),
                ])
                group("Sleep timer", [
                    ("Starts at", AnyView(choice("Sleep timer starts at", $sleepDefault, [5, 15, 30, 45, 60]) { "\($0) min" }), nil),
                    ("On again at night", AnyView(toggle("Sleep timer on again at night", $sleepAtNight)), "Pressing play starts the last timer again."),
                ] + (sleepAtNight ? [("Night is", AnyView(choice("Night is", $nightHours, NightHours.offered.map(\.saved)) { let words = nightWords(NightHours(saved: $0)); return "\(words.from) to \(words.to)" }), nil)] : [])
                  + [("Shake for more time", AnyView(toggle("Shake for more sleep time", $shakeForSleep)), "As the sound fades, and just after.")])
                group("Listening stats", [
                    ("Show the listening card", AnyView(toggle("Show the listening card", $listeningCard)), "Your time, goals and badges, at the bottom of the Library. Kept on this iPhone."),
                    ("A raven called \(quillName.isEmpty ? "Quill" : quillName)", AnyView(toggle("A raven called \(quillName.isEmpty ? "Quill" : quillName)", $quill)), "Says an odd fact each week."),
                ] + (quill ? [("Name", AnyView(TextField("Quill", text: $quillName).multilineTextAlignment(.trailing).autocorrectionDisabled().frame(maxWidth: 160).accessibilityLabel("Name")), nil)] : []))
                group("Book maps", [
                    ("Show book maps", AnyView(toggle("Show book maps", .init(get: { model.bookMaps }, set: { model.setBookMaps($0) }))),
                     model.bookMaps ? "The people, places and ideas in a book, as far as you have listened." : "No map is shown or made. What you added is kept for when you turn this on."),
                ])
                group("Marks", [
                    ("Mark button for new books", AnyView(choice("Mark button for new books", $markButton, MarkButton.allCases.map(\.rawValue)) { MarkButton(saved: $0).name }), "Each book can have its own size, chosen at the top of its marks."),
                    ("A mark keeps the last", AnyView(choice("A mark keeps the last", $markLength, [15.0, 30, 45, 60]) { "\(Int($0)) s" }), nil),
                    ("Sound when a mark is made", AnyView(toggle("Sound when a mark is made", $markSound)), nil),
                    ("Next track on headphones makes a mark", AnyView(toggle("Next track on headphones makes a mark", $nextTrackMarks)), "Instead of going to the next chapter."),
                    ("Mark button on the lock screen", AnyView(toggle("Mark button on the lock screen", $lockScreenMark).onChange(of: lockScreenMark) {
                        Task { lockScreenMark ? await model.activity.show(why: "setting") : await model.activity.hide() }
                    }), "Off, the lock screen shows only the system\u{2019}s player. The Action Button and headphones can still make marks."),
                ])
                group("Marks go to", [("VoxCarrel", AnyView(share("chevron.right")), "By AirDrop or a file. Marks join each book\u{2019}s other highlights on your Mac.")]
                      + model.extensions.marksGoTo.flatMap { $0(model) }.map { ($0.name, $0.control, $0.note) },
                      pro: Set(model.extensions.marksGoTo.flatMap { $0(model) }.filter(\.pro).map(\.name)))
                group("Or by hand", model.extensions.marksByHand.flatMap { $0(model) }.map { ($0.name, $0.control, $0.note) }
                      + [("Save all marks as a file", AnyView(share("square.and.arrow.up")), all.marks == 0 ? "No marks yet." : "\(all.marks) \(all.marks == 1 ? "mark" : "marks") in \(all.books) \(all.books == 1 ? "book" : "books"). For VoxCarrel, or to keep a copy.")])
                ForEach(Array(model.extensions.settings.enumerated()), id: \.offset) { _, section in
                    let rows = section.rows(model)
                    group(section.name, rows.map { ($0.name, $0.control, $0.note) }, pro: Set(rows.filter(\.pro).map(\.name)), finds: rows.map(\.finds))
                }
                if shows("Appearance", "System Light Dark") {
                    label("Appearance")
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented).padding(.bottom, 22)
                }
                group("Storage", [
                    ("Books on this iPhone", AnyView(Text(bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "").foregroundStyle(.secondary).monospacedDigit()), nil),
                    ("Linked folders", AnyView(folderMenu), folderNote),
                    ("Keep the books I am listening to", AnyView(toggle("Keep the books I am listening to", $keepStarted).onChange(of: keepStarted) { tidy() }), "A linked book is copied to this iPhone when you start it."),
                    ("Free the space when I finish a book", AnyView(toggle("Free the space when I finish a book", $freeFinished).onChange(of: freeFinished) { tidy() }), "The book stays in your library and in its folder."),
                ])
                if shows("Advanced") || shows("Cover depth", "The cover moves a little as you tilt the iPhone. Off when Reduce Motion is on.")
                    || shows("Show the tips again", "What a first mark, Read along and sending marks do, once more.")
                    || shows("Share the log", "What the app did and when, for when something goes wrong. No book text.") || (Self.developing && shows("Detailed log")) {
                    VStack(spacing: 0) {
                        Button { withAnimation(.snappy) { advanced.toggle() } } label: {
                            HStack {
                                Text("Advanced")
                                Spacer()
                                Image(systemName: advanced ? "chevron.down" : "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            }
                            .font(.system(size: 17)).padding(.horizontal, 16).frame(minHeight: 52).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if advanced || !query.isEmpty {
                            Divider().padding(.leading, 16)
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Cover depth").font(.system(size: 17))
                                    Text("The cover moves a little as you tilt the iPhone. Off when Reduce Motion is on.").font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                toggle("Cover depth", $coverDepth)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52)
                            if Self.developing {
                                Divider().padding(.leading, 16)
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Detailed log").font(.system(size: 17))
                                        Text(detailedLogNote).font(.system(size: 13)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    toggle("Detailed log", $detailedLog).onChange(of: detailedLog) { DetailedLog.shared.turn(detailedLog) }
                                }
                                .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52)
                            }
                            Divider().padding(.leading, 16)
                            Button { Model.showTipsAgain(); tipsAgain = true } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Show the tips again").font(.system(size: 17))
                                        Text(tipsAgain ? "They show again the next time you mark, read along or send." : "What a first mark, Read along and sending marks do, once more.").font(.system(size: 13)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if tipsAgain { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary) }
                                }
                                .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 16)
                            ShareLink(item: Model.root.appending(path: "events.jsonl")) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Share the log").font(.system(size: 17))
                                        Text("What the app did and when, for when something goes wrong. No book text.").font(.system(size: 13)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "square.and.arrow.up").foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Theme.card, in: .rect(cornerRadius: 22)).padding(.bottom, 22)
                }
                if ["Help", "How Gleeman works", "Email us", "Rate Gleeman"].contains(where: { shows($0) }) {
                    label("Help")
                    HelpLinks(storeID: model.extensions.storeID)
                }
                Text("Gleeman \(Rating.version)").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 30)
        }
        // The title and Done stay put while the page scrolls, so the way out is always in reach.
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text("Settings").font(.system(size: 34, weight: .bold)).tracking(-0.8).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.font(.system(size: 16, weight: .semibold)).padding(.horizontal, 16).frame(height: 44)
                    .background(Theme.field, in: .capsule).foregroundStyle(Color.primary)
            }
            .frame(height: 52).padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 4)
            .background(Theme.ground)
        }
        .background(Theme.ground)
        .scrollDismissesKeyboard(.immediately)
        .alert(model.sendNotice?.title ?? "", isPresented: .init(get: { model.sendNotice != nil }, set: { if !$0 { model.sendNotice = nil } })) {
            Button("OK") { model.sendNotice = nil }
        } message: { Text(model.sendNotice?.message ?? "") }
        .task { bytes = await model.storage(); all = await model.readyAll() }
        .fileImporter(isPresented: $linking, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { Task { await model.link(folder); bytes = await model.storage() } }
        }
        .confirmationDialog("Stop linking \u{201C}\(unlinking?.name ?? "")\u{201D}?", isPresented: .init(get: { unlinking != nil }, set: { if !$0 { unlinking = nil } }), titleVisibility: .visible) {
            Button("Stop linking", role: .destructive) { if let folder = unlinking { Task { await model.unlink(folder); bytes = await model.storage() } } }
        } message: {
            Text("Its books leave your library. The folder and its files are not touched, and your marks, places and book maps are kept.")
        }
        .onDisappear { model.player.settingsChanged() }
    }

    private func shows(_ words: String?...) -> Bool { settingFound(query, in: words) }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 13, weight: .semibold)).kerning(1).foregroundStyle(.secondary).padding(.leading, 14).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func group(_ name: String, _ rows: [(String, AnyView, String?)], pro: Set<String> = [], finds: [String?] = []) -> some View {
        let shown = rows.enumerated().filter { shows($1.0, name, $1.2, finds.indices.contains($0) ? finds[$0] : nil) }.map(\.element)
        if !shown.isEmpty {
            label(name)
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Text(row.0).font(.system(size: 17))
                                if pro.contains(row.0) {
                                    Text("PRO").font(.system(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(.secondary)
                                        .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.field, in: .rect(cornerRadius: 5))
                                }
                            }
                            if let small = row.2 { Text(small).font(.system(size: 13)).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 0)
                        row.1
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52)
                    if index < shown.count - 1 { Divider().padding(.leading, 16) }
                }
            }
            .background(Theme.card, in: .rect(cornerRadius: 22)).padding(.bottom, 22)
        }
    }

    /// The linked folders, each with a way to stop linking it, and a way to link another.
    private var folderMenu: some View {
        Menu {
            ForEach(model.folders) { folder in Button("Stop linking \u{201C}\(folder.name)\u{201D}", role: .destructive) { unlinking = folder } }
            if !model.folders.isEmpty { Divider() }
            Button("Link a folder", systemImage: "folder.badge.plus") { linking = true }
        } label: {
            HStack(spacing: 4) {
                Text(model.folders.isEmpty ? "None" : "\(model.folders.count)").monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.secondary).font(.system(size: 17))
        }
        .tint(.secondary).accessibilityLabel("Linked folders").accessibilityValue(model.folders.isEmpty ? "None" : "\(model.folders.count)")
    }

    private var headsetNote: String {
        nextTrackMarks ? "Next makes a mark, as chosen under Marks." : headsetSkips ? "With CarPlay they still change chapter." : "By the seconds above, if you choose Skip."
    }

    private var folderNote: String {
        if model.folders.isEmpty { return "Books stay in their folder. Gleeman copies one here when you start it." }
        if model.folders.count == 1, let only = model.folders.first { return only.inCloud == true ? "\(only.name), in iCloud Drive" : only.name }
        return model.folders.map(\.name).joined(separator: ", ")
    }

    private func tidy() {
        Task {
            await model.tidyCopies()
            bytes = await model.storage()
        }
    }

    /// The detailed log's switch shows only in development builds, such as the ones installed from Xcode.
    #if DEBUG
    private static let developing = true
    #else
    private static let developing = false
    #endif

    private var detailedLogNote: String {
        detailedLog ? "On in development builds. Notes stutters, the headphones, the sound, the network and the Mac. Play as usual, then share the log."
            : "Notes stutters, the headphones, the sound, the network and the Mac, for finding a problem."
    }

    /// Shares every book's marks as one file. Nothing to press until there is a mark to send.
    @ViewBuilder private func share(_ symbol: String) -> some View {
        if let file = all.file {
            ShareLink(item: file) { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44).contentShape(.rect) }
                .foregroundStyle(.secondary).accessibilityLabel("Share the marks")
        }
    }

    /// The name is not drawn, as the row says it: VoiceOver reads it.
    private func toggle(_ name: String, _ value: Binding<Bool>) -> some View {
        // Dark when on, never yellow: yellow means a mark.
        Toggle(name, isOn: value).labelsHidden().tint(Color.primary.opacity(0.85))
    }

    private func choice<Value: Hashable>(_ title: String, _ value: Binding<Value>, _ options: [Value], short: ((Value) -> String)? = nil, _ name: @escaping (Value) -> String) -> some View {
        Menu {
            Picker(title, selection: value) { ForEach(options, id: \.self) { Text(name($0)).tag($0) } }
        } label: {
            HStack(spacing: 4) {
                Text((short ?? name)(value.wrappedValue)).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.secondary).font(.system(size: 17))
        }
        .tint(.secondary).accessibilityLabel(title).accessibilityValue(name(value.wrappedValue))
    }
}
