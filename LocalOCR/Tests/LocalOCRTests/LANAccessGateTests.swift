import Foundation
import Testing
@testable import LocalOCRCore

@Suite("LAN access code")
struct LANAccessGateTests {
    let code = "482913"

    func head(_ target: String, cookie: String? = nil) -> String {
        "GET \(target) HTTP/1.1\r\nHost: 192.168.1.5:8766\r\n" + (cookie.map { "Cookie: \($0)\r\n" } ?? "") + "\r\n"
    }

    @Test func noCodeAsks() {
        #expect(LANAccessGate.decide(head: head("/"), code: code) == .ask(path: "/", wrong: false))
        #expect(LANAccessGate.decide(head: head("/api/ocr"), code: code) == .ask(path: "/api/ocr", wrong: false))
    }

    @Test func rightCodeInAddressIsRememberedAndStripped() {
        #expect(LANAccessGate.decide(head: head("/?code=482913"), code: code) == .remember(location: "/"))
        #expect(LANAccessGate.decide(head: head("/batch?tab=pdf&code=482913"), code: code) == .remember(location: "/batch?tab=pdf"))
        let data = LANAccessGate.response(for: .remember(location: "/"), code: code)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 303"))
        #expect(text.contains("Set-Cookie: localocr_code=482913; Path=/"))
        #expect(text.contains("HttpOnly"))
    }

    @Test func wrongCodeAsksAgain() {
        #expect(LANAccessGate.decide(head: head("/?code=000000"), code: code) == .ask(path: "/", wrong: true))
        #expect(LANAccessGate.decide(head: head("/?code=4829"), code: code) == .ask(path: "/", wrong: true))
    }

    @Test func cookieAllows() {
        #expect(LANAccessGate.decide(head: head("/upload", cookie: "a=1; localocr_code=482913"), code: code) == .allow)
        #expect(LANAccessGate.decide(head: head("/upload", cookie: "localocr_code=111111"), code: code) == .ask(path: "/upload", wrong: false))
        #expect(LANAccessGate.decide(head: head("/upload", cookie: "xlocalocr_code=482913"), code: code) == .ask(path: "/upload", wrong: false))
    }

    @Test func askPageEscapesPathAndSaysUnauthorized() {
        let text = String(decoding: LANAccessGate.response(for: .ask(path: "/\"><script>", wrong: true), code: code), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 401"))
        #expect(!text.contains("<script>"))
        #expect(text.contains("访问码不对"))
    }

    @Test func codesAreSixDigits() {
        for _ in 0..<50 {
            let c = LANAccessGate.newCode()
            #expect(c.count == 6 && c.allSatisfy(\.isNumber))
        }
    }

    @Test func headCompleteness() {
        #expect(!LANAccessGate.isComplete(Data("GET / HTTP/1.1\r\nHost: x\r\n".utf8)))
        #expect(LANAccessGate.isComplete(Data("GET / HTTP/1.1\r\nHost: x\r\n\r\n".utf8)))
    }
}
