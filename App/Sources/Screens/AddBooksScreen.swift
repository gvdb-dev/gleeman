import SwiftUI
import GleemanKit
import UniformTypeIdentifiers

/// A way in that an addition brings, such as keeping in step with VoxCarrel. Drawn in its group with the app's own.
struct AddSource {
    enum Group { case computer, server }
    let group: Group
    let name: String
    let note: String
    let letter: String
    let tint: Color
    /// Drawn with a PRO tag, for something not yet bought.
    var pro = false
    /// What opens when it is tapped.
    let screen: @MainActor () -> AnyView
}

/// A cloud drive or a server reached through Apple's Files app, with the steps to set it up once.
private enum ThroughFiles: String, CaseIterable, Identifiable {
    case googleDrive = "Google Drive", dropbox = "Dropbox", oneDrive = "OneDrive", nas = "A NAS or shared drive"
    var id: String { rawValue }

    var letter: String { self == .nas ? "" : String(rawValue.prefix(1)) }
    var tint: Color {
        switch self {
        case .googleDrive: Color(red: 0.184, green: 0.620, blue: 0.357)
        case .dropbox: Color(red: 0.169, green: 0.435, blue: 0.890)
        case .oneDrive: Color(red: 0.122, green: 0.471, blue: 0.769)
        case .nas: Color(red: 0.420, green: 0.455, blue: 0.447)
        }
    }
    var title: String { self == .nas ? "A NAS, through Files" : "\(rawValue), through Files" }
    var steps: [String] {
        switch self {
        case .nas: ["In Files, tap \u{22EF} at the top of Browse, then Connect to Server.", "Type the server\u{2019}s address, such as smb://nas.local, and sign in. You only do this once.", "Choose books below and pick the server."]
        default: ["Get the \(rawValue) app and sign in.", "In Files, turn on \(rawValue) under Locations. You only do this once.", "Choose books below and pick \(rawValue)."]
        }
    }
    var place: String { self == .nas ? "on the server" : "in \(rawValue)" }
    var linkName: String { self == .nas ? "Link a folder on the server" : "Link a \(rawValue) folder" }
}

