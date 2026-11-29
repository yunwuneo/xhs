import SwiftUI
import UIKit

enum Palette {
    static let canvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.055, green: 0.055, blue: 0.065, alpha: 1)
            : UIColor(red: 0.965, green: 0.965, blue: 0.973, alpha: 1)
    })

    static let card = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.105, green: 0.105, blue: 0.120, alpha: 1)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    })

    static let cardBorder = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.07)
            : UIColor(white: 0.0, alpha: 0.045)
    })

    static let elevatedSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.145, green: 0.145, blue: 0.165, alpha: 1)
            : UIColor(red: 0.945, green: 0.945, blue: 0.958, alpha: 1)
    })

    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.28, blue: 0.37, alpha: 1)
            : UIColor(red: 0.96, green: 0.16, blue: 0.27, alpha: 1)
    })

    static let accentSoft = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.28, blue: 0.37, alpha: 0.16)
            : UIColor(red: 0.96, green: 0.16, blue: 0.27, alpha: 0.09)
    })

    static let placeholder = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1)
            : UIColor(red: 0.92, green: 0.92, blue: 0.935, alpha: 1)
    })

    static let online = Color(red: 0.19, green: 0.78, blue: 0.45)

    static let avatarGradients: [(Color, Color)] = [
        (Color(red: 0.98, green: 0.43, blue: 0.48), Color(red: 0.94, green: 0.24, blue: 0.38)),
        (Color(red: 0.34, green: 0.62, blue: 0.96), Color(red: 0.24, green: 0.44, blue: 0.88)),
        (Color(red: 0.96, green: 0.64, blue: 0.30), Color(red: 0.90, green: 0.44, blue: 0.24)),
        (Color(red: 0.25, green: 0.76, blue: 0.64), Color(red: 0.16, green: 0.58, blue: 0.54)),
        (Color(red: 0.66, green: 0.48, blue: 0.94), Color(red: 0.48, green: 0.34, blue: 0.84)),
        (Color(red: 0.88, green: 0.52, blue: 0.68), Color(red: 0.72, green: 0.34, blue: 0.56)),
    ]

    static func avatarGradient(for name: String) -> LinearGradient {
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let pair = avatarGradients[abs(hash) % avatarGradients.count]
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

enum Metrics {
    static let feedOuterPadding: CGFloat = 8
    static let feedColumnSpacing: CGFloat = 8
    static let feedRowSpacing: CGFloat = 8
    static let cardRadius: CGFloat = 12
    static let compactCardRadius: CGFloat = 10
}

enum Formatters {
    static func compactCount(_ raw: String?, delta: Int = 0) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return delta > 0 ? "\(delta)" : nil
        }
        if let numeric = Int(raw) {
            let value = max(0, numeric + delta)
            if value >= 100_000 {
                return String(format: "%.0f万", Double(value) / 10_000.0)
            } else if value >= 10_000 {
                return String(format: "%.1f万", Double(value) / 10_000.0)
            }
            return "\(value)"
        }
        return raw
    }

    static func duration(_ seconds: Int?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let minutes = seconds / 60
        let remaining = seconds % 60
        return String(format: "%02d:%02d", minutes, remaining)
    }

    static func publishDate(_ timestampMs: Int64?) -> String? {
        guard let timestampMs, timestampMs > 0 else { return nil }
        let seconds = timestampMs > 10_000_000_000 ? Double(timestampMs) / 1000.0 : Double(timestampMs)
        let date = Date(timeIntervalSince1970: seconds)
        let now = Date()
        let delta = now.timeIntervalSince(date)
        if delta >= 0 && delta < 3600 {
            let mins = max(1, Int(delta / 60))
            return "\(mins)分钟前"
        } else if delta >= 0 && delta < 86_400 {
            let hours = Int(delta / 3600)
            return "\(hours)小时前"
        } else if delta >= 0 && delta < 86_400 * 7 {
            let days = Int(delta / 86_400)
            return "\(days)天前"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
            ? "MM-dd"
            : "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func byteSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -1.0

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    let width = max(proxy.size.width, 1)
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.22), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: width * 0.85)
                    .offset(x: phase * width * 1.6)
                }
                .clipped()
                .allowsHitTesting(false)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                    phase = 1.2
                }
            }
    }
}

extension View {
    func shimmer() -> some View {
        modifier(ShimmerModifier())
    }
}

struct ToastPill: View {
    let icon: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Label(message, systemImage: icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)

            if let actionTitle, let action {
                Button(actionTitle) {
                    action()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular.interactive(), in: .capsule)
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
    }
}
