import Foundation

// Checks the diff colouring: each language colours its own sample correctly, file names pick the right language, and
// no input, however strange, can crash it, colour outside the line or make it slow. Run with ./Tests/syntax.sh

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) { if ok { passes += 1 } else { print("  FAIL ", what()); failures += 1 } }

typealias K = Syntax.Kind

/// Colours a whole file the way the diff view does, carrying state from line to line.
func colour(_ text: String, _ lang: Syntax.Language) -> [(units: [UInt16], spans: [Syntax.Span])] {
    var state = Syntax.State()
    return text.components(separatedBy: "\n").map { line in
        let units = Array(line.utf16)
        return (units, Syntax.spans(units, lang, &state))
    }
}

/// `expect` lists words from the sample and the colour each should have (nil: none). Each word is looked for after the
/// previous one, so a word that appears twice is checked where the list has got to.
func sample(_ lang: Syntax.Language, _ text: String, _ expect: [(String, K?)]) {
    let lines = colour(text, lang)
    var line = 0, from = 0
    for (word, kind) in expect {
        let w = Array(word.utf16)
        var found: Int?
        while line < lines.count && found == nil {
            let u = lines[line].units
            if w.count <= u.count, from <= u.count - w.count {
                found = (from...(u.count - w.count)).first { Array(u[$0..<($0 + w.count)]) == w }
            }
            if found == nil { line += 1; from = 0 }
        }
        guard let start = found else { check(false, "\(lang.name): “\(word)” isn’t in the sample (or is out of order)"); return }
        let spans = lines[line].spans
        let kinds = (start..<(start + w.count)).map { at in spans.first { $0.start <= at && at < $0.start + $0.length }?.kind }
        let got = Set(kinds.map { $0.map { "\($0)" } ?? "plain" })
        let want = kind.map { "\($0)" } ?? "plain"
        check(got == [want], "\(lang.name): “\(word)” on line \(line + 1) should be \(want), is \(got.sorted().joined(separator: " and "))")
        from = start + w.count
    }
}

print("Colours")

sample(Syntax.typescript, """
import { x } from "./x"   // note
const n: number = 0x1F + 1e-3
const el = <Button label={`hi ${n}`} />
@Component class Box<T> {}
""", [("import", .keyword), ("\"./x\"", .string), ("// note", .comment), ("const", .keyword), ("number", .type), ("0x1F", .number),
      ("1e-3", .number), ("Button", .type), ("`hi ${n}`", .string), ("@Component", .keyword), ("Box", .type), ("T", .type)])

sample(Syntax.swift, """
@MainActor final class Store {
    let s = \"\"\"
    many lines
    \"\"\"
    var x: Int? = nil   /* a
    long comment */ func go() {}
}
""", [("@MainActor", .keyword), ("final", .keyword), ("Store", .type), ("\"\"\"", .string), ("many lines", .string), ("Int", .type),
      ("nil", .number), ("/* a", .comment), ("long comment */", .comment), ("func", .keyword), ("go", nil)])

sample(Syntax.go, """
func main() { var s string = `raw
string`; MaxSize := 3 }
""", [("func", .keyword), ("string", .type), ("`raw", .string), ("string`", .string), ("MaxSize", nil), ("3", .number)])

sample(Syntax.rust, """
fn first<'a>(s: &'a str) -> char { 'x' }
let c = '\\u{1F992}'; // giraffe
""", [("fn", .keyword), ("'a", nil), ("str", .type), ("char", .type), ("'x'", .string), ("'\\u{1F992}'", .string), ("// giraffe", .comment)])

sample(Syntax.python, """
@dataclass
def go(self, n=None):
    '''doc
    string'''
    return f"{n}"  # done
""", [("@dataclass", .keyword), ("def", .keyword), ("self", .keyword), ("None", .number), ("'''doc", .string), ("string'''", .string),
      ("return", .keyword), ("f", nil), ("\"{n}\"", .string), ("# done", .comment)])

