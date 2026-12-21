import Foundation

struct Turn: Codable, Identifiable {
    var id = UUID()
    let question: String
    let answer: String
}
struct Query: Codable {
    let question: String
    let history: [Turn]
    var valid: Bool {
        !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        question.count <= 800 && history.count <= 3 &&
        history.allSatisfy { $0.question.count <= 800 && $0.answer.count <= 1600 }
    }
    static let instruction = "Ты помощник на Apple Watch. Отвечай по-русски кратко, по делу, без Markdown и таблиц. Если просят перевод, дай текст на нужном языке. Ответ должен легко читаться на маленьком экране."
    var messages: [[String:String]] {
        var list = [["role":"system","content":Self.instruction]]
        for turn in history {
            list.append(["role":"user","content":turn.question])
            list.append(["role":"assistant","content":turn.answer])
        }
        list.append(["role":"user","content":question])
        return list
    }
}
enum Problem: String, LocalizedError {
    case setup = "Сначала настрой ИИ на iPhone."
    case link = "Нет связи. Открой WristAI на iPhone рядом с часами."
    case offline = "Проверь интернет на iPhone и повтори."
    case auth = "Проверь ключ и права доступа на iPhone."
    case quota = "Исчерпан лимит запросов или баланс."
    case invalid = "Введи вопрос длиной до 800 символов."
    case failed = "Сервис не дал ответа. Попробуй ещё раз."
    var errorDescription:String? { rawValue }
}