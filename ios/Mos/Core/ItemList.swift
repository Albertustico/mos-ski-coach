import MosCore
import PhotosUI
import SwiftData
import SwiftUI

/// Describes which fields an entry has. One editor serves all simple lists.
struct ItemForm {
    enum When { case none, day, dayTime, time }
    struct Choice { var key: String; var title: String; var options: [String] }

    var kind: Kind
    var screen: String
    var text = "Notiz"
    var when = When.none
    var whenTitle = "Datum"
    var amount: String?             // title of the money field
    var number: String?
    var choices: [Choice] = []
    var extras: [(key: String, title: String)] = []
    var tags = false
    var priority = false
    var photo = false
    var checkable = false
    var calendar = false
    var icon = "circle"
    var emptyText = ""
    var hint: String?

    static let task = ItemForm(kind: .task, screen: "Aufgaben", when: .dayTime, whenTitle: "Fällig", extras: [("minutes", "Dauer in Minuten"), ("project", "Projekt")], tags: true, priority: true,
                               checkable: true, calendar: true, icon: "checkmark.circle", emptyText: "Lege eine Aufgabe an oder sage JARVIS: Erinnere mich morgen an das Trikot.")
    static let exam = ItemForm(kind: .exam, screen: "Prüfungen", text: "Themen", when: .dayTime, whenTitle: "Termin", choices: [Choice(key: "art", title: "Art", options: ["Klassenarbeit", "Test", "Mündlich", "Referat", "Sonstiges"])],
                               extras: [("subject", "Fach")], checkable: true, calendar: true, icon: "doc.badge.clock", emptyText: "Trage deine nächste Klassenarbeit ein. JARVIS erinnert dich im Briefing.",
                               hint: "Der Tagesplaner legt Lernblöcke vor die Prüfung, wenn du dort planst.")
    static let note = ItemForm(kind: .note, screen: "Lernnotizen", text: "Text", extras: [("subject", "Fach")], tags: true, icon: "note.text", emptyText: "Hier sammelst du Notizen. Du kannst sie JARVIS auch diktieren: Notiere …")
    static let account = ItemForm(kind: .account, screen: "Kontostände", amount: "Stand in Euro", icon: "banknote", emptyText: "Trage deinen Kontostand von Hand ein. Es gibt keine Verbindung zu deiner Bank.",
                                  hint: "Bling bietet für Privatkunden keine offene Schnittstelle. Deshalb pflegst du den Stand selbst oder importierst eine CSV-Datei.")
    static let recurring = ItemForm(kind: .recurring, screen: "Wiederkehrend", when: .day, whenTitle: "Nächste Fälligkeit", amount: "Betrag, Ausgaben mit Minus",
                                    choices: [Choice(key: "rhythm", title: "Rhythmus", options: ["monatlich", "wöchentlich", "jährlich"])], extras: [("category", "Kategorie")], icon: "repeat", emptyText: "Abos, Taschengeld und feste Ausgaben.")
    static let meal = ItemForm(kind: .meal, screen: "Mahlzeiten", text: "Zutaten und Zubereitung", choices: [Choice(key: "when", title: "Passt zu", options: ["Frühstück", "Schule", "Vor dem Sport", "Nach dem Sport", "Abendessen", "Snack"])],
                               extras: [("time", "Dauer in Minuten"), ("allergens", "Enthält (z. B. Nüsse)")], tags: true, icon: "fork.knife", emptyText: "Sammle Rezepte und Ideen, die dir schmecken.",
                               hint: "Hier gibt es keine Kalorienziele. Iss dich satt, besonders an Trainingstagen. Bei Beschwerden hilft eine Ärztin oder ein Arzt.")
    static let clothing = ItemForm(kind: .clothing, screen: "Garderobe", choices: [Choice(key: "type", title: "Art", options: ["Oberteil", "Hose", "Jacke", "Schuhe", "Sport", "Accessoire"]),
                                   Choice(key: "season", title: "Jahreszeit", options: ["Ganzjährig", "Sommer", "Winter", "Übergang"]), Choice(key: "state", title: "Status", options: ["Im Schrank", "Wäsche", "Wunschliste"])],
                                   extras: [("color", "Farbe")], tags: true, photo: true, icon: "tshirt.fill", emptyText: "Fotografiere ein Kleidungsstück. Daraus stellst du Outfits zusammen.")
    static let care = ItemForm(kind: .care, screen: "Pflege", text: "Ablauf und Produkte", choices: [Choice(key: "when", title: "Zeitpunkt", options: ["Morgens", "Abends", "Wöchentlich", "Nach dem Sport"])],
                               checkable: true, icon: "drop.fill", emptyText: "Lege deine Routine an, zum Beispiel Reinigung, Creme und Sonnenschutz.", hint: "Teste neue Produkte erst an einer kleinen Stelle. Bei starken Hautproblemen hilft eine Hautärztin oder ein Hautarzt.")
    static let deadline = ItemForm(kind: .deadline, screen: "Fristen", text: "Grundlage und Originaltext", when: .day, whenTitle: "Frist", choices: [Choice(key: "art", title: "Art", options: ["Kündigung", "Zahlung", "Garantie", "Rückgabe", "Sonstiges"]),
                                   Choice(key: "checked", title: "Im Vertrag geprüft", options: ["nein", "ja"])], checkable: true, calendar: true, icon: "calendar.badge.exclamationmark",
                                   emptyText: "Erkannte Fristen aus Verträgen landen erst hier, wenn du sie bestätigst.", hint: "Verlasse dich nicht allein auf die Erkennung. Entscheidend ist der Text im Vertrag.")
    static let duty = ItemForm(kind: .duty, screen: "Verpflichtungen", when: .day, whenTitle: "Bis", extras: [("contract", "Vertrag")], checkable: true, icon: "list.clipboard", emptyText: "Was verlangt ein Vertrag von dir? Halte es hier fest.")
    static let question = ItemForm(kind: .question, screen: "Offene Fragen", text: "Antwort und Quelle", extras: [("contract", "Vertrag oder Thema"), ("for", "An wen")], checkable: true, icon: "questionmark.bubble", emptyText: "Sammle Fragen für deine Eltern oder eine Beratung.")
    static let talk = ItemForm(kind: .talk, screen: "Gespräch vorbereiten", text: "Anlass und Hintergrund", when: .dayTime, whenTitle: "Termin", extras: [("goal", "Mein Ziel"), ("minimum", "Was mindestens passen muss"), ("arguments", "Meine Argumente"), ("objections", "Mögliche Einwände und meine Antworten"), ("result", "Ergebnis danach")],
                               icon: "person.2.fill", emptyText: "Bereite ein Gespräch vor: Ziel, Argumente und Einwände.")
    static let source = ItemForm(kind: .source, screen: "Eigene Quellen", text: "Zusammenfassung", extras: [("url", "Fundstelle")], tags: true, icon: "books.vertical.fill", emptyText: "Sammle Quellen, die du selbst geprüft hast.")
    static let contact = ItemForm(kind: .contact, screen: "Notfallkontakte", extras: [("phone", "Telefonnummer")], icon: "phone.fill", emptyText: "Lege Menschen an, die du schnell erreichen willst.")
    static let idea = ItemForm(kind: .idea, screen: "Ideen", text: "Beschreibung", extras: [("project", "Projekt")], tags: true, priority: true, icon: "lightbulb.fill", emptyText: "Sprich oder tippe deine erste Idee ein.")
    static let place = ItemForm(kind: .place, screen: "Ort", extras: [("lat", "Breitengrad"), ("lon", "Längengrad")], icon: "mappin", emptyText: "")
    static let stop = ItemForm(kind: .stop, screen: "Haltestelle", number: "Alarmradius in Metern", extras: [("lat", "Breitengrad"), ("lon", "Längengrad"), ("route", "Route")], icon: "bus.fill", emptyText: "")
    static let homework = ItemForm(kind: .homework, screen: "Hausaufgabe", text: "Originaltext", when: .dayTime, whenTitle: "Abgabe", extras: [("subject", "Fach"), ("minutes", "Dauer in Minuten")], priority: true, checkable: true, calendar: true, icon: "checklist", emptyText: "")
    static let grade = ItemForm(kind: .grade, screen: "Note", when: .day, whenTitle: "Datum", number: "Note", choices: [Choice(key: "art", title: "Art", options: ["Klassenarbeit", "Mündlich", "Test", "Projekt"])], extras: [("subject", "Fach"), ("factor", "Faktor, leer = 1")], icon: "percent", emptyText: "")
    static let goal = ItemForm(kind: .goal, screen: "Sparziel", when: .day, whenTitle: "Wunschdatum", amount: "Zielbetrag in Euro", icon: "target", emptyText: "")
    static let deal = ItemForm(kind: .deal, screen: "Wunsch", when: .day, whenTitle: "Frühestens kaufen am", amount: "Preisgrenze in Euro", number: "Menge in Gramm, Milliliter oder Stück",
                               choices: [Choice(key: "unit", title: "Einheit", options: ["g", "ml", "Stück"])], extras: [("url", "Link zum Angebot")], priority: true, icon: "tag.fill", emptyText: "")
    static let balance = ItemForm(kind: .balance, screen: "Wochenziel", number: "Wie oft pro Woche", choices: [Choice(key: "area", title: "Bereich", options: ["Schule", "Sport", "Freunde und Familie", "Projekte", "Erholung"])], icon: "scalemass", emptyText: "")
    static let routine = ItemForm(kind: .routine, screen: "Routine", text: "Schritte, einer pro Zeile", when: .time, whenTitle: "Erinnerung", choices: [Choice(key: "when", title: "Passt zu", options: ["Morgen", "Schule", "Training", "Reise", "Abend", "Eigene"])], icon: "repeat.circle", emptyText: "")
}

