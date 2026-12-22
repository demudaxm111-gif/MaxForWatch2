import Foundation
struct Packet:Codable {let id:UUID;let body:String;let ack:Bool;var extra:Extra?=nil}
enum Extra:Codable {case photo(Data), voice(Data), game(RoundState)}
struct RoundState:Codable {let match:UUID;let kind:String;let moves:[Int]}
let uuid=UUID()
let packets=[Packet(id:uuid,body:"Привет с iPhone!",ack:false),Packet(id:uuid,body:"",ack:true),Packet(id:UUID(),body:"Фотография",ack:false,extra:.photo(Data([255,216,255]))),Packet(id:UUID(),body:"Голосовое сообщение",ack:false,extra:.voice(Data([0,0,0,12,102,116,121,112,0,0,0,0,0]))),Packet(id:UUID(),body:"Крестики-нолики",ack:false,extra:.game(RoundState(match:UUID(),kind:"grid",moves:[0,1,3,2,6])))]
if CommandLine.arguments.last=="verify" {
 let messages=try JSONDecoder().decode([Packet].self,from:Data(contentsOf:URL(fileURLWithPath:"result.json")))
 precondition(messages.count==5 && messages[1].ack && messages[0].id==messages[1].id)
 print("PASS: Objective-C to Swift wire format")
}else{try JSONEncoder().encode(packets).write(to:URL(fileURLWithPath:"in.json"))}
