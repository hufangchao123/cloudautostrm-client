import SwiftUI

// MARK: - Glassmorphism Cinema Edition (v0.4.0) Palette & Gradients

public extension Color {
    static let obsidianBg = Color(hex: 0x07080C)
    static let obsidianSurface = Color(hex: 0x11141E)
    static let obsidianCard = Color(hex: 0x171B27)
    static let champagneGold = Color(red: 0.898, green: 0.722, blue: 0.412)
    static let champagneSoft = Color(hex: 0xF5D9A0)
    static let textPrimary = Color(hex: 0xF1F3F8)
    static let textSecondary = Color(hex: 0xA0A8BC)

    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public extension LinearGradient {
    /// Subtle 1pt top-lit glass specular border stroke (white opacity 0.28 -> 0.04)
    static var cinemaGlassSpecular: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.28), Color.white.opacity(0.04)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Champagne-tinted top-lit specular border for active / highlighted glass surfaces
    static var cinemaGoldSpecular: LinearGradient {
        LinearGradient(
            colors: [Color.champagneSoft.opacity(0.75), Color.champagneGold.opacity(0.16)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// High-contrast focused outline for Siri Remote living-room navigation
    static var cinemaFocusSpecular: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.92), Color.champagneSoft],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Native tvOS 16+ Frosted Glass Surfaces & Ambient Color Wash

public enum CinemaGlassTier {
    case ultraThin
    case thin
    case regular
}

public struct CinemaGlassSurfaceModifier: ViewModifier {
    let tier: CinemaGlassTier
    let cornerRadius: CGFloat
    let tint: Color
    let isHighlighted: Bool

    public func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    materialLayer
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tint)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isHighlighted ? LinearGradient.cinemaGoldSpecular : LinearGradient.cinemaGlassSpecular,
                        lineWidth: isHighlighted ? 1.5 : 1
                    )
            )
            .shadow(color: Color.black.opacity(0.38), radius: 24, y: 12)
    }

    @ViewBuilder
    private var materialLayer: some View {
        switch tier {
        case .ultraThin:
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
        case .thin:
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.thinMaterial)
        case .regular:
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.regularMaterial)
        }
    }
}

public struct CinemaGlassPillModifier: ViewModifier {
    let tier: CinemaGlassTier
    let tint: Color
    let isHighlighted: Bool

    public func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    materialLayer
                    Capsule().fill(tint)
                }
            )
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHighlighted ? LinearGradient.cinemaGoldSpecular : LinearGradient.cinemaGlassSpecular,
                        lineWidth: isHighlighted ? 1.5 : 1
                    )
            )
            .shadow(color: Color.black.opacity(0.28), radius: 14, y: 6)
    }

    @ViewBuilder
    private var materialLayer: some View {
        switch tier {
        case .ultraThin:
            Capsule().fill(.ultraThinMaterial)
        case .thin:
            Capsule().fill(.thinMaterial)
        case .regular:
            Capsule().fill(.regularMaterial)
        }
    }
}

public extension View {
    func cinemaGlassSurface(
        _ tier: CinemaGlassTier = .ultraThin,
        cornerRadius: CGFloat = 24,
        tint: Color = Color.obsidianBg.opacity(0.24),
        isHighlighted: Bool = false
    ) -> some View {
        modifier(
            CinemaGlassSurfaceModifier(
                tier: tier,
                cornerRadius: cornerRadius,
                tint: tint,
                isHighlighted: isHighlighted
            )
        )
    }

    func cinemaGlassPill(
        _ tier: CinemaGlassTier = .ultraThin,
        tint: Color = Color.obsidianBg.opacity(0.26),
        isHighlighted: Bool = false
    ) -> some View {
        modifier(
            CinemaGlassPillModifier(
                tier: tier,
                tint: tint,
                isHighlighted: isHighlighted
            )
        )
    }
}

/// Soft blurred ambient hero backdrop wash behind Home / Detail / Settings views
/// so `.ultraThinMaterial` and `.thinMaterial` surfaces naturally absorb film colors.
public struct CinemaAmbientBackdropView: View {
    public let imageURL: URL?
    public let intensity: Double

