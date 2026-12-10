import AppKit
import SwiftUI

enum Theme {
    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    private static func pair(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) }
    }

    static let canvas = pair(0xFCFCFA, 0x141716)
    static let raised = pair(0xFFFFFF, 0x1D2120)
    static let ink = pair(0x1B211E, 0xECF0ED)
    static let soft = pair(0x5D6661, 0x9BA5A0)
    static let faint = pair(0x8B938F, 0x6C7671)
    static let hairline = pair(0xE4E6E2, 0x2A302E)

    /// The trunk is drawn in ink rather than a hue, so branches read as growing off it.
    static let trunk = pair(0x35403B, 0xDDE5E0)
    static let palette: [NSColor] = [
        pair(0xD9482F, 0xFF7F6B), pair(0xB87503, 0xF9B94E), pair(0x5B8A00, 0xA9D850), pair(0x078C66, 0x3CD3A2),
        pair(0x0A7CC4, 0x52BBFA), pair(0x5460DB, 0x939DFF), pair(0x9840C9, 0xD38AFA), pair(0xC9327C, 0xFF82B8),
    ]
    static let edited = pair(0xA86200, 0xF5B44C)
    static let claude = pair(0xC15F3C, 0xE58A6A)
    static let added = pair(0x16794A, 0x5CD192)
    static let removed = pair(0xC0392B, 0xFF8577)
    /// Files that were renamed, copied or changed type (say, a file became a link).
    static let renamed = palette[4]
    static let copied = palette[5]
    static let retyped = palette[6]

    /// Code in diffs takes its colours from the same palette, so it suits the app in light and dark mode. Comments
    /// are quiet; strings avoid the green and red already used for added and removed lines.
    static func syntax(_ kind: Syntax.Kind) -> NSColor {
        switch kind {
        case .keyword: return palette[6]
        case .string: return palette[3]
        case .number: return edited
        case .type: return palette[4]
        case .comment: return faint
        }
    }

    static func color(_ strand: GraphLayout.Strand?) -> NSColor {
        guard let strand else { return faint }
        return strand.color < 0 ? trunk : palette[strand.color % palette.count]
    }
}

extension Color {
    static let canvas = Color(nsColor: Theme.canvas)
    static let raised = Color(nsColor: Theme.raised)
    static let ink = Color(nsColor: Theme.ink)
    static let soft = Color(nsColor: Theme.soft)
    static let faint = Color(nsColor: Theme.faint)
    static let hairline = Color(nsColor: Theme.hairline)
    static let edited = Color(nsColor: Theme.edited)
    static let claude = Color(nsColor: Theme.claude)
    static let added = Color(nsColor: Theme.added)
    static let removed = Color(nsColor: Theme.removed)
    static let renamed = Color(nsColor: Theme.renamed)
    static let copied = Color(nsColor: Theme.copied)
    static let retyped = Color(nsColor: Theme.retyped)
}
