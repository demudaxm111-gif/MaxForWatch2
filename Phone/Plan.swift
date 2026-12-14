import Foundation
import Security
import CryptoKit

typealias Obj = [String:Any]
struct Issue: LocalizedError {
    let errorDescription: String?
    init(_ text:String) { errorDescription = text }
}
let invalid = Issue("Не удалось проверить вход. Повтори вход в ChatGPT.")
let scopeName = "chatgpt.tokens.use.direct"
let resource = "https://api.openai.com/v1"
let accounts = "https://auth.openai.com/api/accounts/"
let http = URLSession(configuration:.ephemeral)

func form(_ fields:[String:String]) -> String {
    fields.map { key,value in
        key + "=" + value.addingPercentEncoding(withAllowedCharacters:CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))!
    }.joined(separator:"&")
}
func dataFor(_ request:URLRequest) async throws -> Data {
    let (data, response) = try await http.data(for:request)
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200: return data
    case 401,400: throw Issue("Запрос отклонён. Проверь вход и выбранную модель на iPhone.")
    case 403: throw Issue("Проверь доступ к тарифу в ChatGPT.")
    case 429: throw Issue("Достигнут лимит. Проверь использование тарифа на iPhone.")
    default: throw Issue("Сервис временно недоступен.")
    }
}
func object(_ data:Data) throws -> Obj {
    guard let json = try JSONSerialization.jsonObject(with:data) as? Obj else { throw invalid }
    return json
}
func post(_ fields:[String:String], path:String = "oauth/token") async throws -> Data {
    var r = URLRequest(url:URL(string:accounts+path)!)
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
    r.httpBody = Data(form(fields).utf8)
    return try await dataFor(r)
}
func b64(_ d:Data) -> String {
    d.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
}
func unpack(_ text:String) throws -> Data {
    let t = text.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
    guard let data = Data(base64Encoded:t + String(repeating:"=",count:(4-t.count%4)%4)) else { throw invalid }
    return data
}
func der(_ tag:UInt8, _ content:Data) -> Data {
    let n = content.count
    let size:[UInt8] = n<128 ? [UInt8(n)] : [130,UInt8(n>>8),UInt8(n&255)]
    return Data([tag]+size) + content
}
func integer(_ n:String) throws -> Data {
    let raw = try unpack(n)
    return der(2,(raw.first ?? 0) >= 128 ? Data([0])+raw : raw)
}
func checkID(_ token:String, _ client:String, _ nonce:String) async throws -> String {
    let p = token.components(separatedBy:".")
    guard p.count == 3 else { throw invalid }
    let h = try object(unpack(p[0]))
    let keys = try object(await dataFor(URLRequest(url:URL(string:"https://auth.openai.com/.well-known/jwks.json")!)))
    guard h["alg"] as? String == "RS256", let kid = h["kid"] as? String,
          let key = (keys["keys"] as? [Obj])?.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
          let n = key["n"] as? String, let e = key["e"] as? String else { throw invalid }
    let raw = try der(48, integer(n)+integer(e))
    let attrs:[CFString:Any] = [kSecAttrKeyType:kSecAttrKeyTypeRSA,kSecAttrKeyClass:kSecAttrKeyClassPublic]
    guard let pub = SecKeyCreateWithData(raw as CFData,attrs as CFDictionary,nil),
          SecKeyVerifySignature(pub,.rsaSignatureMessagePKCS1v15SHA256,Data((p[0]+"."+p[1]).utf8) as CFData,try unpack(p[2]) as CFData,nil)
          else { throw invalid }
    let c = try object(unpack(p[1]))
    guard c["iss"] as? String == "https://auth.openai.com", c["nonce"] as? String == nonce,
          c["aud"] as? String == client || (c["aud"] as? [String])?.contains(client) == true,
          (c["exp"] as? Double ?? 0) > Date().timeIntervalSince1970, let sub = c["sub"] as? String else { throw invalid }
    return sub
}

struct Grant:Codable {
    let client, subject, access, refresh, scope:String
    let expiry:Date
    init(_ obj:Obj, client:String, subject:String, old:Grant? = nil) throws {
        guard let a = obj["access_token"] as? String,
              let seconds = obj["expires_in"] as? Double else { throw invalid }
        self.client = client
        self.subject = subject
        access = a
        expiry = Date().addingTimeInterval(seconds)
        refresh = obj["refresh_token"] as? String ?? old?.refresh ?? ""
        scope = obj["scope"] as? String ?? old?.scope ?? ""
    }
    var enabled:Bool { scope.split(separator:" ").contains(Substring(scopeName)) }
    static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"IskraPlan",kSecAttrAccount as String:"local"]
    }
    static func read() -> Grant? {
        var q = query
        q[kSecReturnData as String] = true
        var item:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item) == errSecSuccess,let d = item as? Data else { return nil }
        return try? JSONDecoder().decode(Grant.self,from:d)
    }
    func save() throws {
        let v:[String:Any] = [kSecValueData as String:try JSONEncoder().encode(self),kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(Self.query as CFDictionary,v as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.query.merging(v){_,new in new} as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw Issue("Не удалось сохранить вход на iPhone.") }
    }
    static func active() async throws -> Grant {
        guard var g = read() else { throw Issue("Сначала войди в Искру на iPhone.") }
        if g.expiry.timeIntervalSinceNow < 90 {
            guard !g.refresh.isEmpty else { throw invalid }
            let reply = try object(await post(["grant_type":"refresh_token","client_id":g.client,"refresh_token":g.refresh,"resource":resource]))
            g = try Grant(reply,client:g.client,subject:g.subject,old:g)
            try g.save()
        }
        guard g.enabled else { throw Issue("Разреши использование тарифа ChatGPT на iPhone.") }
        return g
    }
    func request(_ path:String) -> URLRequest {
        var r = URLRequest(url:URL(string:resource+path)!,timeoutInterval:45)
        r.setValue("Bearer "+access,forHTTPHeaderField:"Authorization")
        return r
    }
    func models() async throws -> [[String:String]] {
        let result = try object(await dataFor(request("/models")))
        let list = (result["models"] as? [Obj] ?? []).compactMap { m -> [String:String]? in
            guard m["visibility"] as? String == "list", let id = m["slug"] as? String else { return nil }
            return ["id":id,"name":m["display_name"] as? String ?? id]
        }
        guard !list.isEmpty else { throw Issue("Нет доступных моделей. Проверь тариф.") }
        return list
    }
    func answer(_ turns:[[String:String]],model:String) async throws -> String {
        var r = request("/responses")
        r.httpMethod = "POST"
        r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        r.setValue("text/event-stream",forHTTPHeaderField:"Accept")
        let instruction = ["role":"developer","content":"Ты отвечаешь на Apple Watch. Отвечай кратко, обычно до 70 слов, без разметки. Используй язык вопроса."]
        let body:Obj = ["model":model,"store":false,"stream":true,"input":[instruction]+turns]
        r.httpBody = try JSONSerialization.data(withJSONObject:body)
        let stream = String(decoding:try await dataFor(r),as:UTF8.self)
        var text = ""
        for line in stream.components(separatedBy:.newlines) where line.hasPrefix("data:") {
            guard let item = try? object(Data(line.dropFirst(5).utf8)) else { continue }
            switch item["type"] as? String {
            case "response.output_text.delta","response.refusal.delta": text += item["delta"] as? String ?? ""
            case "response.completed":
                if !text.isEmpty { return text.count > 4000 ? String(text.prefix(3999))+"…" : text }
            default: break
            }
        }
        throw Issue("Не получен полный ответ. Попробуй более короткий вопрос.")
    }
}
