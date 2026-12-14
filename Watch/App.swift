import SwiftUI
import Foundation
import Security
import ImageIO
import WatchConnectivity

struct Chat: Codable, Identifiable { let id: String; let title: String; let avatar: String? }
struct ChatPhoto: Codable, Hashable {
    let source: String?
    let key: String?
}
struct Message: Codable, Identifiable {
    let id: String
    let sender: String
    let text: String
    let photos: [String]?
    let pictures: [ChatPhoto]?
    let bridge: Int?
    let stamp: Int64?
    let mine: Bool?
    var images: [ChatPhoto] {
        pictures ?? (photos ?? []).map { ChatPhoto(source: $0, key: nil) }
    }
}
struct Ack: Decodable { let ok: Bool }
struct Outgoing: Encodable { let text: String; let operation_id: String }
struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }
struct Settings: Codable, Equatable { var address = ""; var key = "" }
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
        if settings != value && !settings.key.isEmpty { try? Offline(settings).clear() }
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
            #if targetEnvironment(simulator)
            switch ProcessInfo.processInfo.environment["SAMPLE"] {
            case "1":
                NavigationStack { Conversation(chat:Chat(id:"1",title:"Саша",avatar:nil),settings:Settings()) }
            case "2":
                NavigationStack { WallpaperPicker() }
            default: ChatsView(store:store)
            }
            #else
            ChatsView(store:store).id(store.settings.address+"|"+store.settings.key).onAppear { pairing.start(store:store) }
            #endif
        }
    }
}
enum Paper: String, CaseIterable {
    case night = "Созвездия", sea = "Волны", dusk = "Сумерки", black = "Чёрный"
    var tint: Color {
        switch self {
        case .night: return Color(red:0.39,green:0.74,blue:1)
        case .sea: return Color(red:0.34,green:0.91,blue:0.80)
        case .dusk: return Color(red:0.87,green:0.70,blue:1)
        case .black: return .white
        }
    }
    var base: Color {
        switch self {
        case .night: return Color(red:0.055,green:0.13,blue:0.25)
        case .sea: return Color(red:0.015,green:0.20,blue:0.22)
        case .dusk: return Color(red:0.22,green:0.10,blue:0.29)
        case .black: return .black
        }
    }
    var bubble: Color {
        switch self {
        case .night: return Color(red:0.10,green:0.31,blue:0.63)
        case .sea: return Color(red:0.02,green:0.35,blue:0.34)
        case .dusk: return Color(red:0.37,green:0.20,blue:0.55)
        case .black: return Color(white:0.24)
        }
    }
}
struct Stars: Shape {
    let bright:Bool
    func path(in rect:CGRect) -> Path {
        var path = Path()
        for i in 0..<62 {
            if (i % 7 == 0) != bright { continue }
            let h:Int = (i * 71 + 9) % 103
            let v:Int = (i * (i * 3 + 37) + 7) % 107
            let x:CGFloat = rect.width * CGFloat(h) / 103
            let y:CGFloat = rect.height * CGFloat(v) / 107
            let d:CGFloat = bright ? 2.3 : 1.1
            path.addEllipse(in:CGRect(x:x,y:y,width:d,height:d))
        }
        return path
    }
}
struct Waves: Shape {
    func path(in rect:CGRect) -> Path {
        var path = Path()
        let w = rect.width
        for i in 0..<12 {
            let y:CGFloat = CGFloat(i) * rect.height / 10
            path.move(to:CGPoint(x:0,y:y))
            let c1 = CGPoint(x:w*0.4,y:y-60)
            let c2 = CGPoint(x:w*0.6,y:y+30)
            path.addCurve(to:CGPoint(x:w,y:y-24),control1:c1,control2:c2)
        }
        return path
    }
}
struct Wallpaper: View {
    let paper:Paper
    var body: some View {
        ZStack {
            LinearGradient(colors:[Color.black,paper.base,Color.black],startPoint:.topLeading,endPoint:.bottomTrailing)
            if paper == .night {
                Stars(bright:true).fill(Color.white.opacity(0.48))
                Stars(bright:false).fill(Color.white.opacity(0.24))
            } else if paper != .black {
                Waves().stroke(paper.tint.opacity(0.13),lineWidth:0.8)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct WallpaperPicker:View {
    @AppStorage("wallpaper") var chosen = Paper.night.rawValue
    var body:some View {
        ScrollView {
            VStack(spacing:6) {
                ForEach(Paper.allCases,id:\.rawValue) { p in
                    Button { chosen = p.rawValue } label: {
                        HStack {
                            Text(p.rawValue).font(.headline)
                            Spacer()
                            if chosen == p.rawValue { Image(systemName:"checkmark.circle.fill").foregroundStyle(p.tint) }
                        }.padding(12).background(Wallpaper(paper:p)).clipShape(RoundedRectangle(cornerRadius:15))
                        .overlay(RoundedRectangle(cornerRadius:15).stroke(p.tint.opacity(chosen == p.rawValue ? 0.8 : 0.2)))
                    }.buttonStyle(.plain)
                }
            }.padding(2)
        }.navigationTitle("Обои")
    }
}

struct ChatsView: View {
    @ObservedObject var store: Store
    @State private var chats: [Chat] = []
    @State private var version = 0
    @State private var busy = false
    @State private var status = ""
    @AppStorage("wallpaper") private var chosen = Paper.night.rawValue
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing:5) {
                    if busy && chats.isEmpty { ProgressView() }
                    if !status.isEmpty { Text(status).font(.caption) }
                    ForEach(chats) { chat in
                        NavigationLink { Conversation(chat:chat,settings:store.settings) } label: {
                            HStack(spacing:8) {
                                Avatar(chat:chat,settings:store.settings)
                                Text(chat.title).font(.system(.headline,design:.rounded)).lineLimit(2)
                                Spacer(minLength:0)
                                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
                            }.padding(7).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:17))
                        }.buttonStyle(.plain)
                    }
                    if !store.status.isEmpty { Text(store.status).font(.caption) }
                    NavigationLink { WallpaperPicker() } label: {Label("Обои",systemImage:"photo.on.rectangle")}
                    Button { Task { await load() } } label: { Label("Обновить",systemImage:"arrow.clockwise") }.disabled(busy)
                    NavigationLink { Setup(store:store) } label: {Label("Подключение",systemImage:"link")}
                }.padding(.horizontal,2).padding(.bottom,8)
            }.background(Wallpaper(paper:Paper(rawValue:chosen) ?? .night).ignoresSafeArea())
            .task(id:version) {
                guard version > 0 else {return}
                let disk = Offline(store.settings)
                for chat in chats {
                    if Task.isCancelled {return}
                    guard let source = chat.avatar, disk.avatar(chat.id) == nil else {continue}
                    if let image = try? await Pictures.image(source,pixels:84), !Task.isCancelled {
                        try? disk.saveAvatar(image,chat.id)
                    }
                }
            }
            .navigationTitle("MAX").task(id:store.settings.address+"|"+store.settings.key) {
                if !store.settings.key.isEmpty { chats = Offline(store.settings).chats() }
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["SAMPLE"] == "0" {
                    chats = ["Саша","Друзья","Лера","Избранное","Миша"].map { Chat(id:$0,title:$0,avatar:nil) }
                    return
                }
                #endif
                if !store.settings.key.isEmpty { await load() }
            }
        }
    }
    @MainActor private func load() async {
        guard !busy else {return}; busy = true; defer { busy = false }
        let current = store.settings
        do {
            let rows:[Chat] = try await API(settings:current).request("/chats")
            guard !Task.isCancelled, store.settings == current else { return }
            chats = rows
            status = rows.isEmpty ? "Нет чатов" : ""
            do { try Offline(current).saveChats(rows); version += 1 }
            catch { status = "Не удалось сохранить список на часах" }
        } catch {
            if !Task.isCancelled { status = chats.isEmpty ? error.localizedDescription : "Сохранённые чаты · нет связи с MAX" }
        }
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
struct Bubble:View {
    let m:Message
    let settings:Settings
    let paper:Paper
    var mine:Bool { m.mine ?? (m.sender == "Я") }
    var body:some View {
        VStack(alignment:.leading,spacing:4) {
            if !mine { Text(m.sender).font(.system(.caption2,design:.rounded).weight(.semibold)).foregroundStyle(paper.tint) }
            if !m.text.isEmpty { Text(verbatim:m.text).font(.body).fixedSize(horizontal:false,vertical:true) }
            let photos = m.images
            ForEach(photos.indices,id:\.self) { i in
                NavigationLink { PhotoView(photo:photos[i],settings:settings) } label: {
                    PhotoPreview(photo:photos[i],settings:settings)
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal,10).padding(.vertical,7)
        .background(mine ? paper.bubble : Color(white:0.115).opacity(0.94),in:RoundedRectangle(cornerRadius:15))
        .padding(mine ? .leading : .trailing,14)
        .frame(maxWidth:.infinity,alignment:mine ? .trailing : .leading)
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
    @State private var composing = false
    @State private var operation = UUID().uuidString
    @State private var more = false
    @State private var historyError = ""
    @State private var jump = 0
    @State private var saved = false
    private var offline:Offline { Offline(settings) }
    @MainActor private func persist() {
        guard !settings.key.isEmpty else {return}
        do { try offline.saveMessages(messages,chat.id) }
        catch { status = "Не удалось сохранить переписку на часах" }
    }
    @AppStorage("wallpaper") private var chosen = Paper.night.rawValue
    var paper:Paper { Paper(rawValue:chosen) ?? .night }
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing:6) {
                    if more {
                        Button("Раньше") { Task { await older(reader) } }.font(.footnote).disabled(busy)
                        if !historyError.isEmpty {Text(historyError).font(.caption2)}
                    }
                    ForEach(messages) { m in
                        Bubble(m:m,settings:settings,paper:paper).id(m.id)
                    }
                    if busy && messages.isEmpty { ProgressView() }
                    if saved {
                        Button { Task { await load() } } label: {
                            Label(busy ? "Обновление…" : (messages.isEmpty ? "Повторить" : "Сохранено · обновить"),systemImage:busy ? "clock" : "arrow.clockwise")
                                .font(.caption2)
                        }.disabled(busy).buttonStyle(.plain)
                    }
                    if !status.isEmpty {Text(status).font(.footnote).foregroundStyle(.secondary)}
                    Button { composing = true } label: {
                        Label(draft.isEmpty ? "Ответить" : "Черновик",systemImage:"arrowshape.turn.up.left.fill")
                            .font(.system(.footnote,design:.rounded).weight(.medium))
                            .foregroundStyle(paper.tint)
                            .frame(maxWidth:.infinity).padding(.vertical,8)
                            .background(paper.tint.opacity(0.16),in:Capsule())
                    }.buttonStyle(.plain).disabled(busy).id("composer")
                }.padding(.horizontal,3).padding(.bottom,5)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of:jump) { _,_ in
                DispatchQueue.main.async { reader.scrollTo("composer",anchor:.bottom) }
            }
        }
        .background(Wallpaper(paper:paper).ignoresSafeArea())
        .navigationTitle(chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if messages.isEmpty && !settings.key.isEmpty {
                messages = offline.messages(chat.id)
                saved = !messages.isEmpty
                if saved { jump += 1 }
            }
            if saved || messages.isEmpty { await load() }
        }
        .sheet(isPresented:$composing) {
            NavigationStack {
                ScrollView {
                    VStack(spacing:6) {
                        NavigationLink { RussianKeyboard(draft:$draft) } label: {
                            Label("Русская клавиатура",systemImage:"keyboard").font(.footnote)
                        }
                        TextField("Ответ",text:$draft)
                        if !draft.isEmpty { Text(verbatim:draft).font(.footnote).fixedSize(horizontal:false,vertical:true) }
                        if !status.isEmpty && !messages.isEmpty { Text(status).font(.caption2) }
                        Button("Отправить") { confirm = true }.disabled(draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                            .buttonStyle(.borderedProminent).tint(.blue)
                        if busy { ProgressView() }
                    }.disabled(busy)
                }.navigationTitle(chat.title)
                .confirmationDialog("Отправить сообщение?",isPresented:$confirm) {
                    Button("Отправить") { Task { await send() } }
                    Button("Отмена",role:.cancel) {}
                }
            }.interactiveDismissDisabled(busy)
        }
        .onChange(of:draft) { _,_ in operation = UUID().uuidString }
    }
    @MainActor private func load() async {
        guard !busy else {return}; busy = true; defer { busy = false }
        do {
            var rows:[Message]
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["SAMPLE"] == "1" {
                try await Task.sleep(nanoseconds:350_000_000)
                rows = (0..<30).map { i in
                    let text = [27:"Ты уже вышел?",28:"Да, еду!",29:"Жду у парка 🌿"][i] ?? "Сообщение №" + String(i+1)
                    return Message(id:String(i),sender:i%2 == 0 ? "Я" : "Саша",text:text,photos:nil,pictures:nil,bridge:6,stamp:nil,mine:nil)
                }
            } else {
                rows = try await API(settings:settings).request("/chats/\(chat.id)/messages")
            }
            #else
            rows = try await API(settings:settings).request("/chats/\(chat.id)/messages")
            #endif
            try Task.checkCancellation()
            let shouldJump = messages.isEmpty || !saved
            messages = Offline.refreshed(messages,rows)
            saved = false
            more = rows.count >= 30 && messages.first?.stamp != nil
            status = rows.isEmpty ? "Нет сообщений" : ""
            persist()
            if shouldJump { jump += 1 }
        } catch {
            if !Task.isCancelled {
                saved = true
                status = messages.isEmpty ? "На часах нет истории. " + error.localizedDescription : "Нет связи с MAX"
            }
        }
    }
    @MainActor private func older(_ reader:ScrollViewProxy) async {
        guard !busy,let first = messages.first,let stamp = first.stamp else {return}
        busy = true; historyError = ""; defer {busy = false}
        do {
            let rows:[Message] = try await API(settings:settings).request("/chats/\(chat.id)/messages/before/\(stamp)")
            var ids = Set(messages.map(\.id))
            let earlier = rows.filter { ids.insert($0.id).inserted }
            more = rows.count >= 30 && !earlier.isEmpty && (earlier.first?.stamp ?? stamp) < stamp
            if !earlier.isEmpty {
                try Task.checkCancellation()
                messages.insert(contentsOf:earlier,at:0)
                persist()
                DispatchQueue.main.async { reader.scrollTo(first.id,anchor:.top) }
            }
        } catch { historyError = "Не загрузилось. Попробуй ещё раз." }
    }
    @MainActor private func send() async {
        guard !busy else {return}; busy = true
        do {
            let body = try JSONEncoder().encode(Outgoing(text:draft,operation_id:operation))
            let ack:Ack = try await API(settings:settings).request("/chats/\(chat.id)/messages",body:body)
            guard ack.ok else { throw Failure("Нет подтверждения") }
            draft = ""; operation = UUID().uuidString; composing = false; busy = false; await load()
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
    let settings: Settings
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
            let disk = Offline(settings)
            guard let source = chat.avatar else {bitmap = nil;return}
            bitmap = disk.avatar(chat.id)
            if let image = try? await Pictures.image(source,pixels:84), !Task.isCancelled {
                bitmap = image
                try? disk.saveAvatar(image,chat.id)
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
        .frame(maxWidth: .infinity).frame(height: 110)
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
