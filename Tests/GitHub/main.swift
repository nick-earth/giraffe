import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { failures += 1 } }

let sha = "6fa5b58fbc9b54cb7fd57e63ad6315864467598b", other = "f886668e7e579992085ce923f52b22626d60d991"
let start = Date(timeIntervalSince1970: 1_797_878_000)
let repo = GitHubCheck.Repository(owner: "cli", name: "cli")

/// GitHub's reply about a commit, cut down to a few of its fields.
func reply(_ verified: Bool, _ reason: String, _ id: String = sha) -> String {
    #"{"sha":"\#(id)","node_id":"C_kw","message":"Merge","parents":[],"verification":{"verified":\#(verified),"reason":"\#(reason)","signature":"-----BEGIN PGP SIGNATURE-----","payload":"tree","verified_at":null}}"#
}
let notFound = #"{"message":"Not Found","documentation_url":"https://docs.github.com/rest/git/commits#get-a-commit-object","status":"404"}"#

/// Stands in for GitHub, and counts the questions.
final class Fake: @unchecked Sendable {
    var status = 200, body = "", headers: [String: String] = [:], offline = false, time = start
    var asked: [URLRequest] = []
    lazy var github = GitHubCheck(now: { self.time }) { request in
        self.asked.append(request)
        if self.offline { throw URLError(.notConnectedToInternet) }
        return (Data(self.body.utf8), HTTPURLResponse(url: request.url!, statusCode: self.status, httpVersion: nil, headerFields: self.headers)!)
    }
    init(_ status: Int = 200, _ body: String = "", _ headers: [String: String] = [:]) { self.status = status; self.body = body; self.headers = headers }
    func ask(_ id: String = sha) async -> GitHubCheck.Answer? { await github.ask(about: id, in: repo) }
}

print("When to ask")
func signed(_ kind: Signature.Kind, _ verdict: Signature.Verdict) -> Bool { GitHubCheck.canHelp(with: Signature(kind: kind, verdict: verdict)) }
check(signed(.pgp, .unchecked) && signed(.ssh, .untrusted) && signed(.x509, .unchecked), "signatures this Mac can't judge")
check(!signed(.none, .unchecked), "not for unsigned commits")
check(signed(.ssh, .good), "and ones it verified, for a second opinion")
check(!signed(.ssh, .bad) && !signed(.pgp, .revoked) && !signed(.pgp, .expired), "never when this Mac found something wrong, so GitHub can't overrule it")

print("Finding the repository")
for address in ["https://github.com/cli/cli.git", "https://github.com/cli/cli", "https://github.com/cli/cli/", "http://www.github.com/cli/cli", "https://nick:secret@github.com/cli/cli.git", "git@github.com:cli/cli.git",
                "github.com:cli/cli", "ssh://git@github.com/cli/cli.git", "ssh://git@ssh.github.com:443/cli/cli.git", "git://github.com/cli/cli.git", "HTTPS://GitHub.com/cli/cli\n"] {
    check(GitHubCheck.repository(at: address) == repo, address.trimmingCharacters(in: .newlines))
}
for address in ["https://gitlab.com/cli/cli.git", "https://github.com.evil.example/cli/cli", "https://evil.example/github.com/cli/cli", "https://github.com@evil.example/cli/cli", "git@evil.example:github.com/cli", "/Users/nick/github.com:cli/cli",
                "file:///github.com/cli/cli", "https://github.com/cli", "https://github.com/cli/../user", "https://github.com/cli/cli?x=1", "https://github.com/cli/c%2fli", "https://github.com/cli/.git", "ext::sh -c whoami", ""] {
    check(GitHubCheck.repository(at: address) == nil, "not \(address.isEmpty ? "an empty address" : address)")
}

print("What's sent")
let request = GitHubCheck.request(for: sha, in: repo)!
check(request.url?.absoluteString == "https://api.github.com/repos/cli/cli/git/commits/\(sha)", "the repository and the commit, to api.github.com")
check(request.httpMethod == "GET" && request.httpBody == nil && Set(request.allHTTPHeaderFields!.keys) == ["User-Agent", "Accept", "X-GitHub-Api-Version"], "nothing else: no sign-in, no version, no body")
check(GitHubCheck.request(for: "main", in: repo) == nil && GitHubCheck.request(for: String(repeating: "/", count: 40), in: repo) == nil, "only for a full hash")

print("Reading the reply")
var fake = Fake(200, reply(true, "valid"))
var got = await fake.ask(); check(got == .verified, "verified")
got = await fake.ask(); check(got == .verified && fake.asked.count == 1, "asked only once per commit")
for reason in ["unknown_key", "no_user", "unverified_email", "bad_email", "expired_key", "ocsp_revoked", "invalid", "malformed_signature", "unsigned", "something_new"] {
    fake = Fake(200, reply(false, reason)); got = await fake.ask(); _ = await fake.ask()
    check(got == .unverified(reason) && fake.asked.count == 1 && !got!.words.contains("_") && got!.words.hasPrefix("Not verified by GitHub, "), "not verified: \(got!.words)")
}
fake = Fake(200, reply(false, "gpgverify_unavailable")); _ = await fake.ask(); fake.body = reply(true, "valid")
got = await fake.ask(); check(got == .verified, "when GitHub's own checker is down, it's asked again next time")
fake = Fake(200, reply(true, "valid", other)); got = await fake.ask(); check(got == .unreachable, "a reply about another commit counts for nothing")
fake = Fake(200, "<html>Sign in to the hotel Wi-Fi</html>"); got = await fake.ask(); check(got == .unreachable, "a page that isn't GitHub's reply counts for nothing")
fake.body = #"{"sha":"\#(sha)"}"#; got = await fake.ask(); check(got == .unreachable, "nor one without a verdict")

