import SwiftUI
import UIKit

// Port of Ui.kt plus the theme from MainActivity.kt: shared colours, the action menu, time labels and channel logos.

/// CreekColors from the Fire TV app.
enum Theme {
    static let primary = Color(hex: 0x3FA7D6)
    static let onPrimary = Color(hex: 0x00202E)
    static let primaryContainer = Color(hex: 0x0D3B52)
    static let onPrimaryContainer = Color(hex: 0xCDEBF9)
    static let secondaryContainer = Color(hex: 0x1C2B34)
    static let background = Color(hex: 0x080B0D)
    static let surface = Color(hex: 0x11171B)
    static let onSurface = Color(hex: 0xE3E8EC)
    static let surfaceVariant = Color(hex: 0x1B242A)
    static let onSurfaceVariant = Color(hex: 0xA3B0B9)
    static let error = Color(hex: 0xFF8A80)
    static let border = Color(hex: 0x3A4852)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

struct MenuAction {
    let label: String
    let run: () -> Void
}

/// A modal list of actions over the current screen. Focus starts on the first action and stays inside;
/// Back dismisses. Choosing an action runs it, then dismisses.
struct ActionMenu: View {
    let title: String
    let actions: [MenuAction]
    let onDismiss: () -> Void
    @FocusState private var focused: Int?

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.title3)
                    .foregroundStyle(Theme.onSurface)
                    .lineLimit(2)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                ForEach(actions.indices, id: \.self) { i in
                    Button {
                        actions[i].run()
                        onDismiss()
                    } label: {
                        Text(actions[i].label).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .focused($focused, equals: i)
                }
            }
            .padding(32)
            .frame(width: 880)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 32))
            .overlay(RoundedRectangle(cornerRadius: 32).stroke(Theme.border, lineWidth: 2))
            .focusSection()
        }
        .onExitCommand(perform: onDismiss)
        .defaultFocus($focused, 0)
        .onAppear { focused = 0 }
    }
}

private nonisolated let hhmmFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
}()

private nonisolated let dayFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "EEE d MMM"
    return f
}()

nonisolated func hhmm(_ ms: Int64) -> String { hhmmFormat.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)) }
nonisolated func dayLabel(_ ms: Int64) -> String { dayFormat.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)) }

/// A channel logo loaded through the app's session, so the "Allow invalid certificates" setting applies to logos too.
struct Logo: View {
    let url: String?
    let session: URLSession
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit() }
        }
        .task(id: url) { image = await LogoCache.load(url, session) }
    }
}

private enum LogoCache {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 600
        return c
    }()

    static func load(_ url: String?, _ session: URLSession) async -> UIImage? {
        guard let url, let u = URL(string: url), u.scheme?.hasPrefix("http") == true else { return nil }
        if let hit = cache.object(forKey: url as NSString) { return hit }
        guard let data = try? await fetch(session, u, timeout: 15), let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: url as NSString)
        return img
    }
}
