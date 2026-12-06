import Foundation

/// A small, forgiving tokenizer for colouring diff lines. It knows just enough of each language to find keywords,
/// strings, comments, numbers and type names, never looks further back than the line before, and runs in time
/// proportional to the line, so a hostile or minified file can only make it skip, never stall.
enum Syntax {
    enum Kind: UInt8 { case keyword, string, comment, number, type }

    /// A coloured stretch of a line, in UTF-16 units so it maps straight onto NSAttributedString ranges.
    struct Span: Equatable { var start: Int; var length: Int; var kind: Kind }

    /// What carries over to the next line: an open block comment, multi-line string or fenced code block. In HTML and
    /// XML also a tag whose attributes run on, and the inside of a <script> or <style>, which carries the embedded
    /// language's own state in `nested`.
    struct State: Equatable {
        var close: [UInt16] = []
        var kind: Kind = .comment
        var escapes = false
        var tag = false
        var embed = Embed.none, pending = Embed.none
        var nested: [State] = []
        var isOpen: Bool { !close.isEmpty }
    }
    enum Embed: UInt8 { case none, script, style }

    /// Lines longer than this are left plain (minified code); so is a whole diff with more text than `maxText`.
    static let maxLine = 1000, maxText = 600_000

    struct Language {
        enum Mode { case code, css, json, yaml, shell, markdown, markup, ini }
        var name = ""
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
        /// SQL and Fortran: `select` and `SELECT` are the same word.
        var caseInsensitive = false
        /// C, C++, Objective-C and C#: `#include` and friends at the start of a line.
        var directives = false
        /// Makefiles and assembly: `name:` at the very start of a line. Make targets may hold spaces (`a b:`).
        var labels = false
        /// Makefiles: `$(NAME)` and `NAME = value`.
        var makeVars = false
    }

    // MARK: Languages

    private static func u(_ s: String) -> [UInt16] { Array(s.utf16) }
    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static let dashes = u("---"), dots = u("..."), exportWord = u("export ")
    private static let scriptClose = u("</script"), styleClose = u("</style"), cdata = u("<![CDATA["), cdataClose = u("]]>")
    private static let q: UInt16 = 0x22, sq: UInt16 = 0x27, bq: UInt16 = 0x60

    static let typescript = Language(
        name: "TypeScript",
        keywords: words("break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new return super switch this throw try typeof var void while with yield async await of static get set as from type interface enum implements private protected public readonly abstract declare namespace module keyof infer satisfies is override"),
        constants: words("true false null undefined NaN Infinity"),
        types: words("string number boolean any unknown never object bigint symbol"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false, bq: true], tags: true, attributes: true)

    static let swift = Language(
        name: "Swift",
        keywords: words("associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as is try await async throws self Self super some any nonisolated isolated mutating nonmutating override final lazy weak unowned convenience required dynamic optional indirect get set willSet didSet actor consume borrowing consuming macro package"),
        constants: words("true false nil"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false], triple: true, attributes: true)

    static let go = Language(
        name: "Go",
        keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var"),
        constants: words("true false nil iota"),
        types: words("bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any comparable"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false, bq: true], capsAreTypes: false)

