import GleemanKit
import SwiftUI

/// The panel behind the player's Sound button: the presets, and who the choice is for.
struct SoundPanel: View {
    let model: Model
    @State private var custom = false
    /// Who the next choice is for. A book that has nothing of its own yet starts at "This book", as speed does.
    @State private var scope = SoundScope.book
    @AppStorage("louder") private var louder = false

    var body: some View {
        let player = model.player
        let sliders = model.extensions.customSound
        VStack(alignment: .leading, spacing: 0) {
            if custom, let sliders {
                sliders(model) { custom = false }
            } else {
                Text("Sound").font(.system(size: 22, weight: .bold)).padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
                let suggested = player.book?.suggested?.preset
                ForEach(SoundPreset.allCases.filter { $0 != .custom || sliders != nil || player.sound.preset == .custom || suggested == .custom }, id: \.self) { preset in
                    row(preset, on: player.sound.preset == preset, opens: preset == .custom && sliders != nil, suggested: suggested == preset)
                }
            }
            Divider().overlay(.white.opacity(0.2)).padding(.horizontal, 16).padding(.top, 8)
            Text("Use for").font(.system(size: 15)).opacity(0.6).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            scopes.padding(.horizontal, 16)
            Divider().overlay(.white.opacity(0.2)).padding(.horizontal, 16).padding(.top, 12)
            volume.padding(.horizontal, 16).padding(.top, 8)
            loud.padding(.horizontal, 16).padding(.top, 2)
        }
        .padding(.top, 14).padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial.opacity(0.98), in: .rect(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
        .onAppear {
            custom = false
            scope = model.player.soundScope == .all ? .book : model.player.soundScope
        }
    }

    /// "Even out the volume", as the switch for all books has it until it is turned here for this book alone.
    private var volume: some View {
        let player = model.player, own = player.book?.evenVolume
        let on = Binding(get: { player.book?.evens(app: Settings.evenVolume) ?? Settings.evenVolume }, set: { player.setEvenVolume($0) })
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Even out the volume").font(.system(size: 17, weight: .semibold))
                HStack(spacing: 4) {
                    Text(own == nil ? "As for all books." : "For this book only.").opacity(0.62)
                    if own != nil {
                        Button { player.setEvenVolume(nil) } label: { Text("Same as all books").underline().frame(minHeight: 30).contentShape(.rect) }.buttonStyle(.plain)
                    }
                }
                .font(.system(size: 13)).frame(height: 18)
            }
            Spacer(minLength: 0)
            Toggle("Even out the volume", isOn: on).labelsHidden().toggleStyle(PanelSwitch())
        }
        .foregroundStyle(.white)
    }

    /// "Louder", one choice for every book: how loud it must be depends on the headphones and the place, not the book.
    private var loud: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Louder").font(.system(size: 17, weight: .semibold))
                Text(louder ? "On for every book." : "For when full volume is not enough.").font(.system(size: 13)).opacity(0.62).frame(height: 18)
            }
            Spacer(minLength: 0)
            Toggle("Louder", isOn: $louder).labelsHidden().toggleStyle(PanelSwitch())
                .onChange(of: louder) {
                    model.player.soundSettingsChanged()
                    Task { await model.log.write("louder", ["set": louder ? "on" : "off"]) }
                }
        }
        .foregroundStyle(.white)
    }

    private func row(_ preset: SoundPreset, on: Bool, opens: Bool, suggested: Bool) -> some View {
        let player = model.player
        return Button {
            if preset == .custom {
                player.setSound(player.sound.customising(suggested: player.book?.suggested), for: scope)
                if opens { custom = true }
            } else {
                player.setSound(Sound(preset), for: scope)
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name).font(.system(size: 17, weight: .semibold))
                    Text(preset.note).font(.system(size: 13)).opacity(0.62).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if suggested {
                    Text("Suggested").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 9).frame(height: 24)
                        .overlay { Capsule().strokeBorder((on ? Color.black : Color.white).opacity(0.5)) }
                }
                if opens { Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).opacity(0.6) }
            }
            .padding(.horizontal, 12).frame(height: 46)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(on ? Color.white : Color.clear, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.horizontal, 8)
        .accessibilityLabel(suggested ? "\(preset.name), suggested by VoxCarrel" : preset.name).accessibilityHint(preset.note).accessibilityAddTraits(on ? .isSelected : [])
    }

    /// This book, this narrator or all books. Picking one moves the sound now playing to it.
    private var scopes: some View {
        let player = model.player
        let narrator = player.book.map { Settings.sounds.hasNarrator($0) } ?? false
        let offered = SoundScope.allCases.filter {
            $0 != .narrator || scope == .narrator || (narrator && model.extensions.entitlements.isUnlocked(.narratorSound))
        }
        return HStack(spacing: 0) {
            ForEach(offered, id: \.self) { choice in
                let on = scope == choice
                Button {
                    scope = choice
                    player.setSound(player.sound, for: choice)
                } label: {
                    Text(choice.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .foregroundStyle(on ? Color.black : Color.white)
                        .background(on ? Color.white : Color.clear, in: .rect(cornerRadius: 11))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.white.opacity(0.13), in: .rect(cornerRadius: 13))
    }
}

/// A switch on the dark panel: dark when on, as the app's other switches are, with a rim so it reads against the panel.
struct PanelSwitch: ToggleStyle {
    /// With the words of the switch before it.
    var words = false

    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 12) {
            if words { configuration.label.multilineTextAlignment(.leading); Spacer(minLength: 0) }
            Capsule().fill(configuration.isOn ? Color(white: 0.05) : Color.white.opacity(0.22))
                .overlay { if configuration.isOn { Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 1.5) } }
                .frame(width: 51, height: 31)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(.white).frame(width: 27, height: 27).padding(2) }
                .frame(minHeight: 44)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
