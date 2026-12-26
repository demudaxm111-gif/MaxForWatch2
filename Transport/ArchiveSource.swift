import Foundation
import CryptoKit
import Security
import Network

struct LocalPair: Decodable, Sendable {
    let host: String
    let port: Int
    let token: String
    let pin: String
}

private final class PinnedServer: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let pair: LocalPair
    init(_ value: LocalPair) { pair = value; super.init() }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == pair.host, space.port == pair.port,
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let hash = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        guard hash == pair.pin,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class ArchiveSource {
    private let endpoint: URL
    private let session: URLSession
    private let token: String
    private struct Request: Encodable { let file: String; let offset: UInt64; let size: Int }
    init(_ pair: LocalPair) throws {
        guard let ip = IPv4Address(pair.host), (1...65535).contains(pair.port),
              pair.token.count == 64, pair.pin.count == 64,
              (pair.token + pair.pin).allSatisfy({ $0.isHexDigit && $0.isASCII }),
              let url = URL(string: "https://\(pair.host):\(pair.port)/read") else {
            throw URLError(.badURL)
        }
        let b = Array(ip.rawValue)
        guard b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) ||
              (b[0] == 192 && b[1] == 168) else { throw URLError(.badURL) }
        endpoint = url
        token = pair.token
        let config = URLSessionConfiguration.ephemeral
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.allowsCellularAccess = false
        config.timeoutIntervalForRequest = 8
        session = URLSession(configuration: config, delegate: PinnedServer(pair), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    func read(_ file: String, offset: UInt64, size: Int) async throws -> Data {
        guard (1...1048576).contains(size), offset <= UInt64.max - UInt64(size) else {
            throw URLError(.badURL)
        }
        var r = URLRequest(url: endpoint)
        r.httpMethod = "POST"
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(Request(file: file, offset: offset, size: size))
        let (bytes, reply) = try await session.data(for: r)
        guard (reply as? HTTPURLResponse)?.statusCode == 200, bytes.count == size else {
            throw URLError(.badServerResponse)
        }
        return bytes
    }
}