    static let rust = Language(
        name: "Rust",
        keywords: words("as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while macro_rules union"),
        constants: words("true false"),
        types: words("i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: true], charLiterals: true)

    static let python = Language(
        name: "Python",
        keywords: words("and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case self cls"),
        constants: words("True False None"),
        types: words("int float str bool list dict set tuple bytes object type"),
        lineComments: [u("#")], quotes: [q: false, sq: false], triple: true, attributes: true)

    /// C, C++ and Objective-C share one list: a `.h` file can be any of them, and a C++ word in a C file is harmless.
    static let c = Language(
        name: "C",
        keywords: words("auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while _Alignas _Alignof _Atomic _Generic _Noreturn _Static_assert _Thread_local alignas alignof asm catch class co_await co_return co_yield concept consteval constexpr constinit const_cast decltype delete dynamic_cast explicit export final friend mutable namespace new noexcept operator override private protected public reinterpret_cast requires static_assert static_cast template this thread_local throw try typeid typename using virtual self super nonatomic atomic strong weak copy assign readonly readwrite nullable nonnull"),
        constants: words("true false NULL nullptr nil Nil YES NO"),
        types: words("void char short int long float double signed unsigned bool _Bool wchar_t char8_t char16_t char32_t size_t ssize_t ptrdiff_t intptr_t uintptr_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t id instancetype BOOL SEL IMP"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false], attributes: true, directives: true)

    static let java = Language(
        name: "Java",
        keywords: words("abstract assert break case catch class const continue default do else enum extends final finally for goto if implements import instanceof interface native new package permits private protected public record return sealed static strictfp super switch synchronized this throw throws transient try var volatile while yield"),
        constants: words("true false null"),
        types: words("boolean byte char double float int long short void"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false], triple: true, attributes: true)

    static let kotlin = Language(
        name: "Kotlin",
        keywords: words("as break class continue do else for fun if in interface is object package return super this throw try typealias typeof val var when while by catch constructor delegate dynamic field file finally get import init param property receiver set setparam where actual abstract annotation companion const crossinline data enum expect external final infix inline inner internal lateinit noinline open operator out override private protected public reified sealed suspend tailrec vararg value"),
        constants: words("true false null"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false], triple: true, attributes: true)

    static let csharp = Language(
        name: "C#",
        keywords: words("abstract as base break case catch checked class const continue default delegate do else enum event explicit extern finally fixed for foreach goto if implicit in interface internal is lock namespace new operator out override params private protected public readonly ref return sealed sizeof stackalloc static struct switch this throw try typeof unchecked unsafe using virtual volatile while add alias async await dynamic get global init let nameof partial record remove required set value var when where with yield"),
        constants: words("true false null"),
        types: words("bool byte char decimal double float int long object sbyte short string uint ulong ushort void nint nuint"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false], triple: true, directives: true)

    static let php = Language(
        name: "PHP",
        keywords: words("abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile enum extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public readonly require require_once return static switch throw trait try unset use var while xor yield $this"),
        constants: words("true false null TRUE FALSE NULL"),
        types: words("int float string bool object mixed void never iterable self parent"),
        lineComments: [u("//"), u("#")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false])

    static let ruby = Language(
        name: "Ruby",
        keywords: words("BEGIN END alias and begin break case class def defined do else elsif end ensure for if in module next not or redo rescue retry return self super then undef unless until when while yield require require_relative include extend attr_accessor attr_reader attr_writer private protected public raise lambda proc"),
        constants: words("true false nil"),
        lineComments: [u("#")], block: (u("=begin"), u("=end")), quotes: [q: false, sq: false, bq: false])

    static let sql = Language(
        name: "SQL",
        keywords: words("select from where and or not insert into values update set delete create table drop alter add column index primary key foreign references join inner left right outer full cross on as group by order having limit offset union all distinct case when then else end is in exists between like ilike default unique check constraint view trigger function procedure begin commit rollback transaction returns return declare if with recursive grant revoke database schema replace cascade asc desc using natural over partition window returning conflict do nothing explain analyze"),
        constants: words("true false null"),
        types: words("int integer bigint smallint tinyint text varchar char boolean bool date time timestamp timestamptz interval numeric decimal real float double serial bigserial uuid json jsonb blob"),
        lineComments: [u("--")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false, bq: false], capsAreTypes: false, caseInsensitive: true)

    static let dart = Language(
        name: "Dart",
        keywords: words("abstract as assert async await base break case catch class const continue covariant default deferred do dynamic else enum export extends extension external factory final finally for get hide if implements import in interface is late library mixin new on operator part required rethrow return sealed set show static super switch sync this throw try typedef var void when while with yield"),
        constants: words("true false null"),
        types: words("int double num bool"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false], triple: true, attributes: true)

    static let scala = Language(
        name: "Scala",
        keywords: words("abstract case catch class def derives do else end enum export extends extension final finally for given if implicit import inline lazy match new object opaque open override package private protected return sealed super then this throw trait transparent try type using val var while with yield"),
        constants: words("true false null"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false], triple: true, attributes: true, charLiterals: true)

    static let groovy = Language(
        name: "Groovy",
        keywords: words("abstract as assert break case catch class const continue def default do else enum extends final finally for goto if implements import in instanceof interface native new package private protected public return static super switch synchronized this throw throws trait transient try var volatile while"),
        constants: words("true false null"),
        types: words("boolean byte char double float int long short void"),
        lineComments: [u("//")], block: (u("/*"), u("*/")), quotes: [q: false, sq: false], triple: true, attributes: true)

    static let lua = Language(
        name: "Lua",
        keywords: words("and break do else elseif end for function goto if in local not or repeat return then until while"),
        constants: words("true false nil"),
        lineComments: [u("--")], block: (u("--[["), u("]]")), quotes: [q: false, sq: false], capsAreTypes: false)

    static let zig = Language(
        name: "Zig",
        keywords: words("addrspace align allowzero and anyframe anytype asm async await break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while"),
        constants: words("true false null undefined"),
        types: words("i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f16 f32 f64 f80 f128 bool void type anyerror anyopaque noreturn comptime_int comptime_float c_int c_uint c_long c_char"),
        lineComments: [u("//")], quotes: [q: false, sq: false], attributes: true)

    static let elixir = Language(
        name: "Elixir",
        keywords: words("def defp defmodule defmacro defmacrop defstruct defprotocol defimpl defdelegate defguard defexception do end fn if else unless case cond with for when in and or not try catch rescue after raise receive import alias require use quote unquote"),
        constants: words("true false nil"),
        lineComments: [u("#")], quotes: [q: false, sq: false], triple: true, attributes: true)

    static let graphql = Language(
        name: "GraphQL",
        keywords: words("query mutation subscription fragment on type interface union enum scalar input extend schema directive implements repeatable"),
        constants: words("true false null"),
        types: words("ID"),
        lineComments: [u("#")], quotes: [q: false], triple: true, attributes: true)

    static let terraform = Language(
        name: "Terraform",
        keywords: words("resource data variable output locals module provider terraform for in if for_each count depends_on lifecycle dynamic content backend required_providers"),
        constants: words("true false null"),
        types: words("string number bool list map set object tuple any"),
        lineComments: [u("#"), u("//")], block: (u("/*"), u("*/")), quotes: [q: false], capsAreTypes: false)

    static let haskell = Language(
        name: "Haskell",
        keywords: words("case class data default deriving do else family forall foreign hiding if import in infix infixl infixr instance let mdo module newtype of qualified then type where"),
        types: words("IO"),
        lineComments: [u("--")], block: (u("{-"), u("-}")), quotes: [q: false], charLiterals: true)

    static let lisp = Language(
        name: "Lisp",
        keywords: words("def defn defn- defmacro defmulti defmethod defprotocol defrecord deftype defonce defun defvar defparameter define define-syntax lambda fn let let* letfn loop recur if if-not when when-not cond case do progn ns require import use quote setq setf and or not"),
        constants: words("nil true false t"),
        lineComments: [u(";")], block: (u("#|"), u("|#")), quotes: [q: false], capsAreTypes: false, dashInWords: true)

    static let ocaml = Language(
        name: "OCaml",
        keywords: words("and as assert begin class constraint do done downto else end exception external for fun function functor if in include inherit initializer lazy let match method module mutable new nonrec object of open or private rec sig struct then to try type val virtual when while with"),
        constants: words("true false"),
        types: words("int float string bool char unit list array option ref bytes exn"),
        block: (u("(*"), u("*)")), quotes: [q: true], charLiterals: true)

    static let perl = Language(
        name: "Perl",
        keywords: words("my our local sub package use no require if elsif else unless while until for foreach last next redo return do eval die warn print printf say defined undef wantarray and or not eq ne lt gt le ge cmp qw qq bless ref shift push pop scalar exists delete keys values each"),
        lineComments: [u("#")], quotes: [q: false, sq: false, bq: false], capsAreTypes: false, wordBound: true)

    static let r = Language(
        name: "R",
        keywords: words("if else repeat while function for in next break return library require"),
        constants: words("TRUE FALSE NULL NA NaN Inf T F NA_integer_ NA_real_ NA_character_"),
        lineComments: [u("#")], quotes: [q: false, sq: false, bq: false], capsAreTypes: false)

    static let julia = Language(
        name: "Julia",
        keywords: words("abstract baremodule begin break catch const continue do else elseif end export finally for function global if import in isa let local macro module mutable primitive quote return struct try type using where while"),
        constants: words("true false nothing missing Inf NaN"),
        lineComments: [u("#")], block: (u("#="), u("=#")), quotes: [q: false], triple: true, attributes: true, charLiterals: true)

    static let fortran = Language(
        name: "Fortran",
        keywords: words("program end subroutine function module use implicit none integer real double precision complex logical character parameter dimension allocatable intent in out inout call return if then else elseif endif do enddo while select case default contains type interface print write read stop allocate deallocate pure elemental recursive result save data common go to goto continue exit cycle where forall associate block procedure public private only"),
        lineComments: [u("!")], quotes: [q: false, sq: false], capsAreTypes: false, caseInsensitive: true)

    static let assembly = Language(
        name: "Assembly",
        lineComments: [u(";"), u("//")], quotes: [q: false, sq: false], capsAreTypes: false, labels: true)

    static let css = Language(
        name: "CSS", mode: .css, keywords: words("important"), lineComments: [], block: (u("/*"), u("*/")),
        quotes: [q: false, sq: false], capsAreTypes: false, dashInWords: true)

    static let scss: Language = { var l = css; l.name = "SCSS"; l.lineComments = [u("//")]; return l }()

    static let json = Language(
        name: "JSON", mode: .json, constants: words("true false null"), lineComments: [u("//")], block: (u("/*"), u("*/")),
        quotes: [q: false], capsAreTypes: false)

    static let yaml = Language(
        name: "YAML", mode: .yaml, constants: words("true false null yes no on off True False TRUE FALSE Null NULL Yes No ~"),
        lineComments: [u("#")], quotes: [q: false, sq: false], capsAreTypes: false, wordBound: true, dashInWords: true)

    /// TOML, INI, .env and .properties: `[section]` and `key = value`.
    static let ini = Language(
        name: "INI", mode: .ini, constants: words("true false"),
        lineComments: [u("#"), u(";")], quotes: [q: false, sq: false], triple: true, capsAreTypes: false, wordBound: true, dashInWords: true)

    static let shell = Language(
        name: "Shell", mode: .shell,
        keywords: words("if then else elif fi case esac for while until do done in function select return exit local export readonly declare typeset set unset shift source alias trap time break continue"),
        constants: words("true false"),
        lineComments: [u("#")], quotes: [q: false, sq: false], capsAreTypes: false, wordBound: true, dashInWords: true)

    /// A Dockerfile is shell with its own instructions, which are always written in capitals.
    static let dockerfile: Language = {
        var l = shell
        l.name = "Dockerfile"
        l.keywords.formUnion(words("FROM AS RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL MAINTAINER"))
        return l
    }()

    static let makefile: Language = {
        var l = shell
        l.name = "Makefile"
        l.keywords.formUnion(words("ifeq ifneq ifdef ifndef endif include -include sinclude define endef override vpath .PHONY .DEFAULT .SUFFIXES"))
        l.labels = true; l.makeVars = true
        return l
    }()

    static let markdown = Language(name: "Markdown", mode: .markdown)

    /// HTML, XML, Vue and Svelte. What's inside <script> and <style> is coloured as TypeScript and SCSS.
    static let markup = Language(name: "HTML", mode: .markup, block: (u("<!--"), u("-->")), capsAreTypes: false)

    /// Every language, for the tests.
    static let all = [typescript, swift, go, rust, python, c, java, kotlin, csharp, php, ruby, sql, dart, scala, groovy, lua, zig,
                      elixir, graphql, terraform, haskell, lisp, ocaml, perl, r, julia, fortran, assembly, css, scss, json, yaml,
                      ini, shell, dockerfile, makefile, markdown, markup]

    static func language(for path: String) -> Language? {
        let name = (path as NSString).lastPathComponent.lowercased()
        switch name {
        case ".bashrc", ".zshrc", ".profile", ".bash_profile", ".zprofile", ".envrc": return shell
        case ".babelrc", ".eslintrc", ".prettierrc": return json
        case ".gitconfig", ".gitmodules", ".editorconfig", ".npmrc", ".env", "pipfile": return ini
        case "dockerfile", "containerfile": return dockerfile
        case "makefile", "gnumakefile": return makefile
        case "gemfile", "rakefile", "podfile", "fastfile", "appfile", "brewfile", "vagrantfile", "guardfile", "dangerfile": return ruby
        case "jenkinsfile": return groovy
        default: break
        }
        if name.hasPrefix(".env.") { return ini }
        if name.hasPrefix("dockerfile.") { return dockerfile }
        switch (name as NSString).pathExtension {
        case "ts", "tsx", "js", "jsx", "mjs", "cjs", "mts", "cts": return typescript
        case "swift": return swift
        case "go": return go
        case "rs": return rust
        case "py", "pyi", "pyw": return python
        case "c", "h", "cc", "cpp", "cxx", "c++", "hh", "hpp", "hxx", "h++", "ipp", "inl", "m", "mm", "metal", "cu", "cuh", "ino": return c
        case "java": return java
        case "kt", "kts": return kotlin
        case "cs", "csx": return csharp
        case "php", "phtml": return php
        case "rb", "rake", "gemspec", "podspec", "ru": return ruby
        case "sql": return sql
        case "dart": return dart
        case "scala", "sc", "sbt": return scala
        case "groovy", "gradle": return groovy
        case "lua": return lua
        case "zig", "zon": return zig
        case "ex", "exs": return elixir
        case "graphql", "gql", "graphqls": return graphql
        case "tf", "tfvars", "hcl": return terraform
        case "hs", "lhs": return haskell
        case "clj", "cljs", "cljc", "edn", "lisp", "lsp", "cl", "el", "scm", "ss", "rkt": return lisp
        case "ml", "mli": return ocaml
        case "pl", "pm", "t": return perl
        case "r": return r
        case "jl": return julia
        case "f", "for", "f77", "f90", "f95", "f03", "f08": return fortran
        case "s", "asm", "nasm": return assembly
        case "css": return css
        case "scss", "less": return scss
        case "json", "jsonc", "json5", "webmanifest": return json
        case "yml", "yaml": return yaml
        case "toml", "ini", "cfg", "env", "properties": return ini
        case "sh", "bash", "zsh", "command": return shell
        case "dockerfile", "containerfile": return dockerfile
        case "mk", "mak": return makefile
        case "md", "markdown", "mdx": return markdown
        case "html", "htm", "xhtml", "xml", "plist", "svg", "vue", "svelte", "xib", "storyboard", "xaml", "csproj", "props", "targets", "entitlements": return markup
        default: return nil
        }
    }

    /// A hunk can start in the middle of a block comment. Look ahead a little: if a close comes before any open,
    /// start the hunk inside the comment.
    static func start(_ lines: [String], _ lang: Language) -> State {
        // In HTML, a closing </script> or </style> before any opening one means the hunk starts inside it.
        if lang.mode == .markup {
            for line in lines.prefix(200) where line.utf16.count <= maxLine {
                let l = line.lowercased()
                let closes = [("</script", Embed.script), ("</style", Embed.style)].compactMap { tag, embed in l.range(of: tag).map { ($0.lowerBound, embed) } }
                let opens = ["<script", "<style"].compactMap { l.range(of: $0)?.lowerBound }
                if let first = closes.min(by: { $0.0 < $1.0 }), opens.allSatisfy({ first.0 < $0 }) {
                    let inner = start(lines, first.1 == .script ? typescript : scss)
                    return State(embed: first.1, nested: [inner])
                }
                if !opens.isEmpty { break }
            }
        }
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
        switch lang.mode {
        case .markdown: return markdown(line, &state)
        case .markup: return markup(line, &state)
        default: return code(line, lang, &state)
        }
    }

    /// HTML and XML: tag names, attributes and their values, comments, entities and <![CDATA[ ]]>. A tag's attributes
    /// may run over several lines (common in Vue), and so may a quoted value. Inside <script> and <style> the embedded
    /// language takes over until the closing tag. Every step moves forward, so this stays linear in the line.
    private static func markup(_ u: [UInt16], _ state: inout State) -> [Span] {
        let n = u.count
        var out: [Span] = [], i = 0
        func add(_ start: Int, _ end: Int, _ kind: Kind) { if end > start { out.append(Span(start: start, length: end - start, kind: kind)) } }
        /// Whether `s` is at `j`; letters in the line may be in either case when `fold` is set (`</SCRIPT`).
        func at(_ s: [UInt16], _ j: Int, fold: Bool = false) -> Bool {
            guard j + s.count <= n else { return false }
            for k in 0..<s.count {
                let c = u[j + k]
                if ((fold && isLetter(c)) ? c | 0x20 : c) != s[k] { return false }
            }
            return true
        }
        func nameChar(_ c: UInt16) -> Bool { isLetter(c) || isDigit(c) || c >= 0x80 || c == 0x2D || c == 0x5F || c == 0x3A || c == 0x2E }
        /// Something that ends with `close`, maybe on a later line.
        func run(_ start: Int, _ body: Int, _ close: [UInt16], _ kind: Kind) -> Bool {
            var j = body
            while j < n && !at(close, j) { j += 1 }
            if j < n { add(start, j + close.count, kind); i = j + close.count; return false }
            add(start, n, kind); state.close = close; state.kind = kind
            return true
        }

        while i < n {
            if state.embed != .none {
                let close = state.embed == .script ? scriptClose : styleClose
                var j = i
                while j < n && !at(close, j, fold: true) { j += 1 }
                var inner = state.nested.first ?? State()
                for s in code(Array(u[i..<j]), state.embed == .script ? typescript : scss, &inner) {
                    out.append(Span(start: s.start + i, length: s.length, kind: s.kind))
                }
                if j == n { state.nested = [inner]; return out }
                state.embed = .none; state.nested = []; i = j
                continue
            }
            if state.isOpen {   // a comment, CDATA or quoted value from an earlier line
                let close = state.close, kind = state.kind
                state.close = []
                if run(i, i, close, kind) { return out }
                continue
            }
            let c = u[i]
            if state.tag {
                if isSpace(c) { i += 1; continue }
                if c == 0x3E || (c == 0x2F && i + 1 < n && u[i + 1] == 0x3E) {   // > or />
                    if c == 0x3E { state.embed = state.pending }
                    state.tag = false; state.pending = .none
                    i += c == 0x3E ? 1 : 2
                    continue
                }
                if c == 0x3D {   // = then a value, quoted or not
                    i += 1
                    while i < n && isSpace(u[i]) { i += 1 }
                    guard i < n else { return out }
                    if u[i] == q || u[i] == sq {
                        if run(i, i + 1, [u[i]], .string) { return out }
                    } else {
                        var j = i
                        while j < n && !isSpace(u[j]) && u[j] != 0x3E { j += 1 }
                        add(i, j, .string); i = j
                    }
                    continue
                }
                if c == q || c == sq { if run(i, i + 1, [c], .string) { return out }; continue }
                var j = i   // an attribute name: anything up to a space, =, > or />
                while j < n && !isSpace(u[j]) && u[j] != 0x3D && u[j] != 0x3E && u[j] != q && u[j] != sq
                        && !(u[j] == 0x2F && j + 1 < n && u[j + 1] == 0x3E) { j += 1 }
                add(i, max(j, i + 1), .type); i = max(j, i + 1)
                continue
            }
            if c == 0x3C {
                if at(markup.block!.open, i) { if run(i, i + 4, markup.block!.close, .comment) { return out }; continue }
                if at(cdata, i) { if run(i, i + cdata.count, cdataClose, .string) { return out }; continue }
                if i + 1 < n && (u[i + 1] == 0x21 || u[i + 1] == 0x3F) {   // <!DOCTYPE …> and <?xml … ?>
                    let end = u[i...].firstIndex(of: 0x3E).map { $0 + 1 } ?? n
                    add(i, end, .keyword); i = end
                    continue
                }
                let closing = i + 1 < n && u[i + 1] == 0x2F
                let name = i + (closing ? 2 : 1)
                if name < n && (isLetter(u[name]) || u[name] >= 0x80) {
                    var j = name
                    while j < n && nameChar(u[j]) { j += 1 }
                    add(name, j, .keyword)
                    if !closing {
                        let tag = String(decoding: u[name..<j], as: UTF16.self).lowercased()
                        state.pending = tag == "script" ? .script : tag == "style" ? .style : .none
                    }
                    state.tag = true; i = j
                    continue
                }
            }
            if c == 0x26 {   // &amp; &#169; &#x1F992;
                var j = i + 1
                while j < n && j < i + 12 && (isLetter(u[j]) || isDigit(u[j]) || u[j] == 0x23) { j += 1 }
                if j < n && u[j] == 0x3B && j > i + 1 { add(i, j + 1, .number); i = j + 1; continue }
            }
            i += 1
        }
        return out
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
        // INI, TOML and .env: `[section]` and `key = value` at the start of a line.
        if lang.mode == .ini && i == 0 {
            var j = 0
            while j < n && isSpace(u[j]) { j += 1 }
            if j < n && u[j] == 0x5B, let close = u[j...].lastIndex(of: 0x5D),
               u[(close + 1)...].allSatisfy({ isSpace($0) }) || u[(close + 1)...].first(where: { !isSpace($0) }).map({ $0 == 0x23 || $0 == 0x3B }) == true {
                add(j, close + 1, .keyword); i = close + 1   // [section], but not a line of a multi-line array like `[1, 2],`
            } else if j < n && u[j] != 0x23 && u[j] != 0x3B {
                var k = j
                while k < n && u[k] != 0x3D && u[k] != 0x23 { k += 1 }
                if k < n && u[k] == 0x3D {
                    var end = k
                    while end > j && isSpace(u[end - 1]) { end -= 1 }
                    if at(exportWord, j) { add(j, j + 6, .keyword); j += 7 }   // .env: export NAME=value
                    add(j, end, .type); i = k + 1
                }
            }
        }
        // C family: #include, #define, #pragma and the like, and the <header> after #include.
        if lang.directives && i == 0 {
            var j = 0
            while j < n && isSpace(u[j]) { j += 1 }
            if j < n && u[j] == 0x23 {
                var k = j + 1
                while k < n && isSpace(u[k]) { k += 1 }
                let word = k
                while k < n && (isLetter(u[k]) || u[k] == 0x5F) { k += 1 }
                if k > word {
                    add(j, k, .keyword); i = k
                    if ["include", "import", "include_next"].contains(String(decoding: u[word..<k], as: UTF16.self)) {
                        var m = k
                        while m < n && isSpace(u[m]) { m += 1 }
                        if m < n && u[m] == 0x3C, let end = u[(m + 1)...].firstIndex(of: 0x3E) { add(m, end + 1, .string); i = end + 1 }
                    }
                }
            }
        }
        // Make targets and variables, and assembly labels, start right at the left edge.
        if lang.labels && i == 0 && n > 0 && !isSpace(u[0]) && u[0] != 0x23 {
            var k = 0
            while k < n && ![0x3A, 0x3D, 0x23, 0x3B, q, sq].contains(u[k]) && (lang.makeVars || !isSpace(u[k])) { k += 1 }
            var end = k
            func trim() { while end > 0 && isSpace(u[end - 1]) { end -= 1 } }
            trim()
            if k < n && end > 0 {
                if u[k] == 0x3A && !(k + 1 < n && u[k + 1] == 0x3D) { add(0, end, .type); i = k + 1 }   // target: or label:
                else if lang.makeVars && (u[k] == 0x3D || u[k] == 0x3A) {                                // NAME = value, := ?= +=
                    while end > 0 && [0x3F, 0x2B, 0x21].contains(u[end - 1]) { end -= 1 }
                    trim()
                    add(0, end, .type); i = k + 1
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
            // shell variables, and $(NAME) in makefiles
            if lang.mode == .shell && c == 0x24 && i + 1 < n {
                var j = i + 1
                if u[j] == 0x7B || (lang.makeVars && u[j] == 0x28) {
                    let close: UInt16 = u[j] == 0x7B ? 0x7D : 0x29
                    while j < n && u[j] != close { j += 1 }
                    j = min(n, j + 1)
                }
                else if isDigit(u[j]) || [0x40, 0x23, 0x3F, 0x2A, 0x21, 0x24, 0x2D, 0x3C, 0x5E].contains(u[j]) { j += 1 }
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
                let word = String(decoding: u[i..<j], as: UTF16.self), key = lang.caseInsensitive ? word.lowercased() : word
                var prev = i - 1
                while prev >= 0 && isSpace(u[prev]) { prev -= 1 }
                let afterDot = prev >= 0 && u[prev] == 0x2E && !(prev > 0 && u[prev - 1] == 0x2E)
                if lang.mode == .css {
                    var k = j
                    while k < n && isSpace(u[k]) { k += 1 }
                    if cssDeclStart && k < n && u[k] == 0x3A { add(i, j, .type) }
                    cssDeclStart = false
                } else if lang.constants.contains(key) && !afterDot {
                    add(i, j, .number)
                } else if lang.keywords.contains(key) && !afterDot {
                    add(i, j, .keyword)
                } else if lang.types.contains(key) || (lang.capsAreTypes && isUpper(u[i]) && (j - i == 1 || word.contains { $0.isLowercase }))   // Name, T, not MAX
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
