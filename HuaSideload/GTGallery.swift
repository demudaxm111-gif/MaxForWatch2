import SwiftUI
import UIKit

struct GTGallery:View {
    @State private var items=[GTItem]()
    @State private var query=""
    @State private var category="Все"
    @State private var loading=false
    @State private var failed=false
    @State private var updated:Date?
    @AppStorage("gt.saved") private var saved=Data()
    @State private var onlySaved=false
    private var favorites:Set<String> {(try? JSONDecoder().decode(Set<String>.self,from:saved)) ?? []}
    private var results:[GTItem] {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let f=favorites
        return items.filter{ item in
            (!onlySaved || f.contains(item.name)) && (category=="Все" || category==item.category) && (q.isEmpty || [item.name,item.suggestion,item.category,item.detail].joined(separator:" ").localizedCaseInsensitiveContains(q))
        }
    }
    private var intro:some View {
        VStack(alignment:.leading,spacing:9) {
            Label("WATCH GT  •  КИТАЙ",systemImage:"applewatch").font(.caption.bold())
            Text("Приложения для часов").font(.title2.bold())
            Text("Список Huawei для серии GT. Доступность на GT 3 Pro зависит от региона и прошивки. Установка только через AppGallery в Huawei Health.").font(.subheadline)
            if let date=updated {Text("Загружено \(date.formatted(date:.abbreviated,time:.shortened))").font(.caption)}
        }.foregroundStyle(.white).padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .background(LinearGradient(colors:[Color(red:0.09,green:0.14,blue:0.34),Color(red:0.26,green:0.24,blue:0.67)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
    }
    var body:some View {
        List {
            intro.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section {
                if loading {ProgressView("Загрузка с сайта Huawei…")}
                if failed {Text(items.isEmpty ? "Не удалось получить таблицу Huawei. Проверь интернет или открой источник ниже.":"Обновление не удалось. Показана сохранённая копия.").font(.footnote).foregroundStyle(.orange)}
                HStack {
                    Picker("Категория",selection:$category){
                        ForEach(["Все"]+Set(items.map(\.category)).sorted(),id:\.self){Text($0).tag($0)}
                    }.labelsHidden()
                    Spacer()
                    Button {onlySaved.toggle()} label:{Image(systemName:onlySaved ? "star.fill":"star")}.accessibilityLabel("Только избранные").buttonStyle(.borderless)
                    Button {Task{await refresh()}}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.borderless).disabled(loading).accessibilityLabel("Обновить")
                }
                Link("Список Huawei на китайском",destination:GTIndex.source)
                Link("Как установить через Huawei Health",destination:GTIndex.help)
            }
            let matches=results
            Section("\(onlySaved ? "Избранное" : "Найдено") · \(matches.count)") {
                if matches.isEmpty && !items.isEmpty {Button("Сбросить фильтры"){query="";category="Все";onlySaved=false}}
                ForEach(matches){item in
                    NavigationLink {GTDetails(item:item,saved:$saved)} label:{
                        HStack(spacing:12){
                            Image(systemName:item.symbol).foregroundStyle(.indigo).frame(width:42,height:42).background(.indigo.opacity(0.13),in:RoundedRectangle(cornerRadius:12))
                            VStack(alignment:.leading,spacing:4){
                                Text(item.name).font(.headline)
                                Text(item.suggestion.isEmpty ? item.category:item.suggestion+" · "+item.category).font(.caption).foregroundStyle(.secondary)
                            }
                            if favorites.contains(item.name){Image(systemName:"star.fill").foregroundStyle(.orange).font(.caption)}
                        }.padding(.vertical,4)
                    }
                }
            }
        }.navigationTitle("Каталог GT").searchable(text:$query,prompt:"Название, тема или категория")
        .refreshable{await refresh()}.task {
            guard items.isEmpty else{return}
            if let d=UserDefaults.standard.data(forKey:"gt.index1"),let cache=try? JSONDecoder().decode([GTItem].self,from:d){
                items=cache;updated=UserDefaults.standard.object(forKey:"gt.date1") as? Date
            }
            await refresh()
        }
    }
    @MainActor private func refresh() async {
        guard !loading else{return}
        loading=true;failed=false
        defer {loading=false}
        do {
            let list=try await GTIndex.fetch()
            let data=try JSONEncoder().encode(list)
            items=list;updated=Date()
            UserDefaults.standard.set(data,forKey:"gt.index1")
            UserDefaults.standard.set(updated,forKey:"gt.date1")
            if !items.contains(where:{$0.category==category}) {category="Все"}
        } catch {failed = !Task.isCancelled}
    }
}
private struct GTDetails:View {
    let item:GTItem
    @Binding var saved:Data
    @State private var copied=false
    var names:Set<String> {(try? JSONDecoder().decode(Set<String>.self,from:saved)) ?? []}
    var body:some View {
        List {
            Section(item.category){
                Label(item.name,systemImage:item.symbol).font(.title2.bold()).textSelection(.enabled)
                if !item.suggestion.isEmpty {Text(item.suggestion).foregroundStyle(.secondary)}
                Button(copied ? "Название скопировано":"Скопировать название"){UIPasteboard.general.string=item.name;copied=true}
                Button(names.contains(item.name) ? "Убрать из избранного":"В избранное"){
                    var current=names
                    if current.contains(item.name){current.remove(item.name)}else{current.insert(item.name)}
                    if let data=try? JSONEncoder().encode(current){saved=data}
                }
            }
            Section("Установка на часы") {
                Text("Открой Huawei Health → Устройства → WATCH GT 3 Pro → AppGallery. Найди название в списке и нажми «Установить».")
                Text("Если раздела или приложения нет, установка через этот каталог недоступна. Некоторые приложения платные или требуют Android.").font(.footnote).foregroundStyle(.secondary)
                Link("Помощь Huawei",destination:GTIndex.help)
            }
            Section("Описание Huawei · китайский"){
                Text(item.detail).textSelection(.enabled)
                Text("Для перевода выдели текст и выбери «Перевести», если этот пункт доступен.").font(.footnote).foregroundStyle(.secondary)
                Link("Проверить оригинал",destination:GTIndex.source)
            }
        }.navigationTitle("Об приложении").navigationBarTitleDisplayMode(.inline)
    }
}