/// Every way to get books in, by name. Files, folders and drives go to the system picker; a computer sends them over Wi-Fi.
struct AddBooksScreen: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    /// Whether the picker is choosing a folder to link, not files to copy in.
    @State private var linking = false
    @AppStorage("filesStepsSeen") private var seen = ""
    @State private var page: Page = .list
    @State private var other: Int?

    private enum Page: Equatable { case list, wifi, steps(ThroughFiles) }

    var body: some View {
        ZStack {
            Theme.ground.ignoresSafeArea()
            switch page {
            case .list: list.transition(.move(edge: .leading))
            case .wifi: WiFiDropScreen(model: model, back: { go(.list) }, close: { dismiss() }).transition(.move(edge: .trailing))
            case .steps(let source): steps(source).transition(.move(edge: .trailing))
            }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.ground)
        // Files opens over this sheet; once books are chosen, the sheet goes and the library shows them coming in.
        .fileImporter(isPresented: $picking, allowedContentTypes: linking ? [.folder] : [.audio, .data], allowsMultipleSelection: !linking) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            if linking { Task { await model.link(urls[0]) } } else { Task { await model.add(urls, move: false) } }
            dismiss()
        }
    }

    private func go(_ next: Page) { withAnimation(.snappy(duration: 0.3)) { page = next } }

    private func pick(linking: Bool) {
        self.linking = linking
        picking = true
    }

    // MARK: The list

    private var sources: [AddSource] { model.extensions.addSources.flatMap { $0(model) } }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Add books").font(.system(size: 28, weight: .bold)).tracking(-0.5)
                    Spacer()
                    closeButton
                }
                .padding(.top, 22).padding(.bottom, 4)
                group("On this iPhone") {
                    row(symbol: "folder.fill", tint: Color(red: 0.235, green: 0.482, blue: 0.839), "Files and iCloud Drive", "Copy books into Gleeman") { pick(linking: false) }
                    row(symbol: "link", tint: Color(red: 0.365, green: 0.420, blue: 0.408), "Link a folder", "Books stay in their folder; a copy is kept while you listen") { pick(linking: true) }
                }
                group("From a computer") {
                    row(symbol: "laptopcomputer", tint: Color(red: 0.086, green: 0.129, blue: 0.122), "Any computer, over Wi-Fi", "Drop files in a browser. Nothing to install") { go(.wifi) }
                    ForEach(Array(sources.enumerated()).filter { $0.element.group == .computer }, id: \.offset) { index, source in sourceRow(source, index) }
                }
                group("From the cloud") {
                    ForEach([ThroughFiles.googleDrive, .dropbox, .oneDrive]) { through($0) }
                }
                group("From a server at home") {
                    ForEach(Array(sources.enumerated()).filter { $0.element.group == .server }, id: \.offset) { index, source in sourceRow(source, index) }
                    through(.nas)
                }
                Text("You can also share a file to Gleeman from Files, or send one by AirDrop.").font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, 18).padding(.bottom, model.sampleBook == nil ? 6 : 24)
                if model.sampleBook == nil {
                    Button { dismiss(); Task { await model.trySample() } } label: {
                        Text("Try the Walden sample").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).frame(height: 44)
                    }
                    .padding(.bottom, 18)
                }
            }
            .padding(.horizontal, 20)
        }
        .sheet(item: .init(get: { other.map { Shown(id: $0) } }, set: { other = $0?.id })) { shown in
            if shown.id < sources.count { sources[shown.id].screen() }
        }
    }

    private struct Shown: Identifiable { let id: Int }

    private func through(_ source: ThroughFiles) -> some View {
        row(letter: source.letter, symbol: source == .nas ? "server.rack" : nil, tint: source.tint, source.rawValue, "Through the Files app") {
            if seen.split(separator: ",").contains(Substring(source.id)) { pick(linking: false) } else { go(.steps(source)) }
        }
    }

    private func sourceRow(_ source: AddSource, _ index: Int) -> some View {
        row(letter: source.letter, tint: source.tint, source.name, source.note, pro: source.pro) { other = index }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
        }
        .accessibilityLabel("Close")
    }

    private func group<Rows: View>(_ title: String, @ViewBuilder _ rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.system(size: 12.5, weight: .semibold)).tracking(0.9).foregroundStyle(.secondary).padding(.leading, 12)
            VStack(spacing: 0) { rows() }
                .background(Theme.card).clipShape(.rect(cornerRadius: 20))
        }
        .padding(.top, 16)
    }

    private func row(letter: String = "", symbol: String? = nil, tint: Color, _ name: String, _ note: String, pro: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(tint)
                    if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .semibold)) } else { Text(letter).font(.system(size: 17, weight: .bold)) }
                }
                .foregroundStyle(.white).frame(width: 36, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(name).font(.system(size: 16, weight: .medium))
                        if pro { Text("PRO").font(.system(size: 10.5, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Color.primary, in: .rect(cornerRadius: 6)).foregroundStyle(Theme.ground) }
                    }
                    Text(note).font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 56).contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The line sits above each row; the group's rounded edge cuts off the first one.
        .overlay(alignment: .top) { Rectangle().fill(Theme.hair).frame(height: 0.5).padding(.leading, 62).offset(y: -0.5) }
    }

    // MARK: Steps for a drive or a server in Files

    private func steps(_ source: ThroughFiles) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { go(.list) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
                }
                .accessibilityLabel("Back")
                Spacer()
                closeButton
            }
            .padding(.top, 22)
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(source.tint)
                if source == .nas { Image(systemName: "server.rack").font(.system(size: 22, weight: .semibold)) } else { Text(source.letter).font(.system(size: 24, weight: .bold)) }
            }
            .foregroundStyle(.white).frame(width: 54, height: 54).padding(.top, 10)
            Text(source.title).font(.system(size: 26, weight: .bold)).tracking(-0.5).padding(.top, 14)
            Text("Gleeman reads \(source == .nas ? "a NAS" : source.rawValue) through Apple\u{2019}s Files app.").font(.system(size: 15.5)).foregroundStyle(.secondary).padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(Array(source.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)").font(.system(size: 13, weight: .semibold)).frame(width: 26, height: 26).background(Theme.field, in: .circle)
                        Text(step).font(.system(size: 15.5)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { if index < source.steps.count - 1 { Rectangle().fill(Theme.hair).frame(height: 0.5) } }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4).background(Theme.card, in: .rect(cornerRadius: 20)).padding(.top, 18)
            Spacer(minLength: 18)
            Button { remember(source); pick(linking: false) } label: {
                Text("Choose books").font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 54).background(Color.primary, in: .capsule).foregroundStyle(Theme.ground)
            }
            Button { remember(source); pick(linking: true) } label: {
                Text(source.linkName).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 54).background(Theme.field, in: .capsule).foregroundStyle(Color.primary)
            }
            .padding(.top, 10)
            Text("A linked folder stays \(source.place). Gleeman keeps a copy of the book you are listening to.").font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 10)
        }
        .padding(.horizontal, 20)
    }

    private func remember(_ source: ThroughFiles) {
        var all = Set(seen.split(separator: ",").map(String.init))
        all.insert(source.id)
        seen = all.sorted().joined(separator: ",")
    }
}

