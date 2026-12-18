import SwiftUI
import Security

private struct Login: Codable {
    let origin: String
    let token: String
    static var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"GT.Max",kSecAttrAccount as String:"bridge"]
    }
    static func read() -> Login? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item) == errSecSuccess, let d = item as? Data else {return nil}
        return try? JSONDecoder().decode(Self.self,from:d)
    }
    func save() -> Bool {
        guard let d = try? JSONEncoder().encode(self) else {return false}
        let attrs: [String:Any] = [kSecValueData as String:d,kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = SecItemUpdate(Self.query as CFDictionary, attrs as CFDictionary)
        if result == errSecItemNotFound {
            return SecItemAdd(Self.query.merging(attrs){_,b in b} as CFDictionary,nil) == errSecSuccess
        }
        return result == errSecSuccess
    }
}
private struct SettingsPanel: View {
    @State var origin = Login.read()?.origin ?? ""
    @State var token = ""
    @State var note = Login.read() == nil ? "Укажи адрес и ключ сервера MAX" : "Сохранено в связке ключей"
    var body: some View {
        Section("MAX • GT 3 Pro") {
            TextField("https://…",text:$origin).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Ключ сервера",text:$token)
            Button("Сохранить") {
                guard let u = URL(string:origin.trimmingCharacters(in:.whitespacesAndNewlines)),
                      u.scheme == "https", u.host != nil, u.user == nil, u.password == nil, u.query == nil,
                      u.fragment == nil, u.path.isEmpty || u.path == "/", !token.isEmpty,
                      token.rangeOfCharacter(from:.whitespacesAndNewlines) == nil else {note = "Проверь HTTPS-адрес и ключ";return}
                note = Login(origin:u.absoluteString,token:token).save() ? "Сохранено" : "Ошибка связки ключей"
                token = ""
            }
            Button("Удалить доступ",role:.destructive) {
                let s = SecItemDelete(Login.query as CFDictionary)
                note = s == errSecSuccess || s == errSecItemNotFound ? "Доступ удалён" : "Ошибка удаления"
                origin = "";token = ""
            }
            Text(note).font(.footnote)
        }
    }
}
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URL, completionHandler: @escaping (URLRequest?) -> Void) {completionHandler(nil)}
}
@MainActor
final class HelloFeature: WatchFeature {
    private weak var host: WatchFeatureHost?
    var watchPackages: [String] { ["org.wrist.pocketgt"] }
    func attach(to host: WatchFeatureHost) { self.host = host }
    func sections() -> AnyView { AnyView(SettingsPanel()) }
    private let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    func handle(_ m: [String: Any], from package: String) async -> Bool {
        guard watchPackages.contains(package), let b = host?.bridge(for:package), let t = m["t"] as? String,
              let n = m["n"] as? Int else { return false }
        func reply(_ data:[String:Any]) {
            var v = data
            v["t"] = "gt"; v["n"] = n
            if let d = try? JSONSerialization.data(withJSONObject:v), d.count <= 990 {b.send(v)}
            else {b.send(["t":"gt","n":n,"error":"Слишком много данных"])}
        }
        guard let login = Login.read(),var url = URL(string:login.origin) else {reply(["error":"Настрой MAX на iPhone"]);return true}
        let page = min(99,max(0,m["p"] as? Int ?? 0))
        url.appendPathComponent("chats")
        if t != "list" {
            guard ["read","send"].contains(t),let id = m["id"] as? String,Int64(id) != nil else {return false}
            url.appendPathComponent(id); url.appendPathComponent("messages")
        }
        var req = URLRequest(url:url,timeoutInterval:22)
        req.setValue("Bearer "+login.token,forHTTPHeaderField:"Authorization")
        req.setValue("true",forHTTPHeaderField:"ngrok-skip-browser-warning")
        do {
            if t == "send" {
                guard let body = m["body"] as? String, !body.isEmpty,body.count <= 140,
                      let op = m["op"] as? String,UUID(uuidString:op) != nil else {return false}
                req.httpMethod = "POST"
                req.setValue("application/json",forHTTPHeaderField:"Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject:["text":body,"operation_id":op])
            }
            let (d,r) = try await session.data(for:req)
            guard let http = r as? HTTPURLResponse, http.statusCode == 200 else {throw URLError(.badServerResponse)}
            let obj = try JSONSerialization.jsonObject(with:d)
            if t == "send" {
                guard (obj as? [String:Any])?["ok"] as? Bool == true else {throw URLError(.badServerResponse)}
                reply(["sent":true])
            } else if let rows = obj as? [[String:Any]] {
                func clip(_ s:String,_ len:Int)->String {
                    let x = String(decoding:s.utf8.prefix(len),as:UTF8.self)
                    return x.utf8.count < s.utf8.count ? x+"…" : x
                }
                if t == "list" {
                    let a = rows.dropFirst(page*3).prefix(3).map{["id":$0["id"] as? String ?? "", "title":clip($0["title"] as? String ?? "Чат",65)]}
                    reply(["items":a,"more":rows.count > (page+1)*3])
                } else {
                    let a = rows.reversed().dropFirst(page*2).prefix(2).map{ row -> String in
                        let sender = (row["mine"] as? Bool == true) ? "Я" : row["sender"] as? String ?? ""
                        let text = row["text"] as? String ?? ""
                        return clip(sender,32)+": "+clip(text.isEmpty ? "Вложение" : text,135)
                    }
                    reply(["lines":Array(a.reversed()),"more":rows.count > (page+1)*2])
                }
            } else {throw URLError(.cannotParseResponse)}
        } catch { reply(["error": t == "send" ? "Проверь отправку в MAX" : "Проверь сервер и ключ"]) }
        return true
    }
}
