import SwiftUI
import Combine

private let ice = Color(red:0.36,green:0.96,blue:0.86)
struct Screen: View {
    @State private var draft=""
    @State private var turns=[Turn]()
    @State private var waiting=false
    @State private var error=""
    @State private var remaining=0
    @AppStorage("next") private var next:Double=0
    @State private var confirm=false
    @State private var consent=false
    @State private var generation=UUID()
    @State private var task:Task<Void,Never>?
    private let tick=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    private var ready:Bool { !waiting && remaining==0 && !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && draft.count<=800 }
    private func updateClock(){
        remaining=min(600,Int(ceil(max(0,next-Date().timeIntervalSince1970))))
    }
    private func send(){
        guard ready else{return}
        let q=Query(question:draft.trimmingCharacters(in:.whitespacesAndNewlines),history:Array(turns.suffix(3)))
        let id=UUID()
        generation=id
        waiting=true;error=""
        task=Task { @MainActor in
            defer {if generation==id {waiting=false}}
            do {
                let text=try await Client.reply(q)
                guard generation==id else{return}
                turns.append(Turn(question:q.question,answer:text))
                if turns.count>12 {turns.removeFirst()}
                draft=""
                next=0
            } catch let e as Cooldown {
                guard generation==id else{return}
                next=Date().timeIntervalSince1970+Double(e.seconds)
                error="Сервис занят. Повтори через несколько секунд."
            } catch {
                guard generation==id else{return}
                self.error=(error as? Problem)?.rawValue ?? Problem.offline.rawValue
            }
            updateClock()
        }
    }
    private func cancel(){
        generation=UUID();task?.cancel();waiting=false
    }
    @ViewBuilder private var editor:some View {
        TextField("Задай вопрос",text:$draft).disabled(waiting)
        #if os(iOS)
        .textFieldStyle(.roundedBorder)
        #endif
        if draft.count>800 {Text(Problem.invalid.rawValue).foregroundStyle(.orange)}
        if !error.isEmpty {Text(error).font(.footnote).foregroundStyle(.orange)}
        if waiting {
            HStack {ProgressView();Button("Отмена"){cancel()}}
        } else {
            Button {
                updateClock()
                if consent {send()} else {confirm=true}
            } label:{
                Label(remaining>0 ? "Через \(remaining) с":"Спросить",systemImage:remaining>0 ? "clock":"arrow.up.circle.fill")
                    .font(.headline).frame(maxWidth:.infinity)
            }.buttonStyle(.borderedProminent).tint(ice).foregroundStyle(.black).disabled(!ready)
        }
    }
    private func card(_ turn:Turn)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(turn.question).font(.footnote).foregroundStyle(ice)
            Text(verbatim:turn.answer).font(.body).fixedSize(horizontal:false,vertical:true)
            #if os(iOS)
            .textSelection(.enabled)
            #endif
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:15))
    }
    var body:some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        Color.clear.frame(height:1).id("top")
                        if let last=turns.last {card(last)}
                        else {
                            Label("WristAI",systemImage:"sparkles").font(.title2.bold()).foregroundStyle(ice)
                            Text("Короткие ответы на русском").font(.footnote).foregroundStyle(.secondary)
                        }
                        editor
                        if turns.isEmpty {
                            ForEach(["Переведи на тайский: ","Объясни просто: ","Как сказать по-английски: "],id:\.self){ t in
                                Button{draft=t}label:{Text(t).font(.footnote).frame(maxWidth:.infinity,alignment:.leading)}.buttonStyle(.bordered).disabled(waiting)
                            }
                        } else {
                            Button("Новый чат"){cancel();turns=[];draft="";error=""}.tint(ice)
                            ForEach(Array(turns.dropLast().reversed())){turn in card(turn)}
                        }
                        Text("GigaChat · Режим Freemium с лимитом. Не отправляй личные данные. История только на этом устройстве до закрытия процесса.").font(.caption2).foregroundStyle(.secondary)
                    }.padding(.horizontal,6).padding(.bottom,12).frame(maxWidth:560)
                }.onChange(of:turns.last?.id){_,_ in reader.scrollTo("top",anchor:.top)}
            }.background(LinearGradient(colors:[Color(red:0.085,green:0.08,blue:0.22),.black],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        }.preferredColorScheme(.dark)
        .onAppear{updateClock()}.onReceive(tick){_ in updateClock()}
        .alert("Отправить в GigaChat?",isPresented:$confirm){
            Button("Разрешить на сеанс"){consent=true;send()}
            Button("Отмена",role:.cancel){}
        }message:{Text("Сервис и его провайдеры получат вопрос и до трёх последних пар сообщений. Не отправляй секреты.")}
    }
}