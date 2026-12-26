import SwiftUI
import UniformTypeIdentifiers
import SafariServices
import QuickLook
#if canImport(FoundationModels)
import FoundationModels
#endif
enum Disk {
 static let root=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
 static func list()->[URL]{((try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []).sorted{$0.lastPathComponent<$1.lastPathComponent}}
 static func save(_ text:String)throws->URL{
  let url=root.appendingPathComponent("Запись-"+String(UUID().uuidString.prefix(6))+".txt")
  try text.write(to:url,atomically:true,encoding:.utf8);return url
 }
}
struct FileShelf:View{
 @State var pick=false
 @State var files=Disk.list()
 @State var preview:URL?
 @State var message=""
 @State var remove:URL?
 var body:some View{
  VStack{
   HStack{Button("Импорт"){pick=true};Spacer();Button{files=Disk.list()}label:{Image(systemName:"arrow.clockwise")}}.padding()
   if !message.isEmpty {Text(message).font(.footnote)}
   if files.isEmpty{Spacer();Image(systemName:"folder").font(.largeTitle);Text("Добавь файл или сохрани заметку").font(.footnote);Spacer()}
   else {
    ScrollView{
     ForEach(files,id:\.self){f in
      HStack(spacing:15){
       Button{preview=f}label:{Label(f.lastPathComponent,systemImage:"doc.fill").lineLimit(2)}.frame(maxWidth:.infinity,alignment:.leading)
       ShareLink(item:f){Image(systemName:"square.and.arrow.up")}
       Button{remove=f}label:{Image(systemName:"trash")}.foregroundColor(.red)
      }.padding().background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:13))
     }
    }.padding(.horizontal)
   }
  }.quickLookPreview($preview)
   .fileImporter(isPresented:$pick,allowedContentTypes:[.data]){result in
    do {
     let src=try result.get()
     let ok=src.startAccessingSecurityScopedResource()
     defer{if ok{src.stopAccessingSecurityScopedResource()}}
     try FileManager.default.copyItem(at:src,to:Disk.root.appendingPathComponent(src.lastPathComponent))
     files=Disk.list();message=""
    }catch{message=error.localizedDescription}
   }
   .confirmationDialog("Удалить копию из PocketOS?",isPresented:Binding(get:{remove != nil},set:{if !$0{remove=nil}}),presenting:remove){f in
    Button("Удалить "+f.lastPathComponent,role:.destructive){do{try FileManager.default.removeItem(at:f);files=Disk.list()}catch{message=error.localizedDescription}}
   }
 }
}
struct Notes:View{
 @AppStorage("draft") var text=""
 @State var status=""
 var body:some View{
  VStack {
   TextEditor(text:$text).scrollContentBackground(.hidden).font(.body)
   HStack{Text(status.isEmpty ? "Черновик сохраняется":status).font(.caption);Spacer();Button("В файлы"){do{status=try Disk.save(text).lastPathComponent}catch{status=error.localizedDescription}}.disabled(text.isEmpty)}
  }.padding()
 }
}
struct Safari:UIViewControllerRepresentable{
 let url:URL
 func makeUIViewController(context:Context)->SFSafariViewController{SFSafariViewController(url:url)}
 func updateUIViewController(_ c:SFSafariViewController,context:Context){}
}
struct Browser:View{
 @State var address=""
 @State var open=false
 @State var page=URL(string:"https://www.google.com")!
 func go(){
  let a=address.trimmingCharacters(in:.whitespacesAndNewlines)
  guard !a.isEmpty else{return}
  var query=URLComponents(string:"https://www.google.com/search")!
  query.queryItems=[URLQueryItem(name:"q",value:a)]
  let u=URL(string:a.contains("://") ? a:"https://"+a)
  if let u=u,["https","http"].contains(u.scheme ?? ""),a.contains("."),!a.contains(" "),u.host != nil {page=u}else if let q=query.url{page=q}
  open=true
 }
 var body:some View{
  ScrollView{
   VStack(spacing:20){
    Image(systemName:"safari").font(.system(size:64)).foregroundColor(.cyan)
    TextField("Адрес или запрос",text:$address).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).onSubmit(go).padding().background(.white.opacity(0.1),in:Capsule())
    Button("Открыть",action:go).buttonStyle(.borderedProminent)
    ForEach(["wikipedia.org","youtube.com","chatgpt.com"],id:\.self){host in Button(host){address=host;go()}}
   }.padding(20)
  }.sheet(isPresented:$open){Safari(url:page).ignoresSafeArea()}
 }
}
struct Shell:View{
 @EnvironmentObject var desk:Desk
 @State var input=""; @State var log="PocketOS 1.0  •  help — команды"
 func run(){
  let cmd=input.trimmingCharacters(in:.whitespacesAndNewlines)
  log+="\n$ "+cmd+"\n";input=""
  let rest=String(cmd.dropFirst(4))
  switch cmd.lowercased(){
  case "help":log+="ls · cat имя · date · echo текст · clear · apps · open имя"
  case "ls":log+=Disk.list().map(\.lastPathComponent).joined(separator:"\n")
  case "clear":log=""
  case "date":log+=Date().formatted()
  case "apps":log+=Tile.allCases.filter{!$0.extra || desk.extra.contains($0)}.map(\.rawValue).joined(separator:" • ")
  default:
   if cmd.hasPrefix("cat "),let f=Disk.list().first(where:{$0.lastPathComponent==rest}),let h=try? FileHandle(forReadingFrom:f){
    defer{try? h.close()}
    log+=String(data:h.readData(ofLength:8192),encoding:.utf8) ?? "Нужен текст UTF-8"
   }else if cmd.hasPrefix("open "),let t=Tile(rawValue:String(cmd.dropFirst(5))){desk.show(t)}
   else if cmd.hasPrefix("echo "){log+=String(cmd.dropFirst(5))}
   else {log+="Проверь команду и имя файла"}
  }
  log=String(log.suffix(16000))
 }
 var body:some View{
  VStack{
   ScrollViewReader{proxy in ScrollView{Text(log).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled);Color.clear.frame(height:1).id(1)}.onChange(of:log){_ in proxy.scrollTo(1)}}
   HStack{Text("$");TextField("help",text:$input).onSubmit(run).textInputAutocapitalization(.never).autocorrectionDisabled();Button{run()}label:{Image(systemName:"return")}}
  }.font(.system(.footnote,design:.monospaced)).padding().foregroundColor(.mint).background(.black.opacity(0.8))
 }
}
struct Assistant:View{
 @EnvironmentObject var desk:Desk
 @State var ask=""; @State var answer="Могу открыть приложения и найти файлы. Для вопросов нужен доступный на устройстве ИИ Apple или веб-чат."; @State var busy=false
 func send(){
  let q=ask.trimmingCharacters(in:.whitespacesAndNewlines)
  guard !busy,!q.isEmpty else{return};ask=""
  let s=q.lowercased()
  if s.hasPrefix("открой "),let t=Tile.allCases.first(where:{s.contains($0.rawValue.lowercased())}){desk.show(t.extra && !desk.extra.contains(t) ? .shop:t);return}
  if s.hasPrefix("найди "){let found=Disk.list().map(\.lastPathComponent).filter{$0.lowercased().contains(String(s.dropFirst(6)))};answer=found.isEmpty ? "Файл не найден":found.joined(separator:"\n");return}
  #if canImport(FoundationModels)
  if #available(iOS 26.0,*),case .available=SystemLanguageModel.default.availability {
   busy=true
   Task{@MainActor in
    defer{busy=false}
    do{let response=try await LanguageModelSession().respond(to:q);answer=response.content}
    catch{answer=error.localizedDescription}
   }
   return
  }
  #endif
  ask=q;answer="Модель Apple недоступна. Скопируй вопрос и открой ChatGPT. Автоматически ничего не отправляется."
 }
 @State var online=false
 var body:some View{
  VStack{
   ScrollView{VStack(alignment:.leading,spacing:14){Label("Помощник",systemImage:"sparkles").font(.title2.bold());Text(answer).textSelection(.enabled);if busy{ProgressView()};Button("Открыть ChatGPT"){online=true}.buttonStyle(.bordered)}}.frame(maxWidth:.infinity)
   HStack{TextField("Открой заметки",text:$ask,axis:.vertical).lineLimit(1...4);Button{send()}label:{Image(systemName:"arrow.up.circle.fill").font(.title)}.disabled(busy)}
  }.padding().sheet(isPresented:$online){Safari(url:URL(string:"https://chatgpt.com")!)}
 }
}
