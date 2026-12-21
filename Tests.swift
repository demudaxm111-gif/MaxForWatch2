let q=Query(question:"Как дела?",history:[Turn(question:"Привет",answer:"Привет!")])
precondition(q.valid && q.messages.count==4)
let body=try JSONSerialization.jsonObject(with:q.body()) as! [String:Any]
precondition(body["model"] as? String=="GigaChat-2" && body["stream"] as? Bool==false)
let test=try Query.parse(Data(#"{"choices":[{"message":{"content":"Хорошо"}}]}"#.utf8))
precondition(test=="Хорошо" && !Query(question:" ",history:[]).valid)
let r=try JSONDecoder().decode(Response.self,from:Response(text:test).data)
precondition(r.text==test && (try? Query.parse(Data("{}".utf8)))==nil)
print("PASS: WristAI request, response and watch messages")