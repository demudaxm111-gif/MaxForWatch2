import SwiftUI
import WatchConnectivity

final class LinkToPhone:NSObject,WCSessionDelegate {
    static let shared=LinkToPhone()
    override init(){super.init();WCSession.default.delegate=self;WCSession.default.activate()}
    func session(_ s:WCSession,activationDidCompleteWith state:WCSessionActivationState,error:Error?){}
    func ask(_ data:Data)async throws->Data {
        let session=WCSession.default
        guard session.activationState == .activated,session.isReachable else{throw Problem.link}
        return try await withCheckedThrowingContinuation { (reply:CheckedContinuation<Data,Error>) in
            session.sendMessageData(data,replyHandler:{reply.resume(returning:$0)},errorHandler:{_ in reply.resume(throwing:Problem.link)})
        }
    }
}
enum Client {
    static func reply(_ q:Query) async throws->String {
        guard q.valid else {throw Problem.invalid}
        let data=try await LinkToPhone.shared.ask(JSONEncoder().encode(q))
        let response=try JSONDecoder().decode(Response.self,from:data)
        if let n=response.seconds {throw Cooldown(seconds:n)}
        if let message=response.error {throw Problem(rawValue:message) ?? Problem.failed}
        guard let text=response.text else{throw Problem.failed}
        return text
    }
}
@main struct WatchAI:App {
    init(){_=LinkToPhone.shared}
    var body: some Scene {WindowGroup{Screen()}}
}