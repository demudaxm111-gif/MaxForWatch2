import SwiftUI
import WatchConnectivity
import YouTubeKit

final class Relay:NSObject,WCSessionDelegate,ObservableObject {
 @Published var status="Подключение…"
 override init(){
  super.init()
  if WCSession.isSupported(){ WCSession.default.delegate=self; WCSession.default.activate() }
 }
 func session(_ session:WCSession,activationDidCompleteWith state:WCSessionActivationState,error:Error?){
  DispatchQueue.main.async { self.status = state == .activated ? (session.isWatchAppInstalled ? "Часы подключены к приложению" : "Установи приложение на часы") : "Проверь подключение часов" }
 }
 func sessionDidBecomeInactive(_ session:WCSession){}
 func sessionDidDeactivate(_ session:WCSession){ session.activate() }
 func sessionWatchStateDidChange(_ session:WCSession){ self.session(session,activationDidCompleteWith:session.activationState,error:nil) }
 func session(_ session:WCSession,didReceiveMessage message:[String:Any],replyHandler:@escaping ([String:Any])->Void){
  guard let id=message["id"] as? String, id.range(of:"^[A-Za-z0-9_-]{11}$",options:.regularExpression) != nil else {replyHandler(["error":true]);return}
  Task {
   do {
    let streams=try await YouTube(videoID:id,methods:[.local]).streams
    let playable=streams.filterVideoAndAudio().filter { $0.isNativelyPlayable && $0.url.scheme == "https" && ($0.url.host?.hasSuffix(".googlevideo.com") ?? false) }
    if let stream=playable.min(by:{ abs(($0.videoResolution ?? 999)-360) < abs(($1.videoResolution ?? 999)-360) }) {
     replyHandler(["url":stream.url.absoluteString]);return
    }
   } catch {}
   replyHandler(["error":true])
  }
 }
}
@main struct PhoneApp:App {
 @StateObject var relay=Relay()
 @State private var url=""
 @State private var note=""
 var body:some Scene {
  WindowGroup {
   NavigationStack {
    Form {
     Section { Label(relay.status,systemImage:"applewatch").foregroundStyle(.orange) } footer:{Text("Оставь iPhone рядом с часами. Для просмотра нужен интернет. Некоторые ролики могут быть недоступны.")}
     Section("На часы") {
      TextField("Ссылка YouTube",text:$url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
      Button("Передать ссылку") {
       guard let id=Clip.parse(url) else {note="Проверь ссылку";return}
       do {try WCSession.default.updateApplicationContext(["clip":id]);note="Ссылка подготовлена для часов";url=""} catch {note="Открой приложение на часах"}
      }
      if !note.isEmpty { Text(note).font(.footnote) }
     }
     Section { Text("Открой WristPlay на часах. Найди ролик голосом или выбери «С iPhone». Нажми на видео для запуска.").font(.callout) }
    }.navigationTitle("WristPlay").tint(.orange)
   }.preferredColorScheme(.dark)
  }
 }
}