print("What's remembered")
fake = Fake(200, reply(true, "valid")); var kept = await fake.github.remembered(sha, in: repo); check(kept == nil, "nothing before asking")
_ = await fake.ask(); kept = await fake.github.remembered(sha, in: repo); check(kept == .verified && fake.asked.count == 1, "an answer, without asking again")
kept = await fake.github.remembered(other, in: repo); check(kept == nil, "but not for another commit")
fake = Fake(503, ""); _ = await fake.ask(); kept = await fake.github.remembered(sha, in: repo); check(kept == nil, "and not a failure to answer")

print("The same key again")
let print1 = "35E6EEC741684F69F7800794E1BEC64A542CFB17"
func made(_ key: String = print1, _ email: String = "maya@example.com", _ verdict: Signature.Verdict = .good) -> GitHubCheck.Signer? {
    GitHubCheck.Signer(Signature(kind: .pgp, verdict: verdict, key: key, email: email))
}
let maya = made()!
fake = Fake(200, reply(true, "valid")); _ = await fake.github.ask(about: sha, in: repo, by: maya)
got = await fake.github.ask(about: other, in: repo, by: maya); check(got == .knownKey && fake.asked.count == 1, "isn't asked about: GitHub has verified it for this committer")
kept = await fake.github.remembered(other, in: repo, by: maya); check(kept == .knownKey, "and shows without a wait")
kept = await fake.github.remembered(sha, in: repo, by: maya); check(kept == .verified, "the commit GitHub did look at still says so")
kept = await fake.github.remembered(other, in: repo, by: made(print1, "tom@example.com")); check(kept == nil, "not for the same key with another committer's email")
kept = await fake.github.remembered(other, in: repo, by: made(String(print1.reversed()))); check(kept == nil, "nor another key")
kept = await fake.github.remembered(other, in: repo); check(kept == nil, "nor a signature this Mac didn't check")
check(made(print1, "maya@example.com", .unchecked) == nil && made(print1, "maya@example.com", .bad) == nil && made(print1, "maya@example.com", .expired) == nil, "a key a commit only claims to have never counts")
check(made("E1BEC64A542CFB17") == nil && made(print1, "") == nil, "nor a shortened key, or a commit without an email")
check(made("SHA256:abc", "maya@example.com", .untrusted) != nil, "a checked signature counts when this Mac doesn't know whose key it is")
fake.time += GitHubCheck.keyFor + 1; fake.body = reply(true, "valid", other)
got = await fake.github.ask(about: other, in: repo, by: maya); check(got == .verified && fake.asked.count == 2, "asked again after a day")
fake = Fake(200, reply(false, "unknown_key")); _ = await fake.github.ask(about: sha, in: repo, by: maya)
kept = await fake.github.remembered(other, in: repo, by: maya); check(kept == nil, "a key GitHub doesn't vouch for is never passed on")
fake = Fake(404, notFound); _ = await fake.github.ask(about: sha, in: repo, by: maya)
kept = await fake.github.remembered(other, in: repo, by: maya); check(kept == nil, "nor one it couldn't see")

print("Private, unpushed, busy or offline")
fake = Fake(404, notFound); got = await fake.ask(); _ = await fake.ask()
check(got == .unseen && fake.asked.count == 1, "private or unpushed, and not asked again straight away")
fake.time += GitHubCheck.unseenFor + 1; fake.status = 200; fake.body = reply(true, "valid")
got = await fake.ask(); check(got == .verified, "asked again later, in case it was pushed")
let reset = start.addingTimeInterval(900)
fake = Fake(403, "{}", ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(Int(reset.timeIntervalSince1970))"])
got = await fake.ask(); check(got == .limited(until: reset), "the hourly limit")
got = await fake.ask(other); check(got == .limited(until: reset) && fake.asked.count == 1, "no more questions about anything until it's over")
fake.time = reset.addingTimeInterval(1); fake.status = 200; fake.body = reply(true, "valid"); fake.headers = [:]
got = await fake.ask(); check(got == .verified, "and then it carries on")
fake = Fake(429, "{}", ["Retry-After": "30"]); got = await fake.ask(); check(got == .limited(until: start.addingTimeInterval(30)), "told to slow down")
fake = Fake(429, "{}", ["Retry-After": "99999999"]); got = await fake.ask(); check(got == .limited(until: start.addingTimeInterval(3600)), "never for more than an hour")
fake = Fake(403, "{}"); got = await fake.ask(); check(got == .unseen, "refused for some other reason")
fake = Fake(503, ""); got = await fake.ask(); check(got == .unreachable, "GitHub is down")
fake = Fake(); fake.offline = true; got = await fake.ask(); check(got == .unreachable, "offline")
fake.offline = false; fake.body = reply(true, "valid"); got = await fake.ask(); check(got == .verified, "and asked again once back online")

print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
