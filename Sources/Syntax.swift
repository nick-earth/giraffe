import Foundation

/// A small, forgiving tokenizer for colouring diff lines. It knows just enough of each language to find keywords,
/// strings, comments, numbers and type names, never looks further back than the line before, and runs in time
/// proportional to the line, so a hostile or minified file can only make it skip, never stall.
enum Syntax {
    enum Kind: UInt8 { case keyword, string, comment, number, type }

    /// A coloured stretch of a line, in UTF-16 units so it maps straight onto NSAttributedString ranges.
    struct Span: Equatable { var start: Int; var length: Int; var kind: Kind }

    /// What carries over to the next line: an open block comment, multi-line string or fenced code block.
    struct State: Equatable {
        var close: [UInt16] = []
        var kind: Kind = .comment
        var escapes = false
        var isOpen: Bool { !close.isEmpty }
    }

    /// Lines longer than this are left plain (minified code); so is a whole diff with more text than `maxText`.
    static let maxLine = 1000, maxText = 600_000

    struct Language {
        enum Mode { case code, css, json, yaml, shell, markdown }
        var mode: Mode = .code
        var keywords: Set<String> = []
        var constants: Set<String> = []
        var types: Set<String> = []
        var lineComments: [[UInt16]] = []
        var block: (open: [UInt16], close: [UInt16])?
        /// Quote characters, and whether a string in them may run on to the next line.
        var quotes: [UInt16: Bool] = [:]
        /// """ and ''' strings (Swift, Python).
        var triple = false
        var capsAreTypes = true
        /// `<Name` reads as a type: JSX tags and generics.
        var tags = false
        /// @attributes and @decorators.
        var attributes = false
        /// Rust: 'a' is a character but 'a on its own is a lifetime.
        var charLiterals = false
        /// Shell and YAML: # only starts a comment at the start of a word, and a quote only opens a string there.
        var wordBound = false
        var dashInWords = false
    }

    // MARK: Languages

    private static func u(_ s: String) -> [UInt16] { Array(s.utf16) }
    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static let dashes = u("---"), dots = u("...")
    private static let q: UInt16 = 0x22, sq: UInt16 = 0x27, bq: UInt16 = 0x60

    static let typescript = Language(
        keywords: words("break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new return super switch this throw try typeof var void while with yield async await of static get set as from type interface enum implements private protected public readonly abstract declare namespace module keyof infer satisfies is override"),
        constants: words("true false null undefined NaN Infinity"),
        types: words("string number boolean any unknown never object bigint symbol"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false, bq: true], tags: true, attributes: true)

    static let swift = Language(
        keywords: words("associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as is try await async throws self Self super some any nonisolated isolated mutating nonmutating override final lazy weak unowned convenience required dynamic optional indirect get set willSet didSet actor consume borrowing consuming macro package"),
        constants: words("true false nil"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false], triple: true, attributes: true)

    static let go = Language(
        keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var"),
        constants: words("true false nil iota"),
        types: words("bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any comparable"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false, bq: true], capsAreTypes: false)

