import SwiftUI
struct Catalog:View{
 @EnvironmentObject var d:Desk
 var body:some View{
  ScrollView{
   VStack(alignment:.leading,spacing:15){
    Text("Мини-приложения").font(.title2.bold())
    Text("Работают без интернета").font(.subheadline).foregroundColor(.secondary)
    ForEach(Tile.allCases.filter{$0.extra}){a in
     HStack{
      Badge(tile:a,side:40)
      Text(a.rawValue);Spacer()
      if d.extra.contains(a){
       Button("Открыть"){d.show(a)}.buttonStyle(.bordered)
       Button{d.close(a);d.extra.remove(a)}label:{Image(systemName:"minus.circle")}
      }else{Button("Добавить"){_ = d.extra.insert(a)}.buttonStyle(.borderedProminent)}
     }.padding(.vertical,8)
     Divider()
    }
   }.padding()
  }
 }
}
struct Dice:View {
 @State var value=1
 @State var rotation=0.0
 var body:some View{
  ScrollView{
   VStack(spacing:32){
    Image(systemName:"die.face.\(value).fill").font(.system(size:108)).rotationEffect(.degrees(rotation))
    Button("Бросить"){value=Int.random(in:1...6);withAnimation(.spring()){rotation+=360}}.buttonStyle(.borderedProminent)
   }.padding(32)
  }
 }
}
struct Sketch:View {
 struct Stroke:Identifiable{let id=UUID();let color:Color;var points:[CGPoint]}
 @State var lines=[Stroke]()
 @State var color:Color = .cyan
 @State var drawing=false
 var body:some View{
  VStack{
   HStack{ForEach([Color.white,.cyan,.pink,.orange,.mint],id:\.self){c in
    Button{color=c}label:{Circle().fill(c).frame(width:23,height:23).padding(3).overlay(Circle().stroke(color==c ? Color.white:.clear))}
   };Spacer();Button{if !lines.isEmpty{lines.removeLast()}}label:{Image(systemName:"arrow.uturn.backward")}}
   Canvas{ctx,_ in
    for stroke in lines{
     var p=Path();p.addLines(stroke.points);ctx.stroke(p,with:.color(stroke.color),style:StrokeStyle(lineWidth:4,lineCap:.round,lineJoin:.round))
    }
   }.background(.black.opacity(0.5)).contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance:0).onChanged{v in
     if !drawing || lines.isEmpty{drawing=true;lines.append(Stroke(color:color,points:[v.startLocation]))}
     lines[lines.count-1].points.append(v.location)
    }.onEnded{_ in drawing=false})
  }.padding()
 }
}
struct Calc:View {
 @State var a=""; @State var b=""; @State var op="+"
 var result:String{
  guard let x=Double(a.replacingOccurrences(of:",",with:".")),let y=Double(b.replacingOccurrences(of:",",with:".")) else{return "—"}
  if op=="÷" && y==0{return "Деление на ноль"}
  let value:Double
  switch op {case "+":value=x+y;case "−":value=x-y;case "×":value=x*y;default:value=x/y}
  return value.formatted(.number.precision(.significantDigits(1...12)))
 }
 var body:some View{
  ScrollView{
   VStack(spacing:18){
    Text(result).font(.largeTitle).lineLimit(1).minimumScaleFactor(0.5)
    TextField("Первое число",text:$a)
    Picker("Знак",selection:$op){ForEach(["+","−","×","÷"],id:\.self){Text($0)}}.pickerStyle(.segmented)
    TextField("Второе число",text:$b)
    Button("Очистить"){a="";b=""}
   }.padding().textFieldStyle(.roundedBorder).keyboardType(.numbersAndPunctuation)
  }
 }
}
