import SwiftUI

@main struct PocketAI:App {
    @StateObject private var bridge=Bridge()
    var body:some Scene {
        WindowGroup {
            TabView {
                Setup().environmentObject(bridge).tabItem{Label("Настройка",systemImage:"applewatch")}
                Screen().tabItem{Label("Чат",systemImage:"bubble.left.fill")}
            }.tint(.mint).preferredColorScheme(.dark)
        }
    }
}
struct Setup:View {
    @EnvironmentObject var bridge:Bridge
    @State private var key=""
    @State private var saved=Vault.read() != nil
    @State private var checking=false
    @State private var info=""
    var body:some View {
        NavigationStack {
            List {
                Section {
                    Label("WristAI",systemImage:"sparkles").font(.largeTitle.bold()).foregroundStyle(.mint)
                    Text("Русский помощник для Apple Watch").font(.headline)
                    Label(bridge.status,systemImage:"applewatch")
                    Text("Интернет нужен на iPhone. Держи его рядом с часами. Для первого запроса открой приложение на обоих устройствах.").font(.footnote)
                }
                Section("GigaChat · для физлиц") {
                    Link("1. Создать бесплатный проект",destination:URL(string:"https://developers.sber.ru/docs/ru/gigachat/individuals-quickstart")!)
                    Text("Выбери Freemium. Скопируй ключ авторизации целиком. Используется GigaChat-2 из лимита Lite. Это отдельный сервис, подписка ChatGPT не нужна.")
                    SecureField("2. Ключ авторизации",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(checking)
                    Button(checking ? "Проверка…":"Проверить и сохранить"){
                        let raw=key.trimmingCharacters(in:.whitespacesAndNewlines)
                        let clean=raw.hasPrefix("Basic ") ? String(raw.dropFirst(6)):raw
                        guard clean.count<4096,Data(base64Encoded:clean) != nil,!clean.isEmpty else{info=Problem.auth.rawValue;return}
                        checking=true
                        Task { @MainActor in
                            defer {checking=false}
                            do {
                                _=try await Giga.shared.token(clean)
                                guard Vault.save(clean) else{info="Не удалось записать ключ";return}
                                key="";saved=true;info="Готово. Задай вопрос на часах или во вкладке «Чат»."
                            } catch {info=(error as? Problem)?.rawValue ?? "Не удалось проверить ключ. Проверь интернет или повтори позже."}
                        }
                    }.disabled(key.isEmpty || checking)
                    if !info.isEmpty {Text(info)}
                    if saved {
                        Label("Ключ в связке ключей iPhone",systemImage:"checkmark.shield.fill").foregroundStyle(.mint)
                        Button("Удалить ключ",role:.destructive){
                            if Vault.remove(){key="";saved=false;info="Ключ удалён с iPhone"}
                        }.disabled(checking)
                    }
                }
                Section("Конфиденциальность"){
                    Text("При проверке ключ передаётся серверу авторизации GigaChat. Часы не получают ключ. Сервис обрабатывает вопрос и до трёх последних пар сообщений. История на часах и телефоне раздельная.")
                    Link("Лимиты GigaChat",destination:URL(string:"https://developers.sber.ru/docs/ru/gigachat/tariffs/individual-tariffs")!)
                }
            }
        }
    }
}