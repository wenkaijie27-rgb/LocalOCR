import Foundation

/// Access code for the LAN web page. The bridge in `LANProxyServer` reads the head of the first request on
/// each connection and lets it through only with the code, from `?code=` (then remembered in a cookie) or the cookie.
public enum LANAccessGate {
    public static let cookieName = "localocr_code"

    public enum Decision: Equatable, Sendable {
        case allow
        /// Right code in the address: set the cookie and send the browser to the same page without it.
        case remember(location: String)
        /// No code or a wrong one: show the code page.
        case ask(path: String, wrong: Bool)
    }

    /// Six digits, from the system's secure random source.
    public static func newCode() -> String {
        var rng = SystemRandomNumberGenerator()
        return String(format: "%06d", Int.random(in: 0..<1_000_000, using: &rng))
    }

    /// True once `head` holds a whole request head (request line and headers).
    public static func isComplete(_ head: Data) -> Bool {
        head.range(of: Data("\r\n\r\n".utf8)) != nil
    }

    public static func decide(head: String, code: String) -> Decision {
        let lines = head.components(separatedBy: "\r\n")
        let target = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        var comps = URLComponents(string: target) ?? URLComponents()
        let path = comps.path.isEmpty ? "/" : comps.path

        let cookieHeader = lines.dropFirst()
            .first { $0.lowercased().hasPrefix("cookie:") }
            .map { String($0.dropFirst("cookie:".count)) } ?? ""
        let cookies = cookieHeader.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        if cookies.contains(where: { $0.hasPrefix(cookieName + "=") && same(String($0.dropFirst(cookieName.count + 1)), code) }) {
            return .allow
        }

        if let given = comps.queryItems?.first(where: { $0.name == "code" })?.value {
            if same(given.trimmingCharacters(in: .whitespaces), code) {
                comps.queryItems = comps.queryItems?.filter { $0.name != "code" }
                if comps.queryItems?.isEmpty == true { comps.queryItems = nil }
                let query = comps.percentEncodedQuery.map { "?" + $0 } ?? ""
                return .remember(location: path + query)
            }
            return .ask(path: path, wrong: true)
        }
        return .ask(path: path, wrong: false)
    }

    /// Compares in constant time for equal lengths.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count, !y.isEmpty else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    public static func response(for decision: Decision, code: String) -> Data {
        switch decision {
        case .allow:
            return Data()
        case .remember(let location):
            let head = "HTTP/1.1 303 See Other\r\nLocation: \(location)\r\n"
                + "Set-Cookie: \(cookieName)=\(code); Path=/; Max-Age=2592000; HttpOnly; SameSite=Lax\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n"
            return Data(head.utf8)
        case .ask(let path, let wrong):
            let escapedPath = path.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;")
            let note = wrong ? "<p class=err>访问码不对，请再看一下 Mac 上的设置。<br>Wrong code.</p>" : ""
            let body = """
            <!doctype html><html lang="zh"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
            <title>Picktype</title><style>
            body{font:16px -apple-system,system-ui,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center;margin:0;background:#1d1d1f;color:#f5f5f7}
            form{background:#2c2c2e;padding:24px;border-radius:14px;width:min(320px,86vw)}
            h1{font-size:20px;margin:0 0 8px}p{color:#a1a1a6;font-size:14px;margin:0 0 16px}.err{color:#ff9f0a}
            input{font-size:24px;letter-spacing:6px;width:100%;box-sizing:border-box;padding:10px;border-radius:10px;border:1px solid #48484a;background:#1c1c1e;color:#fff;text-align:center}
            button{margin-top:12px;width:100%;padding:10px;border:0;border-radius:10px;background:#ffd60a;font-size:16px;font-weight:600}
            </style></head><body><form method="get" action="\(escapedPath)">
            <h1>输入访问码</h1><p>访问码在 Mac 上 Picktype 的「设置 › 局域网服务」里。<br>Enter the access code shown in Picktype settings on the Mac.</p>
            \(note)<input name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="6" autofocus>
            <button type="submit">进入 · Continue</button></form></body></html>
            """
            let bodyData = Data(body.utf8)
            let head = "HTTP/1.1 401 Unauthorized\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
                + "Content-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
            return Data(head.utf8) + bodyData
        }
    }
}
