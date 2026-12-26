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

import Foundation
import Metal

// Bounded, single-flight staging for raw archive reads. The consumer gets a
// private buffer only after every chunk has arrived. No texture interpretation.
actor ArchiveStaging {
    enum Failure: Error { case badRange, busy, allocation, command }
    private let source: ArchiveSource
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var active = false
    private let ceiling = 32 * 1024 * 1024
    init(source: ArchiveSource, device: MTLDevice) throws {
        guard let q = device.makeCommandQueue() else { throw Failure.allocation }
        self.source = source
        self.device = device
        self.queue = q
    }

    func load(file: String, offset: UInt64, length: Int) async throws -> MTLBuffer {
        guard !active else { throw Failure.busy }
        guard length > 0, length <= ceiling, offset <= UInt64.max - UInt64(length) else {
            throw Failure.badRange
        }
        active = true
        defer { active = false }
        let stride = min(1048576, (length + 3) & ~3)
        guard let shared = device.makeBuffer(length: stride, options: .storageModeShared),
              let dest = device.makeBuffer(length: (length + 3) & ~3, options: .storageModePrivate)
        else { throw Failure.allocation }
        var pos = 0
        while pos < length {
            try Task.checkCancellation()
            let n = min(stride, length - pos)
            let chunk = try await source.read(file, offset: offset + UInt64(pos), size: n)
            let aligned = (n + 3) & ~3
            guard chunk.count == n else { throw Failure.badRange }
            chunk.copyBytes(to: shared.contents().assumingMemoryBound(to: UInt8.self), count: n)
            if aligned != n {
                memset(shared.contents().advanced(by: n), 0, aligned - n)
            }
            guard let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder()
            else { throw Failure.command }
            blit.copy(from: shared, sourceOffset: 0, to: dest, destinationOffset: pos, size: aligned)
            blit.endEncoding()
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                cb.addCompletedHandler { result in
                    if result.status == .completed { done.resume() }
                    else { done.resume(throwing: Failure.command) }
                }
                cb.commit()
            }
            pos += n
        }
        try Task.checkCancellation()
        return dest
    }
}
