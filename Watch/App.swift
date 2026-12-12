import SwiftUI
import Foundation

@main struct MaxWatchApp: App {
    var body: some Scene { WindowGroup { ProbeView() } }
}
struct ProbeView: View {
    @State private var status = "Не проверено"
    @State private var busy = false
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.largeTitle).foregroundStyle(.blue)
                Text("MAX Watch").font(.headline)
                Text("Тест подключения").font(.caption)
                Text(status).font(.footnote)
                Button("Проверить") { Task { await probe() } }.disabled(busy).tint(.blue)
            }.padding(4)
        }
    }
    @MainActor func probe() async {
        busy = true; status = "Подключение…"
        defer { busy = false }
        let session = URLSession(configuration: .ephemeral)
        var request = URLRequest(url: URL(string: "wss://ws-api.oneme.ru/websocket")!)
        request.setValue("https://web.max.ru", forHTTPHeaderField: "Origin")
        let socket = session.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil); session.invalidateAndCancel() }
        let result: String = await withCheckedContinuation { continuation in
            let gate = CompletionGate(continuation)
            socket.sendPing { error in
                gate.finish(error.map { "Ошибка: \($0.localizedDescription)" } ?? "WebSocket отвечает. Вход ещё не реализован.")
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { gate.finish("Нет ответа за 15 секунд") }
        }
        status = result
    }
}
final class CompletionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Never>?
    init(_ continuation: CheckedContinuation<String, Never>) { self.continuation = continuation }
    func finish(_ value: String) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock(); c?.resume(returning: value)
    }
}