/// From a computer: the address and the code, each book as it comes in, the Macs allowed to send without the code,
/// and the notice when a Mac on the Wi-Fi asks to be allowed.
struct WiFiDropScreen: View {
    let model: Model
    let back: () -> Void
    let close: () -> Void
    @State private var drop: WiFiDrop?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
                }
                .accessibilityLabel("Back")
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40).background(Theme.field, in: .circle).foregroundStyle(Color.primary)
                }
                .accessibilityLabel("Close")
            }
            .padding(.top, 22)
            Text("From a computer").font(.system(size: 26, weight: .bold)).tracking(-0.5).padding(.top, 14)
            Text("On any computer on the same Wi-Fi, open this address in a browser, then drop your books in.").font(.system(size: 15.5)).foregroundStyle(.secondary).padding(.top, 4)
            if let problem = drop?.problem {
                Text(problem).font(.system(size: 17)).frame(maxWidth: .infinity, alignment: .leading).padding(18).background(Theme.card, in: .rect(cornerRadius: 22)).padding(.top, 18)
            } else {
                VStack(spacing: 6) {
                    Text("Address").font(.system(size: 13)).foregroundStyle(.secondary)
                    Text(drop?.address ?? " ").font(.system(size: 27, weight: .bold)).monospacedDigit().textSelection(.enabled)
                    Text("The page asks for this code").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 10)
                    HStack(spacing: 8) {
                        ForEach(Array((drop?.code ?? "    ").enumerated()), id: \.offset) { _, digit in
                            Text(String(digit)).font(.system(size: 30, weight: .bold)).frame(width: 46, height: 56).background(Theme.field, in: .rect(cornerRadius: 12))
                        }
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel("Code \(drop?.code.map(String.init).joined(separator: " ") ?? "")")
                }
                .frame(maxWidth: .infinity).padding(.vertical, 18).background(Theme.card, in: .rect(cornerRadius: 22)).padding(.top, 18)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(drop?.items ?? []) { item in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Text(item.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Spacer()
                                Text(words(item)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(item.state == .added ? Color(red: 0.176, green: 0.478, blue: 0.310) : .secondary)
                            }
                            if item.state == .coming {
                                ProgressView(value: item.fraction).tint(Color.primary)
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12).background(Theme.card, in: .rect(cornerRadius: 16))
                    }
                    if let allowed = drop?.allowed, !allowed.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Allowed to send without the code").font(.system(size: 13)).foregroundStyle(.secondary).padding(.bottom, 8)
                            ForEach(allowed) { mac in
                                HStack {
                                    Image(systemName: "laptopcomputer").font(.system(size: 15)).foregroundStyle(.secondary)
                                    Text(mac.device).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                    Spacer()
                                    Button("Remove") { drop?.remove(mac) }
                                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.red)
                                        .accessibilityLabel("Remove \(mac.device)")
                                }
                                .padding(.vertical, 8)
                                if mac != allowed.last { Divider() }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12).background(Theme.card, in: .rect(cornerRadius: 16)).padding(.top, 8)
                    }
                    if drop?.problem == nil {
                        Text("Keep Gleeman open until your books are in.").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 4)
                    }
                }
                .padding(.top, 18)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button(action: close) {
                Text("Done").font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 54).background(Color.primary, in: .capsule).foregroundStyle(Theme.ground)
            }
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 20)
        .overlay {
            if let request = drop?.asking {
                AllowNotice(request: request, allow: { drop?.allow(request) }, refuse: { drop?.refuse(request) })
                    .id(request.id)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: drop?.asking?.id)
        .onAppear {
            let made = drop ?? WiFiDrop(model: model)
            drop = made
            made.start()
        }
        .onDisappear { drop?.stop() }
    }

    private func words(_ item: WiFiDrop.Item) -> String {
        switch item.state {
        case .coming: "\(Int(item.fraction * 100))%"
        case .adding: "Adding\u{2026}"
        case .added: "Added to your library"
        case .refused(let why): why
        }
    }
}

/// A Mac on the Wi-Fi asks to send books. The number is the one the Mac shows: looked at, never typed.
private struct AllowNotice: View {
    let request: PairRequest
    let allow: () -> Void
    let refuse: () -> Void
    /// Allow waits a moment, so a second tap meant for the last request cannot allow this one unseen.
    @State private var ready = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 0) {
                Image(systemName: "laptopcomputer").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("Allow \(request.asker.device) to send books?").font(.system(size: 20, weight: .bold)).multilineTextAlignment(.center).padding(.top, 12)
                Text("\(request.asker.app) on \(request.asker.device) shows this number too.").font(.system(size: 14.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
                HStack(spacing: 8) {
                    ForEach(Array(request.number.enumerated()), id: \.offset) { _, digit in
                        Text(String(digit)).font(.system(size: 30, weight: .bold)).frame(width: 46, height: 56).background(Theme.field, in: .rect(cornerRadius: 12))
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Number \(request.number.map(String.init).joined(separator: " "))")
                .padding(.top, 18)
                Text("Once allowed, it sends without the code whenever this screen is open.").font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 14)
                Button(action: allow) {
                    Text("Allow").font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 50).background(Color.primary, in: .capsule).foregroundStyle(Theme.ground)
                }
                .disabled(!ready)
                .padding(.top, 20)
                Button(action: refuse) {
                    Text("Don\u{2019}t Allow").font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 50).background(Theme.field, in: .capsule).foregroundStyle(Color.primary)
                }
                .padding(.top, 8)
            }
            .padding(22).background(Theme.card, in: .rect(cornerRadius: 26)).padding(.horizontal, 24)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
        .task {
            try? await Task.sleep(for: .seconds(0.8))
            ready = true
        }
    }
}
