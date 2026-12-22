var log = ThreadLog(id:"a", name:"A")
let id = UUID()
let p = Packet(id:id,body:"Привет 👋",ack:false)
let raw = try JSONEncoder().encode(p)
precondition(Packet.decode(raw)?.body == p.body)
log.receive(p); log.receive(p)
precondition(log.messages.count == 1)
let ack = Packet(id:id,body:"",ack:true)
log.receive(ack)
precondition(!log.messages[0].delivered)
var other = ThreadLog(id:"b",name:"B")
other.messages.append(Message(id:id,body:p.body,mine:true))
other.receive(ack)
precondition(other.messages[0].delivered)
precondition(!Packet(id:id,body:"  ",ack:false).valid)
precondition(!Packet(id:id,body:String(repeating:"я",count:2001),ack:false).valid)
precondition(Packet.decode(Data(count:65537)) == nil)
let roundTrip = try JSONDecoder().decode(ThreadLog.self,from:JSONEncoder().encode(other))
precondition(roundTrip.messages[0].delivered && roundTrip.messages[0].body == p.body)
print("PASS: packet validation, deduplication, receipts and history")

let alice=Identity(secret:.init()),bob=Identity(secret:.init()),hop=Identity(secret:.init())
let room=Data("local-test".utf8)
let frame=try alice.pack(p,to:bob.pub,room:room)
let wire=try JSONDecoder().decode(RelayFrame.self,from:JSONEncoder().encode(frame))
var seen=SeenFrames()
precondition(seen.insert(wire))
precondition(!seen.insert(wire))
let forwarded=wire.next!
let relayRead=try hop.unpack(wire,room:room)
precondition(relayRead==nil)
let delivered=try bob.unpack(forwarded,room:room)
precondition(delivered?.body==p.body)
let receipt=try bob.pack(ack,to:alice.pub,room:room)
let back=try alice.unpack(receipt.next!,room:room)
precondition(back?.ack==true && back?.id==p.id)
precondition(wire.next?.next?.next?.steps==3 && wire.next?.next?.next?.next==nil)
print("PASS: A to relay to B, return receipt, duplicate rejection and hop limit")


for limit in [20,185,480] {
    var receiver=Fragments()
    let content=Data(repeating:28,count:4097)
    let pieces=Fragments.cut(content,limit:limit)
    precondition(pieces.allSatisfy{$0.count<=limit})
    let received=pieces.compactMap{receiver.add($0)}
    precondition(received==[content])
    precondition(receiver.add(Data([2,4]))==nil)
}
print("PASS: Bluetooth data framing and reassembly")

var codec=SpeechCodec()
let call=UUID()
var peak=0.0
for k in 0..<100 {
    let omega:Double=0.3455751918948773
    var source=[Float]()
    for t in 0..<160 { let phase=Double(k*160+t)*omega;source.append(Float(sin(phase))*0.45) }
    let packed=codec.encode(source)
    let wireAudio=VoiceFrame(call:call,sequence:UInt32(k),audio:packed).data
    precondition(wireAudio.count+28<=182)
    if k%7==0 {continue}
    let parsed=VoiceFrame.parse(wireAudio)!
    precondition(parsed.call==call && parsed.sequence==UInt32(k))
    let out=SpeechCodec.decode(parsed.audio)!
    precondition(out.count==source.count)
    var errSum:Double=0
    for t in 0..<160 { let diff=Double(out[t])-Double(source[t]);errSum+=diff*diff }
    let mse=errSum/160.0
    peak=max(peak,sqrt(mse))
}
precondition(peak<0.08 && SpeechCodec.decode(Data(repeating:255,count:83))==nil)
precondition(VoiceFrame.parse(Data(count:30))==nil)
print("PASS: voice codec, lost frames, bounds, call ID and packet size")


