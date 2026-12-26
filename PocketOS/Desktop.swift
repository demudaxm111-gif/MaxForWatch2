import SwiftUI
enum Tile:String,CaseIterable,Identifiable {
 case files="Файлы", web="Браузер", note="Заметки", ai="Помощник", shell="Терминал", shop="Каталог", paint="Холст", calc="Счёт", dice="Кубики"
 var id:String {rawValue}
 var glyph:String {
  switch self {
  case .files:return "folder.fill"
  case .web:return "safari.fill"
  case .note:return "note.text"
  case .ai:return "sparkles"
  case .shell:return "terminal.fill"
  case .shop:return "square.grid.2x2.fill"
  case .paint:return "paintbrush.fill"
  case .calc:return "number"
  case .dice:return "dice.fill"
  }
 }
 var hue:Color {
  switch self {
  case .files:return .blue
  case .web:return .cyan
  case .note:return .orange
  case .ai:return .indigo
  case .shell:return Color(white:0.18)
  case .shop:return .pink
  case .paint:return .mint
  case .calc:return .purple
  case .dice:return .red
  }
 }
 var extra:Bool {self == .paint || self == .calc || self == .dice}
}
struct Badge:View{
 let tile:Tile
 var side:CGFloat=54
 var body:some View{
  Image(systemName:tile.glyph).font(.system(size:side*0.49,weight:.medium)).foregroundStyle(.white).frame(width:side,height:side)
   .background(tile.hue.gradient,in:RoundedRectangle(cornerRadius:side*0.26,style:.continuous))
   .overlay(RoundedRectangle(cornerRadius:side*0.26).stroke(.white.opacity(0.25)))
   .shadow(color:.black.opacity(0.2),radius:6,y:4)
 }
}
final class Desk:ObservableObject {
 @Published var order=[Tile]()
 @Published var hidden=Set<Tile>()
 @Published var extra=Set((UserDefaults.standard.stringArray(forKey:"extra") ?? []).compactMap(Tile.init(rawValue:))) {
  didSet{UserDefaults.standard.set(extra.map(\.rawValue),forKey:"extra")}
 }
 func focus(_ a:Tile){
  if order.last != a {order.removeAll{$0==a};order.append(a)}
  hidden.remove(a)
 }
 func close(_ a:Tile){order.removeAll{$0==a};hidden.remove(a)}
 func show(_ a:Tile){if !a.extra || extra.contains(a){withAnimation(.spring(response:0.32,dampingFraction:0.86)){focus(a)}}}
}
@main struct PocketSystem:App {
 @StateObject var desk=Desk()
 var body:some Scene{WindowGroup{Desktop().environmentObject(desk).preferredColorScheme(.dark)}}
}
struct Desktop:View {
 @EnvironmentObject var d:Desk
 @AppStorage("palette") var theme=0
 let schemes:[[Color]]=[[.indigo,.blue,.cyan],[.purple,.pink,.orange],[.black,.teal,.mint]]
 var body:some View{
  GeometryReader{geo in
   let palette=schemes[theme%3]
   ZStack{
    LinearGradient(colors:palette,startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea()
    ZStack{
     ForEach(0..<6,id:\.self){k in
      Ellipse().stroke(.white.opacity(0.08),lineWidth:24).frame(width:geo.size.width*1.4+CGFloat(k*65),height:geo.size.height*0.77+CGFloat(k*60)).rotationEffect(.degrees(-32)).offset(x:geo.size.width*0.35,y:geo.size.height*0.34)
     }
    }.frame(width:geo.size.width,height:geo.size.height).clipped().allowsHitTesting(false)
    VStack(spacing:10){
     HStack{
      Image(systemName:"square.on.square.fill");Text("PocketOS").bold();Spacer()
      Button{withAnimation{theme=(theme+1)%3}} label:{Image(systemName:"paintpalette.fill").padding(7)}
      Text(Date(),style:.date).font(.caption)
     }.padding(.horizontal,18).frame(height:42).background(.ultraThinMaterial)
     ScrollView{
      VStack(alignment:.leading,spacing:18){
       if geo.size.height>450{
        TimelineView(.periodic(from:.now,by:1)){v in
         VStack(alignment:.leading,spacing:0){
          Text(v.date.formatted(.dateTime.hour().minute())).font(.system(size:58,weight:.light,design:.rounded)).monospacedDigit()
          Text("Рабочий стол").font(.caption).tracking(2)
         }.frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.horizontal,12)
       }
       LazyVGrid(columns:[GridItem(.adaptive(minimum:76),spacing:8)],spacing:22){
        ForEach(Tile.allCases.filter{!$0.extra || d.extra.contains($0)}){t in
         Button{d.show(t)}label:{VStack(spacing:7){Badge(tile:t);Text(t.rawValue).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7).shadow(radius:3)}}.buttonStyle(.plain)
        }
       }
      }.padding(15)
     }
     HStack(spacing:10){
      Button{withAnimation{d.hidden=Set(d.order)}}label:{Image(systemName:"rectangle.stack").frame(width:35,height:46)}
      Divider().frame(height:32)
      ScrollView(.horizontal,showsIndicators:false){
       HStack(spacing:11){
        ForEach(d.order.isEmpty ? [Tile.files,.web,.note,.shop]:d.order){a in
         Button{d.show(a)}label:{VStack(spacing:4){Badge(tile:a,side:40);Circle().fill(d.order.contains(a) ? Color.white:.clear).frame(width:4,height:4)}}.accessibilityLabel(a.rawValue)
        }
       }
      }
     }.padding(10).frame(maxWidth:480).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:26)).padding(.horizontal,16).padding(.bottom,4)
    }
    ForEach(d.order){a in
     Panel(tile:a,area:geo.size)
      .opacity(d.hidden.contains(a) ? 0:1).allowsHitTesting(!d.hidden.contains(a)).accessibilityHidden(d.hidden.contains(a))
      .transition(.scale(scale:0.75).combined(with:.opacity))
    }
   }.foregroundColor(.white)
  }
 }
}
struct Panel:View{
 @EnvironmentObject var d:Desk
 let tile:Tile
 let area:CGSize
 @State private var offset=CGSize.zero
 @State private var big=false
 @GestureState private var drag=CGSize.zero
 func bounded(_ v:CGFloat,_ limit:CGFloat)->CGFloat{max(-limit,min(limit,v))}
 var body:some View{
  let w=max(1,big ? area.width:min(area.width-28,540))
  let h=max(1,big ? area.height:min(620,area.height-135))
  let x=max(0,(area.width-w)/2)
  let y=max(0,(area.height-h)/2)
  VStack(spacing:0){
   HStack(spacing:0){
    ForEach(0..<3,id:\.self){i in
     Button{
      withAnimation(.spring(response:0.3,dampingFraction:0.87)){
       if i==0{d.close(tile)}else if i==1{d.hidden.insert(tile)}else{big.toggle();d.focus(tile)}
      }
     }label:{Image(systemName:["xmark","minus","arrow.up.left.and.arrow.down.right"][i]).font(.system(size:8,weight:.black)).foregroundColor(.black.opacity(0.62)).frame(width:17,height:17).background([Color.red,.yellow,.green][i],in:Circle()).frame(width:30,height:40)}
      .accessibilityLabel(["Закрыть","Свернуть","Развернуть"][i])
    }
    HStack{Spacer();Text(tile.rawValue).font(.subheadline.bold());Spacer();Image(systemName:"line.3.horizontal").foregroundColor(.secondary)}.frame(height:44).contentShape(Rectangle())
     .gesture(DragGesture().updating($drag){v,s,_ in s=v.translation}.onEnded{v in
      offset=CGSize(width:bounded(offset.width+v.translation.width,x),height:bounded(offset.height+v.translation.height,y));d.focus(tile)
     })
   }.padding(.horizontal,10).background(.white.opacity(0.07))
   Divider()
   content.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
  }.frame(width:w,height:h).background(.ultraThickMaterial,in:RoundedRectangle(cornerRadius:big ? 0:23))
   .clipShape(RoundedRectangle(cornerRadius:big ? 0:23)).overlay(RoundedRectangle(cornerRadius:big ? 0:23).stroke(.white.opacity(0.2)))
   .shadow(color:.black.opacity(0.34),radius:22,y:11)
   .offset(x:bounded(offset.width+drag.width,x),y:bounded(offset.height+drag.height,y))
   .simultaneousGesture(TapGesture().onEnded{if d.order.contains(tile) && !d.hidden.contains(tile){d.focus(tile)}})
 }
 @ViewBuilder var content:some View{
  switch tile {
  case .files:FileShelf()
  case .web:Browser()
  case .shell:Shell()
  case .note:Notes()
  case .ai:Assistant()
  case .shop:Catalog()
  case .paint:Sketch()
  case .dice:Dice()
  case .calc:Calc()
  }
 }
}
