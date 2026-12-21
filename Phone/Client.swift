import Foundation
import Security
import WatchConnectivity

enum Vault {
    static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"WristAI.Giga",kSecAttrAccount as String:"personal"]
    }
    static func read()->String? {
        var q=query
        q[kSecReturnData as String]=true
        var item:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item)==errSecSuccess,let d=item as? Data else{return nil}
        return String(data:d,encoding:.utf8)
    }
    static func save(_ key:String)->Bool {
        let v=[kSecValueData as String:Data(key.utf8),kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as [String:Any]
        let status=SecItemUpdate(query as CFDictionary,v as CFDictionary)
        if status==errSecItemNotFound {
            return SecItemAdd(query.merging(v){_,b in b} as CFDictionary,nil)==errSecSuccess
        }
        return status==errSecSuccess
    }
    static func remove()->Bool {
        let status=SecItemDelete(query as CFDictionary)
        return status==errSecSuccess || status==errSecItemNotFound
    }
}
final class APITrust:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
    func urlSession(_ session:URLSession,didReceive challenge:URLAuthenticationChallenge,completionHandler:@escaping(URLSession.AuthChallengeDisposition,URLCredential?)->Void){
        let p=challenge.protectionSpace
        guard p.authenticationMethod==NSURLAuthenticationMethodServerTrust,
              ["ngw.devices.sberbank.ru","api.giga.chat"].contains(p.host),
              let trust=p.serverTrust, let data=Data(base64Encoded:Root.der),
              let anchor=SecCertificateCreateWithData(nil,data as CFData),
              SecTrustSetPolicies(trust,SecPolicyCreateSSL(true,p.host as CFString))==errSecSuccess,
              SecTrustSetAnchorCertificates(trust,[anchor] as CFArray)==errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true)==errSecSuccess,
              SecTrustEvaluateWithError(trust,nil) else {
            completionHandler(.cancelAuthenticationChallenge,nil);return
        }
        completionHandler(.useCredential,URLCredential(trust:trust))
    }
}
actor Giga {
    static let shared=Giga()
    let session=URLSession(configuration:.ephemeral,delegate:APITrust(),delegateQueue:nil)
    var busy=false
    func post(_ url:String,_ auth:String,_ body:Data,oauth:Bool)async throws->Data {
        var request=URLRequest(url:URL(string:url)!,timeoutInterval:oauth ? 10:30)
        request.httpMethod="POST"
        request.httpBody=body
        request.setValue(auth,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue(oauth ? "application/x-www-form-urlencoded":"application/json",forHTTPHeaderField:"Content-Type")
        if oauth {request.setValue(UUID().uuidString,forHTTPHeaderField:"RqUID")}
        let (data,response)=try await session.data(for:request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200:return data
        case 400,401,403:throw Problem.auth
        case 402:throw Problem.quota
        case 429:throw Cooldown(seconds:30)
        default:throw Problem.failed
        }
    }
    func token(_ key:String)async throws->String {
        let data=try await post("https://ngw.devices.sberbank.ru:9443/api/v2/oauth","Basic "+key,Data("scope=GIGACHAT_API_PERS".utf8),oauth:true)
        guard let json=try JSONSerialization.jsonObject(with:data) as? [String:Any],let access=json["access_token"] as? String,!access.isEmpty else {throw Problem.auth}
        return access
    }
    func answer(_ q:Query)async throws->String {
        guard q.valid else {throw Problem.invalid}
        guard !busy else {throw Cooldown(seconds:5)}
        guard let key=Vault.read() else {throw Problem.setup}
        busy=true;defer{busy=false}
        let access=try await token(key)
        try Task.checkCancellation()
        let data=try await post("https://api.giga.chat/v1/chat/completions","Bearer "+access,try q.body(),oauth:false)
        return try Query.parse(data)
    }
}
enum Client {
    static func reply(_ q:Query)async throws->String { try await Giga.shared.answer(q) }
}
final class Bridge:NSObject,ObservableObject,WCSessionDelegate {
    @Published var status="Подключаем часы…"
    override init(){
        super.init()
        if WCSession.isSupported(){WCSession.default.delegate=self;WCSession.default.activate()}
        else {status="Часы недоступны"}
    }
    func session(_ s:WCSession,activationDidCompleteWith state:WCSessionActivationState,error:Error?){
        DispatchQueue.main.async{self.status=state != .activated ? "Проверь связь с часами":s.isWatchAppInstalled ? "Приложение на часах установлено":"Установи WristAI на часы"}
    }
    func sessionWatchStateDidChange(_ s:WCSession){session(s,activationDidCompleteWith:s.activationState,error:nil)}
    func sessionDidBecomeInactive(_ s:WCSession){}
    func sessionDidDeactivate(_ s:WCSession){s.activate()}
    func session(_ s:WCSession,didReceiveMessageData data:Data,replyHandler:@escaping(Data)->Void){
        guard data.count<=60000,let q=try? JSONDecoder().decode(Query.self,from:data),q.valid else{replyHandler(Response(error:Problem.invalid.rawValue).data);return}
        Task {
            do {
                let text=try await Client.reply(q)
                replyHandler(Response(text:text).data)
            } catch let e as Cooldown {replyHandler(Response(seconds:e.seconds).data)}
            catch {replyHandler(Response(error:(error as? Problem)?.rawValue ?? Problem.offline.rawValue).data)}
        }
    }
}