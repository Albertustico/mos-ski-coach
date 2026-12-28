import SwiftUI

struct RiderPortrait: View {
    @AppStorage("riderPhoto") private var data = Data()
    @Environment(AppModel.self) private var model
    var size: CGFloat
    private var initials: String {
        guard !model.userName.isEmpty, model.userName != "Ich" else { return "" }
        return model.userName.split(separator: " ").prefix(2).compactMap(\.first).map { String($0) }.joined().uppercased()
    }
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0xC3D2DE))
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if initials.isEmpty {
                Image(systemName: "person.fill").font(.system(size: size * 0.42)).foregroundStyle(MosColor.card)
            } else {
                Text(initials).font(MosFont.of(size * 0.34, .medium)).foregroundStyle(MosColor.text)
            }
        }.frame(width: size, height: size).clipShape(Circle())
    }
}
