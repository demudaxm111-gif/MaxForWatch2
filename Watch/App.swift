import SwiftUI
import Foundation
import Security
import ImageIO
import WatchConnectivity

struct Chat: Decodable, Identifiable { let id: String; let title: String; let avatar: String? }
struct ChatPhoto: Decodable, Hashable {
    let source: String?
    let key: String?
}
struct Message: Decodable, Identifiable {
    let id: String
    let sender: String
    let text: String
    let photos: [String]?
    let pictures: [ChatPhoto]?
    let bridge: Int?
    var images: [ChatPhoto] {
        pictures ?? (photos ?? []).map { ChatPhoto(source: $0, key: nil) }
    }
}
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
        let data = try await bytes(path, body: body)
        return try JSONDecoder().decode(T.self, from: data)
    }
    func bytes(_ path: String, body: Data? = nil) async throws -> Data {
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
        return data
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
    @discardableResult
    func save(_ value: Settings) -> Bool {
        let value = Settings(address: value.address.trimmingCharacters(in: .whitespacesAndNewlines),
                             key: value.key.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let url = URLComponents(string: value.address), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil, url.query == nil,
              url.fragment == nil, url.path.isEmpty || url.path == "/",
              !value.key.isEmpty else { status = "Проверь HTTPS-адрес и ключ"; return false }
        guard let data = try? JSONEncoder().encode(value) else { return false }
        var code = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if code == errSecItemNotFound {
            var q = query; q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            code = SecItemAdd(q as CFDictionary, nil)
        }
        guard code == errSecSuccess else { status = "Не удалось сохранить ключ"; return false }
        settings = value; status = "Сохранено"
        return true
    }
}
final class WatchPairing: NSObject, ObservableObject, WCSessionDelegate {
    private var store: Store?
    @MainActor func start(store: Store) {
        self.store = store
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate !== self { session.delegate = self; session.activate() }
        if session.activationState == .activated { receive(session.receivedApplicationContext) }
    }
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        let context = session.receivedApplicationContext
        DispatchQueue.main.async { self.receive(context) }
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async { self.receive(applicationContext) }
    }
    @MainActor private func receive(_ context: [String: Any]) {
        guard let id = context["setupID"] as? String, UUID(uuidString: id) != nil,
              let address = context["address"] as? String, let key = context["key"] as? String,
              let store = store else { return }
        let ok = store.save(Settings(address: address, key: key))
        store.status = ok ? "Настройки получены с iPhone" : "Не удалось принять настройки"
        try? WCSession.default.updateApplicationContext(["setupAck": id, "ok": ok])
    }
}
@main struct MaxWatchApp: App {
    @StateObject private var store = Store()
    @StateObject private var pairing = WatchPairing()
    var body: some Scene {
        WindowGroup {
            ChatsView(store: store).onAppear { pairing.start(store: store) }
        }
    }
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
                if !store.status.isEmpty { Text(store.status).font(.caption) }
                if !status.isEmpty { Text(status).font(.caption) }
                ForEach(chats) { chat in
                    NavigationLink { Conversation(chat: chat, settings: store.settings) } label: { HStack(spacing: 8) {
                            Avatar(chat: chat)
                            Text(chat.title).font(.headline).lineLimit(2)
                        } }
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
            Text("Можно вставить адрес и ключ в MAX Watch на iPhone и отправить на часы.").font(.caption2)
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
                VStack(alignment: .leading, spacing: 5) {
                    Text(m.sender).font(.caption2).foregroundStyle(.cyan)
                    if !m.text.isEmpty { Text(m.text) }
                    let photos = m.images
                    if !photos.isEmpty {
                        ForEach(photos.indices, id: \.self) { index in
                            NavigationLink {
                                PhotoView(photo: photos[index], settings: settings)
                            } label: {
                                PhotoPreview(photo: photos[index], settings: settings)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            NavigationLink {
                RussianKeyboard(draft: $draft)
            } label: {
                Label("Русская клавиатура", systemImage: "keyboard")
                    .font(.callout)
            }
            .disabled(busy)
            TextField("Ответ", text: $draft).disabled(busy).onChange(of: draft) { _, _ in operation = UUID().uuidString }
            Button("Отправить") { confirm = true }.disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.navigationTitle(chat.title).task { if messages.isEmpty { await load() } }
        .confirmationDialog("Отправить сообщение?", isPresented: $confirm) {
            Button("Отправить") { Task { await send() } }; Button("Отмена", role: .cancel) {}
        }
    }
    @MainActor private func load() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { messages = try await API(settings: settings).request("/chats/\(chat.id)/messages"); status = messages.isEmpty ? "Нет сообщений" : ""
            if let first = messages.first, (first.bridge ?? 0) < 6 {
                status = "Для фото запусти сервер 0.6 на ПК"
            }
        }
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


// Requests to a CDN never use bridge headers or persistent cookies.
enum Pictures {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 25
        config.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: config)
    }()
    static let cache: NSCache<NSString, CGImage> = {
        let memory = NSCache<NSString, CGImage>()
        memory.totalCostLimit = 5 * 1024 * 1024
        return memory
    }()

    static func image(_ photo: ChatPhoto, settings: Settings, pixels: Int) async throws -> CGImage {
        if let key = photo.key, key.count == 32, key.allSatisfy({ $0.isHexDigit }) {
            let size = pixels > 320 ? "full" : "thumb"
            let cacheKey = "\(size):\(key)" as NSString
            if let image = cache.object(forKey: cacheKey) { return image }
            do {
                let bytes = try await API(settings: settings).bytes("/media/\(key)/\(size)")
                try Task.checkCancellation()
                if let data = CGImageSourceCreateWithData(bytes as CFData, nil) {
                    return try decode(data, pixels: pixels, key: cacheKey)
                }
            } catch {
                try Task.checkCancellation()
                if photo.source == nil { throw error }
            }
        }
        guard let source = photo.source else { throw Failure("Обнови чат") }
        return try await image(source, pixels: pixels)
    }

    static func image(_ source: String, pixels: Int) async throws -> CGImage {
        guard let url = URL(string: source), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { throw Failure("Адрес фото недоступен") }
        let key = "\(pixels):\(source)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https",
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 24 * 1024 * 1024,
              let data = CGImageSourceCreateWithURL(file as CFURL, nil) else {
            throw Failure("Фото недоступно")
        }
        return try decode(data, pixels: pixels, key: key)
    }

    private static func decode(_ data: CGImageSource, pixels: Int, key: NSString) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(data, 0, options as CFDictionary) else {
            throw Failure("Не удалось открыть фото")
        }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct Avatar: View {
    let chat: Chat
    @State private var bitmap: CGImage?
    var body: some View {
        ZStack {
            Circle().fill(Color.blue.gradient)
            if let bitmap {
                Image(decorative: bitmap, scale: 1).resizable().scaledToFill()
            } else {
                Text(String(chat.title.prefix(1)).uppercased()).font(.headline).foregroundStyle(.white)
            }
        }
        .frame(width: 34, height: 34).clipShape(Circle()).accessibilityHidden(true)
        .task(id: chat.avatar) {
            bitmap = nil
            if let source = chat.avatar {
                let image = try? await Pictures.image(source, pixels: 84)
                if !Task.isCancelled { bitmap = image }
            }
        }
    }
}

struct PhotoPreview: View {
    let photo: ChatPhoto
    let settings: Settings
    @State private var bitmap: CGImage?
    @State private var failed = false
    var body: some View {
        ZStack {
            if let bitmap {
                Image(decorative: bitmap, scale: 1).resizable().scaledToFit()
            } else if failed {
                Label("Открыть фото", systemImage: "photo").font(.caption)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 132)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityLabel("Открыть фотографию")
        .task(id: photo) {
            bitmap = nil
            failed = false
            let image = try? await Pictures.image(photo, settings: settings, pixels: 320)
            if !Task.isCancelled { bitmap = image; failed = image == nil }
        }
    }
}

struct PhotoView: View {
    let photo: ChatPhoto
    let settings: Settings
    @State private var bitmap: CGImage?
    @State private var retry = 0
    @State private var failed = false
    @State private var zoom = false
    var body: some View {
        GeometryReader { area in
            if let bitmap {
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: bitmap, scale: 1).resizable().scaledToFit()
                        .frame(width: area.size.width * (zoom ? 2 : 1),
                               height: area.size.height * (zoom ? 2 : 1))
                        .onTapGesture { zoom.toggle() }
                        .accessibilityLabel("Фото. Нажми для увеличения")
                }
            } else if failed {
                VStack {
                    Text("Если фото устарело, обнови переписку").font(.caption2)
                    Button("Загрузить ещё раз") { retry += 1 }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Фото")
        .task(id: retry) {
            failed = false
            let image = try? await Pictures.image(photo, settings: settings, pixels: 880)
            if !Task.isCancelled { bitmap = image; failed = image == nil }
        }
    }
}
