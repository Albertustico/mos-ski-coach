import SwiftUI
import PhotosUI

struct RiderPortrait: View {
    @AppStorage("riderPhoto") private var data = Data()
    @Environment(AppModel.self) private var model
    var size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(MosColor.card)
            if let image = UIImage(data:data) {
                Image(uiImage:image).resizable().scaledToFill()
            } else if model.userName.isEmpty {
                Image(systemName:"person.fill").font(.title2)
            } else {
                Text(model.userName.split(separator:" ").prefix(2).compactMap(\.first).map { String($0) }.joined().uppercased())
                    .font(.headline)
            }
        }.frame(width:size,height:size).clipShape(Circle())
            .overlay(Circle().stroke(.white.opacity(0.6),lineWidth:1))
    }
}

struct RiderProfileCard: View {
    @AppStorage("riderPhoto") private var data = Data()
    @Environment(AppModel.self) private var model
    @State private var item: PhotosPickerItem?
    @State private var guide = false
    @State private var failed = false
    var body: some View {
        Card {
            HStack(spacing:18) {
                PhotosPicker(selection:$item,matching:.images) {
                    RiderPortrait(size:78).overlay(alignment:.bottomTrailing) {
                        Image(systemName:"plus").padding(6).background(.black,in:Circle())
                    }
                }.accessibilityLabel("Profilbild wählen")
                VStack(alignment:.leading) {
                    TextField("Dein Name",text:Binding(get:{model.userName},set:{model.userName=$0})).font(.title2.bold())
                    if !data.isEmpty { Button("Bild entfernen") { data = Data(); item = nil } }
                }
            }
            if failed { Text("Bild konnte nicht geladen werden.") }
            Button { guide = true } label: {
                Label("So funktioniert Ski:IQ",systemImage:"info.circle").frame(minHeight:48)
            }
        }.sheet(isPresented:$guide) { IQGuide() }
        .task(id:item) {
            guard let item else { return }
            guard let bytes = try? await item.loadTransferable(type:Data.self),
                  let image = UIImage(data:bytes),
                  let preview = await image.byPreparingThumbnail(ofSize:CGSize(width:400,height:400)),
                  let jpeg = preview.jpegData(compressionQuality:0.85) else { failed = !Task.isCancelled; return }
            guard !Task.isCancelled else { return }
            data = jpeg
            failed = false
        }
    }
}

struct IQGuide: View {
    var body: some View {
        Screen(title:"So funktioniert Ski:IQ") {
            Card {
                CurveTrail(rolls:(0...120).map { sin(Double($0) * .pi / 60) * 40 })
                    .frame(height:145).accessibilityHidden(true)
                Text("01   Schwünge messen").font(.title2.bold())
                Text("Beide Sensoren verbinden und ruhig stehen. Fahre mindestens acht Schwünge am Stück. Die App bewertet jeden Schwung und fasst die Abfahrt zusammen.")
            }
            Card {
                Text("02   Deinen Fokus finden").font(.title2.bold())
                Text("Balance und Edging zählen je 30 %, Rotary 25 % und Rhythm 15 %. Die lokale Wertung skaliert das Ergebnis auf 160 Punkte.")
                Text("Tippe auf den Score und vergleiche die vier Bereiche mit deinen Bestwerten. Primary Focus zeigt dir, wo du am meisten verbessern kannst.")
            }
        }.padding(.top,24).background(MosColor.background)
    }
}
