import Foundation

enum PartyKind:String,Codable,CaseIterable {
    case cards="Дурак", pool="Бильярд", race="Гонки", sketch="Крокодил", mafia="Мафия"
    var maxPeople:Int {self == .race || self == .pool ? 2:6}
    var minPeople:Int {self == .mafia ? 4:2}
    var icon:String {
        switch self {case .cards:return "suit.spade.fill";case .pool:return "circle.grid.3x3.fill";case .race:return "car.fill";case .sketch:return "pencil.tip";case .mafia:return "moon.stars.fill"}
    }
}
struct ShotBall:Codable,Identifiable {
    var id:Int
    var x:Double
    var y:Double
    var dx=0.0,dy=0.0
    var out=false
    static let rack=[ShotBall(id:0,x:0.42,y:0.5),ShotBall(id:1,x:1.32,y:0.5),ShotBall(id:2,x:1.404,y:0.45),ShotBall(id:3,x:1.404,y:0.55),ShotBall(id:4,x:1.488,y:0.40),ShotBall(id:5,x:1.488,y:0.5),ShotBall(id:6,x:1.488,y:0.60)]
    static func roll(_ b:inout [ShotBall])->Bool {
        var moving=false
        for i in b.indices where !b[i].out {
            var a=b[i];a.x+=a.dx/120;a.y+=a.dy/120
            if min(a.y,1-a.y)<0.075 && min(abs(a.x-1),min(a.x,2-a.x))<0.079 {a.out=true;a.dx=0;a.dy=0;b[i]=a;continue}
            if a.x<0.045 || a.x>1.955 {a.dx *= -0.91;a.x=max(0.045,min(1.955,a.x))}
            if a.y<0.045 || a.y>0.955 {a.dy *= -0.91;a.y=max(0.045,min(0.955,a.y))}
            let v=hypot(a.dx,a.dy)
            if v<0.035 {a.dx=0;a.dy=0} else {let k=max(0,0.996-0.007/v);a.dx*=k;a.dy*=k;moving=true}
            b[i]=a
        }
        for i in b.indices where !b[i].out {
            for j in (i+1)..<b.count where !b[j].out {
                let x=b[j].x-b[i].x,y=b[j].y-b[i].y,d=max(0.0001,hypot(x,y))
                if d>=0.09 {continue}
                let u=x/d,v=y/d,w=(0.09-d)*0.5
                let speed=(b[i].dx-b[j].dx)*u+(b[i].dy-b[j].dy)*v
                b[i].x-=w*u;b[j].x+=w*u;b[i].y-=w*v;b[j].y+=w*v
                if speed>0 {let k=0.98*speed;b[i].dx-=k*u;b[i].dy-=k*v;b[j].dx+=k*u;b[j].dy+=k*v}
            }
        }
        return moving
    }
}
struct PlayAction:Codable {
    let code:String
    var value=0
    var text=""
    var points=[Int]()
    var nonce=UUID()
    init(_ code:String,_ value:Int=0,_ text:String="",points:[Int]=[]){self.code=code;self.value=value;self.text=String(text.prefix(90));self.points=points}
}
struct Party:Codable {
    var id=UUID()
    let kind:PartyKind
    var names=[String]()
    var stage="wait",note="",winner=""
    var turn=0,round=1,revision=0
    var score=[Int](repeating:0,count:6)
    var hands=[[Int]](repeating:[],count:6),amounts=[Int](repeating:0,count:6)
    var deck=[Int](),trump=0,drawCount=0,defender=1,table=[Int](),limit=6
    var balls=[ShotBall](),lanes=[0,2],distance=[0,0],penalty=[0,0],tick=0
    var roles=[String](repeating:"",count:6),dead=[Int](),votes=[Int](repeating:-1,count:6)
    var strokes=[[Int]](),word="",chat=[String]()
    var active:[Int] {names.indices.filter{!dead.contains($0)}}
    var sane:Bool {
        guard (1...kind.maxPeople).contains(names.count),names.allSatisfy({$0.count<=24}),names.indices.contains(turn),score.count==6,roles.count==6,hands.count==6,amounts.count==6,votes.count==6,lanes.count==2,distance.count==2,penalty.count==2 else{return false}
        guard hands.flatMap({$0}).allSatisfy({(0..<36).contains($0)}),table.allSatisfy({(0..<36).contains($0)}),(0..<36).contains(trump),strokes.count<=60,strokes.allSatisfy({$0.count<=130 && $0.allSatisfy{(0...40000).contains($0)}}) else{return false}
        return stage=="wait" || stage=="end" || (names.count>=kind.minPeople && names.indices.contains(defender) && (0...1000).contains(tick) && lanes.allSatisfy{(0...2).contains($0)} && balls.count<=7 && balls.allSatisfy{$0.x.isFinite && $0.y.isFinite && (0...6).contains($0.id)})
    }
    func view(_ seat:Int)->Self {
        var v=self
        v.amounts=hands.map{$0.count};v.drawCount=deck.count;v.deck=[]
        for i in 0..<6 where i != seat {v.hands[i]=[];v.votes[i] = -1;if stage != "end" {v.roles[i]=""}}
        if turn != seat && stage != "end" {v.word=""}
        return v
    }
    mutating func start(){
        guard stage=="wait",names.count>=kind.minPeople,names.count<=kind.maxPeople else{return}
        switch kind {
        case .cards:
            deck=Array(0..<36).shuffled();trump=deck[0]
            for i in names.indices {deal(i)}
            turn=names.indices.min{lowest($0)<lowest($1)} ?? 0;defender=(turn+1)%names.count;stage="attack"
        case .pool:balls=ShotBall.rack;stage="aim"
        case .race:stage="race";tick=0
        case .mafia:
            var bag=["Мафия","Доктор"]+Array(repeating:"Мирный",count:names.count-2);bag.shuffle()
            for i in names.indices {roles[i]=bag[i]};stage="night"
        case .sketch:stage="draw";newWord()
        }
    }
    mutating func end(_ text:String){stage="end";winner=text}
    mutating func deal(_ i:Int){while hands[i].count<6,let card=deck.popLast(){hands[i].append(card)};hands[i].sort()}
    func lowest(_ i:Int)->Int {hands[i].filter{$0/9==trump/9}.min() ?? 99}
    static func card(_ n:Int)->String {["6","7","8","9","10","В","Д","К","Т"][n%9]+["♣","♦","♥","♠"][n/9]}
    func beats(_ a:Int,_ b:Int)->Bool {(a/9==b/9 && a>b) || (a/9==trump/9 && b/9 != trump/9)}
    mutating func finishTrick(_ took:Bool){
        if took {hands[defender]+=table}
        table=[]
        for offset in 0..<names.count {let i=(turn+offset)%names.count;if i != defender {deal(i)}}
        deal(defender)
        let left=names.indices.filter{!hands[$0].isEmpty}
        if left.count<=1 {end(left.isEmpty ? "Ничья":"Дурак — "+names[left[0]]);return}
        let first=took ? (defender+1)%names.count:defender
        turn=left.first(where:{$0>=first}) ?? left[0]
        defender=left.first(where:{$0>turn}) ?? left[0]
        limit=min(6,hands[defender].count);stage="attack";round+=1
    }
    mutating func cardAction(_ a:PlayAction,_ i:Int){
        if a.code=="take",i==defender,stage=="defend"{finishTrick(true);return}
        if a.code=="done",i==turn,stage=="attack",!table.isEmpty {finishTrick(false);return}
        guard a.code=="card",let j=hands[i].firstIndex(of:a.value) else{return}
        if stage=="defend",i==defender,let last=table.last,beats(a.value,last) {
            table.append(hands[i].remove(at:j));stage="attack"
            if table.count>=limit*2 || hands[turn].isEmpty {finishTrick(false)}
        } else if stage=="attack",i != defender,(table.isEmpty ? i==turn:table.contains(where:{$0%9==a.value%9})) {
            table.append(hands[i].remove(at:j));stage="defend"
        }
    }
    mutating func newWord(){
        word=["самолёт","чемодан","пальма","медуза","маяк","крокодил","космонавт","дракон","вулкан","пингвин","сёрфинг","кокос","вертолёт","корабль","велосипед","радуга","черепаха","пират","акула","банан","подводная лодка","компас","зонтик","дельфин"].randomElement()!
        strokes=[];chat=[]
    }
    mutating func advanceDraw(_ guesser:Int?){
        let old=word
        if let g=guesser {score[g]+=2;score[turn]+=1;note=names[g]+" угадал «"+old+"»"} else {note="Было слово «"+old+"»"}
        if round>=names.count*2 {end("Лучший счёт · "+String(score.max() ?? 0));return}
        turn=(turn+1)%names.count;round+=1;newWord()
    }
    mutating func mafia(_ a:PlayAction,_ i:Int){
        guard active.contains(i) else{return}
        if a.code=="message",stage=="day" {line(i,a.text);return}
        guard a.code=="vote",active.contains(a.value),votes[i]<0 else{return}
        if stage=="night" {
            guard roles[i]=="Доктор" || (roles[i]=="Мафия" && i != a.value) else{return}
            votes[i]=a.value
            let bad=roles.firstIndex(of:"Мафия")!,doc=roles.firstIndex(of:"Доктор")!
            if votes[bad]<0 || (!dead.contains(doc) && votes[doc]<0){return}
            if votes[bad] != votes[doc] {dead.append(votes[bad]);note="Ночью выбыл игрок "+names[votes[bad]]} else {note="Доктор спас игрока"}
            stage="day"
        } else {
            guard i != a.value else{return}
            votes[i]=a.value
            if active.contains(where:{votes[$0]<0}) {return}
            let counts=active.map{i in votes.filter{$0==i}.count}
            let leaders=zip(active,counts).filter{$0.1==counts.max()}.map{$0.0}
            if leaders.count==1 {dead.append(leaders[0]);note="Выбыл игрок "+names[leaders[0]]}else{note="Голоса разделились"}
            round+=1;stage="night";chat=[]
        }
        votes=Array(repeating:-1,count:6)
        if !active.contains(where:{roles[$0]=="Мафия"}){end("Город победил")}
        else if active.count<=2 {end("Мафия победила")}
    }
    mutating func line(_ i:Int,_ t:String){
        chat.append(names[i]+" · "+String(t.prefix(80)));chat=Array(chat.suffix(10))
    }
    static func barrier(_ n:Int)->Int {(n*7+n*n*5+n/3+1)%3}
    mutating func clock(){
        if stage=="race" {
            tick+=1
            if tick<=30 {return}
            for i in 0...1 {
                if penalty[i]>0 {penalty[i]-=1;continue}
                distance[i]+=1
                if distance[i]%16==0 && lanes[i]==Self.barrier(distance[i]/16){penalty[i]=10}
            }
            if distance.max()!>=300 {end(distance[0]==distance[1] ? "Ничья":"Финиш · "+names[distance[0]>distance[1] ? 0:1])}
        } else if stage=="rolling" {
            var moving=true
            for _ in 0..<12 where moving {moving=ShotBall.roll(&balls)}
            if !moving {
                let foul=balls[0].out
                let gain=balls.dropFirst().filter{$0.out}.count-score.reduce(0,+)
                score[foul ? 1-turn:turn]+=gain
                if foul {
                    balls[0]=ShotBall.rack[0]
                    for point in 0..<60 {
                        let x=0.2+Double(point%10)*0.14,y=0.17+Double(point/10)*0.13
                        if !balls.dropFirst().contains(where:{!$0.out && hypot($0.x-x,$0.y-y)<0.095}) {balls[0].x=x;balls[0].y=y;break}
                    }
                }
                if gain==0 || foul {turn=1-turn}
                stage="aim";round+=1
                if score[0]+score[1]==6 {end(score[0]==score[1] ? "Ничья":"Победа · "+names[score[0]>score[1] ? 0:1])}
            }
        }
    }
    mutating func apply(_ a:PlayAction,_ i:Int){
        guard names.indices.contains(i),stage != "end",stage != "wait" else{return}
        switch kind {
        case .cards:cardAction(a,i)
        case .mafia:mafia(a,i)
        case .race:
            if a.code=="lane",(0...2).contains(a.value){lanes[i]=a.value}
        case .pool:
            if a.code=="shot",stage=="aim",turn==i,(0...360).contains(a.value),let power=a.points.first,(1...100).contains(power){
                let angle=Double(a.value)*Double.pi/180,speed=Double(power)*0.041+0.45
                balls[0].dx=cos(angle)*speed;balls[0].dy=sin(angle)*speed;stage="rolling"
            }
        case .sketch:
            if i==turn {
                if a.code=="stroke",strokes.count<30,(2...130).contains(a.points.count),a.points.allSatisfy({(0..<40000).contains($0)}){strokes.append(a.points)}
                if a.code=="erase" {strokes=[]}
                if a.code=="skip" {advanceDraw(nil)}
            } else if a.code=="message" {
                if a.text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)==word {advanceDraw(i)}
                else {line(i,a.text)}
            }
        }
    }
}
