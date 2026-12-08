import AppKit

// Giraffe's updater checks, built with the app's own Updater.swift (Tests/updater.sh): an update that isn't really
// Giraffe, signed by its developer, notarized and newer, must never replace the app.
// usage: updater-test <work folder> [published Giraffe.zip]

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   " : "  FAIL ", what); if !ok { failures += 1 } }
func section(_ title: String) { print("\n\(title)") }

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let published = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil
let fm = FileManager.default
try? fm.removeItem(at: work)
try! fm.createDirectory(at: work, withIntermediateDirectories: true)

@discardableResult
func run(_ path: String, _ args: [String], in folder: URL? = nil) -> Int32 {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    if let folder { p.currentDirectoryURL = folder }
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit(); return p.terminationStatus
}
func rejects(_ app: URL, _ current: String, as expected: Updater.Problem) -> Bool {
    do { try Updater.verify(app, newerThan: current); return false } catch let e as Updater.Problem { return "\(e)" == "\(expected)" } catch { return false }
}

// MARK: Versions

section("Versions: only a newer version counts as an update")
check(Updater.newer("1.0.1", than: "1.0.0"), "1.0.1 is newer than 1.0.0")
check(Updater.newer("1.10.0", than: "1.9.9"), "1.10.0 is newer than 1.9.9 (numbers, not text)")
check(Updater.newer("2", than: "1.9.9"), "2 is newer than 1.9.9")
check(!Updater.newer("1.0.0", than: "1.0.0"), "the same version isn't newer")
check(!Updater.newer("1.0", than: "1.0.0"), "1.0 and 1.0.0 are the same")
check(!Updater.newer("0.9.9", than: "1.0.0"), "an older version isn't newer (no rolling back)")
check(!Updater.newer("1.0.0-evil", than: "1.0.0"), "junk after a number doesn't make it newer")

// MARK: The download

section("The download: looked inside before anything is unpacked")
func zip(_ name: String, _ build: (URL) -> Void, args: [String] = ["-r", "-q"]) -> URL {
    let folder = work.appendingPathComponent("zip-\(name)")
    try! fm.createDirectory(at: folder, withIntermediateDirectories: true)
    build(folder)
    let out = work.appendingPathComponent("\(name).zip")
    run("/usr/bin/zip", args + [out.path] + (try! fm.contentsOfDirectory(atPath: folder.path)), in: folder)
    return out
}
func app(_ folder: URL, _ name: String = "Giraffe.app") {
    let contents = folder.appendingPathComponent("\(name)/Contents/MacOS")
    try! fm.createDirectory(at: contents, withIntermediateDirectories: true)
    try! Data("hello".utf8).write(to: contents.appendingPathComponent("Giraffe"))
}
check(Updater.safeArchive(zip("good") { app($0) }), "a plain Giraffe.app is accepted")
check(!Updater.safeArchive(zip("other") { app($0, "Other.app") }), "anything not called Giraffe.app is refused")
check(!Updater.safeArchive(zip("extra") { app($0); try! Data().write(to: $0.appendingPathComponent("extra.txt")) }), "a second thing beside the app is refused")
check(!Updater.safeArchive(zip("link", { f in
    app(f); try! fm.createSymbolicLink(atPath: f.appendingPathComponent("Giraffe.app/Contents/escape").path, withDestinationPath: "/etc")
}, args: ["-r", "-q", "-y"])), "a link inside is refused (it could point anywhere)")
// a name that climbs out of the folder it's unpacked into, written by hand since zip won't make one
let climb = work.appendingPathComponent("climb.zip")
run("/usr/bin/python3", ["-I", "-c", "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.writestr('Giraffe.app/Contents/MacOS/Giraffe','x'); z.writestr('Giraffe.app/../../evil','x'); z.close()", climb.path])
check(!Updater.safeArchive(climb), "a name with .. in it is refused")
let notZip = work.appendingPathComponent("not.zip"); try! Data("not a zip".utf8).write(to: notZip)
check(!Updater.safeArchive(notZip), "something that isn't a zip is refused")

// MARK: The signature

section("The signature: only Giraffe, signed by its developer and notarized, can replace it")
check(rejects(URL(fileURLWithPath: "/System/Applications/Calculator.app"), "0", as: .notOurs), "an app signed by someone else (Apple's Calculator) is refused")
let unsigned = work.appendingPathComponent("unsigned/Giraffe.app"); app(work.appendingPathComponent("unsigned"))
check(rejects(unsigned, "0", as: .notOurs), "an unsigned app is refused")
let adhoc = work.appendingPathComponent("adhoc/Giraffe.app")
try! fm.createDirectory(at: adhoc.deletingLastPathComponent(), withIntermediateDirectories: true)
try! fm.copyItem(at: URL(fileURLWithPath: "build/Giraffe.app"), to: adhoc)
run("/usr/bin/codesign", ["--force", "--sign", "-", adhoc.path])
check(rejects(adhoc, "0", as: .notOurs), "Giraffe signed by anyone but its developer (a local build) is refused")
let link = work.appendingPathComponent("link.app"); try! fm.createSymbolicLink(at: link, withDestinationURL: adhoc)
check(rejects(link, "0", as: .notOurs), "a link to an app is refused (it could be swapped after the check)")

if let published, fm.fileExists(atPath: published.path) {
    // the real thing: the newest published release, signed and notarized
    let out = work.appendingPathComponent("published")
    run("/usr/bin/ditto", ["-x", "-k", published.path, out.path])
    let real = out.appendingPathComponent("Giraffe.app")
    let version = (NSDictionary(contentsOf: real.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String) ?? "?"
    check(Updater.safeArchive(published), "the published Giraffe.zip passes the look inside")
    check((try? Updater.verify(real, newerThan: "0.0.1")) != nil, "the published Giraffe \(version) is accepted as an update to an older copy")
    check(rejects(real, version, as: .notNewer), "the same version isn't installed over itself")
    check(rejects(real, "99.0.0", as: .notNewer), "an older release can't replace a newer copy (no rolling back)")
    // change one file inside: the signature no longer holds
    let tampered = work.appendingPathComponent("tampered/Giraffe.app")
    try! fm.createDirectory(at: tampered.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! fm.copyItem(at: real, to: tampered)
    let icon = tampered.appendingPathComponent("Contents/Resources/Giraffe.icns")
    var bytes = try! Data(contentsOf: icon); bytes[bytes.count / 2] ^= 0xFF; try! bytes.write(to: icon)
    check(rejects(tampered, "0.0.1", as: .notOurs), "a published Giraffe with one byte changed is refused")
} else {
    print("  skip  the published Giraffe.zip wasn't downloaded (no network?), so the checks against a real release didn't run")
}

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check\(failures == 1 ? "" : "s") failed.")
exit(failures == 0 ? 0 : 1)