sample(Syntax.c, """
#include <stdio.h>
#  define MAX 10
@interface Giraffe : NSObject
@property (nonatomic) BOOL tall;
static const char *name = "Ana"; // C
template <typename T> class Box { std::size_t n = nullptr; };
""", [("#include", .keyword), ("<stdio.h>", .string), ("#  define", .keyword), ("MAX", nil), ("10", .number), ("@interface", .keyword),
      ("Giraffe", .type), ("NSObject", .type), ("@property", .keyword), ("nonatomic", .keyword), ("BOOL", .type), ("static", .keyword),
      ("char", .type), ("\"Ana\"", .string), ("// C", .comment), ("template", .keyword), ("typename", .keyword), ("class", .keyword),
      ("nullptr", .number)])

sample(Syntax.java, """
@Override public int size() { return 0; }
String s = \"\"\"
    text block\"\"\";
""", [("@Override", .keyword), ("public", .keyword), ("int", .type), ("return", .keyword), ("0", .number), ("String", .type),
      ("\"\"\"", .string), ("text block", .string)])

sample(Syntax.kotlin, """
data class User(val name: String?) // k
suspend fun load() = null
""", [("data", .keyword), ("class", .keyword), ("User", .type), ("val", .keyword), ("String", .type), ("// k", .comment),
      ("suspend", .keyword), ("fun", .keyword), ("null", .number)])

sample(Syntax.csharp, """
#region Setup
public async Task<int> Go(string s) => await Task.FromResult(1);
var path = @"C:\\temp";
""", [("#region", .keyword), ("Setup", .type), ("public", .keyword), ("async", .keyword), ("Task", .type), ("int", .type),
      ("string", .type), ("await", .keyword), ("1", .number), ("var", .keyword), ("\"C:\\temp\"", .string)])

sample(Syntax.php, """
<?php
function go($name) { return $this->x ?? null; } # php
echo "hi $name";
""", [("function", .keyword), ("$name", nil), ("return", .keyword), ("$this", .keyword), ("null", .number), ("# php", .comment),
      ("echo", .keyword), ("\"hi $name\"", .string)])

sample(Syntax.ruby, """
class Giraffe < Animal
  def neck = "long" # cm
  attr_reader :spots
end
=begin
old
=end
""", [("class", .keyword), ("Giraffe", .type), ("Animal", .type), ("def", .keyword), ("\"long\"", .string), ("# cm", .comment),
      ("attr_reader", .keyword), ("end", .keyword), ("=begin", .comment), ("old", .comment), ("=end", .comment)])

sample(Syntax.sql, """
SELECT name, count(*) AS n FROM users -- all
where active = TRUE and age > 18 /* adults */
CREATE TABLE t (id UUID PRIMARY KEY, note text default 'none');
""", [("SELECT", .keyword), ("name", nil), ("AS", .keyword), ("FROM", .keyword), ("users", nil), ("-- all", .comment),
      ("where", .keyword), ("TRUE", .number), ("and", .keyword), ("18", .number), ("/* adults */", .comment), ("CREATE", .keyword),
      ("UUID", .type), ("PRIMARY", .keyword), ("text", .type), ("'none'", .string)])

sample(Syntax.dart, """
@override
Widget build(BuildContext context) => const Text('hi');
""", [("@override", .keyword), ("Widget", .type), ("BuildContext", .type), ("const", .keyword), ("Text", .type), ("'hi'", .string)])

sample(Syntax.scala, """
case class Point(x: Int) extends Shape
val c = 'z'; val s = 'sym
""", [("case", .keyword), ("class", .keyword), ("Point", .type), ("Int", .type), ("extends", .keyword), ("'z'", .string), ("'sym", nil)])

sample(Syntax.groovy, """
plugins { id 'java' }
def version = "1.0" // gradle
""", [("plugins", nil), ("'java'", .string), ("def", .keyword), ("\"1.0\"", .string), ("// gradle", .comment)])