// Exercise the same AVAudioConverter, framing, codec and playout that the app runs.
let inputFile=try AVAudioFile(forReading:URL(fileURLWithPath:"/tmp/phrase.aiff"))
let inputFormat=inputFile.processingFormat
let target=AVAudioFormat(standardFormatWithSampleRate:8000,channels:1)!
let testCapture=Capture(inputFormat,target)!
var captured=[VoiceFrame]()
let testId=UUID()
while inputFile.framePosition<inputFile.length {
    let sourceBuffer=AVAudioPCMBuffer(pcmFormat:inputFormat,frameCapacity:2048)!
    try inputFile.read(into:sourceBuffer)
    if sourceBuffer.frameLength==0 {break}
    testCapture.convert(sourceBuffer){ bytes in
        let sent=VoiceFrame(call:testId,sequence:UInt32(captured.count+1),audio:bytes)
        captured.append(VoiceFrame.parse(sent.data)!)
    }
}
let duration=Double(inputFile.length)/inputFormat.sampleRate
precondition(duration>1 && abs(Double(captured.count)/50-duration)<0.06)
let jitter=SpeechBuffer()
var output=[Float](),reference=[Float]()
let simulatedCount=(captured.count/5)*5
for start in stride(from:0,to:simulatedCount,by:5){
    for i in start..<(start+5) {
        jitter.enqueue(captured[i])
        reference.append(contentsOf:SpeechCodec.decode(captured[i].audio)!)
    }
    if start==0 {continue}
    for _ in 0..<10 {
        var samples=[Float](repeating:0,count:80)
        samples.withUnsafeMutableBufferPointer{jitter.render($0.baseAddress!,80)}
        output+=samples
    }
}
precondition(jitter.underruns==0 && jitter.missing==0 && output.count>8000)
precondition(Array(output.dropFirst(40))==Array(reference[40..<output.count]))
precondition(output.contains{abs($0)>0.01} && output.allSatisfy{$0.isFinite})
let lossy=SpeechBuffer()
for i in 0..<20 where i != 5 {lossy.enqueue(captured[i]);lossy.enqueue(captured[i])}
precondition(lossy.received==19 && lossy.missing==1)
var recovered=[Float](repeating:0,count:20*160)
recovered.withUnsafeMutableBufferPointer{lossy.render($0.baseAddress!,$0.count)}
precondition(Array(recovered[(7*160)...])==Array(reference[(7*160)..<(20*160)]))
print("PASS: synthesized speech",duration,"seconds,",captured.count,"frames; 100 ms bursts, zero playout underruns, gap recovery")