struct ItemList: View {
    var form: ItemForm
    @Environment(\.modelContext) private var context
    @Query private var items: [Item]
    @State private var edit: Item?
    @State private var search = ""
    @State private var showDone = false

    init(form: ItemForm) {
        self.form = form
        let k = form.kind.rawValue
        _items = Query(filter: #Predicate<Item> { $0.kind == k }, sort: \Item.created, order: .reverse)
    }

    private var visible: [Item] {
        let l = items.filter { Search.matches(search, $0.title, $0.text, $0.tags, $0["subject"]) && (showDone || !$0.done) }
        return form.when == .none ? l : l.sorted { ($0.moment ?? .distantFuture) < ($1.moment ?? .distantFuture) }
    }

    var body: some View {
        Screen(title: form.screen) {
            HStack {
                Field("Suchen", text: $search)
                Button { edit = Item(form.kind, title: "") } label: { Image(systemName: "plus") }
                    .buttonStyle(SmallButtonStyle(filled: true)).accessibilityLabel("Neu anlegen").accessibilityIdentifier("add")
            }
            if let h = form.hint { Hint(h) }
            if visible.isEmpty { EmptyNote(icon: form.icon, title: search.isEmpty ? "Noch nichts da" : "Nichts gefunden", text: form.emptyText) }
            ForEach(visible) { i in ItemRow(item: i, form: form) { edit = i } }
            if form.checkable, items.contains(where: \.done) { Toggle("Erledigte zeigen", isOn: $showDone).font(MosFont.of(16)) }
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: form) }
    }
}

