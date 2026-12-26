import SwiftUI
import WebKit

let gameNames=["Неоновая дуэль","Звёздная трасса","Бронеарена","Турбофутбол"]
let gameHints=["Забей 5 голов","Обходи метеориты","Разрушай укрытия • до 3 побед","Разгони мяч • до 5 голов"]
let gameIcons=["circle.grid.cross.fill","road.lanes","scope","soccerball"]
let neon=Color(red:0.76,green:1,blue:0.29)
struct Arena: UIViewRepresentable {
 let tank:Bool
 func makeUIView(context:Context)->WKWebView{
  let view=WKWebView()
  view.isMultipleTouchEnabled=true
  view.scrollView.isScrollEnabled=false
  view.isOpaque=false
  view.backgroundColor = .black
  if let url=Bundle.main.url(forResource:"Arena",withExtension:"html"),let html=try? String(contentsOf:url,encoding:.utf8){
   view.loadHTMLString(html.replacingOccurrences(of:"location.hash!=='#ball'",with:tank ? "true":"false"),baseURL:nil)
  }
  return view
 }
 func updateUIView(_ v:WKWebView,context:Context){}
}
struct Flight:View {
 @Environment(\.dismiss) var close
 let tank:Bool
 var body:some View{
  VStack(spacing:0){
   HStack{Button("‹  Выйти"){close()}.foregroundColor(neon);Spacer();Text("ОФЛАЙН   •   1–2").font(.caption.bold())}.padding(.horizontal,16).frame(height:32)
   Arena(tank:tank)
  }.background(Color.black).onAppear{UIApplication.shared.isIdleTimerDisabled=true}.onDisappear{UIApplication.shared.isIdleTimerDisabled=false}
 }
}
struct PortView:View{
 @Environment(\.dismiss) var close
 @State var error=""
 @State var mode=0
 var body:some View{
  NavigationStack{
   ScrollView{
    VStack(alignment:.leading,spacing:18){
     Text("GTA V").font(.system(size:48,weight:.black,design:.rounded))
     Text("Внешнее приложение").foregroundColor(.secondary)
     Picker("Режим",selection:$mode){Text("На ТВ").tag(0);Text("Два iPhone").tag(1)}.pickerStyle(.segmented)
     if mode==0{
      Label("Повтор экрана",systemImage:"airplayvideo").font(.title2.bold())
      Text("1. Подключи iPhone и телевизор с AirPlay к одной сети. Можно использовать HDMI-адаптер.")
      Text("2. В Пункте управления iPhone выбери «Повтор экрана» и свой телевизор.")
      Text("3. Открой порт. Управляй сенсорными кнопками игры или совместимым геймпадом.")
     }else{
      Label("Сессия по локальной сети",systemImage:"person.2.fill").font(.title2.bold())
      Text("1. На обоих устройствах нужны совместимые версии порта и игровые файлы. Подключитесь к одной сети Wi-Fi.")
      Text("2. Разрешите игре доступ к локальной сети. В разделе Online первый игрок создаёт сессию (Host).")
      Text("3. Второй игрок выбирает Join и ищет сессию первого. Это локальная игра без серверов Rockstar.")
     }
     Button("Запустить GTA V"){
      UIApplication.shared.open(URL(string:"acgtavlocal://launch")!,options:[:]){ok in
       error=ok ? "":"Связанный порт не найден. Открой GTA V вручную или установи копию с адресом запуска."
      }
     }.buttonStyle(ActionStyle())
     if !error.isEmpty{Text(error).foregroundColor(.orange)}
     Text("Кнопка работает с копией GTAV-AirLink. Данные игры надо импортировать в GTA V отдельно. Исходный порт можно открывать с домашнего экрана.").font(.footnote).foregroundColor(.secondary)
    }.padding(22)
   }.toolbar{Button("Готово"){close()}}
  }.preferredColorScheme(.dark)
 }
}
struct Stick:View{
 var label:String
 var update:(Double,Double)->Void
 @State var pos=CGSize.zero
 var body:some View{
  GeometryReader{geo in
   let w=geo.size.width,h=geo.size.height
   let rad=max(1,min(w,h)*0.32)
   ZStack{
    Circle().fill(.white.opacity(0.07)).frame(width:rad*2.6,height:rad*2.6).overlay(Circle().stroke(.white.opacity(0.15)))
    Circle().fill(neon).frame(width:rad*0.95,height:rad*0.95).shadow(color:neon.opacity(0.3),radius:15).offset(pos)
    Text(label).font(.caption2.bold()).foregroundColor(.secondary).offset(y:h*0.44)
   }.frame(width:w,height:h).contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
    let x=v.location.x-w/2,y=v.location.y-h/2
    let len=max(rad,sqrt(x*x+y*y))
    pos=CGSize(width:x/len*rad,height:y/len*rad)
    update(Double(x/len),Double(y/len))
   }.onEnded{_ in pos = .zero;update(0,0)})
  }
 }
}
struct PCView:View{
 @EnvironmentObject var r:Room
 @Environment(\.dismiss) var close
 var body:some View{
  GeometryReader{g in
   let wide=g.size.width>g.size.height
   VStack(spacing:6){
    HStack{
     Button("Выйти"){close()}.foregroundColor(neon)
     Spacer()
     Text(r.pcActive ? "ПК подключён":"Ожидание ПК").font(.caption.bold()).foregroundColor(r.pcActive ? neon:.orange)
    }
    if !r.url.isEmpty{
     if !r.pcActive{
      Text("Запусти AirPad.exe на ПК и введи адрес").font(.footnote)
      Text(r.url).font(.system(size:19,weight:.bold,design:.monospaced)).minimumScaleFactor(0.6).lineLimit(1).textSelection(.enabled)
     }
     let layout=wide ? AnyLayout(HStackLayout(spacing:8)):AnyLayout(VStackLayout(spacing:8))
     layout{
      HStack{
       Stick(label:"ХОД / РУЛЬ"){x,y in r.leftX=x;r.leftY=y}
       if !wide {Stick(label:"КАМЕРА"){x,y in r.rightX=x;r.rightY=y}}
      }
      VStack(spacing:7){
       ForEach(0..<3,id:\.self){row in
        HStack{
         ForEach(0..<3,id:\.self){col in
          let id=row*3+col
          Text(["Газ","Тормоз","Войти","Прыжок","Бег","Вид","Цель","Огонь","Перезар."][id])
           .font(.system(size:13,weight:.bold)).lineLimit(1).minimumScaleFactor(0.65)
           .frame(maxWidth:.infinity,maxHeight:.infinity)
           .foregroundColor(r.buttons.contains(id) ? .black:.white)
           .background(r.buttons.contains(id) ? neon:Color.white.opacity(0.13),in:RoundedRectangle(cornerRadius:15))
           .contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{_ in _=r.buttons.insert(id)}.onEnded{_ in r.buttons.remove(id)})
         }
        }
       }
      }.frame(maxWidth:wide ? 285:500)
      if wide{Stick(label:"КАМЕРА"){x,y in r.rightX=x;r.rightY=y}}
     }
    }else{Spacer();Text(r.note);Button("Повторить"){r.start();r.pcMode=true};Spacer()}
   }.padding(.horizontal,14).padding(.vertical,6)
  }.background(Color(red:0.045,green:0.065,blue:0.11)).onAppear{r.start();r.pcMode=true}.onDisappear{r.stop()}
 }
}