    public init(imageURL: URL?, intensity: Double = 0.46) {
        self.imageURL = imageURL
        self.intensity = intensity
    }

    public var body: some View {
        ZStack {
            Color.obsidianBg

            if let imageURL {
                GeometryReader { geo in
                    AsyncImage(url: imageURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .scaleEffect(1.22)
                                .blur(radius: 78)
                                .saturation(1.38)
                                .opacity(intensity)
                        default:
                            ambientFallbackGlow
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
            } else {
                ambientFallbackGlow
            }

            RadialGradient(
                colors: [
                    Color.champagneGold.opacity(0.11),
                    Color.clear,
                ],
                center: .topLeading,
                startRadius: 40,
                endRadius: 820
            )

            LinearGradient(
                colors: [
                    Color.obsidianBg.opacity(0.32),
                    Color.obsidianBg.opacity(0.64),
                    Color.obsidianBg.opacity(0.92),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var ambientFallbackGlow: some View {
        ZStack {
            RadialGradient(
                colors: [Color(hex: 0x26314A).opacity(0.45), Color.clear],
                center: .topTrailing,
                startRadius: 60,
                endRadius: 900
            )
            RadialGradient(
                colors: [Color.champagneGold.opacity(0.16), Color.clear],
                center: .topLeading,
                startRadius: 40,
                endRadius: 720
            )
        }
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
            .padding(.horizontal, 36)
            .padding(.vertical, 18)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isFocused ? Color.champagneSoft : Color.champagneGold)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isFocused ? LinearGradient.cinemaFocusSpecular : LinearGradient.cinemaGlassSpecular,
                        lineWidth: isFocused ? 3 : 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.06 : 1.0))
            .shadow(
                color: Color.champagneGold.opacity(isFocused ? 0.52 : 0.22),
                radius: isFocused ? 24 : 10,
                y: 8
            )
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

    private var borderGradient: LinearGradient {
        if isFocused {
            return .cinemaFocusSpecular
        }
        return isHighlighted ? .cinemaGoldSpecular : .cinemaGlassSpecular
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 24, weight: .semibold))
            .foregroundColor(isFocused ? Color.obsidianBg : (isHighlighted ? Color.champagneSoft : Color.textPrimary))
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            isFocused
                                ? Color.champagneGold
                                : (isHighlighted ? Color.champagneGold.opacity(0.18) : Color.obsidianBg.opacity(0.24))
                        )
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(borderGradient, lineWidth: isFocused ? 3 : (isHighlighted ? 1.5 : 1))
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.05 : 1.0))
            .shadow(
                color: isFocused ? Color.champagneGold.opacity(0.42) : Color.black.opacity(0.26),
                radius: isFocused ? 18 : 10,
                y: 6
            )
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

    private var borderGradient: LinearGradient {
        if isFocused {
            return LinearGradient(
                colors: [Color.champagneSoft, Color.champagneGold],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return .cinemaGlassSpecular
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderGradient, lineWidth: isFocused ? 4 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : (isFocused ? 1.06 : 1.0))
            .shadow(
                color: isFocused ? Color.champagneGold.opacity(0.44) : Color.black.opacity(0.42),
                radius: isFocused ? 24 : 12,
                y: 10
            )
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
                    Color.black.opacity(0.58).ignoresSafeArea()
                    VStack(spacing: 22) {
                        ProgressView()
                            .scaleEffect(1.6)
                            .tint(Color.champagneGold)
                        Text("正在为您解析高画质播放线路…")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundColor(Color.textPrimary)
                    }
                    .padding(48)
                    .cinemaGlassSurface(
                        .regular,
                        cornerRadius: 28,
                        tint: Color.obsidianBg.opacity(0.32),
                        isHighlighted: true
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
                    .overlay(
                        Capsule()
                            .strokeBorder(LinearGradient.cinemaGlassSpecular, lineWidth: 1)
                    )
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
