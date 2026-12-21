import SwiftUI

enum RemoteLayout: String, CaseIterable, Identifiable {
    case classic, dynamic
    var id: Self { self }
    var name: LocalizedStringKey { self == .classic ? "layout_classic" : "layout_dynamic" }
    var detail: LocalizedStringKey { self == .classic ? "layout_fixed" : "layout_context" }

    func background(dark: Bool, playing: Bool) -> LinearGradient {
        let colors: [Color]
        switch (self, dark, playing) {
        case (.classic, true, _):
            colors = [.init(white: 0.14), .init(white: 0.042)]
        case (.classic, false, _):
            colors = [.init(red: 0.942, green: 0.939, blue: 0.914), .init(red: 0.86, green: 0.866, blue: 0.854)]
        case (.dynamic, true, true):
            colors = [.init(red: 0.115, green: 0.108, blue: 0.148), .init(red: 0.2, green: 0.168, blue: 0.19), .init(red: 0.032, green: 0.055, blue: 0.09)]
        case (.dynamic, true, false):
            colors = [.init(red: 0.035, green: 0.073, blue: 0.12), .init(red: 0.08, green: 0.16, blue: 0.22), .init(red: 0.03, green: 0.05, blue: 0.08)]
        case (.dynamic, false, true):
            colors = [.init(red: 1, green: 0.966, blue: 0.917), .init(red: 0.978, green: 0.89, blue: 0.821), .init(red: 0.92, green: 0.94, blue: 0.96)]
        case (.dynamic, false, false):
            colors = [.init(red: 0.94, green: 0.97, blue: 0.99), .init(red: 0.85, green: 0.91, blue: 0.94)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
}

// Button geometry is independent of Cast reports. The extra space goes to the pad.
struct RemoteMetrics {
    let wide: Bool
    let limit, margin, inset, gap, header, row, rail, pad: CGFloat

    init(size: CGSize, classic: Bool) {
        let w = size.width, h = size.height
        wide = w > h && w >= 542
        let tablet = min(w, h) >= 620
        limit = wide ? 1140 : tablet ? 720 : 508
        margin = tablet ? 32 : max(12, min(21, w * 0.052))
        inset = tablet ? 24 : h < 550 ? 5 : 12
        header = tablet ? 62 : h < 550 ? 45 : 54
        let rows: CGFloat = classic ? 4 : 2
        let available = h - inset * 2 - header
        gap = min(tablet ? 22 : 15, max(5, available * (wide ? 0.036 : 0.021)))
        let width = max(1, min(w, limit) - margin * 2)
        let body = available - gap
        rail = wide ? min(494, max(294, width * 0.48)) : width
        let desired = wide ? (body - gap * (rows - 1)) / rows : h * (classic ? 0.084 : 0.081)
        row = min(tablet ? 81 : 66, max(44, desired))
        let padHeight = wide ? body : body - rows * (row + gap)
        let padWidth = wide ? width - rail - margin : width
        pad = max(130, min(padWidth * 0.95, padHeight * 0.94, tablet ? 548 : 396))
    }
}

struct LayoutPicker: View {
    @Binding var selection: RemoteLayout
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ForEach(RemoteLayout.allCases) { style in
                let selected = style == selection
                Button {
                    selection = style
                    close()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        thumbnail(style)
                            .frame(maxWidth: .infinity).frame(height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .accessibilityHidden(true)
                        HStack {
                            Text(style.name).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                            Spacer(minLength: 2)
                            if selected {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                        Text(style.detail).font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .frame(maxHeight: .infinity, alignment: .topLeading).padding(11)
                    .background(.primary.opacity(selected ? 0.065 : 0.025), in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(selected ? Color.accentColor : .secondary.opacity(0.3), lineWidth: selected ? 1.6 : 0.6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(style.name))
                .accessibilityHint(Text(style.detail))
                .accessibilityIdentifier("layout-" + style.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func thumbnail(_ style: RemoteLayout) -> some View {
        if style == .classic {
            ZStack {
                Color(red: 0.86, green: 0.865, blue: 0.85)
                VStack(spacing: 5) {
                    Circle().fill(.white.gradient).frame(width: 49, height: 49)
                        .shadow(color: .black.opacity(0.16), radius: 2, y: 2)
                        .overlay {
                            Text(verbatim: "OK").font(.system(size: 9, weight: .semibold)).foregroundStyle(.black)
                                .frame(width: 24, height: 24).overlay(Circle().stroke(.gray.opacity(0.35)))
                        }
                    HStack(spacing: 7) {
                        ForEach(0..<3) { _ in
                            Circle().fill(.white).frame(width: 14, height: 14)
                        }
                    }
                }.offset(y: 7)
            }
        } else {
            ZStack(alignment: .bottom) {
                style.background(dark: true, playing: true)
                TimeRuler(value: 26, duration: 120, origin: nil, accent: .orange, miniature: true)
                    .frame(height: 40).padding(.bottom, 12)
                Capsule().fill(.white.opacity(0.3)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(.orange).frame(width: g.size.width * 0.35)
                        }
                    }.padding(.horizontal, 13).padding(.bottom, 10)
            }
        }
    }
}

extension View {
    func remoteKey(_ face: Color) -> some View {
        font(.system(size: 16, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.62)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(face.gradient, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 2, y: 2)
            .contentShape(Capsule())
    }

    func keyIcon() -> some View {
        font(.system(size: 22, weight: .medium))
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
            .contentShape(Rectangle())
    }
}