let old=Data(#"{"id":"test","name":"A","messages":[{"id":"00000000-0000-0000-0000-000000000001","body":"hello","mine":false,"date":0,"delivered":true}]}"#.utf8)
let oldHistory=try JSONDecoder().decode(ThreadLog.self,from:old)
precondition(oldHistory.messages[0].extra==nil)
let media:[Extra]=[.photo(Data([255,216,255])+Data(repeating:7,count:29997)),.place(7.92,98.31),.voice(Data(count:4)+Data("ftyp".utf8)+Data(count:12500))]
for item in media {
    let m=Packet(id:UUID(),body:item.label,ack:false,extra:item,group:true)
    let encrypted=try alice.pack(m,to:bob.pub,room:room)
    let frameData=try JSONEncoder().encode(encrypted)
    let unpacked=try bob.unpack(encrypted,room:room)
    precondition(unpacked?.extra?.valid==true && frameData.count<=100000)
}
precondition(!Extra.place(-100,22).valid && !Extra.photo(Data(count:35000)).valid)
var receiptTest=ThreadLog(id:"group",name:"Team")
receiptTest.messages=[Message(id:id,body:"test",mine:true,waiting:["a","b"])]
receiptTest.confirm(id,from:"a");receiptTest.confirm(id,from:"a")
precondition(!receiptTest.messages[0].delivered)
receiptTest.confirm(id,from:"b");precondition(receiptTest.messages[0].delivered)
var grid=RoundState(kind:.grid);grid.moves=[0,3,1,4,2]
precondition(grid.won && grid.valid && !grid.can(8))
grid.moves=[0,0];precondition(!grid.valid)
var sticks=RoundState(kind:.sticks);sticks.moves=Array(repeating:3,count:7)
precondition(sticks.valid && sticks.won && !sticks.can(1))
print("PASS: media packets, old chats, room receipts, grid and sticks")

for _ in 0..<150 {
    let board=Fleet.generate()
    precondition(board.count==6 && Set(board).count==6 && board.allSatisfy{(0...35).contains($0)})
}
var sea=RoundState(kind:.sea)
var matchLog=ThreadLog(id:"test",name:"B")
func advanceBattle(_ g:RoundState,_ own:Bool){
    let m=Packet(id:UUID(),body:g.title,ack:false,extra:.game(g))
    precondition(matchLog.accepts(m,mine:own))
    matchLog.messages.append(Message(id:m.id,body:m.body,mine:own,extra:m.extra))
}
advanceBattle(sea,false)
for i in 0..<11 {
    let own=i%2==0
    precondition(sea.can(i))
    sea.moves.append(i)
    advanceBattle(sea,own)
    precondition(sea.pendingShot && !sea.can(1))
    sea.moves.append(own ? 37:36)
    advanceBattle(sea,!own)
    if i==1 {precondition(!sea.can(0))}
}
precondition(sea.won && sea.over && sea.seaHits(0)==6 && !sea.can(14))
var four=RoundState(kind:.four)
for col in [0,1,0,1,0,1,0] {
    let tile=four.landing(col)!
    precondition(four.can(tile));four.moves.append(tile)
}
precondition(four.valid && four.won && !four.can(37))
four.moves=[0];precondition(!four.valid)
four.moves=[35,36,37,38,39,40,41]
precondition(four.valid && !four.won)
let voices=(0..<6).map{_ in SpeechBuffer()}
for i in 0..<6 {
    for f in captured.prefix(12) { voices[i].enqueue(f) }
    var pcm=[Float](repeating:0,count:1600)
    pcm.withUnsafeMutableBufferPointer{voices[i].render($0.baseAddress!,$0.count)}
    precondition(voices[i].received==12 && voices[i].underruns==0)
}
voices[0].clear()
precondition(voices[0].received==0 && voices[1].received==12)
print("PASS: sea battle, fleet, turn ownership, four in a row and six independent audio queues")


func check17(){
    for n in 2...6 {
        var g=Party(kind:.cards,names:(1...n).map{String($0)})
        g.start()
        precondition(Set(g.deck+g.hands.flatMap{$0}).count==36 && g.view(1).hands[0].isEmpty && g.view(1).deck.isEmpty && g.view(1).sane)
        let i=g.turn,j=g.defender
        g.apply(PlayAction("card",g.hands[i][0]),i)
        precondition(g.stage=="defend")
        g.apply(PlayAction("take"),j)
        precondition(g.hands[j].count==7)
    }
    let names=["A","B"]
    var m=Party(kind:.mafia,names:names+["C","D"])
    m.start()
    precondition(m.view(1).roles.filter{!$0.isEmpty}.count==1)
    let bad=m.roles.firstIndex(of:"Мафия")!,doc=m.roles.firstIndex(of:"Доктор")!
    m.apply(PlayAction("vote",doc),bad);m.apply(PlayAction("vote",doc),doc)
    precondition(m.stage=="day" && m.dead.isEmpty)
    var s=Party(kind:.sketch,names:names);s.start()
    precondition(s.view(1).word.isEmpty)
    s.apply(PlayAction("message",0,s.word),1);precondition(s.score[1]==2)
    var p=Party(kind:.pool,names:names);p.start()
    p.apply(PlayAction("shot",0,points:[99]),0)
    precondition(p.stage=="rolling")
    var r=Party(kind:.race,names:names);r.start()
    for _ in 0..<650 {p.clock();r.clock()}
    precondition(p.round==2 && r.stage=="end")
    print("PASS: Ryadom 1.7 five game engines and filtered player views")
}
check17()

func verifyMedia18() throws {
    let gate=PushGate()
    precondition(gate.ticket()==nil)
    gate.update(true)
    let held=gate.ticket()!
    precondition(gate.allows(held))
    gate.update(false)
    precondition(!gate.allows(held))
    gate.update(true)
    precondition(!gate.allows(held))
    let start=CinemaNotice(room:UUID(),digest:String(repeating:"a",count:64),sequence:1,position:0,playing:false,duration:200)
    let play=CinemaNotice(room:start.room,digest:start.digest,sequence:2,position:45,playing:true,duration:200)
    let wrong=CinemaNotice(room:start.room,digest:start.digest,sequence:3,position:500,playing:false,duration:200)
    let restored=try JSONDecoder().decode(CinemaNotice.self,from:JSONEncoder().encode(play))
    precondition(restored.follows(start) && !start.follows(play) && !wrong.valid && !play.follows(play))
    precondition(play.needsSeek(42) && !play.needsSeek(45.2))
    print("PASS: PTT release, stale audio, cinema sync, bounds and ordering")
}
try verifyMedia18()
