import SwiftUI
import WatchKit
import WatchConnectivity

final class LinkPhone:NSObject,ObservableObject,WCSessionDelegate {
 @Published var incoming=UserDefaults.standard.string(forKey:"incoming")
 override init(){super.init();WCSession.default.delegate=self;WCSession.default.activate()}
 func session(_ session:WCSession,activationDidCompleteWith state:WCSessionActivationState,error:Error?){
  if state == .activated {self.session(session,didReceiveApplicationContext:session.receivedApplicationContext)}
 }
 func session(_ session:WCSession,didReceiveApplicationContext context:[String:Any]){
  if let id=context["clip"] as? String,Clip.parse(id)==id {
   DispatchQueue.main.async {self.incoming=id;UserDefaults.standard.set(id,forKey:"incoming")}
  }
 }
}
struct Poster:View {
 let clip:Clip
 var body:some View {
  VStack(alignment:.leading,spacing:5){
   AsyncImage(url:URL(string:"https://i.ytimg.com/vi/"+clip.id+"/mqdefault.jpg")){image in image.resizable().scaledToFill()} placeholder:{ZStack{Color.white.opacity(0.08);Image(systemName:"play.fill").foregroundStyle(.orange)}}
   .aspectRatio(16/9,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:13))
   .overlay(alignment:.bottomTrailing){if !clip.duration.isEmpty {Text(clip.duration).font(.caption2).padding(3).background(.black.opacity(0.8),in:Capsule()).padding(4)}}
   Text(clip.title).font(.footnote.bold()).lineLimit(3)
  }
 }
}
struct Player:View {
 let clip:Clip
 @Binding var saved:[Clip]
 @State private var note=""
 @State private var busy=false
 @State private var ticket=UUID()
 var body:some View {
  ScrollView {
   Poster(clip:clip)
   Button {play()} label:{Label(busy ? "Загрузка…" : "Смотреть",systemImage:"play.fill")}.tint(.red).disabled(busy)
   if !note.isEmpty{Text(note).font(.footnote).foregroundStyle(.orange)}
   let has=saved.contains{$0.id==clip.id}
   Button(has ? "Убрать" : "В избранное"){
    if has{saved.removeAll{$0.id==clip.id}}else{saved.insert(clip,at:0)}
   }
  }.onDisappear{ticket=UUID();busy=false}
 }
 func play(){
  guard WCSession.default.isReachable else {note="Открой WristPlay на iPhone и повтори.";return}
  let t=UUID();ticket=t;busy=true;note=""
  WCSession.default.sendMessage(["id":clip.id],replyHandler:{ response in
   DispatchQueue.main.async {
    guard ticket==t else{return};busy=false;ticket=UUID()
    guard let s=response["url"] as? String,let u=URL(string:s),u.scheme=="https",u.host?.hasSuffix(".googlevideo.com")==true else{note="Нет доступного видео со звуком. Попробуй другой ролик.";return}
    guard let vc=WKExtension.shared().visibleInterfaceController else {note="Открой ролик снова.";return}
    vc.presentMediaPlayerController(with:u,options:[WKMediaPlayerControllerOptionsAutoplayKey:true]){_,_,error in
     if error != nil {DispatchQueue.main.async{note="Не удалось запустить видео. Проверь интернет."}}
    }
   }
  },errorHandler:{_ in DispatchQueue.main.async {if ticket==t {busy=false;note="Открой WristPlay на iPhone.";ticket=UUID()}}})
  DispatchQueue.main.asyncAfter(deadline:.now()+35){if ticket==t {ticket=UUID();busy=false;note="iPhone не ответил. Повтори попытку."}}
 }
}
struct Home:View {
 @StateObject private var phone=LinkPhone()
 @State private var query=""
 @State private var items=[Clip]()
 @State private var note=""
 @State private var loading=false
 @State private var saved=(try? JSONDecoder().decode([Clip].self,from:UserDefaults.standard.data(forKey:"favorites") ?? Data())) ?? []
 var body:some View {
  NavigationStack {
   ScrollView {
    LazyVStack(spacing:10){
     TextField("Название",text:$query).onSubmit{search(query)}
     Button{search(query)}label:{Label("Найти",systemImage:"magnifyingglass")}.tint(.red).disabled(loading)
     if loading {ProgressView()}
     if !note.isEmpty {Text(note).font(.footnote)}
     ForEach(items){c in row(c)}
     if let id=phone.incoming {row(Clip(id:id,title:"С iPhone"))}
     NavigationLink {ScrollView{LazyVStack{if saved.isEmpty{Text("Здесь появятся сохранённые ссылки").font(.footnote)};ForEach(saved){c in row(c)}}}.navigationTitle("Избранное")} label:{Label("Избранное",systemImage:"heart.fill")}.tint(.orange)
     if items.isEmpty && !loading {ForEach(["Путешествия","Игры","Музыка"],id:\.self){q in Button(q){query=q;search(q)}}}
    }
   }.navigationTitle("WristPlay")
  }.onChange(of:saved){_,v in UserDefaults.standard.set(try? JSONEncoder().encode(v),forKey:"favorites")}
 }
 func row(_ c:Clip)->some View {NavigationLink{Player(clip:c,saved:$saved)}label:{Poster(clip:c)}.buttonStyle(.plain)}
 func search(_ raw:String){
  let q=raw.trimmingCharacters(in:.whitespacesAndNewlines)
  guard !loading,!q.isEmpty else{return}
  note="";items=[]
  if let id=Clip.parse(q){items=[Clip(id:id,title:"Видео по ссылке")];return}
  loading=true
  Task {
   defer{loading=false}
   var u=URLComponents(string:"https://www.youtube.com/results")!
   u.queryItems=[URLQueryItem(name:"search_query",value:q),URLQueryItem(name:"hl",value:"ru")]
   do{
    var r=URLRequest(url:u.url!,timeoutInterval:20)
    r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36",forHTTPHeaderField:"User-Agent")
    let (d,_)=try await URLSession.shared.data(for:r)
    items=await Task.detached{Clip.results(String(decoding:d,as:UTF8.self))}.value
    if items.isEmpty{note="Ничего не найдено. Попробуй ссылку с iPhone."}
   } catch {note="Проверь интернет и повтори поиск."}
  }
 }
}
@main struct WatchApp:App {var body:some Scene{WindowGroup{Home()}}}
