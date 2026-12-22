import Foundation

/// Asks GitHub what it makes of a commit's signature. Off unless it's turned on in Settings.
/// GitHub is told the repository's name and the commit's hash, and nothing else: no sign-in, no cookies.
actor GitHubCheck {
    struct Repository: Equatable { var owner: String; var name: String }

    enum Answer: Equatable {
        case verified
        /// This Mac checked the signature, and GitHub has verified another commit by the same key and committer.
        case knownKey
        /// GitHub knows the commit but doesn't vouch for the signature, for this reason of its own.
        case unverified(String)
        /// Private, or not pushed. GitHub answers the same for both.
        case unseen
        /// No more questions until this time.
        case limited(until: Date)
        case unreachable

        /// Whether it's worth keeping. The rest can be different a minute later.
        var isFinal: Bool {
            switch self {
            case .verified, .knownKey: true
            case .unverified(let reason): !["gpgverify_error", "gpgverify_unavailable"].contains(reason)
            default: false
            }
        }

        var isGood: Bool { self == .verified || self == .knownKey }
    }

    /// A key, and the committer it signed for. GitHub's verdict is about the two together.
    struct Signer: Hashable {
        var key: String, email: String

        /// Only for a signature this Mac has checked itself. Until then a commit merely claims to be signed with a key, and
        /// anyone can claim that. A shortened key isn't enough either, since those can be made to match.
        init?(_ signature: Signature) {
            guard [.good, .untrusted].contains(signature.verdict), !signature.email.isEmpty,
                  signature.key.hasPrefix("SHA256:") || signature.key.count >= 40 else { return nil }
            key = signature.key; email = signature.email
        }
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let shared = GitHubCheck()
    /// Someone who opens an unseen commit again soon doesn't need it looked up again.
    static let unseenFor: TimeInterval = 600
    /// Keys and emails can be taken off a GitHub account, so its word on a key is asked for again after a day.
    static let keyFor: TimeInterval = 86400

    private let send: Transport
    private let now: @Sendable () -> Date
    private var known: [String: Answer] = [:]
    private var unseen: [String: Date] = [:]
    private var signers: [Signer: Date] = [:]
    private var pausedUntil: Date?

    init(now: @escaping @Sendable () -> Date = { Date() }, send: @escaping Transport = GitHubCheck.online) {
        self.now = now; self.send = send
    }

    /// A second opinion on a good signature, or the only one on a signature this Mac can't judge. If this Mac found
    /// something wrong with it, that stands.
    static func canHelp(with signature: Signature) -> Bool {
        signature.kind != .none && [.good, .untrusted, .unchecked].contains(signature.verdict)
    }

    /// What GitHub said about it earlier, or about its key, if that still holds.
    func remembered(_ commit: String, in repo: Repository, by signer: Signer? = nil) -> Answer? {
        if let answer = known[Self.key(commit, repo)] { return answer }
        if let signer, let when = signers[signer], now().timeIntervalSince(when) < Self.keyFor { return .knownKey }
        return nil
    }

    private static func key(_ commit: String, _ repo: Repository) -> String { "\(repo.owner)/\(repo.name)/\(commit)".lowercased() }

    /// Nil if the question was dropped before there was an answer.
    func ask(about commit: String, in repo: Repository, by signer: Signer? = nil) async -> Answer? {
        guard let request = Self.request(for: commit, in: repo) else { return nil }
        let key = Self.key(commit, repo)
        if let answer = remembered(commit, in: repo, by: signer) { return answer }
        if let when = unseen[key], now().timeIntervalSince(when) < Self.unseenFor { return .unseen }
        if let until = pausedUntil, now() < until { return .limited(until: until) }
        let answer: Answer
        do {
            let (data, response) = try await send(request)
            answer = Self.read(data, response, for: commit, now: now())
        } catch {
            if Task.isCancelled { return nil }
            answer = .unreachable
        }
        if answer.isFinal { known[key] = answer }
        if let signer {
            if answer == .verified { signers[signer] = now() }
            if case .unverified = answer { signers[signer] = nil }
        }
        if answer == .unseen { unseen[key] = now() }
        if case .limited(let until) = answer { pausedUntil = until }
        return answer
    }

    static func request(for commit: String, in repo: Repository) -> URLRequest? {
        guard commit.count >= 40, commit.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let url = URL(string: "https://api.github.com/repos/\(repo.owner)/\(repo.name)/git/commits/\(commit)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Giraffe", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return request
    }

    static func read(_ data: Data, _ response: HTTPURLResponse, for commit: String, now: Date) -> Answer {
        struct Reply: Decodable {
            struct Verification: Decodable { var verified: Bool; var reason: String }
            var sha: String
            var verification: Verification
        }
        switch response.statusCode {
        case 200:
            // An answer about any other commit says nothing about this one.
            guard let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.sha.lowercased() == commit.lowercased() else { return .unreachable }
            return reply.verification.verified ? .verified : .unverified(reply.verification.reason)
        case 404, 409, 422, 451: return .unseen
        case 403, 429:
            func number(_ name: String) -> Double? { response.value(forHTTPHeaderField: name).flatMap(Double.init) }
            if let wait = number("Retry-After") { return .limited(until: now.addingTimeInterval(min(max(wait, 1), 3600))) }
            if number("X-RateLimit-Remaining") == 0, let reset = number("X-RateLimit-Reset") {
                return .limited(until: min(max(Date(timeIntervalSince1970: reset), now.addingTimeInterval(1)), now.addingTimeInterval(3600)))
            }
            return response.statusCode == 429 ? .limited(until: now.addingTimeInterval(60)) : .unseen
        default: return .unreachable
        }
    }

    /// The repository a remote's address points to, if that's on github.com.
    static func repository(at address: String) -> Repository? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        var host: Substring, path: Substring
        if let scheme = address.range(of: "://") {
            guard ["https", "http", "ssh", "git"].contains(address[..<scheme.lowerBound].lowercased()) else { return nil }
            let rest = address[scheme.upperBound...]
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            host = rest[..<slash]; path = rest[rest.index(after: slash)...]
            if let port = host.lastIndex(of: ":"), host[host.index(after: port)...].allSatisfy(\.isNumber) { host = host[..<port] }
        } else {   // git@github.com:owner/name
            guard let colon = address.firstIndex(of: ":") else { return nil }
            host = address[..<colon]; path = address[address.index(after: colon)...]
            guard !host.contains("/") else { return nil }
        }
        if let at = host.lastIndex(of: "@") { host = host[host.index(after: at)...] }
        guard ["github.com", "www.github.com", "ssh.github.com"].contains(host.lowercased()) else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        let name = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        // These end up in a web address, so nothing but what GitHub allows in a name.
        func plain(_ s: String) -> Bool { !s.isEmpty && s != "." && s != ".." && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } }
        return plain(parts[0]) && plain(name) ? Repository(owner: parts[0], name: name) : nil
    }

    /// Keeps nothing on disk and sends nothing that identifies anyone.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    static let online: Transport = { request in
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

extension GitHubCheck.Answer {
    var words: String {
        switch self {
        case .verified: "Verified by GitHub"
        case .knownKey: "Key verified by GitHub"
        case .unverified(let reason): "Not verified by GitHub, " + Self.because(reason)
        case .unseen: "GitHub can’t see this commit"
        case .limited(let until): "GitHub’s limit reached, more after \(until.formatted(date: .omitted, time: .shortened))"
        case .unreachable: "Couldn’t ask GitHub"
        }
    }

    var help: String {
        switch self {
        case .verified: "GitHub says this signature belongs to the committer, going by the keys on their account."
        case .knownKey: "This Mac checked the signature, and GitHub has verified another commit by the same key and committer, so it wasn’t asked again."
        case .unverified: "What GitHub says about this signature."
        case .unseen: "The project is private, or this commit hasn’t been pushed."
        case .limited: "Without signing in, GitHub answers about 60 questions an hour."
        case .unreachable: "Select the commit again to try again."
        }
    }

    /// GitHub's reasons, in words.
    private static func because(_ reason: String) -> String {
        switch reason {
        case "unknown_key": "it doesn’t know the key"
        case "no_user", "unknown_user": "the committer’s email has no GitHub account"
        case "unverified_email": "the committer’s email isn’t confirmed"
        case "bad_email": "the key belongs to a different email"
        case "expired_key": "the key has expired"
        case "ocsp_revoked": "the certificate was revoked"
        case "not_signing_key": "the key isn’t meant for signing"
        case "invalid", "malformed_signature", "bad_cert": "the signature isn’t valid"
        case "unsigned": "it sees no signature"
        case "unknown_signature_type": "it can’t read this kind of signature"
        case "gpgverify_error", "gpgverify_unavailable": "its checker isn’t working right now"
        default: "for a reason Giraffe doesn’t know"
        }
    }
}
