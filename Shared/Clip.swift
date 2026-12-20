import Foundation
struct Clip: Codable,Identifiable,Hashable {
 let id:String
 let title:String
 var duration:String = ""
 static func parse(_ raw:String)->String? {
  let s=raw.trimmingCharacters(in:.whitespacesAndNewlines)
  func valid(_ x:String?)->String? {guard let x, x.range(of:"^[A-Za-z0-9_-]{11}$",options:.regularExpression) != nil else{return nil};return x}
  if let id=valid(s){return id}
  guard let u=URLComponents(string:s),let host=u.host?.lowercased(),["http","https"].contains(u.scheme?.lowercased() ?? "") else{return nil}
  let a=u.path.split(separator:"/").map(String.init)
  if host=="youtu.be" {return valid(a.first)}
  guard host=="youtube.com" || host.hasSuffix(".youtube.com") else{return nil}
  if a.count>1 && ["shorts","embed","live"].contains(a[0]) {return valid(a[1])}
  return valid(u.queryItems?.first(where:{$0.name=="v"})?.value)
 }
 static func results(_ html:String)->[Clip] {
  guard let start=html.range(of:"var ytInitialData = ")?.upperBound,
   let end=html[start...].range(of:";</script>")?.lowerBound,
   let obj=try? JSONSerialization.jsonObject(with:Data(html[start..<end].utf8)) else{return []}
  var clips=[Clip]()
  func visit(_ x:Any){
   guard clips.count<18 else{return}
   if let a=x as? [Any]{for v in a {visit(v)}}
   if let d=x as? [String:Any]{
    if let v=d["videoRenderer"] as? [String:Any],let id=v["videoId"] as? String,parse(id)==id,
     let title=v["title"] as? [String:Any],let runs=title["runs"] as? [[String:Any]],let name=runs.first?["text"] as? String {
     if !clips.contains(where:{$0.id==id}) { clips.append(Clip(id:id,title:name,duration:(v["lengthText"] as? [String:Any])?["simpleText"] as? String ?? "")) }
    } else {for v in d.values {visit(v)}}
   }
  }
  visit(obj);return clips
 }
}