sample(Syntax.lua, """
local function go(n) return n ~= nil end -- lua
--[[ block
comment ]] print("x")
""", [("local", .keyword), ("function", .keyword), ("return", .keyword), ("nil", .number), ("end", .keyword), ("-- lua", .comment),
      ("--[[ block", .comment), ("comment ]]", .comment), ("print", nil), ("\"x\"", .string)])

sample(Syntax.zig, """
const std = @import("std");
pub fn main() !void { var x: u8 = 0; }
""", [("const", .keyword), ("@import", .keyword), ("\"std\"", .string), ("pub", .keyword), ("fn", .keyword), ("void", .type),
      ("u8", .type), ("0", .number)])

sample(Syntax.elixir, """
defmodule Zoo do
  @moduledoc "Animals"
  def count(%{n: n}), do: n # e
end
""", [("defmodule", .keyword), ("Zoo", .type), ("do", .keyword), ("@moduledoc", .keyword), ("\"Animals\"", .string), ("def", .keyword),
      ("# e", .comment), ("end", .keyword)])

sample(Syntax.graphql, """
type Query { user(id: ID!): User @deprecated } # g
""", [("type", .keyword), ("Query", .type), ("ID", .type), ("User", .type), ("@deprecated", .keyword), ("# g", .comment)])

sample(Syntax.terraform, """
resource "aws_s3_bucket" "b" {
  count = 2 # t
  tags  = { Name = true }
}
""", [("resource", .keyword), ("\"aws_s3_bucket\"", .string), ("count", .keyword), ("2", .number), ("# t", .comment), ("true", .number)])

sample(Syntax.haskell, """
module Main where
main :: IO () -- h
{- block -} f x' = 'c'
""", [("module", .keyword), ("Main", .type), ("where", .keyword), ("IO", .type), ("-- h", .comment), ("{- block -}", .comment),
      ("x'", nil), ("'c'", .string)])

sample(Syntax.lisp, """
(defn giraffe-height [x] (if (nil? x) 0 "tall")) ; c
""", [("defn", .keyword), ("giraffe-height", nil), ("if", .keyword), ("0", .number), ("\"tall\"", .string), ("; c", .comment)])

sample(Syntax.ocaml, """
let rec go (x : int) = match x with _ -> 'a' (* o *)
""", [("let", .keyword), ("rec", .keyword), ("int", .type), ("match", .keyword), ("with", .keyword), ("'a'", .string), ("(* o *)", .comment)])

sample(Syntax.perl, """
my $name = "Ana"; # p
print "$#items\\n" if defined $x;
""", [("my", .keyword), ("\"Ana\"", .string), ("# p", .comment), ("print", .keyword), ("\"$#items\\n\"", .string), ("if", .keyword),
      ("defined", .keyword)])

sample(Syntax.r, """
f <- function(x) if (is.na(x)) NA else TRUE # r
""", [("function", .keyword), ("if", .keyword), ("NA", .number), ("else", .keyword), ("TRUE", .number), ("# r", .comment)])

sample(Syntax.julia, """
@time function go(x::Int) 'c' end #= block
comment =# # j
""", [("@time", .keyword), ("function", .keyword), ("Int", .type), ("'c'", .string), ("end", .keyword), ("#= block", .comment),
      ("comment =#", .comment), ("# j", .comment)])

sample(Syntax.fortran, """
PROGRAM hello
  integer :: n = 3 ! count
  print *, "hi"
end program
""", [("PROGRAM", .keyword), ("hello", nil), ("integer", .keyword), ("3", .number), ("! count", .comment), ("print", .keyword),
      ("\"hi\"", .string), ("end", .keyword)])

sample(Syntax.assembly, """
_start:
    mov eax, ds:[1] ; exit
    db "hi", 0  // two
""", [("_start", .type), ("mov", nil), ("ds", nil), ("1", .number), ("; exit", .comment), ("\"hi\"", .string), ("// two", .comment)])

