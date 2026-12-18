import AppKit
import UniformTypeIdentifiers

/// Markdown in both directions:
///  • while typing: `[] ` → ☐, `- ` → •, `# ` → heading, `**bold**`, `*italic*`, `~~strike~~`, `` `code` ``
///  • export: a note → Markdown text (and PDF).
enum Markdown {
    enum Block { case box(Bool), bullet, heading(CGFloat) }

    /// Line-start markers, converted when you type the space after them.
    static let blocks: [(String, Block)] = [
        ("[] ", .box(false)), ("[ ] ", .box(false)), ("- [ ] ", .box(false)), ("* [ ] ", .box(false)),
        ("[x] ", .box(true)), ("[X] ", .box(true)), ("- [x] ", .box(true)), ("- [X] ", .box(true)), ("* [x] ", .box(true)),
        ("- ", .bullet), ("* ", .bullet), ("+ ", .bullet),
        ("# ", .heading(2)), ("## ", .heading(1.5)), ("### ", .heading(1.25)),
    ]

    /// Inline markers, converted when you type the closing marker. Longer markers first.
    static let inline: [(NSRegularExpression, NSAttributedString.Key)] = ([
        (#"(?<![\w*\\])\*\*(?=[^\s*])(.+?)(?<=[^\s*\\])\*\*"#, .jBold),
        (#"(?<![\w_\\])__(?=[^\s_])(.+?)(?<=[^\s_])__(?![\w_])"#, .jBold),
        (#"(?<![\w~\\])~~(?=[^\s~])(.+?)(?<=[^\s~])~~"#, .jStrike),
        (#"(?<![\w*\\])\*(?=[^\s*])([^*\n]+?)(?<=[^\s*\\])\*(?!\*)"#, .jItalic),
        (#"(?<![\w_\\])_(?=[^\s_])([^_\n]+?)(?<=[^\s_])_(?![\w_])"#, .jItalic),
        (#"(?<![`\\])`([^`\n]+)`(?!`)"#, .jCode),
    ] as [(String, NSAttributedString.Key)]).map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    // MARK: While typing

    /// Called after a single character was typed.
    static func typed(_ ch: String, in c: NoteController) {
        let tv = c.textView
        let ns = tv.string as NSString
        let cur = tv.selectedRange().location
        guard cur <= ns.length else { return }
        let p = ns.paragraphRange(for: NSRange(location: cur, length: 0))
        let before = ns.substring(with: NSRange(location: p.location, length: cur - p.location))

        if ch == " ", let hit = blocks.first(where: { $0.0 == before }) {
            // don't stack: "- " inside an existing list item stays literal
            if c.listPrefix(ns, p.location) == nil {
                let caret = applyBlock(hit.1, c, at: p.location, markerLen: (hit.0 as NSString).length)
                tv.setSelectedRange(NSRange(location: caret, length: 0))
            }
            return
        }
        guard "*_~`".contains(ch) else { return }
        let len = (before as NSString).length
        for (re, key) in inline {
            guard let m = re.matches(in: before, range: NSRange(location: 0, length: len)).last,
                  NSMaxRange(m.range) == len else { continue }
            let end = applyInline(m, key: key, offset: p.location, in: c)
            tv.setSelectedRange(NSRange(location: end, length: 0))
            var ta = tv.typingAttributes
            ta[key] = nil                       // keep typing in normal text after the closing marker
            tv.typingAttributes = c.typingVisual(ta)
            return
        }
    }

    /// Returns where the caret should go.
    @discardableResult
    static func applyBlock(_ b: Block, _ c: NoteController, at loc: Int, markerLen: Int) -> Int {
        let r = NSRange(location: loc, length: markerLen)
        switch b {
        case .box(let done):
            c.replace(r, "\(done ? Check.done : Check.open) ")
            return loc + 2
        case .bullet:
            c.replace(r, "• ")
            return loc + 2
        case .heading(let scale):
            c.replace(r, "")
            let ns = c.ts.string as NSString
            let p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            var content = p
            if content.length > 0, ns.character(at: NSMaxRange(content) - 1) == 0x0A { content.length -= 1 }
            if content.length > 0, c.textView.shouldChangeText(in: content, replacementString: nil) {
                c.ts.addAttributes([.jBold: true, .jScale: scale], range: content)
                c.textView.didChangeText()
            }
            var ta = c.textView.typingAttributes
            ta[.jBold] = true; ta[.jScale] = scale
            c.textView.typingAttributes = c.typingVisual(ta)
            return loc
        }
    }

    /// Replace `**text**` with bold "text" etc. Returns the end of the converted text.
    static func applyInline(_ m: NSTextCheckingResult, key: NSAttributedString.Key, offset: Int, in c: NoteController) -> Int {
        let full = NSRange(location: offset + m.range.location, length: m.range.length)
        let inner = NSRange(location: offset + m.range(at: 1).location, length: m.range(at: 1).length)
        let s = NSMutableAttributedString(attributedString: c.ts.attributedSubstring(from: inner))
        s.addAttribute(key, value: true, range: NSRange(location: 0, length: s.length))
        c.replace(full, s)
        return full.location + s.length
    }

    /// Convert markdown anywhere in the note (used for quick capture and pasted-in text).
    static func convertAll(_ c: NoteController) {
        let wasConverting = c.converting
        c.converting = true
        defer { c.converting = wasConverting }
        var loc = 0
        while loc < c.ts.length {
            var ns = c.ts.string as NSString
            var p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            let text = ns.substring(with: p)
            if c.listPrefix(ns, p.location) == nil,
               let hit = blocks.filter({ text.hasPrefix($0.0) }).max(by: { $0.0.count < $1.0.count }) {
                applyBlock(hit.1, c, at: p.location, markerLen: (hit.0 as NSString).length)
            }
            var again = true
            var guardCount = 0
            while again, guardCount < 200 {
                again = false; guardCount += 1
                ns = c.ts.string as NSString
                p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
                let t = ns.substring(with: p)
                for (re, key) in inline {
                    if let m = re.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) {
                        _ = applyInline(m, key: key, offset: p.location, in: c)
                        again = true
                        break
                    }
                }
            }
            ns = c.ts.string as NSString
            let end = NSMaxRange(ns.paragraphRange(for: NSRange(location: loc, length: 0)))
            if end <= loc { break }
            loc = end
        }
    }

    // MARK: Export

    /// The note as Markdown. `image` turns an image file name into a link target.
    static func export(_ s: NSAttributedString, image: (String) -> String) -> String {
        let ns = s.string as NSString
        var lines: [(text: String, plain: Bool)] = []
        var loc = 0
        while loc < ns.length {
            let p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            var content = p
            if content.length > 0, ns.character(at: NSMaxRange(content) - 1) == 0x0A { content.length -= 1 }
            var prefix = ""
            var start = content.location
            if content.length > 0 {
                let c0 = ns.character(at: start)
                let space = content.length > 1 && ns.character(at: start + 1) == 0x20
                if c0 == Check.openU { prefix = "- [ ] "; start += space ? 2 : 1 }
                else if c0 == Check.doneU { prefix = "- [x] "; start += space ? 2 : 1 }
                else if c0 == Check.bulletU, space { prefix = "- "; start += 2 }
            }
            let body = NSRange(location: start, length: NSMaxRange(content) - start)
            let level = headingLevel(s, body)
            if level > 0 { prefix = String(repeating: "#", count: level) + " " }
            let text = inlineMarkdown(s, body, heading: level > 0, image: image)
            lines.append((prefix + text, prefix.isEmpty && !text.isEmpty))
            loc = NSMaxRange(p)
        }
        if ns.length > 0, ns.character(at: ns.length - 1) == 0x0A { lines.append(("", false)) }
        // Consecutive plain lines need a hard break ("  ") or Markdown joins them into one paragraph.
        var out: [String] = []
        for (i, l) in lines.enumerated() {
            let nextPlain = i + 1 < lines.count && lines[i + 1].plain
            out.append(l.plain && nextPlain ? l.text + "  " : l.text)
        }
        return out.joined(separator: "\n")
    }

    private static func headingLevel(_ s: NSAttributedString, _ r: NSRange) -> Int {
        guard r.length > 0 else { return 0 }
        var minScale: CGFloat = 99, all = true
        let ns = s.string as NSString
        s.enumerateAttributes(in: r, options: []) { a, rr, stop in
            if ns.substring(with: rr).trimmingCharacters(in: .whitespaces).isEmpty { return }
            let scale = (a[.jScale] as? CGFloat) ?? 1
            if (a[.jBold] as? Bool) != true || scale < 1.25 { all = false; stop.pointee = true; return }
            minScale = min(minScale, scale)
        }
        guard all, minScale < 99 else { return 0 }
        return minScale >= 2 ? 1 : minScale >= 1.5 ? 2 : 3
    }

    private static func escape(_ t: String) -> String {
        var out = ""
        for ch in t {
            if ch == "\\" || ch == "*" || ch == "`" { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    /// Bold/italic/strike/code as markers, opening and closing only where the style changes,
    /// with spaces kept outside the markers (so `**bold** text`, never `**bold **text`).
    private static func inlineMarkdown(_ s: NSAttributedString, _ r: NSRange, heading: Bool, image: (String) -> String) -> String {
        var out = ""
        var open: [String] = []
        let ns = s.string as NSString

        func closeFrom(_ k: Int) {
            guard k < open.count else { return }
            let trimmed = out.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
            let spaces = String(out.dropFirst(trimmed.count))
            out = trimmed + open[k...].reversed().joined() + spaces
            open.removeSubrange(k...)
        }

        s.enumerateAttributes(in: r, options: []) { a, rr, _ in
            let text = ns.substring(with: rr)
            if let img = a[.jImage] as? String {
                closeFrom(0)
                for _ in 0..<rr.length { out += "![](\(image(img)))" }
                return
            }
            var want: [String] = []
            if (a[.jStrike] as? Bool) == true { want.append("~~") }
            if !heading, (a[.jBold] as? Bool) == true { want.append("**") }
            if (a[.jItalic] as? Bool) == true { want.append("*") }
            let code = (a[.jCode] as? Bool) == true
            if code { want.append("`") }
            if text.trimmingCharacters(in: .whitespaces).isEmpty, !code { out += text; return }

            var k = 0
            while k < open.count, k < want.count, open[k] == want[k] { k += 1 }
            closeFrom(k)
            let lead = String(text.prefix { $0 == " " || $0 == "\t" })
            out += lead
            out += want[k...].joined()
            open = want
            let core = String(text.dropFirst(lead.count))
            out += code ? core : escape(core)
        }
        closeFrom(0)
        return out
    }
}

// MARK: - Export actions

extension NoteController {
    private var fileBaseName: String {
        let t = note.title.replacingOccurrences(of: "…", with: "")
        let cleaned = t.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Note" : String(cleaned.prefix(60))
    }

    @objc func copyMarkdown(_ sender: Any?) {
        let md = Markdown.export(ts) { Store.shared.imageURL($0).absoluteString }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
    }

    @objc func exportMarkdown(_ sender: Any?) {
        let p = NSSavePanel()
        p.nameFieldStringValue = fileBaseName + ".md"
        p.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        NSApp.activate(ignoringOtherApps: true)
        p.beginSheetModal(for: window) { [weak self] r in
            guard let self, r == .OK, let url = p.url else { return }
            self.writeMarkdown(to: url)
        }
    }

    /// Writes the .md file; any pictures go in a "<name> images" folder next to it, linked relatively.
    func writeMarkdown(to url: URL) {
        let base = url.deletingPathExtension().lastPathComponent
        let assets = url.deletingLastPathComponent().appendingPathComponent(base + " images", isDirectory: true)
        let md = Markdown.export(ts) { name in
            try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
            let dest = assets.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.copyItem(at: Store.shared.imageURL(name), to: dest)
            }
            let rel = (base + " images/" + name)
            return rel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rel
        }
        try? md.write(to: url, atomically: true, encoding: .utf8)
    }

    @objc func exportPDF(_ sender: Any?) {
        let p = NSSavePanel()
        p.nameFieldStringValue = fileBaseName + ".pdf"
        p.allowedContentTypes = [.pdf]
        NSApp.activate(ignoringOtherApps: true)
        p.beginSheetModal(for: window) { [weak self] r in
            guard let self, r == .OK, let url = p.url else { return }
            self.writePDF(to: url)
        }
    }

    /// Paginated PDF in the note's colours and fonts (links stay clickable).
    func writePDF(to url: URL) {
        let info = NSPrintInfo(dictionary: [.jobSavingURL: url])
        info.jobDisposition = .save
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let page = info.paperSize

        let tv = NSTextView(usingTextLayoutManager: false)
        tv.frame = NSRect(x: 0, y: 0, width: page.width, height: page.height)
        tv.textContainerInset = NSSize(width: 54, height: 54)
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = true
        tv.textStorage?.setAttributedString(ts)
        tv.backgroundColor = NSColor(hex: note.bg)
        tv.drawsBackground = true
        if let lm = tv.layoutManager, let tc = tv.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc).height + 108
            let pages = max(1, (used / page.height).rounded(.up))
            tv.frame.size.height = pages * page.height
        }
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.run()
    }
}
