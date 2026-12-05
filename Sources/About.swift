import AppKit

/// Giraffe's About window: Apple's own panel, with a line on what Giraffe is and where to find out more.
/// The copyright line comes from NSHumanReadableCopyright in Info.plist (build.sh).
enum About {
    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    static var credits: NSAttributedString {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        center.paragraphSpacing = 6
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(string: "A read-only git graph for all your projects.\n", attributes: [
            .font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: center])
        let links = [("Website", "https://giraffe.nick.earth"), ("Source", "https://github.com/nick-earth/giraffe"),
                     ("Privacy", "https://giraffe.nick.earth/privacy"), ("Sponsor", "https://github.com/sponsors/nick-earth"), ("Ko-fi", "https://ko-fi.com/nickearth")]
        for (i, (title, url)) in links.enumerated() {
            if i > 0 { credits.append(NSAttributedString(string: "  ·  ", attributes: [.font: small, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: center])) }
            credits.append(NSAttributedString(string: title, attributes: [.font: small, .link: URL(string: url)!, .paragraphStyle: center]))
        }
        return credits
    }
}