sample(Syntax.css, """
.box { color: #fff; margin: -2px !important; } /* c */
""", [("color", .type), ("#fff", .number), ("2px", .number), ("!important", .keyword), ("/* c */", .comment)])

sample(Syntax.json, """
{ "name": "giraffe", "tall": true, "n": 3 }
""", [("\"name\"", .type), ("\"giraffe\"", .string), ("true", .number), ("3", .number)])

sample(Syntax.yaml, """
---
name: Check   # ci
on:
  - push
""", [("---", .keyword), ("name", .type), ("Check", nil), ("# ci", .comment), ("on", .type), ("-", .keyword)])

sample(Syntax.ini, """
[tool.poetry]
name = "giraffe"  # toml
tall = true
[[bin]]
export API_URL=https://nick.earth
  [core]
	editor = vim ; git
list = [
  [1, 2],
]
""", [("[tool.poetry]", .keyword), ("name", .type), ("\"giraffe\"", .string), ("# toml", .comment), ("tall", .type), ("true", .number),
      ("[[bin]]", .keyword), ("export", .keyword), ("API_URL", .type), ("https", nil), ("[core]", .keyword), ("editor", .type),
      ("; git", .comment), ("list", .type), ("  [", nil)])

sample(Syntax.shell, """
if [ -n "$HOME" ]; then echo ${PATH} $1; fi # s
""", [("if", .keyword), ("\"$HOME\"", .string), ("then", .keyword), ("${PATH}", .type), ("$1", .type), ("fi", .keyword), ("# s", .comment)])

sample(Syntax.dockerfile, """
FROM node:22 AS build
RUN npm run build && echo "done" # d
ENV PORT=${PORT}
""", [("FROM", .keyword), ("AS", .keyword), ("RUN", .keyword), ("run", nil), ("\"done\"", .string), ("# d", .comment), ("ENV", .keyword),
      ("${PORT}", .type)])

sample(Syntax.makefile, """
CC ?= clang
build/%.o all: src/%.c $(HEADERS)
\t$(CC) -o $@ $< # m
.PHONY: all
ifeq ($(OS),mac)
endif
""", [("CC", .type), ("clang", nil), ("build/%.o all", .type), ("src/%.c", nil), ("$(HEADERS)", .type), ("$(CC)", .type), ("$@", .type),
      ("$<", .type), ("# m", .comment), (".PHONY", .type), ("ifeq", .keyword), ("$(OS)", .type), ("endif", .keyword)])

sample(Syntax.markdown, """
# Giraffe
- see `git log` and [the site](https://nick.earth)
```swift
let x = 1
```
""", [("# Giraffe", .keyword), ("-", .keyword), ("`git log`", .string), ("[the site]", .type), ("(https://nick.earth)", .comment),
      ("let x = 1", .string)])

sample(Syntax.markup, """
<!DOCTYPE html>
<div class="box" data-n=3 hidden>Tom &amp; Ana</div> <!-- note
still a note -->
<img
  src="a.png"
  alt="a
  giraffe" />
<script type="module">
  const n = 1 // js
  if (n < max) go()
</script>
<STYLE>.x { color: red }</STYLE>
<template><Button :label="t" @click="go" /></template>
<?xml version="1.0"?><![CDATA[ <raw> ]]>
""", [("<!DOCTYPE html>", .keyword), ("div", .keyword), ("class", .type), ("\"box\"", .string), ("data-n", .type), ("3", .string),
      ("hidden", .type), ("Tom", nil), ("&amp;", .number), ("Ana", nil), ("div", .keyword), ("<!-- note", .comment),
      ("still a note -->", .comment), ("img", .keyword), ("src", .type), ("\"a.png\"", .string), ("alt", .type), ("\"a", .string),
      ("giraffe\"", .string), ("script", .keyword), ("type", .type), ("const", .keyword), ("1", .number), ("// js", .comment),
      ("if", .keyword), ("max", nil), ("script", .keyword), ("STYLE", .keyword), ("color", .type), ("STYLE", .keyword),
      ("template", .keyword), ("Button", .keyword), (":label", .type), ("\"t\"", .string), ("@click", .type),
      ("<?xml version=\"1.0\"?>", .keyword), ("<![CDATA[ <raw> ]]>", .string)])

