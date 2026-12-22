import SwiftUI

struct PartyButton:View {
    @EnvironmentObject var link:Link
    let chat:String
    var body:some View {
        if let g=link.party {
            Button{link.showParty=true}label:{Label(g.kind.rawValue,systemImage:g.kind.icon)}.buttonStyle(.bordered)
        } else if let invite=link.offer,invite.chat==chat {
            HStack{
                Button("Войти · "+invite.kind.rawValue){link.joinGame()}
                Button("Нет"){link.offer=nil;link.joining=nil}
            }.buttonStyle(.bordered)
        } else {
            Menu {
                ForEach(PartyKind.allCases,id:\.self){k in
                    if k != .mafia || chat==link.relay?.roomID {
                        if k != .race || chat==link.connected?.displayName {
                            Button{link.createGame(k,chat:chat)}label:{Label(k.rawValue,systemImage:k.icon)}
                        }
                    }
                }
            }label:{Label("Игровая",systemImage:"gamecontroller.fill").font(.footnote.bold()).padding(.horizontal,10)}
        }
    }
}
struct PartyScreen:View {
    @EnvironmentObject var link:Link
    @State private var leave=false
    @ViewBuilder private func lobby(_ g:Party)->some View {
                            Image(systemName:g.kind.icon).font(.system(size:56)).foregroundColor(mintInk)
                            Text(g.kind.rawValue).font(.largeTitle.bold())
                            Text("Игроков: \(g.names.count) · нужно от \(g.kind.minPeople) до \(g.kind.maxPeople)")
                            ForEach(g.names.indices,id:\.self){i in Text(g.names[i]+(i==0 ? " · ведущий":"")).padding(10).frame(maxWidth:.infinity).background(panel,in:Capsule())}
                            if link.partyHost==nil {
                                Button("Начать партию"){link.action(PlayAction("start"))}.buttonStyle(.borderedProminent).disabled(g.names.count<g.kind.minPeople)
                                Button("Повторить приглашение"){link.sendOffers()}
                            } else {Text("Ждём начала партии")}
                            Text("Оставьте приложение открытым на всех телефонах. Игру ведёт создатель комнаты.").font(.footnote).foregroundColor(.secondary)
    }
    @ViewBuilder private func game(_ g:Party)->some View {
                            if !g.note.isEmpty {Text(g.note).font(.callout)}
                            if g.stage=="end" {
                                Text(g.winner).font(.title2.bold()).foregroundColor(mintInk)
                                if g.kind == .sketch {Text("Слово · "+g.word)}
                            }
                            switch g.kind {
                            case .cards:CardTable(g:g)
                            case .mafia:Village(g:g)
                            case .sketch:CanvasGame(g:g)
                            case .race:Highway(g:g)
                            case .pool:PoolTable(g:g)
                            }
    }
    var body:some View {
        NavigationView {
            ScrollView {
                if let g=link.party,g.names.indices.contains(link.seat) {
                    VStack(spacing:16) {
                        if g.stage=="wait" {
                            lobby(g)
                        } else {
                            game(g)
                        }
                    }.padding().frame(maxWidth:580)
                }
            }.frame(maxWidth:.infinity).background(ink.ignoresSafeArea())
            .navigationTitle(link.party?.kind.rawValue ?? "Игры").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("К чату"){link.showParty=false}}
                ToolbarItem(placement:.confirmationAction){Button("Выйти"){leave=true}.foregroundColor(.red)}
            }
            .confirmationDialog("Выйти из партии?",isPresented:$leave,titleVisibility:.visible){
                Button("Выйти",role:.destructive){link.closeParty()}
            }message:{Text("Во время игры выход участника завершит партию.")}
        }.navigationViewStyle(.stack)
    }
}
private struct CardTable:View {
    let g:Party
    @EnvironmentObject var link:Link
    func tile(_ n:Int)->some View {
        Text(Party.card(n)).font(.system(size:21,weight:.bold,design:.rounded)).foregroundColor([1,2].contains(n/9) ? .red:.black)
            .frame(width:49,height:70).background(Color.white,in:RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).stroke(n/9==g.trump/9 ? Color.yellow:Color.clear,lineWidth:3))
    }
    var body:some View {
        let seat=link.seat
        let v=seat==0 ? g.view(seat):g
        VStack(spacing:14){
            Text("Козырь "+Party.card(v.trump)+"   ·   Колода "+String(v.drawCount)).bold()
            if g.stage != "end" {Text(g.names[g.turn]+"  →  "+g.names[g.defender]).foregroundColor(mintInk)}
            ScrollView(.horizontal,showsIndicators:false){
                HStack{ForEach(g.names.indices,id:\.self){i in
                    Text(g.names[i]+" · "+String(link.partyHost==nil ? g.hands[i].count:g.amounts[i])).font(.caption).padding(9).background(panel,in:Capsule())
                }}
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:56))]){
                ForEach(0..<((g.table.count+1)/2),id:\.self){i in
                    ZStack{
                        tile(g.table[2*i])
                        if 2*i+1<g.table.count {tile(g.table[2*i+1]).rotationEffect(.degrees(9)).offset(y:24)}
                    }.frame(height:120)
                }
            }.frame(minHeight:127).padding(8).background(Color.teal.opacity(0.27),in:RoundedRectangle(cornerRadius:20))
            if g.stage != "end" {
                Text(g.stage=="defend" ? (seat==g.defender ? "Отбей карту или возьми":"Ждём защиты"):(seat==g.turn ? "Твой ход": "Подкидывай по достоинству")).font(.footnote)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:50))]){
                    ForEach(g.hands[seat],id:\.self){n in
                        let legal=g.stage=="defend" ? (seat==g.defender && g.beats(n,g.table.last ?? 0)):(seat != g.defender && (g.table.isEmpty ? seat==g.turn:g.table.contains{$0%9==n%9}))
                        Button{link.action(PlayAction("card",n))}label:{tile(n)}.buttonStyle(.plain).disabled(!legal).opacity(legal ? 1:0.55)
                    }
                }
                if g.stage=="defend" && seat==g.defender {Button("Взять"){link.action(PlayAction("take"))}.buttonStyle(.bordered)}
                if g.stage=="attack" && seat==g.turn && !g.table.isEmpty {Button("Бито"){link.action(PlayAction("done"))}.buttonStyle(.borderedProminent)}
            }
        }
    }
}
private struct Village:View {
    @EnvironmentObject var link:Link
    let g:Party
    @State private var reveal=false
    var body:some View {
        let i=link.seat
        let role=g.roles[i]
        VStack(spacing:14){
            Image(systemName:g.stage=="night" ? "moon.stars.fill":"sun.max.fill").font(.system(size:40)).foregroundColor(.yellow)
            Text((g.stage=="night" ? "Ночь ":"День ")+String(g.round)).font(.title.bold())
            Button(reveal ? role:"Показать роль"){reveal.toggle()}.buttonStyle(.bordered)
            if g.dead.contains(i) {Text("Ты наблюдатель")}
            else if g.votes[i]>=0 {Text("Выбор принят")}
            else if g.stage=="night" {Text(role=="Мафия" ? "Выбери жертву":role=="Доктор" ? "Кого спасти?":"Спи, город…")}
            else if g.stage=="day" {Text("Обсудите и выберите, кого исключить")}
            ForEach(g.names.indices,id:\.self){j in
                let can=g.stage=="day" ? i != j : (g.stage=="night" && (role=="Доктор" || (role=="Мафия" && i != j)))
                HStack{
                    Text(g.names[j]).strikethrough(g.dead.contains(j))
                    Spacer()
                    if g.stage=="end" {Text(g.roles[j])}
                    else if can && g.votes[i]<0 && g.active.contains(i) && g.active.contains(j) {Button("Выбрать"){link.action(PlayAction("vote",j))}.buttonStyle(.bordered)}
                }.padding(.horizontal).frame(height:48).background(panel,in:RoundedRectangle(cornerRadius:14))
            }
            if g.stage=="day" && g.active.contains(i) {TalkBox(lines:g.chat)}
        }
    }
}
private struct TalkBox:View {
    @EnvironmentObject var link:Link
    let lines:[String]
    @State private var text=""
    var body:some View {
        VStack(alignment:.leading){
            ForEach(Array(lines.enumerated()),id:\.offset){item in Text(item.element).font(.footnote)}
            HStack{
                TextField("Ответ",text:$text).textFieldStyle(.roundedBorder)
                Button{link.action(PlayAction("message",0,text));text=""}label:{Image(systemName:"arrow.up.circle.fill").font(.title)}.disabled(text.isEmpty)
            }
        }
    }
}
private struct CanvasGame:View {
    @EnvironmentObject var link:Link
    let g:Party
    @State private var points=[Int]()
    var body:some View {
        let draw=link.seat==g.turn && g.stage=="draw"
        VStack {
            Text(draw ? "Нарисуй: "+g.word:"Рисует "+g.names[g.turn]).font(.title3.bold())
            GeometryReader{geo in
                Canvas{ctx,size in
                    for line in g.strokes+[points] where !line.isEmpty {
                        var path=Path()
                        for (i,p) in line.enumerated(){
                            let pt=CGPoint(x:CGFloat(p%200)*size.width/199,y:CGFloat(p/200)*size.height/199)
                            if i==0 {path.move(to:pt)} else {path.addLine(to:pt)}
                        }
                        ctx.stroke(path,with:.color(.black),style:StrokeStyle(lineWidth:3,lineCap:.round,lineJoin:.round))
                    }
                }.background(Color.white).cornerRadius(16).contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance:0).onChanged{v in
                    guard draw else{return}
                    let x=Int(199*v.location.x/max(1,geo.size.width)),y=Int(199*v.location.y/max(1,geo.size.height))
                    points.append(max(0,min(199,x))+200*max(0,min(199,y)))
                    if points.count==130 {link.action(PlayAction("stroke",points:points));points=[points.last!]}
                }.onEnded{_ in
                    if draw && points.count>1 {link.action(PlayAction("stroke",points:points))}
                    points=[]
                }).allowsHitTesting(draw)
            }.aspectRatio(1,contentMode:.fit)
            if draw {
                HStack{Button("Стереть"){link.action(PlayAction("erase"))};Spacer();Button("Пропустить"){link.action(PlayAction("skip"))}}.buttonStyle(.bordered)
                ForEach(g.chat.indices,id:\.self){i in Text(g.chat[i]).font(.footnote)}
            } else if g.stage=="draw" {TalkBox(lines:g.chat)}
            ForEach(g.names.indices,id:\.self){i in Text(g.names[i]+" · "+String(g.score[i])).font(.caption.bold())}
        }
    }
}
private struct PoolTable:View {
    @EnvironmentObject var link:Link
    let g:Party
    @State private var angle=0.0
    @State private var power=67.0
    var body:some View {
        VStack(spacing:16){
            Text(g.names[0]+"  "+String(g.score[0])+" : "+String(g.score[1])+"  "+g.names[1]).font(.headline)
            Canvas{ctx,size in
                let u=size.width/2
                for x:CGFloat in [0,1,2] {for y:CGFloat in [0,1] {
                    ctx.fill(Path(ellipseIn:CGRect(x:x*u-u*0.082,y:y*u-u*0.082,width:u*0.164,height:u*0.164)),with:.color(.black))
                }}
                for b in g.balls where !b.out {
                    let center=CGPoint(x:CGFloat(b.x)*u,y:CGFloat(b.y)*u)
                    let r=u*0.045
                    let box=CGRect(x:center.x-r,y:center.y-r,width:2*r,height:2*r)
                    ctx.fill(Path(ellipseIn:box),with:.color(b.id==0 ? Color.white:(b.id%2==0 ? .orange:.red)))
                    if b.id==0 && g.stage=="aim" {
                        var p=Path();p.move(to:center)
                        let a=angle*Double.pi/180
                        p.addLine(to:CGPoint(x:center.x+u*CGFloat(cos(a)),y:center.y+u*CGFloat(sin(a))))
                        ctx.stroke(p,with:.color(.white.opacity(0.8)),style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
                    }
                }
            }.aspectRatio(2,contentMode:.fit).background(Color(red:0.025,green:0.39,blue:0.29)).clipShape(RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(.brown,lineWidth:6))
            if g.stage != "end" {
                Text("Ход · "+g.names[g.turn]).foregroundColor(mintInk)
                Text("Угол "+String(Int(angle))+"°")
                Slider(value:$angle,in:0...360,step:1)
                Text("Сила "+String(Int(power))+"%")
                Slider(value:$power,in:1...100)
                Button("Удар"){link.action(PlayAction("shot",Int(angle),points:[Int(power)]))}.buttonStyle(.borderedProminent).disabled(g.turn != link.seat || g.stage != "aim")
                Text("Забей больше шаров. Если упал биток, очки за удар получает соперник.").font(.footnote)
            }
        }
    }
}
private struct Highway:View {
    let g:Party
    @EnvironmentObject var link:Link
    var body:some View {
        let i=link.seat
        let meters=g.distance[i]
        VStack{
            ForEach(0..<2,id:\.self){j in
                HStack {Text(g.names[j]).lineLimit(1);ProgressView(value:Double(g.distance[j]),total:300).tint(j==i ? mintInk:.orange);Text(String(g.distance[j])+" м").monospacedDigit()}
            }
            GeometryReader{geo in
                let w:CGFloat=geo.size.width/3
                let h:CGFloat=geo.size.height
                ZStack{
                    Color(white:0.13)
                    ForEach(1..<3,id:\.self){lane in Rectangle().fill(Color.white.opacity(0.3)).frame(width:2).position(x:CGFloat(lane)*w,y:h/2)}
                    ForEach(1..<19,id:\.self){k in
                        let gap=k*16-meters
                        if (-5...36).contains(gap){
                            Image(systemName:"exclamationmark.triangle.fill").font(.title).foregroundColor(.yellow).position(x:(CGFloat(Party.barrier(k))+0.5)*w,y:h*0.8-CGFloat(gap)*h/44)
                        }
                    }
                    ForEach([1-i,i],id:\.self){j in
                        let offset=CGFloat(g.distance[j]-meters)
                        Image(systemName:"car.fill").font(.system(size:32)).foregroundColor(j==i ? mintInk:.orange).opacity(j==i ? 1:0.65)
                            .position(x:(CGFloat(g.lanes[j])+0.5)*w,y:h*0.8-offset*h/44)
                    }
                    if g.tick<=30 {Text(String(max(1,3-g.tick/10))).font(.largeTitle.bold())}
                    else if g.penalty[i]>0 {Text("Столкновение!").foregroundColor(.yellow)}
                }.clipped().cornerRadius(18)
            }.frame(height:320)
            HStack{ForEach(0..<3,id:\.self){lane in Button{link.action(PlayAction("lane",lane))}label:{Image(systemName:["arrow.left","arrow.up","arrow.right"][lane]).frame(maxWidth:.infinity)}.buttonStyle(.bordered)}}
            Text("Выбирай полосу и объезжай препятствия. Финиш через 300 м.").font(.footnote)
        }
    }
}
