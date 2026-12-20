import Foundation

struct GTItem: Codable, Identifiable {
    var id:String { name }
    let name:String
    let category:String
    let detail:String
    var suggestion:String {
        let terms=[("计算器","Калькулятор"),("喝水","Вода"),("地图","Карты и навигация"),("天气","Погода"),("音乐","Музыка"),("微信","WeChat"),("清单","Список задач"),("阅读","Чтение"),("日历","Календарь"),("健身","Тренировки"),("二维码","QR-коды"),("提醒","Напоминания"),("笔记","Заметки"),("英语","Английский"),("俄语","Русский"),("词典","Словарь"),("听书","Аудиокниги"),("拼图","Пазлы"),("篮球","Баскетбол"),("跳跃","Прыжки"),("运动","Спорт"),("记忆","Память"),("倒数","Обратный отсчёт"),("高度","Высота"),("咖啡","Кофе"),("天气","Прогноз"),("旅行","Путешествия"),("宠物","Питомец"),("迷题","Головоломка"),("节奏","Ритм"),("药","Лекарства"),("拳击","Бокс"),("小说","Книги")]
        return terms.first{ name.contains($0.0) }?.1 ?? ""
    }
    var symbol:String {
        switch category {
        case "Игры и досуг":return "gamecontroller.fill"
        case "Спорт и здоровье":return "heart.fill"
        case "Музыка и аудио":return "headphones"
        case "Обучение","Чтение":return "book.fill"
        case "Поездки":return "map.fill"
        case "Общение":return "bubble.left.fill"
        default:return "square.grid.2x2.fill"
        }
    }
}
enum GTIndex {
    static let source=URL(string:"https://consumer.huawei.com/cn/support/content/zh-cn15878302/")!
    static let help=URL(string:"https://consumer.huawei.com/ru/support/content/ru-ru16066729/")!
    static let categories=["实用工具":"Инструменты","休闲娱乐":"Игры и досуг","运动健康":"Спорт и здоровье","智慧出行":"Поездки","影音娱乐":"Музыка и аудио","新闻阅读":"Чтение","教育学习":"Обучение","社交通讯":"Общение","旅游住宿":"Поездки","航空高铁":"Поездки","游戏娱乐":"Игры и досуг","银行":"Финансы","资讯生活":"Новости","金融理财":"Финансы","出行导航":"Поездки","便捷生活":"На каждый день","汽车":"Авто"]
    static func parse(_ data:Data)throws->[GTItem] {
        guard data.count<3000000,let html=String(data:data,encoding:.utf8),html.contains("HUAWEI WATCH GT 3 Pro"),html.contains("应用市场") else{throw URLError(.cannotParseResponse)}
        let row=try NSRegularExpression(pattern:"(?is)<tr\\b[^>]*>(.*?)</tr>")
        let cell=try NSRegularExpression(pattern:"(?is)<td\\b[^>]*>(.*?)</td>")
        func parts(_ regex:NSRegularExpression,_ s:String)->[String] {
            let ns=s as NSString
            return regex.matches(in:s,range:NSRange(location:0,length:ns.length)).map{ns.substring(with:$0.range(at:1))}
        }
        func clean(_ s:String)->String {
            s.replacingOccurrences(of:"<[^>]+>",with:" ",options:.regularExpression).replacingOccurrences(of:"&nbsp;",with:" ").replacingOccurrences(of:"&amp;",with:"&").split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        }
        var result=[GTItem](),seen=Set<String>()
        for tr in parts(row,html) {
            let t=parts(cell,tr).map(clean)
            guard t.count==3,let category=categories[t[1]],!t[0].isEmpty,!t[0].contains("下架"),!t[0].contains("停止运营"),!t[0].contains("HarmonyOS"),t[0] != "QQ" else{continue}
            let names=t[0].hasPrefix("莱特") ? t[0].split(separator:" ").map(String.init):[t[0]]
            for name in names where name.count<80 && seen.insert(name).inserted {
                result.append(GTItem(name:name,category:category,detail:String(t[2].prefix(3000))))
            }
        }
        guard result.count>=10 else{throw URLError(.cannotParseResponse)}
        return result
    }
    static func fetch() async throws -> [GTItem] {
        let request=URLRequest(url:source,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:18)
        let (data,response)=try await URLSession.shared.data(for:request)
        guard response.url==source,(response as? HTTPURLResponse)?.statusCode==200 else{throw URLError(.badServerResponse)}
        return try parse(data)
    }
}