    static let rust = Language(
        keywords: words("as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while macro_rules union"),
        constants: words("true false"),
        types: words("i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: true], charLiterals: true)

    static let python = Language(
        keywords: words("and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case self cls"),
        constants: words("True False None"),
        types: words("int float str bool list dict set tuple bytes object type"),
        lineComments: [u("#")], quotes: [q: false, sq: false], triple: true, attributes: true)

    static let css = Language(
        mode: .css, keywords: words("important"), lineComments: [], block: (u("/*"), u("*/")),
        quotes: [q: false, sq: false], capsAreTypes: false, dashInWords: true)

    static let scss: Language = { var l = css; l.lineComments = [u("//")]; return l }()

    static let json = Language(
        mode: .json, constants: words("true false null"), lineComments: [u("//")], block: (u("/*"), u("*/")),
        quotes: [q: false], capsAreTypes: false)

    static let yaml = Language(
        mode: .yaml, constants: words("true false null yes no on off True False TRUE FALSE Null NULL Yes No ~"),
        lineComments: [u("#")], quotes: [q: false, sq: false], capsAreTypes: false, wordBound: true, dashInWords: true)

    static let shell = Language(
        mode: .shell,
        keywords: words("if then else elif fi case esac for while until do done in function select return exit local export readonly declare typeset set unset shift source alias trap time break continue"),
        constants: words("true false"),
        lineComments: [u("#")], quotes: [q: false, sq: false], capsAreTypes: false, wordBound: true, dashInWords: true)

    static let markdown = Language(mode: .markdown)

    static func language(for path: String) -> Language? {
        let name = (path as NSString).lastPathComponent.lowercased()
        switch name {
        case ".bashrc", ".zshrc", ".profile", ".bash_profile", ".zprofile", ".envrc": return shell
        case ".babelrc", ".eslintrc", ".prettierrc": return json
        default: break
        }
        switch (name as NSString).pathExtension {
        case "ts", "tsx", "js", "jsx", "mjs", "cjs", "mts", "cts": return typescript
        case "swift": return swift
        case "go": return go
        case "rs": return rust
        case "py", "pyi", "pyw": return python
        case "css": return css
        case "scss", "less": return scss
        case "json", "jsonc", "json5", "webmanifest": return json
        case "yml", "yaml": return yaml
        case "sh", "bash", "zsh", "command": return shell
        case "md", "markdown", "mdx": return markdown
        default: return nil
        }
    }

    /// A hunk can start in the middle of a block comment. Look ahead a little: if a close comes before any open,
    /// start the hunk inside the comment.
    static func start(_ lines: [String], _ lang: Language) -> State {
        guard let block = lang.block else { return State() }
        let open = String(decoding: block.open, as: UTF16.self), close = String(decoding: block.close, as: UTF16.self)
        for line in lines.prefix(200) where line.utf16.count <= maxLine {
            let o = line.range(of: open), c = line.range(of: close)
            if let c, o.map({ c.lowerBound < $0.lowerBound }) ?? true { return State(close: block.close, kind: .comment) }
            if o != nil { break }
        }
        return State()
    }

    // MARK: Scanning

    private static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
    private static func isUpper(_ c: UInt16) -> Bool { c >= 0x41 && c <= 0x5A }
    private static func isLetter(_ c: UInt16) -> Bool { (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A }
    private static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 }

    /// Colours one line. `state` comes in from the line before and goes out to the next.
    static func spans(_ line: [UInt16], _ lang: Language, _ state: inout State) -> [Span] {
        lang.mode == .markdown ? markdown(line, &state) : code(line, lang, &state)
    }

    private static func code(_ u: [UInt16], _ lang: Language, _ state: inout State) -> [Span] {
        let n = u.count
        var out: [Span] = [], i = 0
        func at(_ s: [UInt16], _ j: Int) -> Bool {
            guard j + s.count <= n else { return false }
            for k in 0..<s.count where u[j + k] != s[k] { return false }
            return true
        }
        func ident(_ c: UInt16) -> Bool { isLetter(c) || isDigit(c) || c == 0x5F || c == 0x24 || c >= 0x80 || (lang.dashInWords && c == 0x2D) }
        func identStart(_ j: Int) -> Bool {
            let c = u[j]
            if isLetter(c) || c == 0x5F || c >= 0x80 { return true }
            if c == 0x24 { return lang.mode == .code }   // $ in JavaScript names
            if c == 0x2D && lang.mode == .css { return j + 1 < n && (isLetter(u[j + 1]) || u[j + 1] == 0x2D) }
            return false
        }
        func boundary(_ j: Int) -> Bool { j == 0 || !ident(u[j - 1]) && u[j - 1] != 0x5C }
        func add(_ start: Int, _ end: Int, _ kind: Kind) { if end > start { out.append(Span(start: start, length: end - start, kind: kind)) } }
        /// Index just past `close`, or nil if the line ends first.
        func find(_ close: [UInt16], from: Int, escapes: Bool) -> Int? {
            var j = from
            while j < n {
                if escapes && u[j] == 0x5C { j += 2; continue }
                if at(close, j) { return j + close.count }
                j += 1
            }
            return nil
        }
        /// Opens something that may run past the end of the line.
        func open(_ start: Int, _ body: Int, _ close: [UInt16], _ kind: Kind, escapes: Bool, multiline: Bool) -> Bool {
            if let end = find(close, from: body, escapes: escapes) {
                var k = kind
                if kind == .string && (lang.mode == .json || lang.mode == .yaml) {   // "key": value
                    var j = end
                    while j < n && isSpace(u[j]) { j += 1 }
                    if j < n && u[j] == 0x3A { k = .type }
                }
                add(start, end, k); i = end; return false
            }
            add(start, n, kind)
            if multiline { state = State(close: close, kind: kind, escapes: escapes) }
            return true
        }

        if state.isOpen {
            guard let end = find(state.close, from: 0, escapes: state.escapes) else { add(0, n, state.kind); return out }
            add(0, end, state.kind); i = end; state = State()
        }

        // YAML: `key:` and `- key:` at the start of a line, and document markers.
        if lang.mode == .yaml && i == 0 {
            var j = 0
            while j < n && isSpace(u[j]) { j += 1 }
            if at(dashes, j) || at(dots, j) { add(j, j + 3, .keyword); i = j + 3 }
            else {
                if j + 1 < n && u[j] == 0x2D && isSpace(u[j + 1]) { add(j, j + 1, .keyword); j += 2; while j < n && isSpace(u[j]) { j += 1 } }
                if j < n && u[j] != 0x23 && u[j] != q && u[j] != sq {
                    var k = j
                    while k < n && u[k] != 0x3A && u[k] != 0x23 { k += 1 }
                    if k < n && u[k] == 0x3A && (k + 1 == n || isSpace(u[k + 1])) { add(j, k, .type); i = k + 1 }
                    else { i = max(i, j) }
                }
            }
        }
        // CSS: a property name is a word followed by ":" at the start of a declaration.
        var cssDeclStart = lang.mode == .css && !u.contains(0x7B)

        while i < n {
            let c = u[i]
            if lang.mode == .css && (c == 0x7B || c == 0x3B) { cssDeclStart = true; i += 1; continue }
            if isSpace(c) { i += 1; continue }
            // comments
            if let block = lang.block, at(block.open, i) {
                if open(i, i + block.open.count, block.close, .comment, escapes: false, multiline: true) { return out }
                continue
            }
            if lang.lineComments.contains(where: { at($0, i) }) && (!lang.wordBound || i == 0 || isSpace(u[i - 1]) || u[i - 1] == 0x3B) {
                add(i, n, .comment); return out
            }
            // strings
            if lang.triple && (c == q || c == sq) && i + 2 < n && u[i + 1] == c && u[i + 2] == c {
                if open(i, i + 3, [c, c, c], .string, escapes: true, multiline: true) { return out }
                continue
            }
            if lang.charLiterals && c == sq {
                // 'x' or '\n' is a character; 'a without a closing quote is a lifetime
                if i + 2 < n && u[i + 1] != 0x5C && u[i + 2] == sq { add(i, i + 3, .string); i += 3; continue }
                if i + 3 < n && u[i + 1] == 0x5C, let end = u[(i + 2)..<min(n, i + 12)].firstIndex(of: sq).map({ $0 + 1 }) { add(i, end, .string); i = end; continue }   // '\u{1F992}'
                i += 1; continue
            }
            if let multiline = lang.quotes[c], !lang.wordBound || boundary(i) || u[i - 1] == 0x3D || u[i - 1] == 0x24 {
                if open(i, i + 1, [c], .string, escapes: c != sq || lang.mode != .shell, multiline: multiline) { return out }
                continue
            }
            // numbers, including hex colours in CSS
            if isDigit(c) || (c == 0x2E && i + 1 < n && isDigit(u[i + 1])), boundary(i) || (u[i - 1] == 0x2D && boundary(i - 1)) {
                var j = i + 1
                func more(_ j: Int) -> Bool {
                    let d = u[j]
                    if d == 0x2D && lang.dashInWords { return false }
                    if ident(d) { return d != 0x24 }
                    if d == 0x2E { return j + 1 < n && isDigit(u[j + 1]) }   // 1.5
                    return (d == 0x2B || d == 0x2D) && (u[j - 1] | 0x20) == 0x65 && lang.mode == .code   // 1e-3
                }
                while j < n && more(j) { j += 1 }
                if lang.mode == .css && j < n && u[j] == 0x25 { j += 1 }
                add(i, j, .number); i = j; continue
            }
            if lang.mode == .css && c == 0x23 {
                var j = i + 1
                while j < n && (isDigit(u[j]) || ((u[j] | 0x20) >= 0x61 && (u[j] | 0x20) <= 0x66)) { j += 1 }
                if [4, 5, 7, 9].contains(j - i) && (j == n || !ident(u[j])) { add(i, j, .number); i = j; continue }
            }
            // shell variables
            if lang.mode == .shell && c == 0x24 && i + 1 < n {
                var j = i + 1
                if u[j] == 0x7B { while j < n && u[j] != 0x7D { j += 1 }; j = min(n, j + 1) }
                else if isDigit(u[j]) || [0x40, 0x23, 0x3F, 0x2A, 0x21, 0x24, 0x2D].contains(u[j]) { j += 1 }
                else { while j < n && (isLetter(u[j]) || isDigit(u[j]) || u[j] == 0x5F) { j += 1 } }
                if j > i + 1 { add(i, j, .type); i = j; continue }
            }
            // @attributes, @decorators and CSS at-rules
            if c == 0x40 && (lang.attributes || lang.mode == .css) && i + 1 < n && identStart(i + 1) && boundary(i) {
                var j = i + 1
                while j < n && ident(u[j]) { j += 1 }
                add(i, j, .keyword); i = j; continue
            }
            if lang.mode == .css && c == 0x21 {   // !important
                var j = i + 1
                while j < n && isLetter(u[j]) { j += 1 }
                if j > i + 1 { add(i, j, .keyword); i = j; continue }
            }
            // words
            if identStart(i) && boundary(i) {
                var j = i + 1
                while j < n && ident(u[j]) { j += 1 }
                let word = String(decoding: u[i..<j], as: UTF16.self)
                var prev = i - 1
                while prev >= 0 && isSpace(u[prev]) { prev -= 1 }
                let afterDot = prev >= 0 && u[prev] == 0x2E && !(prev > 0 && u[prev - 1] == 0x2E)
                if lang.mode == .css {
                    var k = j
                    while k < n && isSpace(u[k]) { k += 1 }
                    if cssDeclStart && k < n && u[k] == 0x3A { add(i, j, .type) }
                    cssDeclStart = false
                } else if lang.constants.contains(word) && !afterDot {
                    add(i, j, .number)
                } else if lang.keywords.contains(word) && !afterDot {
                    add(i, j, .keyword)
                } else if lang.types.contains(word) || (lang.capsAreTypes && isUpper(u[i]) && (j - i == 1 || word.contains { $0.isLowercase }))   // Name, T, not MAX
                            || (lang.tags && i > 0 && (u[i - 1] == 0x3C || (u[i - 1] == 0x2F && i > 1 && u[i - 2] == 0x3C))) {
                    add(i, j, .type)
                }
                i = j; continue
            }
            if lang.mode == .css { cssDeclStart = false }
            i += 1
        }
        return out
    }

    /// Markdown: headings, quotes, list markers, `code`, links and fenced code blocks.
    private static func markdown(_ u: [UInt16], _ state: inout State) -> [Span] {
        let n = u.count
        var j = 0
        while j < n && isSpace(u[j]) { j += 1 }
        let fence = j + 2 < n && (u[j] == bq || u[j] == 0x7E) && u[j + 1] == u[j] && u[j + 2] == u[j]
        if state.isOpen {
            if fence && u[j] == state.close[0] { state = State(); return [Span(start: 0, length: n, kind: .comment)] }
            return n > 0 ? [Span(start: 0, length: n, kind: .string)] : []
        }
        if fence { state = State(close: [u[j]], kind: .string); return [Span(start: 0, length: n, kind: .comment)] }
        guard j < n else { return [] }
        if u[j] == 0x23 { return [Span(start: j, length: n - j, kind: .keyword)] }          // # heading
        if u[j] == 0x3E { return [Span(start: j, length: n - j, kind: .comment)] }          // > quote
        var out: [Span] = []
        if j + 1 < n && (u[j] == 0x2D || u[j] == 0x2A || u[j] == 0x2B) && isSpace(u[j + 1]) {
            if j + 2 < n && (u[j + 2] == u[j]) { return [Span(start: j, length: n - j, kind: .keyword)] }   // --- rule
            out.append(Span(start: j, length: 1, kind: .keyword)); j += 2
        } else if j + 2 < n && u[j] == 0x2D && u[j + 1] == 0x2D && u[j + 2] == 0x2D {
            return [Span(start: j, length: n - j, kind: .keyword)]
        } else {
            var k = j
            while k < n && isDigit(u[k]) { k += 1 }
            if k > j && k + 1 < n && (u[k] == 0x2E || u[k] == 0x29) && isSpace(u[k + 1]) { out.append(Span(start: j, length: k + 1 - j, kind: .keyword)); j = k + 2 }
        }
        // Every search either moves past what it scanned or rules that mark out for the rest of the line, so this stays linear.
        var i = j, ticks = true, links = true
        while i < n {
            if u[i] == bq && ticks {
                if let end = u[(i + 1)...].firstIndex(of: bq) { out.append(Span(start: i, length: end + 1 - i, kind: .string)); i = end + 1; continue }
                ticks = false
            }
            if u[i] == 0x5B && links {
                guard let close = u[(i + 1)...].firstIndex(of: 0x5D) else { links = false; i += 1; continue }
                if close + 1 < n, u[close + 1] == 0x28, let paren = u[(close + 2)...].firstIndex(of: 0x29) {
                    out.append(Span(start: i, length: close + 1 - i, kind: .type))
                    out.append(Span(start: close + 1, length: paren - close, kind: .comment))
                    i = paren + 1; continue
                }
                i = close + 1; continue
            }
            i += 1
        }
        return out
    }
}
