import SwiftUI
import Foundation

@main struct MaxWatchApp: App {
    var body: some Scene { WindowGroup { ProbeView() } }
}
struct ProbeView: View {
    @AppStorage("bridgeURL") private var bridgeURL = ""
    @State private var status = "Не проверено"
    @State private var busy = false
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.largeTitle).foregroundStyle(.blue)
                Text("MAX Watch 0.2").font(.headline)
                TextField("HTTPS адрес сервера", text: $bridgeURL)
                    .autocorrectionDisabled()
                Text(status).font(.footnote)
                Button("Проверить интернет") { Task { await check(internetOnly: true) } }.disabled(busy)
                Button("Проверить MAX") { Task { await check(internetOnly: false) } }.disabled(busy).tint(.blue)
            }.padding(4)
        }
    }
    @MainActor func check(internetOnly: Bool) async {
        busy = true; status = "Подключение…"
        defer { busy = false }
        let base = bridgeURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = internetOnly ? URL(string: "https://www.apple.com/library/test/success.html") : URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/probe"), url.scheme == "https", url.host != nil else { status = "Введите HTTPS адрес сервера"; return }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 90
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if internetOnly { status = "HTTPS: HTTP \(code)" }
            else { status = "HTTP \(code): " + String(decoding: data.prefix(500), as: UTF8.self) }
        } catch { status = "Ошибка: \(error.localizedDescription)" }
    }
}
