import Foundation
struct Response:Codable {
    var text:String?=nil
    var error:String?=nil
    var seconds:Int?=nil
    var data:Data {(try? JSONEncoder().encode(self)) ?? Data()}
}
struct Cooldown:Error {let seconds:Int}
extension Query {
    func body()throws->Data {
        try JSONSerialization.data(withJSONObject:["model":"GigaChat-2","messages":messages,"stream":false,"max_tokens":320] as [String:Any])
    }
    static func parse(_ data:Data)throws->String {
        guard let json=try JSONSerialization.jsonObject(with:data) as? [String:Any],
            let choices=json["choices"] as? [[String:Any]],
            let message=choices.first?["message"] as? [String:Any],
            let content=message["content"] as? String else{throw Problem.failed}
        let result=content.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !result.isEmpty else{throw Problem.failed}
        return String(result.prefix(1600))
    }
}