import AppKit

/// First-run tour: five short pages. Shown once; again from Settings ▸ General.
final class Onboarding: NSObject, NSWindowDelegate {
    static let shared = Onboarding()

    private struct Page { let symbol: String; let tint: String; let title: String; let body: String }

    private var pages: [Page] {
        let s = Store.shared.settings
        let capture = s.captureKey.isOff ? "your Quick Capture shortcut" : s.captureKey.display
        let palette = s.paletteKey.isOff ? "⌘K" : "\(s.paletteKey.display) (or ⌘K)"
        return [
            Page(symbol: "note.text", tint: "#E0A800", title: "Welcome to Jot",
                 body: "Sticky notes that stay out of your way.\nJot lives in your menu bar, up there ↗"),
            Page(symbol: "square.and.pencil", tint: "#1F63D6", title: "Capture anything",
                 body: "Press \(capture) in any app, type, hit ⏎.\nIt’s a note. You never left what you were doing."),
            Page(symbol: "checklist", tint: "#1E8E4A", title: "Write fast",
                 body: "Type [] for a checkbox, - for a bullet, # for a heading,\n**bold** and *italic*. Paste pictures right in."),
            Page(symbol: "magnifyingglass", tint: "#7A3EE6", title: "Find everything",
                 body: "Press \(palette) to search every note and jump to it.\nGroups, reminders and export live in each note’s ⋯ menu."),
            Page(symbol: "lock.shield", tint: "#D6336C", title: "Private by design",
                 body: "No accounts, no cloud. Everything stays on this Mac,\nwith a backup every day."),
        ]
    }

    private var window: NSWindow?
    private var index = 0
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let dots = NSStackView()
    private let back = NSButton(title: "Back", target: nil, action: nil)
    private let next = NSButton(title: "Next", target: nil, action: nil)
    private let login = NSButton(checkboxWithTitle: "Open Jot at login", target: nil, action: nil)

    var isVisible: Bool { window?.isVisible == true }

    func showIfFirstRun() {
        guard !Store.shared.settings.onboardingDone, isBundledApp else { return }
        show()
    }

    func show() {
        if window == nil { build() }
        index = 0
        update()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        let v = NSVisualEffectView()
        v.material = .windowBackground
        w.contentView = v
        window = w

        icon.symbolConfiguration = .init(pointSize: 64, weight: .regular)
        titleLabel.font = .systemFont(ofSize: 26, weight: .bold)
        titleLabel.alignment = .center
        body.font = .systemFont(ofSize: 14)
        body.textColor = .secondaryLabelColor
        body.alignment = .center
        body.preferredMaxLayoutWidth = 440
        dots.spacing = 8
        back.target = self; back.action = #selector(goBack); back.bezelStyle = .rounded
        next.target = self; next.action = #selector(goNext); next.bezelStyle = .rounded; next.keyEquivalent = "\r"
        login.target = self; login.action = #selector(toggleLogin)

        let buttons = NSStackView(views: [back, next])
        buttons.spacing = 10
        let stack = NSStackView(views: [icon, titleLabel, body, login, dots, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.setCustomSpacing(26, after: body)
        stack.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: v.centerYAnchor, constant: 10),
            stack.widthAnchor.constraint(equalToConstant: 460),
        ])
    }

    private func update() {
        let p = pages[index]
        icon.image = NSImage(systemSymbolName: p.symbol, accessibilityDescription: p.title)
        icon.contentTintColor = NSColor(hex: p.tint)
        titleLabel.stringValue = p.title
        body.stringValue = p.body
        let last = index == pages.count - 1
        back.isHidden = index == 0
        next.title = last ? "Get Started" : "Next"
        login.isHidden = !last
        login.state = LoginItem.isOn ? .on : .off
        dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for i in pages.indices {
            let d = NSView()
            d.wantsLayer = true
            d.layer?.cornerRadius = 3.5
            d.layer?.backgroundColor = (i == index ? NSColor.labelColor : NSColor.tertiaryLabelColor).cgColor
            d.widthAnchor.constraint(equalToConstant: 7).isActive = true
            d.heightAnchor.constraint(equalToConstant: 7).isActive = true
            dots.addArrangedSubview(d)
        }
    }

    @objc private func goBack() { index = max(0, index - 1); update() }
    @objc private func goNext() {
        if index == pages.count - 1 { window?.close(); return }
        index += 1
        update()
    }
    @objc private func toggleLogin() { LoginItem.set(login.state == .on); login.state = LoginItem.isOn ? .on : .off }

    func windowWillClose(_ notification: Notification) {
        Store.shared.settings.onboardingDone = true
        Store.shared.saveSettings()
    }
}
