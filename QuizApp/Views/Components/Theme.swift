import AppKit
import SwiftUI

/// Status colors and the One Dark / One Light syntax palette (the web app's Zed look).
enum Theme {
    static let ok = Color(nsColor: .dynamic(light: 0x4F8A3A, dark: 0xA1C181))
    static let warn = Color(nsColor: .dynamic(light: 0xA6750E, dark: 0xDEC184))
    static let err = Color(nsColor: .dynamic(light: 0xC2414A, dark: 0xD07277))
    static let codeInline = NSColor.dynamic(light: 0x9A6A00, dark: 0xE5C07B)
    static let codeBackground = Color(nsColor: .dynamic(light: 0xF4F5F7, dark: 0x23272E))
    static let panel = Color(nsColor: .dynamic(light: 0xFFFFFF, dark: 0x282C33))
    static let border = Color(nsColor: .dynamic(light: 0xDCDFE4, dark: 0x363C46))

    static func level(_ l: ScoreLevel) -> Color {
        switch l {
        case .ok: ok
        case .warn: warn
        case .err: err
        }
    }

    static func remaining(_ p: Double?) -> Color {
        guard let p else { return .secondary }
        return p < 15 ? err : p < 40 ? warn : ok
    }

    enum Syntax {
        static let keyword = NSColor.dynamic(light: 0xA626A4, dark: 0xB477CF)
        static let string = NSColor.dynamic(light: 0x50A14F, dark: 0xA1C181)
        static let number = NSColor.dynamic(light: 0x986801, dark: 0xBF956A)
        static let comment = NSColor.dynamic(light: 0xA0A1A7, dark: 0x5D636F)
        static let type = NSColor.dynamic(light: 0x0184BC, dark: 0x6EB4BF)
        static let function = NSColor.dynamic(light: 0x4078F2, dark: 0x73ADE9)
        static let plain = NSColor.labelColor
    }

    static let monoFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
}

extension NSColor {
    static func hex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .hex(dark) : .hex(light)
        }
    }
}

// MARK: - Small shared views

struct Panel<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
    }
}

struct Tag: View {
    var text: String
    var ghost = false
    var color: Color?

    var body: some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color ?? (ghost ? .secondary : .primary))
            .background(ghost ? Color.clear : (color ?? .secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder((color ?? .secondary).opacity(ghost ? 0.35 : 0)))
    }
}

struct KeyHint: View {
    var key: String
    var body: some View {
        Text(key)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary.opacity(0.4)))
    }
}

struct SectionTitle: View {
    var title: String
    var meta: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.headline)
            if let meta { Text(meta).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
        }
    }
}

/// Horizontal bar (score by category, quota, generation progress).
struct ProgressBar: View {
    var value: Double
    var color: Color = .accentColor
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.18))
                Capsule().fill(color).frame(width: max(0, min(1, value)) * g.size.width)
            }
        }
        .frame(height: 5)
    }
}

/// Wraps children onto new lines (tags, chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += lineH + lineSpacing; lineH = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            lineH = max(lineH, size.height)
        }
        return CGSize(width: maxX, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += lineH + lineSpacing; lineH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineH = max(lineH, size.height)
        }
    }
}

/// Toggleable chip for multi-select lists (categories, tags).
struct ChipSelect: View {
    var all: [String]
    @Binding var selected: [String]
    var counts: [String: Int] = [:]

    var body: some View {
        FlowLayout {
            ForEach(all, id: \.self) { item in
                let on = selected.contains(item)
                Button {
                    if on { selected.removeAll { $0 == item } } else { selected.append(item) }
                } label: {
                    HStack(spacing: 4) {
                        Text(item)
                        if let n = counts[item] { Text("\(n)").foregroundStyle(.secondary) }
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(on ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Color.accentColor.opacity(0.6) : .clear))
                    .foregroundStyle(on ? Color.accentColor : .primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Installs a local key-down monitor while the view is on screen. Return true to swallow the event.
struct KeyMonitor: ViewModifier {
    var handler: (NSEvent) -> Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                    handler(e) ? nil : e
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

extension View {
    func onKeyDown(_ handler: @escaping (NSEvent) -> Bool) -> some View { modifier(KeyMonitor(handler: handler)) }
}

enum Keys {
    /// True while typing in a text field / editor, so plain-key shortcuts must not fire.
    static var editingText: Bool {
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        return tv.isEditable
    }

    /// True when the event should be left alone: a sheet/alert is up, or it belongs to another window.
    static func blocked(_ e: NSEvent) -> Bool {
        NSApp.modalWindow != nil || e.window?.attachedSheet != nil || e.window?.isSheet == true
            || (e.window?.identifier?.rawValue.localizedCaseInsensitiveContains("settings") ?? false)
    }

    static let returnKey: UInt16 = 36
    static let enterKey: UInt16 = 76
    static let escape: UInt16 = 53
    static let left: UInt16 = 123
    static let right: UInt16 = 124
}
