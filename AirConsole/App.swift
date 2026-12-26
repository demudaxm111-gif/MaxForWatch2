import SwiftUI
private let lime=Color(red:0.76,green:1,blue:0.29)
@main struct AirApp: App {
 @StateObject var room=Room()
 @Environment(\.scenePhase) var phase
 var body:some Scene {
  WindowGroup {
   AirScreen().environmentObject(room).preferredColorScheme(.dark)
    .onChange(of:phase){s in
     if s == .background {room.stop()}
     if s == .inactive {room.releaseControls()}
    }
  }
 }
}
struct AirScreen:View {
 @EnvironmentObject var r:Room
 @State var showQR=false
 @State var offline:Int?
 @State var pc=false
 @State var port=false
 var body:some View {
  ZStack {
   LinearGradient(colors:[Color(red:0.085,green:0.09,blue:0.16),.black],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea()
   ScrollView {
    VStack(spacing:20){
     HStack {
      Image(systemName:"gamecontroller.fill").foregroundColor(lime)
      Text("AirConsole").bold()
      Spacer()
      if !r.url.isEmpty { Button("Выйти"){r.stop()}.foregroundColor(.secondary)}
     }.font(.title3)
     if r.url.isEmpty {
      VStack(alignment:.leading,spacing:12){
       Text("АРКАДА   /   WI-FI").font(.caption.bold()).tracking(2).foregroundColor(lime)
       Text("Дома и в полёте.").font(.system(size:35,weight:.black,design:.rounded)).minimumScaleFactor(0.7)
       Text("Играй вдвоём на iPhone без сети или открой комнату и введи её адрес в браузере ТВ по Wi-Fi.").foregroundColor(.secondary)
      }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,24)
      HStack{
       Button{port=true}label:{Label("GTA V",systemImage:"tv").frame(maxWidth:.infinity)}
       Button{pc=true}label:{Label("Геймпад ПК",systemImage:"desktopcomputer").frame(maxWidth:.infinity)}
      }.buttonStyle(.bordered).controlSize(.large).tint(.cyan)
      VStack(alignment:.leading,spacing:12){
       Label("В самолёте • один экран",systemImage:"airplane").font(.headline)
       HStack{
        ForEach(2..<4,id:\.self){i in
         Button{r.mode=i;offline=i}label:{Label(gameNames[i],systemImage:gameIcons[i]).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth:.infinity).padding(.vertical,14).background(lime,in:Capsule()).foregroundColor(.black)}
        }
       }
      }
      Text("Игры на телевизоре").font(.headline).frame(maxWidth:.infinity,alignment:.leading)
      ForEach(0..<4,id:\.self){i in
       Button{r.mode=i} label:{
        HStack(spacing:16){
         Image(systemName:gameIcons[i]).font(.largeTitle).foregroundColor(i==0 ? lime:.cyan)
         VStack(alignment:.leading){Text(gameNames[i]).font(.headline);Text(gameHints[i]).font(.subheadline).foregroundColor(.secondary)}
         Spacer()
         Image(systemName:r.mode==i ? "checkmark.circle.fill":"circle").foregroundColor(r.mode==i ? lime:.secondary)
        }.padding(22).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:22))
       }.buttonStyle(.plain)
      }
      if !r.note.isEmpty {Text(r.note).foregroundColor(.orange)}
      Button("Открыть комнату"){r.start()}.buttonStyle(ActionStyle())
      Text("1–2 игрока   •   Только доверенная сеть").font(.footnote).foregroundColor(.secondary)
     } else {
      if !r.started {
       Text("Адрес для браузера на ТВ").foregroundColor(.secondary)
       Text(r.url).font(.system(size:23,weight:.bold,design:.monospaced)).lineLimit(1).minimumScaleFactor(0.5).textSelection(.enabled)
      }
      HStack{
       Label(r.connected ? "ТВ готов":"Жду ТВ",systemImage:"tv").foregroundColor(r.connected ? lime:.orange)
       Spacer()
       Button {showQR=true} label:{Label(r.second ? "Игрок 2":"Добавить игрока",systemImage:"qrcode")}.foregroundColor(.cyan)
      }.font(.subheadline)
      if r.started {
       if r.mode>=2 {
        Text("Ты — зелёный игрок").font(.headline)
        Stick(label:"ДВИЖЕНИЕ"){x,y in r.axis=x;r.axisY=y}.frame(height:245)
       }else{
       Text(r.mode==0 ? "Твоя ракетка снизу":"Твой корабль зелёный").font(.headline)
       GeometryReader { g in
        ZStack {
         RoundedRectangle(cornerRadius:38).fill(lime.opacity(0.1))
         HStack {Image(systemName:"chevron.left.2");Spacer();Image(systemName:"chevron.right.2")}.padding(25).font(.title2)
         Circle().fill(lime).frame(width:82,height:82).shadow(color:lime.opacity(0.35),radius:20).offset(x:CGFloat(r.axis)*(g.size.width/2-48))
        }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
         if !r.tilt {r.axis=Double(max(-1,min(1,(v.location.x-g.size.width/2)/max(1,g.size.width*0.34))))}
        }.onEnded{_ in if !r.tilt{r.axis=0}})
       }.frame(height:180)
       Toggle("Управлять наклоном",isOn:Binding(get:{r.tilt},set:{r.setTilt($0)})).tint(lime)
       Text(r.tilt ? "Наклоняй телефон влево и вправо":"Коснись левой или правой части панели").font(.footnote).foregroundColor(.secondary)
       }
      }
      Button(r.started ? "Заново":"Начать игру"){r.started=true;r.round+=1}.buttonStyle(ActionStyle()).disabled(!r.connected).opacity(r.connected ? 1:0.4)
      if r.started{Button("В комнату"){r.started=false;r.setTilt(false)}.foregroundColor(.white)}
      Text("Держи приложение открытым. Если друг не подключён, в дуэли играет компьютер.").font(.footnote).foregroundColor(.secondary)
     }
    }.padding(22).frame(maxWidth:650)
   }
  }
  .onReceive(Timer.publish(every:0.5,on:.main,in:.common).autoconnect()){_ in r.refresh()}
  .onChange(of:r.url){v in UIApplication.shared.isIdleTimerDisabled = !v.isEmpty}
  .fullScreenCover(isPresented:Binding(get:{offline != nil},set:{if !$0{offline=nil}})){Flight(tank:r.mode==2)}
  .fullScreenCover(isPresented:$pc){PCView().environmentObject(r)}
  .sheet(isPresented:$port){PortView()}
  .sheet(isPresented:$showQR){
   VStack(spacing:20){
    Text("Второй геймпад").font(.title.bold())
    if let img=qr(r.url+"/pad"){Image(uiImage:img).interpolation(.none).resizable().scaledToFit().frame(width:230).padding(18).background(.white)}
    Text(r.url+"/pad").textSelection(.enabled)
    Button("Готово"){showQR=false}
   }
  }
 }
}
struct ActionStyle:ButtonStyle {
 func makeBody(configuration:Configuration)->some View {
  configuration.label.font(.headline).foregroundColor(.black).frame(maxWidth:.infinity).padding(19).background(lime,in:Capsule()).opacity(configuration.isPressed ? 0.6:1)
 }
}
