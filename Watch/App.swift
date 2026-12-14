import SwiftUI
import WatchConnectivity

let mint = Color(red: 0.39, green: 0.95, blue: 0.82)

final class Wrist: NSObject, WCSessionDelegate, ObservableObject {
    @Published var draft = ""
    @Published var turns = [[String:String]]()
    @Published var waiting = false
    @Published var problem = ""
    private var current = UUID()
    override init() {
        super.init()
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SAMPLE"] == "1" {
            turns = [["role":"user","content":"Почему небо голубое?"],["role":"assistant","content":"Воздух сильнее рассеивает синий свет, чем красный. Поэтому мы видим голубое небо."]]
        }
        #endif
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func ask() {
        let q = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !waiting, !q.isEmpty else { return }
        guard q.count <= 2000 else { problem = "Сократи вопрос до 2000 символов."; return }
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            problem = "Открой Искру на iPhone рядом с часами и попробуй ещё раз."; return
        }
        waiting = true
        problem = ""
        let request = UUID()
        current = request
        let question = ["role":"user","content":q]
        let finish: (String?,String?) -> Void = { [weak self] answer, error in
            DispatchQueue.main.async {
                guard let self, self.current == request, self.waiting else { return }
                self.waiting = false
                if let answer, !answer.isEmpty {
                    self.turns = Array(self.turns.suffix(10)) + [question,["role":"assistant","content":answer]]
                    self.draft = ""
                } else { self.problem = error ?? "Ответ не получен." }
            }
        }
        var context = [question]
        for pair in stride(from: turns.count - 2, through: 0, by: -2) {
            let next = Array(turns[pair...pair+1]) + context
            guard next.reduce(0, { $0 + ($1["content"]?.utf8.count ?? 0) }) < 35000 else { break }
            context = next
        }
        WCSession.default.sendMessage(["turns":context], replyHandler: { msg in
            finish(msg["answer"] as? String, msg["error"] as? String)
        }, errorHandler: { _ in finish(nil,"Связь прервалась. Проверь iPhone.") })
        DispatchQueue.main.asyncAfter(deadline:.now()+70) { finish(nil,"iPhone не ответил вовремя.") }
    }
}

@main struct IskraWatchApp: App {
    @StateObject var chat = Wrist()
    var body: some Scene { WindowGroup { Root().environmentObject(chat) } }
}

struct Root: View {
    @EnvironmentObject var chat: Wrist
    var body: some View {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SAMPLE"] == "2" {
            NavigationStack { RussianKeyboard(draft:$chat.draft) }
        } else { Home() }
        #else
        Home()
        #endif
    }
}
struct Home: View {
    @EnvironmentObject var chat: Wrist
    @State private var clear = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 8) {
                        if chat.turns.isEmpty {
                            Image(systemName:"sparkles").font(.system(size:34,weight:.medium))
                                .foregroundStyle(mint).shadow(color:mint.opacity(0.65),radius:13)
                            Text("Спроси меня").font(.system(.headline,design:.rounded))
                        }
                        ForEach(chat.turns.indices, id: \.self) { i in
                            let me = i % 2 == 0
                            Text(verbatim:chat.turns[i]["content"] ?? "")
                                .font(.body).fixedSize(horizontal:false,vertical:true)
                                .padding(me ? 9 : 3)
                                .background(me ? mint.opacity(0.19) : .clear, in: RoundedRectangle(cornerRadius:15))
                                .frame(maxWidth:.infinity,alignment:me ? .trailing : .leading).id(i)
                        }
                        if !chat.problem.isEmpty { Text(chat.problem).font(.footnote).foregroundStyle(.orange) }
                        if chat.waiting {
                            ProgressView("Думаю…").tint(mint)
                        } else {
                            TextField("Вопрос", text:$chat.draft)
                            HStack {
                                NavigationLink { RussianKeyboard(draft:$chat.draft) } label: {
                                    Label("РУ", systemImage:"keyboard")
                                }.accessibilityLabel("Русская клавиатура")
                                Button { chat.ask() } label: {
                                    Image(systemName:chat.draft.isEmpty ? "arrow.up" : "arrow.up.circle.fill")
                                        .font(.title3).foregroundStyle(.black)
                                }.buttonStyle(.borderedProminent).tint(mint)
                                    .disabled(chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                                    .accessibilityLabel("Отправить")
                            }
                            if !chat.turns.isEmpty {
                                Button("Новый чат") { clear = true }.font(.footnote)
                            } else {
                                Text("Через ChatGPT на iPhone").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(.horizontal,3).padding(.bottom,10)
                }
                .onChange(of: chat.turns) { _, turns in
                    if !turns.isEmpty { withAnimation { reader.scrollTo(turns.count-1,anchor:.top) } }
                }
            }
            .navigationTitle("Искра").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Очистить этот диалог?",isPresented:$clear) {
                Button("Очистить",role:.destructive) { chat.turns = []; chat.draft = ""; chat.problem = "" }
            }
        }
    }
}

