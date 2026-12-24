import SwiftUI
import UIKit

private struct PageRootKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The first page of a navigation stack has nothing to go back to. Set on pages that are pushed in one place and first in another.
    var pageRoot: Bool {
        get { self[PageRootKey.self] }
        set { self[PageRootKey.self] = newValue }
    }
}

extension View {
    /// Title in the app font with the dark "Back" of the reference.
    func pageTitle(_ title: String, line: Bool = false, color: Color = MosColor.background, root: Bool = false) -> some View {
        modifier(PageTitle(title: title, line: line, color: color, first: root))
    }

    /// A bar button without the glass circle that iOS 26 puts behind it, as in the reference. Older versions draw none.
    @ViewBuilder func barButton<Item: View>(_ placement: ToolbarItemPlacement, show: Bool = true, @ViewBuilder content: () -> Item) -> some View {
        let item = content()
        if #available(iOS 26.0, *) {
            toolbar { if show { ToolbarItem(placement: placement) { item }.sharedBackgroundVisibility(.hidden) } }
        } else {
            toolbar { if show { ToolbarItem(placement: placement) { item } } }
        }
    }

    /// Pages that start with a map have no bar, only a round button on the map.
    func mapPage() -> some View { modifier(MapPageChrome()) }
}

private struct PageTitle: ViewModifier {
    let title: String
    let line: Bool
    let color: Color
    let first: Bool
    @Environment(\.pageRoot) private var pageRoot
    @Environment(\.dismiss) private var dismiss
    private var root: Bool { first || pageRoot }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) { if line { Rectangle().fill(MosColor.line).frame(height: 1).allowsHitTesting(false) } }
            .background { if !root { SwipeBack().frame(width: 0, height: 0) } }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(!root)
            .toolbarBackground(color, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(MosFont.of(15, .semibold)).foregroundStyle(MosColor.text).lineLimit(1).accessibilityAddTraits(.isHeader)
                }
            }
            .barButton(.topBarLeading, show: !root) {
                Button { dismiss() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                        Text("Back").font(MosFont.of(15, .medium))
                    }.fixedSize()   // the bar of iOS 26 squeezes it into a circle, and the word breaks to "B..."
                        .foregroundStyle(MosColor.text).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
    }
}

private struct MapPageChrome: ViewModifier {
    @Environment(\.pageRoot) private var root
    @Environment(\.dismiss) private var dismiss

    @ViewBuilder func body(content: Content) -> some View {
        if root {
            // a sheet keeps its bar, because the button that closes it is there
            content.toolbarBackground(.hidden, for: .navigationBar).navigationBarTitleDisplayMode(.inline)
        } else {
            content
                .toolbar(.hidden, for: .navigationBar)
                .background { SwipeBack().frame(width: 0, height: 0) }
                .overlay(alignment: .topLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).foregroundStyle(MosColor.text)
                            .frame(width: 44, height: 44).floatingGlass(Circle())
                    }.accessibilityLabel("Back").padding(.leading, 12).padding(.top, 6)
                }
        }
    }
}

/// UIKit turns the swipe from the left edge off as soon as the system back button is hidden. This turns it on again.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = Gate.shared
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }
    }

    /// Without this check a swipe on the first page would lock the stack.
    private final class Gate: NSObject, UIGestureRecognizerDelegate {
        static let shared = Gate()
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let stack = gesture.view?.next as? UINavigationController else { return false }
            return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
        }
    }
}

// MARK: Dock symbols

/// House with a short line above the floor.
struct HouseSymbol: Shape {
    func path(in r: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var p = Path()
        p.move(to: at(0.5, 0.08))
        p.addLine(to: at(0.90, 0.38))
        p.addLine(to: at(0.90, 0.80))
        p.addQuadCurve(to: at(0.78, 0.92), control: at(0.90, 0.92))
        p.addLine(to: at(0.22, 0.92))
        p.addQuadCurve(to: at(0.10, 0.80), control: at(0.10, 0.92))
        p.addLine(to: at(0.10, 0.38))
        p.closeSubpath()
        p.move(to: at(0.5, 0.58)); p.addLine(to: at(0.5, 0.74))
        return p
    }
}

/// Two fir tips, the smaller one behind.
struct FirSymbol: Shape {
    func path(in r: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var p = Path()
        p.addLines([at(0.36, 0.10), at(0.70, 0.88), at(0.02, 0.88)])
        p.closeSubpath()
        p.addLines([at(0.55, 0.42), at(0.68, 0.20), at(0.98, 0.88), at(0.70, 0.88)])
        p.move(to: at(0.24, 0.62)); p.addLine(to: at(0.36, 0.52)); p.addLine(to: at(0.48, 0.62))
        return p
    }
}
