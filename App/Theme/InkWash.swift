import SwiftUI
import UIKit

/// 三档外观：跟随系统 / 宣纸日间 / 夜墨夜间。全部界面共用一套水墨色。
enum ChineseSkin: String, CaseIterable, Identifiable {
    case ink
    case paper
    case night

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ink: return "跟随系统"
        case .paper: return "宣纸日间"
        case .night: return "夜墨夜间"
        }
    }

    var symbol: String {
        switch self {
        case .ink: return "circle.lefthalf.filled"
        case .paper: return "sun.max"
        case .night: return "moon.stars"
        }
    }

    var lockedScheme: ColorScheme? {
        switch self {
        case .ink: return nil
        case .paper: return .light
        case .night: return .dark
        }
    }

    var isNight: Bool {
        switch self {
        case .night: return true
        case .paper: return false
        case .ink: return false
        }
    }

    static var current: ChineseSkin {
        let raw = AppEnv.sharedDefaults.string(forKey: "appearance.skin") ?? ChineseSkin.ink.rawValue
        return ChineseSkin(rawValue: raw) ?? .ink
    }
}

enum InkTheme {
    static var cinnabar: Color { Color(red: 0.76, green: 0.22, blue: 0.17) }
    static var gold: Color { Color(red: 0.72, green: 0.55, blue: 0.22) }
    static var pine: Color { Color(red: 0.22, green: 0.42, blue: 0.35) }
    static var azurite: Color { Color(red: 0.22, green: 0.34, blue: 0.52) }
    static var seal: Color { Color(red: 0.78, green: 0.16, blue: 0.14) }

    static var ink: Color {
        adaptive(light: UIColor(red: 0.15, green: 0.12, blue: 0.10, alpha: 1),
                 dark: UIColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 1))
    }

    static var inkSoft: Color {
        adaptive(light: UIColor(red: 0.38, green: 0.32, blue: 0.27, alpha: 1),
                 dark: UIColor(red: 0.70, green: 0.67, blue: 0.62, alpha: 1))
    }

    static var paper: Color {
        adaptive(light: UIColor(red: 0.965, green: 0.945, blue: 0.90, alpha: 1),
                 dark: UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1))
    }

    static var paperDeep: Color {
        adaptive(light: UIColor(red: 0.93, green: 0.87, blue: 0.76, alpha: 1),
                 dark: UIColor(red: 0.16, green: 0.15, blue: 0.14, alpha: 1))
    }

    static var hairline: Color {
        adaptive(light: UIColor(red: 0.55, green: 0.46, blue: 0.36, alpha: 0.28),
                 dark: UIColor(red: 0.85, green: 0.80, blue: 0.70, alpha: 0.22))
    }

    static var paperGradient: LinearGradient {
        LinearGradient(colors: [paperDeep.opacity(0.55), paper, Color(.systemBackground)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 水墨底纹：淡墨渍圆
    static func wash(_ size: CGFloat = 220) -> some View {
        ZStack {
            Circle().fill(pine.opacity(0.07)).frame(width: size, height: size).offset(x: -size * 0.35, y: -size * 0.3)
            Circle().fill(cinnabar.opacity(0.05)).frame(width: size * 0.7, height: size * 0.7).offset(x: size * 0.4, y: size * 0.25)
        }
        .blur(radius: 12)
        .allowsHitTesting(false)
    }

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { trait in
            let skin = ChineseSkin.current
            let night = skin.isNight || (skin == .ink && trait.userInterfaceStyle == .dark)
            return night ? dark : light
        })
    }
}

// MARK: - 组件

struct InkCardBackground: ViewModifier {
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(InkTheme.paper)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(InkTheme.hairline, lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.06), radius: 6, x: 0, y: 3)
            )
    }
}

extension View {
    func inkCard(padding: CGFloat = 14) -> some View {
        modifier(InkCardBackground(padding: padding))
    }

    func inkScreen() -> some View {
        background(InkTheme.paperGradient.ignoresSafeArea())
    }

    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("提示", isPresented: Binding(get: { message.wrappedValue != nil },
                                           set: { if !$0 { message.wrappedValue = nil } })) {
            Button("好") { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

struct InkSectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Rectangle().fill(InkTheme.cinnabar).frame(width: 3, height: 15)
                Text(title).font(.headline).foregroundColor(InkTheme.ink)
            }
            if let subtitle {
                Text(subtitle).font(.caption).foregroundColor(InkTheme.inkSoft)
                    .padding(.leading, 11)
            }
        }
        .padding(.vertical, 4)
    }
}

struct InkPill: View {
    let text: String
    var tint: Color = InkTheme.pine

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.14)))
            .foregroundColor(tint)
    }
}

struct InkEmpty: View {
    let title: String
    var detail: String?
    var symbol: String = "leaf"

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundColor(InkTheme.inkSoft)
            Text(title).font(.subheadline).foregroundColor(InkTheme.ink)
            if let detail {
                Text(detail).font(.caption).foregroundColor(InkTheme.inkSoft)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }
}

/// 延迟折线：values 为 0…1 的高度，-1 表示这次采样失败（断开处留空）。
struct Sparkline: Shape {
    let values: [Double]
    var closeBottom = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        let stepX = rect.width / CGFloat(values.count - 1)
        var started = false
        for (index, value) in values.enumerated() {
            if value < 0 {
                started = false
                continue
            }
            let point = CGPoint(x: CGFloat(index) * stepX, y: rect.height * CGFloat(1 - value))
            if started {
                path.addLine(to: point)
            } else {
                path.move(to: point)
                started = true
            }
        }
        return path
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 圆环状主开关的水墨盘面
struct InkDial: View {
    var progress: Double
    var isActive: Bool
    var isConnected: Bool
    var symbol: String
    var caption: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(InkTheme.paperDeep.opacity(0.55))
                    .frame(width: 208, height: 208)
                Circle()
                    .strokeBorder(InkTheme.hairline, lineWidth: 1)
                    .frame(width: 208, height: 208)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.02, min(1, progress))))
                    .stroke(isConnected ? InkTheme.pine : InkTheme.cinnabar,
                            style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 208, height: 208)
                    .animation(.easeInOut(duration: 0.45), value: progress)
                Circle()
                    .fill(isConnected ? InkTheme.pine.opacity(0.14) : InkTheme.cinnabar.opacity(0.10))
                    .frame(width: 168, height: 168)
                VStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 40, weight: .light))
                        .foregroundColor(isConnected ? InkTheme.pine : InkTheme.cinnabar)
                    Text(caption)
                        .font(.footnote)
                        .foregroundColor(InkTheme.inkSoft)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive ? "断开连接" : "开启连接")
    }
}

struct StatCell: View {
    let title: String
    let value: String
    var tint: Color = InkTheme.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2).foregroundColor(InkTheme.inkSoft)
            Text(value).font(.callout.monospacedDigit().weight(.medium)).foregroundColor(tint)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
