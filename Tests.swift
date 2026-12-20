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
    let source=(0..<160).map{Float(sin(Double(k*160+$0)*2*Double.pi*440/8000)*0.45)}
    let packed=codec.encode(source)
    let wireAudio=VoiceFrame(call:call,sequence:UInt32(k),audio:packed).data
    precondition(wireAudio.count+28<=182)
    if k%7==0 {continue}
    let parsed=VoiceFrame.parse(wireAudio)!
    precondition(parsed.call==call && parsed.sequence==UInt32(k))
    let out=SpeechCodec.decode(parsed.audio)!
    precondition(out.count==source.count)
    let mse=zip(out,source).reduce(0.0){$0+pow(Double($1.0-$1.1),2)}/160
    peak=max(peak,sqrt(mse))
}
precondition(peak<0.08 && SpeechCodec.decode(Data(repeating:255,count:83))==nil)
precondition(VoiceFrame.parse(Data(count:30))==nil)
print("PASS: voice codec, lost frames, bounds, call ID and packet size")
