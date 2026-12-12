import GleemanKit
import SwiftUI

/// The panel behind the player's Sound button: the presets, and who the choice is for.
struct SoundPanel: View {
    let model: Model
    @State private var custom = false
    /// Who the next choice is for. A book that has nothing of its own yet starts at "This book", as speed does.
    @State private var scope = SoundScope.book

    var body: some View {
        let player = model.player
        let sliders = model.extensions.customSound
        VStack(alignment: .leading, spacing: 0) {
            if custom, let sliders {
                sliders(model) { custom = false }
            } else {
                Text("Sound").font(.system(size: 22, weight: .bold)).padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 10)
                ForEach(SoundPreset.allCases.filter { $0 != .custom || sliders != nil || player.sound.preset == .custom }, id: \.self) { preset in
                    row(preset, on: player.sound.preset == preset, opens: preset == .custom && sliders != nil)
                }
            }
            Divider().overlay(.white.opacity(0.2)).padding(.horizontal, 16).padding(.top, 8)
            Text("Use for").font(.system(size: 15)).opacity(0.6).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            scopes.padding(.horizontal, 16)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial.opacity(0.98), in: .rect(cornerRadius: 28))
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            custom = false
            scope = model.player.soundScope == .all ? .book : model.player.soundScope
        }
    }

    private func row(_ preset: SoundPreset, on: Bool, opens: Bool) -> some View {
        let player = model.player
        return Button {
            if preset == .custom {
                player.setSound(player.sound.customised(), for: scope)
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
                if opens { Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).opacity(0.6) }
            }
            .padding(.horizontal, 12).frame(height: 50)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(on ? Color.white : Color.clear, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.horizontal, 8)
        .accessibilityLabel(preset.name).accessibilityHint(preset.note).accessibilityAddTraits(on ? .isSelected : [])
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
