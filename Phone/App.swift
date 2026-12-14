import SwiftUI
import WatchConnectivity
import Foundation

final class PhonePairing: NSObject, ObservableObject, WCSessionDelegate {
    @Published var status = "Открой MAX Watch на часах"
    @Published var ready = false
    private var lastID: String?
    override init() {
        super.init()
        guard WCSession.isSupported() else { status = "WatchConnectivity недоступен"; return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    @MainActor func send(address: String, key: String) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: address), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil, url.query == nil,
              url.fragment == nil, url.path.isEmpty || url.path == "/", !key.isEmpty else {
            status = "Проверь HTTPS-адрес и ключ"; return
        }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            status = "Открой установленный MAX Watch на сопряжённых часах"; return
        }
        let id = UUID().uuidString
        lastID = id
        do {
            try session.updateApplicationContext(["setupID": id, "address": address, "key": key])
            status = "В очереди. Открой MAX Watch на часах для получения."
        } catch { status = "Передача не удалась: " + error.localizedDescription }
    }
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.ready = state == .activated
            if !self.ready { self.status = error?.localizedDescription ?? "Нет связи с часами" }
        }
    }
    func sessionDidBecomeInactive(_ session: WCSession) { DispatchQueue.main.async { self.ready = false } }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async {
            guard let id = applicationContext["setupAck"] as? String, id == self.lastID else { return }
            if applicationContext["ok"] as? Bool == true {
                self.status = "Настройки сохранены на часах"
                // Remove the queued secret after the watch confirms saving it.
                try? session.updateApplicationContext(["setupComplete": id])
                self.lastID = nil
            } else { self.status = "Часы не смогли сохранить настройки" }
        }
    }
}

@main struct InstallerApp: App {
    @StateObject private var pairing = PhonePairing()
    @State private var address = ""
    @State private var key = ""
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    Section("Подключение") {
                        TextField("HTTPS-адрес сервера", text: $address)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Ключ сервера", text: $key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Отправить на часы") { pairing.send(address: address, key: key) }
                            .disabled(!pairing.ready || address.isEmpty || key.isEmpty)
                        Text(pairing.status).font(.footnote)
                    }
                    Section {
                        Text("Вставь адрес и ключ из окна сервера на компьютере. Открой MAX Watch на часах. После передачи iPhone для переписки не нужен.")
                        Text("Не вводи SMS-код или пароль MAX.").foregroundStyle(.secondary)
                    }
                }.navigationTitle("MAX Watch 0.8")
            }
        }
    }
}