// A hunk that starts inside a <script> or a comment.
do {
    let lines = ["  const a = 1", "</script>", "<p>"]
    var state = Syntax.start(lines, Syntax.markup)
    let spans = Syntax.spans(Array(lines[0].utf16), Syntax.markup, &state)
    check(spans.contains { $0.kind == .keyword && $0.start == 2 && $0.length == 5 }, "HTML: a hunk inside <script> colours its first line as code")
    var c = Syntax.start(["  still a comment */", "int x;"], Syntax.c)
    check(Syntax.spans(Array("  still a comment */".utf16), Syntax.c, &c).first?.kind == .comment, "C: a hunk inside a comment starts as one")
}

print("Languages")

let names: [(String, String?)] = [
    ("src/app.tsx", "TypeScript"), ("Package.swift", "Swift"), ("main.go", "Go"), ("lib.rs", "Rust"), ("x.py", "Python"),
    ("a/b.c", "C"), ("x.H", "C"), ("x.cpp", "C"), ("View.m", "C"), ("View.mm", "C"), ("Shader.metal", "C"), ("App.java", "Java"),
    ("build.gradle.kts", "Kotlin"), ("x.kt", "Kotlin"), ("x.cs", "C#"), ("index.php", "PHP"), ("Gemfile", "Ruby"), ("x.gemspec", "Ruby"),
    ("Podfile", "Ruby"), ("schema.sql", "SQL"), ("main.dart", "Dart"), ("x.scala", "Scala"), ("build.sbt", "Scala"),
    ("build.gradle", "Groovy"), ("Jenkinsfile", "Groovy"), ("init.lua", "Lua"), ("build.zig", "Zig"), ("mix.exs", "Elixir"),
    ("schema.graphql", "GraphQL"), ("main.tf", "Terraform"), ("Main.hs", "Haskell"), ("core.clj", "Lisp"), ("init.el", "Lisp"),
    ("x.ml", "OCaml"), ("x.pl", "Perl"), ("analysis.R", "R"), ("x.jl", "Julia"), ("x.f90", "Fortran"), ("boot.s", "Assembly"),
    ("x.asm", "Assembly"), ("a.css", "CSS"), ("a.scss", "SCSS"), ("package.json", "JSON"), ("ci.yml", "YAML"),
    ("Cargo.toml", "INI"), (".env", "INI"), (".env.local", "INI"), (".gitconfig", "INI"), ("setup.cfg", "INI"),
    ("install.sh", "Shell"), (".zshrc", "Shell"), ("Dockerfile", "Dockerfile"), ("dockerfile.dev", "Dockerfile"),
    ("api.Dockerfile", "Dockerfile"), ("Makefile", "Makefile"), ("rules.mk", "Makefile"), ("README.md", "Markdown"),
    ("index.html", "HTML"), ("Info.plist", "HTML"), ("App.vue", "HTML"), ("Page.svelte", "HTML"), ("icon.svg", "HTML"),
    ("Main.storyboard", "HTML"), ("photo.png", nil), ("LICENSE", nil), ("notes.txt", nil),
]
for (path, want) in names {
    let got = Syntax.language(for: path)?.name
    check(got == want, "\(path) should be \(want ?? "plain"), is \(got ?? "plain")")
}
check(Set(Syntax.all.map(\.name)).count == Syntax.all.count, "every language has its own name")

print("Safety")

