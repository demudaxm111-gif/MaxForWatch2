import SwiftUI
import WatchConnectivity
import Network
import CryptoKit
import SafariServices
import Security
func hostURN(_ previous:String?) -> String {
 let prefix = "urn:uuid:"
 let raw = previous ?? ""
 let value = raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw
 let id = UUID(uuidString:value) ?? UUID()
 return prefix + id.uuidString.lowercased()
}
struct Browser:UIViewControllerRepresentable {
 let url:URL
 func makeUIViewController(context:Context)->SFSafariViewController { SFSafariViewController(url:url) }
 func updateUIViewController(_ vc:SFSafariViewController,context:Context){}
}
struct Page:Identifiable { let id = UUID(); let url:URL }
final class Relay:NSObject,ObservableObject,WCSessionDelegate {
 @Published var connected = Grant.read()?.enabled == true
 @Published var page:Page?
 @Published var status = ""
 @Published var busy = false
 @Published var models = [[String:String]]()
 var listener:NWListener?
 let prefs = UserDefaults.standard
 override init(){
  super.init()
  if WCSession.isSupported(){ WCSession.default.delegate = self; WCSession.default.activate() }
 }
 func session(_ s:WCSession, activationDidCompleteWith a:WCSessionActivationState,error:Error?){}
 func sessionDidBecomeInactive(_ s:WCSession){}
 func sessionDidDeactivate(_ s:WCSession){ s.activate() }
 func session(_ s:WCSession,didReceiveMessage message:[String:Any],replyHandler:@escaping ([String:Any])->Void) {
  Task { @MainActor in
   guard !busy,let turns = message["turns"] as? [[String:String]], turns.count % 2 == 1, turns.count <= 13,
     turns.enumerated().allSatisfy({ i,m in m.count == 2 && m["role"] == (i%2 == 0 ? "user":"assistant") && m["content"] != nil }) else {
     replyHandler(["error":"Повтори чуть позже."]); return
   }
   busy = true
   defer { busy = false }
   do {
    let grant = try await Grant.active()
    var model = prefs.string(forKey:"model") ?? ""
    if model.isEmpty { model = try await grant.models().first?["id"] ?? "" }
    let answer = try await grant.answer(turns,model:model)
    replyHandler(["answer":answer])
   } catch { replyHandler(["error":error.localizedDescription]) }
  }
 }
 @MainActor func reload() async {
  guard connected,!busy else {return}
  busy = true
  defer {busy = false}
  do {
   let grant = try await Grant.active()
   models = try await grant.models()
   if !models.contains(where:{$0["id"] == prefs.string(forKey:"model")}) { prefs.set(models.first?["id"],forKey:"model") }
   status = "Можно задавать вопросы на часах."
  } catch { status = error.localizedDescription }
 }
 func cancel() { listener?.cancel(); listener = nil; page = nil }
 func login() {
  cancel()
  status = ""
  let rand = { UUID().uuidString.replacingOccurrences(of:"-",with:"") }
  let state = rand(), nonce = rand(), verifier = rand()+rand()
  let host = hostURN(prefs.string(forKey:"host"))
  prefs.set(host,forKey:"host")
  let prior = prefs.string(forKey:"client")
  let params = NWParameters.tcp
  params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
  do {
   let server = try NWListener(using:params)
   listener = server
   server.stateUpdateHandler = { [weak self,weak server] phase in
    guard let self,let server,self.listener === server else { return }
    if case .failed = phase {self.status = "Повтори вход.";self.cancel();return}
    guard case .ready = phase, let port = server.port else {return}
    let uri = "http://127.0.0.1:\(port.rawValue)/auth/callback"
    var f = ["client_id":prior ?? "dynamic_agent_client","ext_agent_host_id":host,"response_type":"code","redirect_uri":uri,"scope":"openid profile email offline_access resource.invoke "+scopeName,"resource":resource,"state":state,"nonce":nonce,"code_challenge_method":"S256","code_challenge":b64(Data(SHA256.hash(data:Data(verifier.utf8))))]
    if prior == nil { f["agent_name_hint"] = "Искра" }
    if Grant.read()?.enabled == false { f["prompt"] = "consent" }
    self.page = Page(url:URL(string:accounts+"authorize?"+form(f))!)
   }
   server.newConnectionHandler = { [weak self,weak server] conn in
    conn.start(queue:.main)
    func receive(_ prefix:Data) {
     conn.receive(minimumIncompleteLength:1,maximumLength:16384) { chunk,_,complete,error in
     guard let chunk, error == nil, prefix.count + chunk.count <= 32768 else {conn.cancel();return}
     let data = prefix + chunk
     guard data.range(of:Data([13,10])) != nil else {
      if complete {conn.cancel()} else {receive(data)}
      return
     }
     guard let self,let server,self.listener === server,let port = server.port,
       let path = String(decoding:data,as:UTF8.self).split(separator:" ").dropFirst().first,
       let url = URLComponents(string:String(path)),url.path == "/auth/callback",
       let items = url.queryItems else {conn.cancel();return}
     func field(_ key:String)->String? { items.first(where:{$0.name == key})?.value }
     guard field("state") == state else {conn.cancel();return}
     conn.send(content:Data("HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nВернись в Искру.".utf8),completion:.contentProcessed{_ in conn.cancel()})
     self.cancel()
     guard let code = field("code"),let client = field("client_id") ?? prior,client != "dynamic_agent_client",prior == nil || prior == client else {self.status = "Вход отменён.";return}
     let uri = "http://127.0.0.1:\(port.rawValue)/auth/callback"
     Task { @MainActor in
      self.busy = true
      do {
       let o = try object(await post(["grant_type":"authorization_code","client_id":client,"code":code,"code_verifier":verifier,"redirect_uri":uri,"resource":resource]))
       let sub = try await checkID(o["id_token"] as? String ?? "",client,nonce)
       if let old = self.prefs.string(forKey:"sub"),old != sub {throw invalid}
       let g = try Grant(o,client:client,subject:sub)
       try g.save()
       self.prefs.set(client,forKey:"client")
       self.prefs.set(sub,forKey:"sub")
       self.connected = g.enabled
       self.status = g.enabled ? "Загрузка моделей…" : "Разреши доступ к тарифу при входе."
      } catch { self.status = error.localizedDescription }
      self.busy = false
      await self.reload()
     }
    }
   }
   receive(Data())
   }
   server.start(queue:.main)
   DispatchQueue.main.asyncAfter(deadline:.now()+600) { [weak server] in
    if let server,self.listener === server { self.cancel();self.status = "Время входа истекло." }
   }
  } catch { status = error.localizedDescription }
 }
 @MainActor func logout() async {
  busy = true
  defer {busy = false}
  if let g = Grant.read(),!g.refresh.isEmpty {
   do { _ = try await post(["token":g.refresh,"token_type_hint":"refresh_token","client_id":g.client],path:"oauth/revoke") }
   catch {status = "Нет связи. Повтори выход.";return}
  }
  SecItemDelete(Grant.query as CFDictionary)
  connected = false
  models = []
  prefs.removeObject(forKey:"model")
  status = "Выполнен выход."
 }
}
@main struct IskraApp:App {
 @StateObject var link = Relay()
 @AppStorage("model") var model = ""
 var body: some Scene {
  WindowGroup {
   NavigationStack {
    List {
     Section {
      VStack(alignment:.leading,spacing:12) {
       Image(systemName:"sparkles").font(.largeTitle).foregroundStyle(.mint)
       Text("ChatGPT на запястье").font(.title2.bold())
       Text("Личный клиент для Apple Watch. Вопрос и контекст диалога отправляются через этот iPhone в OpenAI. Нужен iPhone рядом.").foregroundStyle(.secondary)
      }.padding(.vertical,8)
     }
     Section {
      if link.connected {
       Label("Используется тариф ChatGPT",systemImage:"checkmark.circle.fill").foregroundStyle(.mint)
       if !link.models.isEmpty {
        Picker("Модель",selection:$model) {
         ForEach(link.models,id:\.self) { m in Text(m["name"] ?? "").tag(m["id"] ?? "") }
        }
       }
       Button("Обновить модели") { Task { await link.reload() } }
      } else {
       Text("Разреши использование тарифа при входе. Применяются лимиты ChatGPT. История с сайта не переносится.")
       Button("Продолжить с ChatGPT") { link.login() }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
      }
      if link.busy { ProgressView() }
      if !link.status.isEmpty {Text(link.status).font(.footnote)}
      Link("Управление лимитами",destination:URL(string:"https://chatgpt.com/settings/usage")!)
      if Grant.read() != nil {
       Button("Выйти",role:.destructive) { Task { await link.logout() } }
      }
     }.disabled(link.busy)
    }.navigationTitle("Искра").tint(.mint)
   }.preferredColorScheme(.dark)
   .sheet(item:$link.page,onDismiss:{ link.cancel() }) { page in Browser(url:page.url) }
   .task { await link.reload() }
  }
 }
}
