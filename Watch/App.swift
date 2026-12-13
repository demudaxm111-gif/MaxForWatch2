import SwiftUI
import Foundation
import Security

struct Chat: Decodable, Identifiable { let id: String; let title: String }
struct Message: Decodable, Identifiable { let id: String; let sender: String; let text: String }
struct Ack: Decodable { let ok: Bool }
struct Outgoing: Encodable { let text: String; let operation_id: String }
struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }
struct Settings: Codable { var address = ""; var key = "" }
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct API {
    let settings: Settings
    static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    func request<T: Decodable>(_ path: String, body: Data? = nil) async throws -> T {
        guard var url = URLComponents(string: settings.address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/", !settings.key.isEmpty else { throw Failure("Укажи HTTPS и ключ своего сервера") }
        url.path = path
        guard let endpoint = url.url else { throw Failure("Неверный адрес") }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
        request.setValue("Bearer " + settings.key, forHTTPHeaderField: "Authorization")
        if let body { request.httpMethod = "POST"; request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure("Нет ответа") }
        guard http.statusCode == 200 else {
            switch http.statusCode {
            case 401: throw Failure("Неверный ключ")
            case 403: throw Failure("Отправка выключена на сервере")
            case 409: throw Failure("Результат отправки неизвестен. Проверь чат.")
            case 503: throw Failure("Сервер MAX не авторизован или отключён")
            default: throw Failure("HTTP \(http.statusCode)")
            }
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
@MainActor final class Store: ObservableObject {
    @Published var settings = Settings()
    @Published var status = ""
    private let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "maxwatch.bridge", kSecAttrAccount as String: "config"]
    init() {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data, let value = try? JSONDecoder().decode(Settings.self, from: d) { settings = value }
    }
    func save(_ value: Settings) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        var code = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if code == errSecItemNotFound {
            var q = query; q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            code = SecItemAdd(q as CFDictionary, nil)
        }
        guard code == errSecSuccess else { status = "Не удалось сохранить ключ"; return }
        settings = value; status = "Сохранено"
    }
}
@main struct MaxWatchApp: App {
    @StateObject private var store = Store()
    var body: some Scene { WindowGroup { ChatsView(store: store) } }
}
struct ChatsView: View {
    @ObservedObject var store: Store
    @State private var chats: [Chat] = []
    @State private var busy = false
    @State private var status = ""
    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Подключение") { Setup(store: store) }
                Button("Обновить") { Task { await load() } }.disabled(busy)
                if busy { ProgressView() }
                if !status.isEmpty { Text(status).font(.caption) }
                ForEach(chats) { chat in
                    NavigationLink { Conversation(chat: chat, settings: store.settings) } label: { Label(chat.title, systemImage: "bubble.left.fill") }
                }
            }.navigationTitle("MAX").task(id: store.settings.address + "|" + store.settings.key) {
                chats = []
                if !store.settings.key.isEmpty { await load() }
            }
        }
    }
    @MainActor private func load() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { chats = try await API(settings: store.settings).request("/chats"); status = chats.isEmpty ? "Нет чатов" : "" }
        catch { status = error.localizedDescription }
    }
}
struct Setup: View {
    @ObservedObject var store: Store
    @State private var draft = Settings()
    var body: some View {
        Form {
            TextField("HTTPS-адрес", text: $draft.address).autocorrectionDisabled()
            SecureField("Ключ сервера", text: $draft.key)
            Button("Сохранить") { store.save(draft) }
            Text(store.status).font(.caption)
            Text("Только свой сервер. Ключ — не пароль MAX.").font(.caption2)
        }.navigationTitle("Подключение").onAppear { draft = store.settings }
    }
}
struct Conversation: View {
    let chat: Chat
    let settings: Settings
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var status = ""
    @State private var busy = false
    @State private var confirm = false
    @State private var operation = UUID().uuidString
    var body: some View {
        List {
            Button("Обновить") { Task { await load() } }.disabled(busy)
            if busy { ProgressView() }
            if !status.isEmpty { Text(status).font(.caption) }
            ForEach(messages) { m in
                VStack(alignment: .leading) { Text(m.sender).font(.caption2).foregroundStyle(.secondary); Text(m.text) }
            }
            TextField("Ответ", text: $draft).disabled(busy).onChange(of: draft) { _, _ in operation = UUID().uuidString }
            Button("Отправить") { confirm = true }.disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.navigationTitle(chat.title).task { await load() }
        .confirmationDialog("Отправить сообщение?", isPresented: $confirm) {
            Button("Отправить") { Task { await send() } }; Button("Отмена", role: .cancel) {}
        }
    }
    @MainActor private func load() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { messages = try await API(settings: settings).request("/chats/\(chat.id)/messages"); status = messages.isEmpty ? "Нет сообщений" : "" }
        catch { status = error.localizedDescription }
    }
    @MainActor private func send() async {
        guard !busy else { return }; busy = true
        do {
            let body = try JSONEncoder().encode(Outgoing(text: draft, operation_id: operation))
            let ack: Ack = try await API(settings: settings).request("/chats/\(chat.id)/messages", body: body)
            guard ack.ok else { throw Failure("Нет подтверждения") }
            draft = ""; operation = UUID().uuidString; busy = false; await load()
        } catch { status = error.localizedDescription + " · проверь чат перед повтором"; busy = false }
    }
}
