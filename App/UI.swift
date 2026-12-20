import SwiftUI
import MultipeerConnectivity

let mintInk = Color(red:0.22,green:0.91,blue:0.76)
let ink = Color(red:0.04,green:0.075,blue:0.125)
let panel = Color(red:0.09,green:0.14,blue:0.20)

@main struct RyadomApp: App {
    @StateObject private var link = Link()
    var body: some Scene {
        WindowGroup {
            Home().environmentObject(link).preferredColorScheme(.dark).tint(mintInk)
        }
    }
}
struct Home: View {
    @EnvironmentObject var link: Link
    @State private var nick = ""
    @State private var editing = false
    var body:some View {
        NavigationStack(path:$link.path){
            List {
                if link.name.isEmpty || editing {
                    Section {
                        Image(systemName:"bubble.left.and.bubble.right.fill").font(.system(size:52)).foregroundStyle(mintInk)
                        Text("Общайтесь без интернета").font(.title2.bold())
                        Text("Включите Wi‑Fi и Bluetooth на обоих iPhone. Разрешите доступ к локальной сети и держите приложение открытым. Ваше имя увидят люди рядом.").foregroundStyle(.secondary)
                        TextField("Ваше имя",text:$nick).textFieldStyle(.roundedBorder)
                        Button("Начать поиск"){link.start(nick);editing=false}.disabled(nick.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }.listRowBackground(panel)
                } else {
                    Section {
                        HStack {
                            Avatar(name:link.name)
                            VStack(alignment:.leading){
                                Text(link.name).bold()
                                Text(link.relay==nil ? "Мой код · "+link.tag : "Режим цепочки").font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button{nick=link.name;editing=true;link.stop()}label:{Image(systemName:"pencil")}.buttonStyle(.borderless)
                        }
                        if link.relay == nil { Toggle("Видимость рядом",isOn:Binding(get:{link.active},set:{ on in if on {link.start(link.name)} else {link.stop()} })) }
                    }.listRowBackground(panel)
                    RelayPanel()
                    if let p = link.connected {
                        Section("На связи"){
                            Button("Открыть чат"){link.path=[p.displayName]}
                            Button("Отключиться",role:.destructive){link.leave()}
                        }.listRowBackground(panel)
                    } else if link.pending != nil {
                        Section {
                            HStack{ProgressView();Text("Ждём ответа…");Spacer();Button("Отмена"){link.leave()}}
                        }.listRowBackground(panel)
                    } else if link.active {
                        Section {
                            if link.peers.isEmpty {
                                HStack {ProgressView();Text("Ищем собеседников…").foregroundStyle(.secondary)}
                            }
                            ForEach(link.peers.keys.sorted(by:{$0.displayName<$1.displayName}),id:\.self){ peer in
                                Button{link.invite(peer)}label:{
                                    HStack {
                                        Avatar(name:link.peers[peer] ?? "")
                                        Text(link.peers[peer] ?? "").foregroundStyle(.white)
                                        Text(String(peer.displayName.prefix(4))).font(.caption.monospaced()).foregroundStyle(.secondary)
                                        Spacer();Image(systemName:"plus.message.fill")
                                    }
                                }
                            }
                        } header:{Text("Рядом с вами")} footer:{Text("Сравните коды на экранах. Один из вас нажимает на имя, второй принимает приглашение.")}
                        .listRowBackground(panel)
                    }
                    Section("Чаты"){
                        if link.logs.isEmpty {Text("Здесь будет ваша переписка").foregroundStyle(.secondary)}
                        ForEach(link.logs.values.sorted(by:{($0.messages.last?.date ?? .distantPast) > ($1.messages.last?.date ?? .distantPast)})){log in
                            NavigationLink(value:log.id){
                                HStack {
                                    Avatar(name:log.name)
                                    VStack(alignment:.leading){
                                        Text((link.unread.contains(log.id) ? "● " : "")+log.name+(log.id.hasPrefix("mesh:") ? " · Цепочка" : "")).font(.headline)
                                        Text(log.messages.last?.body ?? "Новый чат").lineLimit(1).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }.listRowBackground(panel)
                }
                if !link.warning.isEmpty {Text(link.warning).foregroundStyle(.orange).listRowBackground(ink)}
            }.scrollContentBackground(.hidden).background(ink).navigationTitle("Рядом")
            .navigationDestination(for:String.self){id in Chat(id:id).id(id)}
        }
        .alert("Запрос на общение",isPresented:$link.incoming){
            Button("Принять"){link.accept()}
            Button("Отклонить",role:.cancel){link.leave()}
        }message:{ Text(link.caller+" · "+String((link.pending?.displayName ?? "").prefix(4))+" хочет открыть чат.") }
    }
}
struct Avatar:View {
    let name:String
    var body:some View {
        Text(String(name.prefix(1)).uppercased()).font(.title3.bold()).foregroundStyle(ink).frame(width:44,height:44).background(mintInk.gradient,in:Circle())
    }
}
struct Chat:View {
    let id:String
    @EnvironmentObject var link:Link
    @State private var draft=""
    var online:Bool {link.connected?.displayName == id || link.members[id] != nil}
    var messages:[Message]{link.logs[id]?.messages ?? []}
    var body: some View {
        VStack(spacing:0){
            ScrollViewReader{ proxy in
                ScrollView {
                    LazyVStack(spacing:9) {
                        if messages.isEmpty {Text("Начните разговор").foregroundStyle(.secondary).padding(.top,40)}
                        ForEach(messages){ m in
                            HStack {
                                if m.mine {Spacer(minLength:40)}
                                VStack(alignment:.trailing,spacing:4){
                                    Text(m.body).textSelection(.enabled).frame(minWidth:55,alignment:.leading)
                                    HStack(spacing:5){
                                        Text(m.date,style:.time)
                                        if m.mine {Image(systemName:m.delivered ? "checkmark.circle.fill":"clock")}
                                    }.font(.caption2).opacity(0.75)
                                }.padding(12).foregroundStyle(m.mine ? ink:Color.white)
                                .background(m.mine ? mintInk:panel,in:RoundedRectangle(cornerRadius:19))
                                .contextMenu{
                                    Button("Скопировать"){UIPasteboard.general.string=m.body}
                                    if online && m.mine && !m.delivered {Button("Повторить"){_ = link.send(m.body,to:id,retry:m.id)}}
                                }
                                if !m.mine {Spacer(minLength:40)}
                            }.id(m.id)
                        }
                        Color.clear.frame(height:1).id("end")
                    }.padding()
                }.defaultScrollAnchor(.bottom).scrollDismissesKeyboard(.interactively)
                .onChange(of:messages.count){_,_ in withAnimation{proxy.scrollTo("end",anchor:.bottom)}}
            }
            if online {
                if !link.warning.isEmpty {Text(link.warning).foregroundStyle(.orange).font(.caption)}
                if draft.count>2000 {Text("До 2000 символов").foregroundStyle(.orange)}
                HStack(alignment:.bottom){
                    TextField("Сообщение",text:$draft,axis:.vertical).lineLimit(1...5).padding(12).background(panel,in:RoundedRectangle(cornerRadius:22))
                    Button{if link.send(draft,to:id){draft=""}}label:{Image(systemName:"arrow.up.circle.fill").font(.system(size:42))}
                        .disabled(draft.count>2000 || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.padding(12)
            } else if let peer=link.peers.keys.first(where:{$0.displayName==id}),link.connected==nil {
                Button(link.pending==nil ? "Подключиться":"Ждём ответа…"){link.invite(peer)}.disabled(link.pending != nil).padding()
            } else {Text("Нет соединения · история на iPhone").font(.footnote).foregroundStyle(.secondary).padding()}
        }.onAppear{link.unread.remove(id)}.background(ink).navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.principal){VStack{Text(link.logs[id]?.name ?? "").bold();Text(online ? "На связи":"Не в сети").font(.caption).foregroundStyle(online ? mintInk:Color.gray)}}
            if link.connected?.displayName == id {ToolbarItem(placement:.topBarTrailing){Button{link.leave()}label:{Image(systemName:"phone.down.fill").foregroundStyle(.red)}}}
        }
    }
}

struct RelayPanel:View {
    @EnvironmentObject var link:Link
    @State private var room=""
    @State private var open=false
    var body:some View {
        if let relay=link.relay {
            Section {
                Label("Цепочка включена",systemImage:"point.3.connected.trianglepath.dotted").foregroundStyle(mintInk)
                Text("Мой код · "+Identity.label(relay.key.pub)).font(.caption.monospaced())
                Text("Соседей: "+String(link.neighbors)+" · Передано пакетов: "+String(link.forwarded)).font(.caption)
                if link.members.isEmpty {ProgressView("Ищем участников…")}
                ForEach(link.members.values.sorted(by:{$0.name<$1.name})){m in
                    Button{link.openMesh(m)}label:{
                        HStack{
                            Avatar(name:m.name)
                            VStack(alignment:.leading){
                                Text(m.name).foregroundStyle(.white).bold()
                                Text(m.tag).font(.caption.monospaced())
                                Text(m.hops==0 ? "Напрямую":"Через устройств: "+String(m.hops)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if link.unread.contains(m.id){Image(systemName:"circle.fill").font(.caption)}
                        }
                    }
                }
                Button("Выйти из цепочки",role:.destructive){link.endRelay();link.start(link.name);room="";open=false}
            } header:{Text("Ретрансляция")} footer:{Text("Сравните коды собеседников лично. Оставьте приложение открытым на всех телефонах. Поиск может занять до 30 секунд.")}
            .listRowBackground(panel)
        } else {
            Section {
                DisclosureGroup("Цепочка",isExpanded:$open){
                    Text("Все участники вводят одинаковый код группы. Телефоны автоматически соединяются и передают чужие пакеты. Участники видят имена и коды. Прямой чат отключится.").font(.footnote).foregroundStyle(.secondary)
                    TextField("Код группы · 8–32 знака",text:$room).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Создать код"){room=String(UUID().uuidString.replacingOccurrences(of:"-",with:"").prefix(12)).lowercased()}
                    Button("Включить цепочку"){link.beginRelay(room)}.disabled(!(8...32).contains(room.trimmingCharacters(in:.whitespacesAndNewlines).count))
                }
            }.listRowBackground(panel)
        }
    }
}
