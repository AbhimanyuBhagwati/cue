import SwiftUI

/// Seven looks to choose from. A tap changes the whole app at once, this sheet too.
struct LookView: View {
    @Environment(Shell.self) private var shell
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.skin) private var skin

    var body: some View {
        let song = player.song ?? library.songs.first
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Look").font(.title2.weight(.bold)).foregroundStyle(skin.ink).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { shell.sheet = nil } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(skin.ink2).frame(width: 44, height: 44).background(skin.raised, in: Circle()).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityLabel("Close")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 16) {
                    ForEach(Look.allCases) { l in
                        let on = shell.look == l
                        Button { Haptics.pick(); withAnimation(.easeInOut(duration: 0.35)) { shell.look = l } } label: {
                            VStack(spacing: 7) {
                                Small(skin: Skin(song?.tint ?? .none, l), cover: song?.cover)
                                    .environment(\.colorScheme, (l.dark ?? shell.phoneIsDark) ? .dark : .light)
                                    .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(on ? skin.accent : skin.line, lineWidth: on ? 3 : 1) }
                                Text(l.name).lineLimit(1).minimumScaleFactor(0.7).font(.subheadline.weight(on ? .bold : .medium)).foregroundStyle(on ? skin.accent : skin.ink)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(Press(scale: 0.96))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(l.name). \(l.words)")
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    }
                }
                Text(shell.look.words).font(.subheadline).foregroundStyle(skin.ink2).frame(maxWidth: .infinity).contentTransition(.opacity)
                @Bindable var shell = shell
                Toggle(isOn: $shell.record.animation(Move.sheet)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show a record").font(.body.weight(.medium)).foregroundStyle(skin.ink)
                        Text("Or tap the cover in the player").font(.subheadline).foregroundStyle(skin.ink2)
                    }
                }
                .tint(skin.accent)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(skin.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(22)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationBackground(skin.ground)
        .presentationDragIndicator(.visible)
    }

    /// The player, very small.
    private struct Small: View {
        let skin: Skin, cover: String?
        var body: some View {
            VStack(alignment: .leading, spacing: 7) {
                CoverView(id: cover).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Capsule().fill(skin.ink).frame(width: 46, height: 5)
                Capsule().fill(skin.accent).frame(width: 30, height: 4)
                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<11, id: \.self) { i in Capsule().fill(i < 5 ? skin.accent : skin.ink.opacity(0.25)).frame(width: 2.5, height: 5 + 8 * abs(sin(Double(i) * 1.1 + 0.6))) }
                }
                .frame(maxWidth: .infinity).frame(height: 14)
                Circle().fill(skin.accent).frame(width: 20, height: 20).overlay { Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(skin.onAccent) }.frame(maxWidth: .infinity)
            }
            .padding(9)
            .background(skin.ground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .environment(\.skin, skin)
        }
    }
}
