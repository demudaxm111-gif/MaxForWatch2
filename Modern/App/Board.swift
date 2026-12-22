import SwiftUI

struct BoardCard:View {
    @EnvironmentObject var link:Link
    let chat:String
    let match:UUID

    var body:some View {
        Button{link.boardID=match}label:{
            Label("Открыть поле",systemImage:"square.grid.3x3.fill").font(.subheadline.bold()).padding(.vertical,8)
        }
    }
}
struct BoardScreen:View {
    @EnvironmentObject var link:Link
    @Environment(\.dismiss) var dismiss
    let chat:String
    let match:UUID
    var latest:Message? {link.logs[chat]?.messages.last(where:{m in
        if case .game(let g)?=m.extra {return g.match==match};return false
    })}
    var online:Bool {link.connected?.displayName==chat || link.members[chat] != nil}
    var body:some View {
        NavigationView {
            ScrollView {
                if let m=latest,case .game(let g)?=m.extra {
                    BoardTurn(chat:chat,g:g,mine:m.mine,online:online)
                    if m.mine && !m.delivered {
                        Button("Повторить отправку"){_=link.send(m.body,to:chat,retry:m.id)}.disabled(!online)
                    }
                    if !link.warning.isEmpty {Text(link.warning).foregroundColor(.orange)}
                }
            }.frame(maxWidth:.infinity).background(ink.ignoresSafeArea())
            .navigationTitle(link.logs[chat]?.name ?? "Игра").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("В чат"){dismiss()}}}
        }.navigationViewStyle(.stack)
    }
}
private struct BoardTurn:View {
    @EnvironmentObject var link:Link
    let chat:String
    let g:RoundState
    let mine:Bool
    let online:Bool
    var sea:Bool {g.kind == .sea}
    var seat:Int {
        if g.moves.isEmpty {return mine ? 1:0}
        let shooter=((g.moves.count-1)/2)%2
        return mine==g.pendingShot ? shooter : 1-shooter
    }
    var myTurn:Bool {g.nextIsMine(lastMine:mine) && !g.over && online}
    var status:String {
        if g.won {return (sea ? !mine:mine) ? "Ты выиграл!":"Победил соперник"}
        if g.over {return "Ничья"}
        if !online {return "Ждём связи"}
        if g.pendingShot {return "Проверяем выстрел…"}
        return myTurn ? "Твой ход":"Ход соперника"
    }
    func play(_ value:Int){
        guard myTurn,g.can(value) else{return}
        var next=g;next.moves.append(value);_=link.share(.game(next),to:chat)
    }
    var body:some View {
        VStack(spacing:14){
            Text(g.title).font(.title2.bold())
            Text(status).foregroundStyle(mintInk).font(.headline)
            if sea {
                Text("Попадания   "+String(g.seaHits(seat))+" : "+String(g.seaHits(1-seat))).monospacedDigit()
                seaGrid(home:false)
                Text("Твои корабли").font(.subheadline.bold())
                seaGrid(home:true)
                Text("Корабли размещены автоматически. Выстрели по клетке верхнего поля. Красный крест — попадание, точка — мимо. Побеждает первый, кто поразит 6 палуб.").font(.footnote).foregroundColor(.secondary)
                if myTurn && g.pendingShot {Button("Подтвердить выстрел"){link.autoShot(chat)}}
            } else {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:7),spacing:5){
                    ForEach(0..<42,id:\.self){i in
                        Button{if let dest=g.landing(i%7){play(dest)}}label:{
                            Circle().fill(g.mark(i)=="X" ? mintInk:g.mark(i)=="O" ? Color.orange:ink).aspectRatio(1,contentMode:.fit)
                                .overlay(Circle().stroke(g.moves.last==i ? Color.white:Color.clear,lineWidth:2))
                        }.disabled(!myTurn || g.landing(i%7)==nil)
                    }
                }.padding(9).background(panel,in:RoundedRectangle(cornerRadius:20))
                let first=mine == (g.moves.count%2==1)
                Text(first ? "Твои фишки бирюзовые":"Твои фишки оранжевые").foregroundColor(first ? mintInk:.orange)
                Text("Нажми на столбец. Собери четыре фишки подряд по горизонтали, вертикали или диагонали.").font(.footnote)
            }
        }.frame(maxWidth:380).padding()
    }
    func seaGrid(home:Bool)->some View {
        let fleet=Fleet.cells(g.match)
        return LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:6),spacing:3){
            ForEach(0..<36,id:\.self){i in
                let result=g.shot(i,by:home ? 1-seat:seat)
                let hull=home && fleet.contains(i)
                Button{play(i)}label:{
                    RoundedRectangle(cornerRadius:6).fill(hull ? mintInk:Color(red:0.11,green:0.23,blue:0.34))
                        .aspectRatio(1,contentMode:.fit).overlay(
                            Text(result==37 ? "✕":result==36 ? "•":result==38 ? "?":"").font(.headline.bold())
                                .foregroundColor(result==37 ? Color.red:.white))
                }.buttonStyle(.plain).disabled(home || !myTurn || g.pendingShot || result != nil)
            }
        }.frame(maxWidth:home ? 180:294)
    }
}
extension Link {
    func autoShot(_ chat:String){
        guard let log=logs[chat] else{return}
        var seen=Set<UUID>()
        for m in log.messages.reversed(){
            guard case .game(var g)?=m.extra,g.kind == .sea,seen.insert(g.match).inserted,!m.mine,g.pendingShot,let cell=g.moves.last else{continue}
            g.moves.append(Fleet.cells(g.match).contains(cell) ? 37:36)
            _=share(.game(g),to:chat)
        }
    }
}