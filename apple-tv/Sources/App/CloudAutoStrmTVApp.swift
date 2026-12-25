import SwiftUI

// MARK: - Obsidian & Champagne Gold Theme Palette

public extension Color {
    static let obsidianBg = Color(hex: 0x090A0D)
    static let obsidianSurface = Color(hex: 0x12151E)
    static let obsidianCard = Color(hex: 0x181C27)
    static let champagneGold = Color(hex: 0xE5B869)
    static let champagneSoft = Color(hex: 0xF3D396)
    static let textPrimary = Color(hex: 0xEEF0F5)
    static let textSecondary = Color(hex: 0x9BA3B4)

    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Reusable tvOS Focus Button Styles

public struct CinemaPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 26, weight: .bold))
            .foregroundColor(Color.obsidianBg)
            .padding(.horizontal, 34)
            .padding(.vertical, 18)
            .background(
                LinearGradient(
                    colors: isFocused
                        ? [Color.champagneSoft, Color.champagneGold]
                        : [Color.champagneGold, Color(hex: 0xC99848)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(isFocused ? 0.85 : 0.15), lineWidth: isFocused ? 3 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.06 : 1.0))
            .shadow(color: Color.champagneGold.opacity(isFocused ? 0.45 : 0.12), radius: isFocused ? 22 : 8, y: 6)
            .animation(.easeOut(duration: 0.18), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct CinemaGhostButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused
    public var isHighlighted: Bool

    public init(isHighlighted: Bool = false) {
        self.isHighlighted = isHighlighted
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 24, weight: .semibold))
            .foregroundColor(isFocused ? Color.obsidianBg : (isHighlighted ? Color.champagneSoft : Color.textPrimary))
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        isFocused
                            ? Color.champagneGold
                            : (isHighlighted ? Color.champagneGold.opacity(0.18) : Color.white.opacity(0.09))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        isFocused
                            ? Color.champagneSoft
                            : (isHighlighted ? Color.champagneGold.opacity(0.65) : Color.white.opacity(0.14)),
                        lineWidth: isFocused ? 3 : 1.5
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.05 : 1.0))
            .shadow(color: Color.champagneGold.opacity(isFocused ? 0.35 : 0), radius: 16, y: 4)
            .animation(.easeOut(duration: 0.18), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct CinemaCardButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var isFocused
    public var cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = 20) {
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        isFocused ? Color.champagneGold : Color.white.opacity(0.08),
                        lineWidth: isFocused ? 4.5 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.98 : (isFocused ? 1.065 : 1.0))
            .shadow(color: isFocused ? Color.champagneGold.opacity(0.42) : Color.black.opacity(0.4), radius: isFocused ? 24 : 10, y: 10)
            .animation(.easeOut(duration: 0.18), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - App Entry Point

@main
struct CloudAutoStrmTVApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootContainerTVView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Color.champagneGold)
        }
    }
}

struct RootContainerTVView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ZStack(alignment: .top) {
            Color.obsidianBg.ignoresSafeArea()

            if store.isAuthenticated {
                MainTabTVView()
            } else {
                LoginView()
            }

            if store.isPreparingPlayback {
                ZStack {
                    Color.black.opacity(0.72).ignoresSafeArea()
                    VStack(spacing: 22) {
                        ProgressView()
                            .scaleEffect(1.6)
                            .tint(Color.champagneGold)
                        Text("正在为您解析高画质播放线路…")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundColor(Color.textPrimary)
                    }
                    .padding(48)
                    .background(Color.obsidianSurface.opacity(0.95))
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(Color.champagneGold.opacity(0.45), lineWidth: 2)
                    )
                }
                .transition(.opacity)
            }

            if let toast = store.toastMessage {
                Text(toast)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(Color.obsidianBg)
                    .padding(.horizontal, 34)
                    .padding(.vertical, 16)
                    .background(Color.champagneGold)
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.55), radius: 18, y: 8)
                    .padding(.top, 36)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: store.toastMessage)
        .fullScreenCover(item: $store.activePlayback) { session in
            CinemaPlayerTVView(initialSession: session)
                .environmentObject(store)
        }
    }
}

struct MainTabTVView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        TabView {
            NavigationStack {
                HomeTVView()
            }
            .tabItem {
                Label("影院首页", systemImage: "film.stack")
            }

            NavigationStack {
                SearchTVView()
            }
            .tabItem {
                Label("片库搜索", systemImage: "magnifyingglass")
            }

            NavigationStack {
                SettingsTVView()
            }
            .tabItem {
                Label("线路与设置", systemImage: "antenna.radiowaves.left.and.right")
            }
        }
        .background(Color.obsidianBg.ignoresSafeArea())
        .task(id: store.lineRevision) {
            await store.loadHomeDashboard()
        }
    }
}
