import SwiftUI
import MultipeerConnectivity

let mintInk = Color(red:0.22,green:0.91,blue:0.76)
let ink = Color(red:0.04,green:0.075,blue:0.125)
let panel = Color(red:0.09,green:0.14,blue:0.20)

@main struct RyadomApp: App {
    @StateObject private var link = Link()
    init(){
        if #unavailable(iOS 16.0) {
            UITableView.appearance().backgroundColor = .clear
            UITableViewCell.appearance().backgroundColor = .clear
        }
    }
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
        NavigationView {
            List {
                if link.name.isEmpty || editing {
                    Section {
                        Image(systemName:"bubble.left.and.bubble.right.fill").font(.system(size:52)).foregroundStyle(mintInk)
                        Text("Общайтесь без интернета").font(.title2.bold())
                        Text("Включите Wi‑Fi и Bluetooth на обоих iPhone. Разрешите доступ к локальной сети и держите приложение открытым. Ваше имя увидят люди рядом.").foregroundStyle(.secondary)
                        TextField("Ваше имя",text:$nick).textFieldStyle(.roundedBorder)
                        Button("Начать поиск"){link.start(nick);editing=false}.disabled(nick.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }.listRowBackground(Rectangle().fill(.ultraThinMaterial))
                } else {
                    Section {
                        HStack {
                            BadgeFace(name:link.name,persona:link.myProfile)
                            VStack(alignment:.leading){
                                Text(link.name).bold()
                                Text(link.relay==nil ? "Мой код · "+link.tag : "Режим цепочки").font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button{nick=link.name;editing=true;link.stop()}label:{Image(systemName:"pencil")}.buttonStyle(.borderless)
                        }
                        PersonalButton()
                        if let invitation=link.offer {PartyButton(chat:invitation.chat)}
                        if link.relay == nil { Toggle("Видимость рядом",isOn:Binding(get:{link.active},set:{ on in if on {link.start(link.name)} else {link.stop()} })) }
                    }.listRowBackground(Rectangle().fill(.ultraThinMaterial))
                    if link.connected != nil || link.relay != nil {
                        SignalLine().listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                    if link.alertsAllowed==false {
                        Button("Разрешить уведомления в настройках"){
                            if let url=URL(string:UIApplication.openSettingsURLString){UIApplication.shared.open(url)}
                        }.listRowBackground(panel)
                    }
                    RelayPanel()
                    if let p = link.connected {
                        Section("На связи"){
                            Button("Открыть чат"){link.path=[p.displayName]}
                            Button("Отключиться",role:.destructive){link.leave()}
                        }.listRowBackground(Rectangle().fill(.ultraThinMaterial))
                    } else if link.pending != nil {
                        Section {
                            HStack{ProgressView();Text("Ждём ответа…");Spacer();Button("Отмена"){link.leave()}}
                        }.listRowBackground(Rectangle().fill(.ultraThinMaterial))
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
                        .listRowBackground(Rectangle().fill(.ultraThinMaterial))
                    }
                    Section("Чаты"){
                        if link.logs.isEmpty {Text("Здесь будет ваша переписка").foregroundStyle(.secondary)}
                        ForEach(link.logs.values.sorted(by:{($0.messages.last?.date ?? .distantPast) > ($1.messages.last?.date ?? .distantPast)})){log in
                            Button{link.path=[log.id]}label:{
                                HStack {
                                    BadgeFace(name:log.name,persona:link.profiles[log.id])
                                    VStack(alignment:.leading){
                                        Text((link.unread.contains(log.id) ? "● " : "")+log.name+(log.id.hasPrefix("mesh:") ? " · Цепочка" : "")).font(.headline)
                                        if let status=link.profiles[log.id]?.status,!status.isEmpty {Text(status).font(.caption).lineLimit(1)}
                                        Text(log.messages.last?.body ?? "Новый чат").lineLimit(1).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }.listRowBackground(Rectangle().fill(.ultraThinMaterial))
                }
                if !link.warning.isEmpty {Text(link.warning).foregroundStyle(.orange).listRowBackground(ink)}
            }.clearList().background(Lagoon()).navigationTitle("Рядом")
            .background(
                NavigationLink(isActive:Binding(get:{!link.path.isEmpty},set:{ if !$0 {link.path=[]} })){
                    if let id=link.path.last { Chat(id:id).id(id) }
                } label:{EmptyView()}.hidden()
            )
        }.navigationViewStyle(.stack)
        .fullScreenCover(isPresented:$link.showParty){PartyScreen().environmentObject(link)}
        .fullScreenCover(isPresented:Binding(get:{link.currentCall != .idle},set:{_ in})){CallPanel().environmentObject(link)}
        .alert("Запрос на общение",isPresented:$link.incoming){
            Button("Принять"){link.accept()}
            Button("Отклонить",role:.cancel){link.leave()}
        }message:{ Text(link.caller+" · "+String((link.pending?.displayName ?? "").prefix(4))+" хочет открыть чат.") }
    }
}
struct Avatar:View {
    let name:String
    var body:some View {
        Text(String(name.prefix(1)).uppercased()).font(.title3.bold()).foregroundStyle(ink).frame(width:44,height:44).background(LinearGradient(colors:[mintInk,.cyan],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
    }
}
struct Chat:View {
    let id:String
    @EnvironmentObject var link:Link
    @State private var draft=""
    var online:Bool {link.relay?.roomID==id || link.connected?.displayName == id || link.members[id] != nil}
    var messages:[Message]{link.logs[id]?.messages ?? []}
    private func bubble(_ m:Message)->some View {
                            HStack {
                                if m.mine {Spacer(minLength:40)}
                                VStack(alignment:.trailing,spacing:4){
                                    MediaBubble(chat:id,message:m,online:online)
                                    HStack(spacing:5){
                                        Text(m.date,style:.time)
                                        if let waiting=m.waiting,!waiting.isEmpty {Text("Ждём: "+String(waiting.count))};if m.mine {Image(systemName:m.delivered ? "checkmark.circle.fill":"clock")}
                                    }.font(.caption2).opacity(0.75)
                                }.padding(12).foregroundStyle(m.mine ? ink:Color.white)
                                .background(m.mine ? mintInk:Color.clear,in:RoundedRectangle(cornerRadius:19))
                                .crystal(19)
                                .contextMenu{
                                    Button("Скопировать"){UIPasteboard.general.string=m.body}
                                    if online && m.mine && !m.delivered {Button("Повторить"){_ = link.send(m.body,to:id,retry:m.id)}}
                                }
                                if !m.mine {Spacer(minLength:40)}
                            }
    }
    var body: some View {
        VStack(spacing:0){
            ScrollViewReader{ proxy in
                ScrollView {
                    LazyVStack(spacing:9) {
                        if messages.isEmpty {Text("Начните разговор").foregroundStyle(.secondary).padding(.top,40)}
                        ForEach(messages){ m in
                            bubble(m).id(m.id)
                        }
                        Color.clear.frame(height:1).id("end")
                    }.padding()
                }.onAppear{DispatchQueue.main.async{proxy.scrollTo("end",anchor:.bottom)}}
                .onChange(of:messages.count){_ in withAnimation{proxy.scrollTo("end",anchor:.bottom)}}
            }
            if link.relay?.roomID==id {
                Button{link.joinConference()}label:{
                    Label(link.people.isEmpty ? "Начать общий звонок":"Войти в звонок · "+String(link.people.count),systemImage:"phone.fill")
                        .font(.subheadline.bold()).padding(12).frame(maxWidth:.infinity).crystal()
                }.disabled(link.neighbors==0).padding(.horizontal)
                Text(link.neighbors==0 ? "Нужна прямая связь с участниками":"Микрофон включится при входе · Только ближайшие участники").font(.caption2).foregroundColor(.secondary)
            }
            if link.connected?.displayName == id {
                Button{link.dialVoice()}label:{
                    Label(link.radio?.hasVoice==true ? "Позвонить по Bluetooth":"Для звонка нужен Bluetooth и версия 1.4",systemImage:"phone.fill")
                        .font(.footnote.bold()).padding(12).frame(maxWidth:.infinity).crystal()
                }.disabled(link.radio?.hasVoice != true).padding(.horizontal)
            }
            if online {
                if !link.warning.isEmpty {Text(link.warning).foregroundStyle(.orange).font(.caption)}
                if draft.count>2000 {Text("До 2000 символов").foregroundStyle(.orange)}
                PartyButton(chat:id)
                FlightBar(id:id)
                HStack(alignment:.bottom){
                    Toolbox(id:id)
                    TextField("Сообщение",text:$draft).padding(14).crystal()
                    Button{if link.send(draft,to:id){draft=""}}label:{Image(systemName:"arrow.up.circle.fill").font(.system(size:42))}
                        .disabled(draft.count>2000 || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.padding(12)
            } else if let peer=link.peers.keys.first(where:{$0.displayName==id}),link.connected==nil {
                Button(link.pending==nil ? "Подключиться":"Ждём ответа…"){link.invite(peer)}.disabled(link.pending != nil).padding()
            } else {Text("Нет соединения · история на iPhone").font(.footnote).foregroundStyle(.secondary).padding()}
        }.fullScreenCover(isPresented:Binding(get:{link.boardID != nil},set:{if !$0 {link.boardID=nil}})){
            if let match=link.boardID {BoardScreen(chat:id,match:match).environmentObject(link)}
        }.onAppear{link.unread.remove(id)}.background(Backdrop()).navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.principal){VStack{Text(link.logs[id]?.name ?? "").bold().lineLimit(1);Text(online ? (link.radioPeers>0 ? "Bluetooth · готов":"Ожидание Bluetooth"):"Не в сети").font(.caption).foregroundStyle(online ? mintInk:Color.gray)}}
            ToolbarItem(placement:.navigationBarTrailing){if link.connected?.displayName == id {Button{link.leave()}label:{Image(systemName:"xmark.circle").foregroundStyle(.red)}}}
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
                Button{link.openRoom()}label:{Label("Общий чат · "+String(link.members.count+1),systemImage:"person.3.fill")}
                if !link.people.isEmpty {Text("Сейчас в звонке: "+link.people.joined(separator:", ")).foregroundColor(mintInk)}
                if link.members.isEmpty {ProgressView("Ищем участников…")}
                ForEach(link.members.values.sorted(by:{$0.name<$1.name})){m in
                    Button{link.openMesh(m)}label:{
                        HStack{
                            BadgeFace(name:m.name,persona:link.profiles[m.id])
                            VStack(alignment:.leading){
                                Text(m.name).bold().foregroundStyle(.white)
                                if let status=link.profiles[m.id]?.status,!status.isEmpty {Text(status).font(.caption)}
                                Text(m.tag).font(.caption.monospaced())
                                Text(m.hops==0 ? "Напрямую":"Через устройств: "+String(m.hops)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if link.unread.contains(m.id){Image(systemName:"circle.fill").font(.caption)}
                        }
                    }
                }
                Button("Выйти из цепочки",role:.destructive){link.endRelay();link.start(link.name);room="";open=false}
            } header:{Text("Ретрансляция")} footer:{Text("Сравните коды собеседников лично. Для фона проверьте Bluetooth на каждом телефоне. Поиск может занять до 30 секунд.")}
            .listRowBackground(Rectangle().fill(.ultraThinMaterial))
        } else {
            Section {
                DisclosureGroup("Цепочка",isExpanded:$open){
                    Text("Все участники вводят одинаковый код группы. Телефоны автоматически соединяются и передают чужие пакеты. Участники видят имена и коды. Прямой чат отключится.").font(.footnote).foregroundStyle(.secondary)
                    TextField("Код группы · 8–32 знака",text:$room).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Создать код"){room=String(UUID().uuidString.replacingOccurrences(of:"-",with:"").prefix(12)).lowercased()}
                    Button("Включить цепочку"){link.beginRelay(room)}.disabled(!(8...32).contains(room.trimmingCharacters(in:.whitespacesAndNewlines).count))
                }
            }.listRowBackground(Rectangle().fill(.ultraThinMaterial))
        }
    }
}

private struct Lagoon:View {
    var body:some View {
        ZStack {
            LinearGradient(colors:[Color(red:0.03,green:0.19,blue:0.24),ink,Color(red:0.06,green:0.05,blue:0.17)],startPoint:.topLeading,endPoint:.bottomTrailing)
            Circle().fill(mintInk.opacity(0.18)).frame(width:270).blur(radius:55).offset(x:130,y:-270)
            Circle().fill(Color.indigo.opacity(0.22)).frame(width:280).blur(radius:60).offset(x:-135,y:230)
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}
private extension View {
    @ViewBuilder func crystal(_ radius:CGFloat=23)->some View {
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        if #available(iOS 26.0,*) {
            self.glassEffect(.regular,in:shape)
        } else {
            self.background(.ultraThinMaterial,in:shape).overlay(shape.stroke(Color.white.opacity(0.17),lineWidth:0.8).allowsHitTesting(false))
        }
    }
    @ViewBuilder func clearList()->some View {
        if #available(iOS 16,*) {self.scrollContentBackground(.hidden)}
        else {self}
    }
}
struct SignalLine:View {
    @EnvironmentObject var link:Link
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            Label(link.radioPeers>0 ? "Bluetooth · канал готов":"Bluetooth · ждём соединения",systemImage:"antenna.radiowaves.left.and.right")
                .font(.subheadline.bold()).foregroundColor(link.radioPeers>0 ? mintInk : .white)
            Text("Перед блокировкой проверьте готовность на обоих iPhone. Не закрывайте приложение принудительно.").font(.caption).foregroundColor(.secondary)
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).crystal()
    }
}

struct CallPanel:View {
    @EnvironmentObject var link:Link
    private var title:String {
        switch link.currentCall {
        case .calling:return "Вызов…"
        case .ringing:return "Входящий звонок"
        case .requesting:return "Доступ к микрофону"
        case .live:return String(format:"%02d:%02d",link.seconds/60,link.seconds%60)
        case .idle:return ""
        }
    }
    private func key(_ symbol:String,_ text:String,_ tint:Color,_ action:@escaping()->Void)->some View {
        Button(action:action){
            VStack(spacing:9){
                Image(systemName:symbol).font(.system(size:24,weight:.semibold)).foregroundColor(.white)
                    .frame(width:64,height:64).background(tint,in:Circle())
                Text(text).font(.caption).foregroundColor(.white)
            }
        }
    }
    var body:some View {
        ZStack {
            Lagoon()
            ScrollView { VStack(spacing:12) {
                Label(link.inRoom ? "ГРУППА":"BLUETOOTH",systemImage:"waveform").font(.caption.bold()).foregroundStyle(mintInk).padding(14).crystal()
                Spacer()
                if link.inRoom {
                    Image(systemName:"person.3.fill").font(.system(size:42)).foregroundColor(mintInk)
                    Text(link.people.isEmpty ? "Ждём участников…":link.people.joined(separator:" · ")).font(.headline).multilineTextAlignment(.center).lineLimit(4)
                } else if link.currentCall == .live {VideoPane()} else {
                Text(String(link.caller.prefix(1)).uppercased()).font(.system(size:62,weight:.medium,design:.rounded))
                    .frame(width:138,height:138).crystal(69)
                }
                Text(link.caller).font(.largeTitle.bold()).lineLimit(2)
                Text(title).font(.title2.monospacedDigit()).foregroundColor(mintInk)
                if link.currentCall == .live {Text(link.inRoom ? "В разговоре: "+String(link.people.count+1):link.voiceStatus).font(.caption.monospacedDigit()).foregroundColor(.secondary)}
                Spacer()
                HStack(spacing:23) {
                    if link.currentCall == .ringing {key("phone.fill","Принять",.green){link.answerVoice()}}
                    if link.currentCall == .live {
                        key(link.muted ? "mic.slash.fill":"mic.fill",link.muted ? "Включить":"Микрофон",link.muted ? .orange:panel){link.muted.toggle();if link.muted {link.radio?.resetVoice()}}
                        key(link.speaker ? "speaker.wave.3.fill":"speaker.fill","Динамик",link.speaker ? .blue:panel){link.switchSpeaker()}
                    }
                    key("phone.down.fill",link.currentCall == .ringing ? "Отклонить":"Завершить",.red){link.finishCall()}
                }.padding(.bottom,30)
            }.padding() }
        }.interactiveDismissDisabled()
    }
}