/// The same random lines on every run, so a failure can be repeated.
struct Random { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
let pieces = ["\"", "'", "`", "\\", "/*", "*/", "//", "#", "<!--", "-->", "<", ">", "/>", "</script", "<script>", "<style>", "</style>",
              "$(", "${", "$", "{", "}", "[", "]", "[[", "]]", "(", ")", "=", ":", ";", "--", "--[[", "{-", "-}", "(*", "*)", "#|", "|#",
              "#=", "=#", "\"\"\"", "'''", "@", "&", "&amp;", "&#", "<![CDATA[", "]]>", "<?", "?>", "<!", " ", "\t", "a", "Z", "if", "end",
              "select", "0x1F", "1e-3", ".5", "-2", "🦒", "é", "\u{0}", "\u{FFFD}", "-", "!", "%", "export ", "#include <", "=begin",
              "=end", "```", "---", "- ", "1. ", "x:", "\r"]
var random = Random(s: 1979)
var worst = 0.0
for lang in Syntax.all {
    var bad: [String] = []
    for _ in 0..<300 {
        var state = Syntax.State()
        for _ in 0..<(1 + Int(random.next() % 12)) {
            var line = ""
            for _ in 0..<Int(random.next() % 40) { line += pieces[Int(random.next() % UInt64(pieces.count))] }
            let u = Array(line.utf16)
            let spans = Syntax.spans(u, lang, &state)
            var end = 0
            for s in spans {
                if s.length <= 0 { bad.append("empty colour in \(line.debugDescription)") }
                if s.start < end { bad.append("colours overlap or go backwards in \(line.debugDescription)") }
                if s.start + s.length > u.count { bad.append("colour past the end of \(line.debugDescription)") }
                end = s.start + s.length
            }
            if state.nested.count > 1 || state.nested.first?.nested.isEmpty == false || state.close.count > 12 {
                bad.append("state grew after \(line.debugDescription)")
            }
        }
        if bad.count > 3 { break }
    }
    check(bad.isEmpty, "\(lang.name): random lines — \(bad.prefix(3).joined(separator: "; "))")
}

/// Long lines made of one awkward piece repeated (an unclosed string, nested tags, …) must take time in proportion to
/// their length. Times the best of a few runs to keep noise out. Long lines need fewer repeats to measure well.
func time(_ u: [UInt16], _ lang: Syntax.Language) -> Double {
    let repeats = u.count > 2000 ? 3 : 20
    var best = Double.infinity
    for _ in 0..<5 {
        let t = Date()
        for _ in 0..<repeats { var state = Syntax.State(); _ = Syntax.spans(u, lang, &state) }
        best = min(best, Date().timeIntervalSince(t) / Double(repeats))
    }
    return best
}
for lang in Syntax.all {
    var slow: [String] = []
    for piece in pieces where !piece.isEmpty {
        let short = Array(String(repeating: piece, count: max(1, 1000 / piece.utf16.count)).utf16)
        let long = Array(String(repeating: piece, count: max(1, 8000 / piece.utf16.count)).utf16)
        var a = time(short, lang), b = time(long, lang)
        // 8 times the length should take about 8 times as long; a quadratic scan would take 64. A shared CI machine
        // can stall in the middle of one measurement, so a line that looks slow is timed again (up to twice more) and
        // fails only if it's slow every time.
        for _ in 0..<2 where b > max(a, 0.00002) * 24 { a = min(a, time(short, lang)); b = min(b, time(long, lang)) }
        worst = max(worst, a)
        if b > max(a, 0.00002) * 24 { slow.append("\(piece.debugDescription) ×8 took \(Int(b / max(a, 1e-9)))×") }
        if a > 0.002 { slow.append("\(piece.debugDescription) took \(Int(a * 1e6)) µs for 1000 characters") }
    }
    check(slow.isEmpty, "\(lang.name): long lines — \(slow.prefix(3).joined(separator: "; "))")
}

print("  \(passes) checks passed, slowest 1000-character line \(Int(worst * 1e6)) µs")
if failures > 0 { print("\(failures) failed"); exit(1) }