struct ItemRow: View {
    @Environment(\.modelContext) private var context
    var item: Item
    var form: ItemForm
    var open: () -> Void

    private var detail: String {
        var p: [String] = []
        if !item["subject"].isEmpty { p.append(item["subject"]) }
        if form.when == .time, let m = item.minutes { p.append(Show.minuteText(m) + " Uhr") } else if let d = item.due { p.append(Show.due(d, minutes: item.minutes)) }
        for c in form.choices where !item[c.key].isEmpty { p.append(item[c.key]) }
        if form.amount != nil { p.append(MoneyText.of(item.amount)) }
        if !item["phone"].isEmpty { p.append(item["phone"]) }
        if p.isEmpty { p.append(item.text) }
        return p.joined(separator: " · ")
    }
    private var late: Bool { !item.done && form.checkable && (item.due.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false) }

    var body: some View {
        HStack(spacing: 6) {
            if form.checkable {
                Button {
                    item.finish(!item.done)
                    Notifier.remind(item)
                    try? context.save()
                    Haptic.success()
                } label: {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.system(size: 26)).foregroundStyle(MosColor.mint).frame(width: 44, height: 48)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.done ? "Wieder öffnen" : "Erledigt")
            }
            Button(action: open) {
                HStack {
                    if form.photo, let f = item.file { Thumb(file: f) }
                    Row(icon: form.icon, title: item.title.isEmpty ? "Ohne Titel" : item.title, detail: detail, tint: late ? MosColor.warning : item.priority > 1 ? MosColor.violet : MosColor.mint)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .opacity(item.done ? 0.55 : 1)
    }
}

enum MoneyText {
    static func of(_ cents: Int) -> String { Money.text(cents) }
    static func parse(_ s: String) -> Int? {
        let c = s.replacingOccurrences(of: "€", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "−", with: "-")
        let t = c.contains(",") ? c.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") : c
        guard let d = Decimal(string: t, locale: Locale(identifier: "en_US_POSIX")), abs(d) < 100_000_000 else { return nil }
        return NSDecimalNumber(decimal: d * 100).rounding(accordingToBehavior: nil).intValue
    }
    static func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
}

struct Thumb: View {
    var file: String
    var size: CGFloat = 56
    var body: some View {
        if let i = UIImage(contentsOfFile: Files.url(file).path) {
            Image(uiImage: i).resizable().scaledToFill().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
        } else {
            Image(systemName: "photo").frame(width: size, height: size).foregroundStyle(MosColor.secondary)
        }
    }
}

struct ItemEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let item: Item
    var form: ItemForm
    @State private var title = ""
    @State private var text = ""
    @State private var tags = ""
    @State private var hasDate = false
    @State private var date = Date()
    @State private var hasTime = false
    @State private var amount = ""
    @State private var number = ""
    @State private var priority = 1
    @State private var fields: [String: String] = [:]
    @State private var photo: PhotosPickerItem?
    @State private var camera = false
    @State private var file: String?
    @State private var calendar = false
    @State private var remind = true
    @State private var problem: String?
    @State private var confirm = false
    private var isNew: Bool { item.modelContext == nil }

    var body: some View {
        Screen(title: isNew ? "Neu: \(form.kind.title)" : form.kind.title) {
            Field("Titel", text: $title).accessibilityIdentifier("title")
            ForEach(form.extras, id: \.key) { x in Field(x.title, text: bind(x.key), lines: ["goal", "minimum", "arguments", "objections", "result"].contains(x.key) ? 5 : 1) }
            if let a = form.amount { Field(a, text: $amount, keyboard: .numbersAndPunctuation) }
            if let n = form.number { Field(n, text: $number, keyboard: .decimalPad) }
            ForEach(form.choices, id: \.key) { c in
                Text(c.title).font(MosFont.of(15, .medium)).foregroundStyle(MosColor.secondary)
                Chips(options: c.options, title: { $0 }, selection: bind(c.key))
            }
            if form.priority {
                Text("Priorität").font(MosFont.of(15, .medium)).foregroundStyle(MosColor.secondary)
                Chips(options: [1, 2, 3], title: { ["Normal", "Wichtig", "Dringend"][$0 - 1] }, selection: $priority)
            }
            when
            Field(form.text, text: $text, lines: 12)
            if form.tags { Field("Schlagwörter", text: $tags) }
            if form.photo { picture }
            if form.calendar, hasDate {
                Toggle("Erinnern", isOn: $remind).font(MosFont.of(17))
                if item["event"].isEmpty { Toggle("In den iPhone-Kalender eintragen", isOn: $calendar).font(MosFont.of(17)) } else { Hint("Ist im Kalender eingetragen.") }
            }
            if let problem { ErrorNote(text: problem) }
            Button("Speichern") { Task { await save() } }.buttonStyle(BigButtonStyle(filled: true)).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("save")
            if !isNew { Button("Löschen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle()) }
            Button("Abbrechen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16)
        .background(MosColor.background)
        .onAppear(perform: load)
        .onChange(of: photo) { _, p in
            Task { if let d = try? await p?.loadTransferable(type: Data.self), let i = UIImage(data: d) { keep(i) } }
        }
        .fullScreenCover(isPresented: $camera) { PhotoCamera { keep($0) }.ignoresSafeArea() }
        .confirmationDialog("Diesen Eintrag endgültig löschen?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                Notifier.cancel(item.id.uuidString)
                if !item["event"].isEmpty { CalendarBridge.remove(item["event"]) }
                Files.delete(item.file)
                context.delete(item)
                try? context.save()
                dismiss()
            }
        }
    }

    @ViewBuilder private var when: some View {
        switch form.when {
        case .none: EmptyView()
        case .time:
            Toggle(form.whenTitle, isOn: $hasTime).font(MosFont.of(17))
            if hasTime { DatePicker("Uhrzeit", selection: $date, displayedComponents: .hourAndMinute) }
        case .day, .dayTime:
            Toggle(form.whenTitle, isOn: $hasDate).font(MosFont.of(17))
            if hasDate {
                DatePicker("Tag", selection: $date, displayedComponents: .date)
                if form.when == .dayTime {
                    Toggle("Mit Uhrzeit", isOn: $hasTime).font(MosFont.of(17))
                    if hasTime { DatePicker("Uhrzeit", selection: $date, displayedComponents: .hourAndMinute) }
                }
            }
        }
    }

    private var picture: some View {
        HStack {
            if let file { Thumb(file: file, size: 90) }
            PhotosPicker(selection: $photo, matching: .images) { Label("Foto wählen", systemImage: "photo") }.buttonStyle(SmallButtonStyle())
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { camera = true } label: { Label("Aufnehmen", systemImage: "camera") }.buttonStyle(SmallButtonStyle()) }
        }
    }

    private func keep(_ i: UIImage) {
        // a wardrobe photo needs no full resolution
        let s = min(1, 1200 / max(i.size.width, i.size.height))
        let size = CGSize(width: i.size.width * s, height: i.size.height * s)
        let small = UIGraphicsImageRenderer(size: size).image { _ in i.draw(in: CGRect(origin: .zero, size: size)) }
        if let d = small.jpegData(compressionQuality: 0.8) { file = try? Files.save(d, ext: "jpg") }
    }

    private func bind(_ k: String) -> Binding<String> { Binding(get: { fields[k] ?? "" }, set: { fields[k] = $0 }) }

    private func load() {
        title = item.title; text = item.text; tags = item.tags; priority = item.priority; file = item.file
        fields = item.fields
        for c in form.choices where fields[c.key] == nil { fields[c.key] = c.options.first }
        hasDate = item.due != nil
        hasTime = item.minutes != nil
        date = form.when == .time ? Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(item.minutes ?? 420) * 60) : item.moment ?? Date()
        if item.amount != 0 { amount = String(format: "%.2f", locale: Locale(identifier: "de_DE"), Double(item.amount) / 100) }
        if item.number != 0 { number = item.number.formatted(.number.locale(Locale(identifier: "de_DE")).grouping(.never)) }
    }

    private func save() async {
        let c = Calendar.current
        if form.amount != nil, !amount.isEmpty {
            guard let a = MoneyText.parse(amount) else { problem = "Der Betrag ist keine Zahl."; return }
            if form.kind == .account, a != item.amount {
                // every changed balance becomes one point of the wealth history
                context.insert(Activity(kind: "balance", title: title, value: Double(a) / 100))
            }
            item.amount = a
        }
        if form.number != nil, !number.isEmpty {
            guard let n = MoneyText.number(number) else { problem = "Die Zahl ist nicht lesbar."; return }
            item.number = n
        }
        item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.text = text; item.tags = tags; item.priority = priority
        if item.file != file { Files.delete(item.file); item.file = file }
        item.fields = fields.filter { !$0.value.isEmpty }
        item.due = form.when == .time ? nil : hasDate ? c.startOfDay(for: date) : nil
        item.minutes = hasTime && (form.when == .time || (form.when == .dayTime && hasDate)) ? c.component(.hour, from: date) * 60 + c.component(.minute, from: date) : nil
        if isNew { context.insert(item) }
        try? context.save()
        if form.calendar {
            if remind { if item.due != nil { _ = await Notifier.allow() }; Notifier.remind(item) } else { Notifier.cancel(item.id.uuidString) }
            if calendar, let d = item.due {
                do {
                    item["event"] = try await CalendarBridge.add(title: item.title, notes: item.text, date: d, minutes: item.minutes)
                    try? context.save()
                } catch { problem = error.localizedDescription; return }
            }
        }
        if form.kind == .routine {
            Notifier.cancel("routine-" + item.id.uuidString)
            if let m = item.minutes, await Notifier.allow() { Notifier.daily("routine-" + item.id.uuidString, title: "Routine", text: item.title, minutes: m) }
        }
        dismiss()
    }
}

/// System camera for a single photo.
struct PhotoCamera: UIViewControllerRepresentable {
    var done: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: PhotoCamera
        init(_ p: PhotoCamera) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let i = info[.originalImage] as? UIImage { parent.done(i) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
