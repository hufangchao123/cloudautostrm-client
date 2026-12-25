import SwiftUI

public enum TVRoute: Hashable {
    case detail(String)
    case library(id: String, name: String)
}

public struct HomeTVView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showLineSwitcher: Bool = false

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 46) {
                if let hero = store.heroItem {
                    heroBanner(item: hero)
                } else if store.isLoadingHome {
                    loadingPlaceholder
                } else if let error = store.homeError {
                    errorStateView(message: error)
                } else {
                    emptyLibraryView
                }

                if !store.resumeItems.isEmpty {
                    continueWatchingShelf
                }

                if !store.latestItems.isEmpty {
                    posterShelf(title: "最新入库", subtitle: "影库刚刚收录的新片与剧集", items: store.latestItems)
                }

                if !store.topRatedItems.isEmpty {
                    posterShelf(title: "高分精选", subtitle: "口碑出众的必看佳作", items: store.topRatedItems)
                }

                if !store.views.isEmpty {
                    libraryShortcutsShelf
                }

                ForEach(store.views.prefix(4)) { view in
                    if let shelfItems = store.libraryShelves[view.id], !shelfItems.isEmpty {
                        posterShelf(
                            title: view.name,
                            subtitle: "按确定键查看详情，或进入完整分类浏览",
                            items: shelfItems,
                            libraryRoute: .library(id: view.id, name: view.name)
                        )
                    }
                }
            }
            .padding(.bottom, 80)
        }
        .background(Color.obsidianBg.ignoresSafeArea())
        .navigationDestination(for: TVRoute.self) { route in
            switch route {
            case .detail(let itemId):
                DetailTVView(itemId: itemId)
            case .library(let id, let name):
                LibraryGridTVView(libraryId: id, libraryName: name)
            }
        }
        .sheet(isPresented: $showLineSwitcher) {
            LineSwitcherSheetTVView(onSelected: nil)
                .environmentObject(store)
        }
    }

    // MARK: - Hero Banner

    private func heroBanner(item: EmbyItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                if let ctx = store.authContext,
                   let url = store.client.backdropURL(ctx: ctx, item: item, maxWidth: 1920) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        default:
                            Color.obsidianSurface
                        }
                    }
                } else {
                    Color.obsidianSurface
                }
            }

            // Cinema atmospheric gradients
            LinearGradient(
                colors: [
                    Color.obsidianBg.opacity(0.95),
                    Color.obsidianBg.opacity(0.55),
                    Color.obsidianBg.opacity(0.15),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            LinearGradient(
                colors: [
                    Color.obsidianBg,
                    Color.obsidianBg.opacity(0.55),
                    Color.clear,
                ],
                startPoint: .bottom,
                endPoint: .top
            )

            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    if let line = store.activeLine {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.champagneGold)
                                .frame(width: 10, height: 10)
                            Text("当前线路：\(line.name)")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(Color.champagneSoft)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.champagneGold.opacity(0.45), lineWidth: 1.5))
                    }

                    if item.progressPercent > 0 {
                        Text("已观看 \(Int(item.progressPercent))%")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(Color.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }

                Text(item.displayTitle)
                    .font(.system(size: 56, weight: .bold))
                    .foregroundColor(Color.white)
                    .lineLimit(2)
                    .shadow(color: Color.black.opacity(0.65), radius: 12, y: 4)

                HStack(spacing: 22) {
                    if let rating = item.formattedRating {
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .foregroundColor(Color.champagneGold)
                            Text(rating)
                                .fontWeight(.bold)
                        }
                    }
                    if let year = item.productionYear {
                        Text("\(year)")
                    }
                    if !item.formattedRuntime.isEmpty {
                        Text(item.formattedRuntime)
                    }
                    if let genres = item.genres, !genres.isEmpty {
                        Text(genres.prefix(3).joined(separator: " / "))
                    }
                }
                .font(.system(size: 24, weight: .medium))
                .foregroundColor(Color.textSecondary)

                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 24))
                        .foregroundColor(Color.textPrimary.opacity(0.88))
                        .lineLimit(3)
                        .frame(maxWidth: 920, alignment: .leading)
                }

                HStack(spacing: 22) {
                    Button {
                        Task { await store.startPlayback(item: item) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.fill")
                            Text(item.formattedResumeTime != nil ? "继续播放" : "立即播放")
                        }
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())

                    NavigationLink(value: TVRoute.detail(item.isEpisode ? (item.seriesId ?? item.id) : item.id)) {
                        HStack(spacing: 10) {
                            Image(systemName: "info.circle")
                            Text("查看详情")
                        }
                    }
                    .buttonStyle(CinemaGhostButtonStyle())

                    Button {
                        showLineSwitcher = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                            Text("切换线路")
                        }
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 76)
            .padding(.bottom, 54)
        }
        .frame(height: 640)
    }

    // MARK: - Continue Watching Shelf

    private var continueWatchingShelf: some View {
        VStack(alignment: .leading, spacing: 18) {
            shelfHeader(title: "继续观看", subtitle: "自动记录您的观影进度，回到客厅接着看")

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 34) {
                    ForEach(store.resumeItems) { item in
                        TVContinueCard(item: item) {
                            Task { await store.startPlayback(item: item) }
                        }
                    }
                }
                .padding(.horizontal, 76)
                .padding(.vertical, 28)
            }
        }
    }

    // MARK: - Poster Shelf

    private func posterShelf(
        title: String,
        subtitle: String,
        items: [EmbyItem],
        libraryRoute: TVRoute? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                shelfHeader(title: title, subtitle: subtitle)
                Spacer()
                if let route = libraryRoute {
                    NavigationLink(value: route) {
                        HStack(spacing: 8) {
                            Text("查看全部")
                            Image(systemName: "chevron.right")
                        }
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                    .padding(.trailing, 76)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 34) {
                    ForEach(items) { item in
                        NavigationLink(value: TVRoute.detail(item.id)) {
                            TVPosterCardContent(item: item)
                        }
                        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 20))
                    }
                }
                .padding(.horizontal, 76)
                .padding(.vertical, 28)
            }
        }
    }

    // MARK: - Library Shortcuts

    private var libraryShortcutsShelf: some View {
        VStack(alignment: .leading, spacing: 16) {
            shelfHeader(title: "我的影库分类", subtitle: "按片库直达全部电影、剧集与动漫收藏")

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 28) {
                    ForEach(store.views) { view in
                        NavigationLink(value: TVRoute.library(id: view.id, name: view.name)) {
                            HStack(spacing: 16) {
                                Image(systemName: iconName(for: view.collectionType))
                                    .font(.system(size: 30))
                                    .foregroundColor(Color.champagneGold)
                                Text(view.name)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundColor(Color.textPrimary)
                            }
                            .padding(.horizontal, 34)
                            .padding(.vertical, 26)
                            .background(Color.obsidianCard)
                        }
                        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 20))
                    }
                }
                .padding(.horizontal, 76)
                .padding(.vertical, 22)
            }
        }
    }

    private func shelfHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(Color.textPrimary)
            Text(subtitle)
                .font(.system(size: 21))
                .foregroundColor(Color.textSecondary)
        }
        .padding(.leading, 76)
    }

    private func iconName(for collectionType: String?) -> String {
        switch collectionType?.lowercased() {
        case "movies": return "film.fill"
        case "tvshows": return "tv.fill"
        case "music": return "music.note"
        default: return "square.grid.2x2.fill"
        }
    }

    // MARK: - Loading / Error / Empty States

    private var loadingPlaceholder: some View {
        VStack(spacing: 22) {
            ProgressView()
                .scaleEffect(1.6)
                .tint(Color.champagneGold)
            Text("正在加载私人影院片库…")
                .font(.system(size: 28, weight: .medium))
                .foregroundColor(Color.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 540)
    }

    private func errorStateView(message: String) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 62))
                .foregroundColor(Color.champagneGold)
            Text("暂时无法读取影库内容")
                .font(.system(size: 36, weight: .bold))
                .foregroundColor(Color.textPrimary)
            Text(message)
                .font(.system(size: 24))
                .foregroundColor(Color.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 780)
            HStack(spacing: 24) {
                Button("重新加载") {
                    Task { await store.loadHomeDashboard() }
                }
                .buttonStyle(CinemaPrimaryButtonStyle())

                Button("切换线路") {
                    showLineSwitcher = true
                }
                .buttonStyle(CinemaGhostButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, minHeight: 540)
        .padding(.horizontal, 76)
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 20) {
            Image(systemName: "film")
                .font(.system(size: 56))
                .foregroundColor(Color.champagneGold)
            Text("当前影库暂无可展示的影片")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(Color.textPrimary)
            Button("刷新影库") {
                Task { await store.loadHomeDashboard() }
            }
            .buttonStyle(CinemaPrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, minHeight: 540)
    }
}

// MARK: - Reusable Poster & Continue Cards

public struct TVPosterCardContent: View {
    @EnvironmentObject private var store: AppStore
    public let item: EmbyItem

    public init(item: EmbyItem) {
        self.item = item
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                if let ctx = store.authContext,
                   let url = store.client.posterURL(ctx: ctx, item: item, maxWidth: 420) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            placeholderPoster
                        }
                    }
                } else {
                    placeholderPoster
                }

                if let rating = item.formattedRating {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 14))
                            .foregroundColor(Color.champagneGold)
                        Text(rating)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(Color.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.72))
                    .clipShape(Capsule())
                    .padding(12)
                }
            }
            .frame(width: 248, height: 372)
            .clipped()

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(Color.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    if let year = item.productionYear {
                        Text("\(year)")
                    }
                    if item.isSeries {
                        Text("剧集")
                    } else if item.isMovie {
                        Text("电影")
                    }
                }
                .font(.system(size: 18))
                .foregroundColor(Color.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(width: 248, alignment: .leading)
            .background(Color.obsidianCard)
        }
        .frame(width: 248)
    }

    private var placeholderPoster: some View {
        ZStack {
            Color.obsidianSurface
            Image(systemName: "film")
                .font(.system(size: 46))
                .foregroundColor(Color.white.opacity(0.2))
        }
    }
}

public struct TVContinueCard: View {
    @EnvironmentObject private var store: AppStore
    public let item: EmbyItem
    public let onPlay: () -> Void

    public init(item: EmbyItem, onPlay: @escaping () -> Void) {
        self.item = item
        self.onPlay = onPlay
    }

    public var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    if let ctx = store.authContext,
                       let url = store.client.backdropURL(ctx: ctx, item: item, maxWidth: 680) {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            default:
                                Color.obsidianSurface
                            }
                        }
                    } else {
                        Color.obsidianSurface
                    }

                    LinearGradient(
                        colors: [Color.black.opacity(0.82), Color.clear],
                        startPoint: .bottom,
                        endPoint: .center
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 30))
                                .foregroundColor(Color.champagneGold)
                            if let resume = item.formattedResumeTime {
                                Text("从 \(resume) 继续")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(Color.white)
                            }
                        }

                        GeometryReader { barGeo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.24))
                                Capsule()
                                    .fill(Color.champagneGold)
                                    .frame(width: barGeo.size.width * CGFloat(item.progressPercent / 100.0))
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(16)
                }
                .frame(width: 440, height: 248)
                .clipped()

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.displayTitle)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(Color.textPrimary)
                        .lineLimit(1)
                    Text(item.formattedRuntime.isEmpty ? "点击直接续播" : item.formattedRuntime)
                        .font(.system(size: 18))
                        .foregroundColor(Color.textSecondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(width: 440, alignment: .leading)
                .background(Color.obsidianCard)
            }
            .frame(width: 440)
        }
        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 20))
    }
}

// MARK: - Library Grid View

public struct LibraryGridTVView: View {
    @EnvironmentObject private var store: AppStore
    public let libraryId: String
    public let libraryName: String

    @State private var items: [EmbyItem] = []
    @State private var totalCount: Int = 0
    @State private var isLoading: Bool = false
    @State private var sortBy: String = "DateCreated,SortName"

    private let columns = [
        GridItem(.adaptive(minimum: 256, maximum: 280), spacing: 36),
    ]

    public init(libraryId: String, libraryName: String) {
        self.libraryId = libraryId
        self.libraryName = libraryName
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(libraryName)
                            .font(.system(size: 44, weight: .bold))
                            .foregroundColor(Color.textPrimary)
                        Text("共收录 \(totalCount) 部作品")
                            .font(.system(size: 22))
                            .foregroundColor(Color.textSecondary)
                    }

                    Spacer()

                    Button("最新入库") {
                        sortBy = "DateCreated,SortName"
                        Task { await loadItems(reset: true) }
                    }
                    .buttonStyle(CinemaGhostButtonStyle(isHighlighted: sortBy.hasPrefix("DateCreated")))

                    Button("高分优先") {
                        sortBy = "CommunityRating,SortName"
                        Task { await loadItems(reset: true) }
                    }
                    .buttonStyle(CinemaGhostButtonStyle(isHighlighted: sortBy.hasPrefix("CommunityRating")))

                    Button("上映年份") {
                        sortBy = "PremiereDate,SortName"
                        Task { await loadItems(reset: true) }
                    }
                    .buttonStyle(CinemaGhostButtonStyle(isHighlighted: sortBy.hasPrefix("PremiereDate")))
                }

                if isLoading && items.isEmpty {
                    ProgressView()
                        .scaleEffect(1.5)
                        .tint(Color.champagneGold)
                        .frame(maxWidth: .infinity, minHeight: 400)
                } else {
                    LazyVGrid(columns: columns, spacing: 44) {
                        ForEach(items) { item in
                            NavigationLink(value: TVRoute.detail(item.id)) {
                                TVPosterCardContent(item: item)
                            }
                            .buttonStyle(CinemaCardButtonStyle(cornerRadius: 20))
                        }
                    }

                    if items.count < totalCount {
                        Button(isLoading ? "正在加载更多…" : "加载更多影片") {
                            Task { await loadItems(reset: false) }
                        }
                        .buttonStyle(CinemaGhostButtonStyle())
                        .disabled(isLoading)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 20)
                    }
                }
            }
            .padding(.horizontal, 76)
            .padding(.vertical, 48)
        }
        .background(Color.obsidianBg.ignoresSafeArea())
        .task {
            if items.isEmpty {
                await loadItems(reset: true)
            }
        }
    }

    private func loadItems(reset: Bool) async {
        guard let ctx = store.authContext else { return }
        isLoading = true
        defer { isLoading = false }
        let start = reset ? 0 : items.count
        if let res = try? await store.client.fetchLibraryItems(
            ctx: ctx,
            parentId: libraryId,
            sortBy: sortBy,
            startIndex: start,
            limit: 40
        ) {
            if reset {
                items = res.items
            } else {
                items.append(contentsOf: res.items)
            }
            totalCount = res.totalCount
        }
    }
}

// MARK: - Search View

public struct SearchTVView: View {
    @EnvironmentObject private var store: AppStore
    @State private var query: String = ""
    @State private var results: [EmbyItem] = []
    @State private var isSearching: Bool = false
    @State private var hasSearched: Bool = false

    private let columns = [
        GridItem(.adaptive(minimum: 256, maximum: 280), spacing: 36),
    ]

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                Text("片库搜索")
                    .font(.system(size: 46, weight: .bold))
                    .foregroundColor(Color.textPrimary)

                HStack(spacing: 20) {
                    TextField("输入电影、剧集或分集名称…", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .onSubmit {
                            Task { await performSearch() }
                        }

                    Button("搜索") {
                        Task { await performSearch() }
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())
                }

                if isSearching {
                    ProgressView()
                        .scaleEffect(1.5)
                        .tint(Color.champagneGold)
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else if !results.isEmpty {
                    LazyVGrid(columns: columns, spacing: 44) {
                        ForEach(results) { item in
                            if item.isEpisode {
                                Button {
                                    Task { await store.startPlayback(item: item) }
                                } label: {
                                    TVPosterCardContent(item: item)
                                }
                                .buttonStyle(CinemaCardButtonStyle(cornerRadius: 20))
                            } else {
                                NavigationLink(value: TVRoute.detail(item.id)) {
                                    TVPosterCardContent(item: item)
                                }
                                .buttonStyle(CinemaCardButtonStyle(cornerRadius: 20))
                            }
                        }
                    }
                } else if hasSearched {
                    Text("没有找到与「\(query)」相关的影片，可以换个关键词试试")
                        .font(.system(size: 26))
                        .foregroundColor(Color.textSecondary)
                        .padding(.top, 40)
                } else {
                    Text("支持按中文片名、原名或剧集名称快速检索全库")
                        .font(.system(size: 24))
                        .foregroundColor(Color.textSecondary)
                }
            }
            .padding(.horizontal, 76)
            .padding(.vertical, 48)
        }
        .background(Color.obsidianBg.ignoresSafeArea())
        .navigationDestination(for: TVRoute.self) { route in
            switch route {
            case .detail(let itemId):
                DetailTVView(itemId: itemId)
            case .library(let id, let name):
                LibraryGridTVView(libraryId: id, libraryName: name)
            }
        }
    }

    private func performSearch() async {
        guard let ctx = store.authContext else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            hasSearched = false
            return
        }
        isSearching = true
        defer {
            isSearching = false
            hasSearched = true
        }
        results = (try? await store.client.searchItems(ctx: ctx, term: trimmed)) ?? []
    }
}

// MARK: - Reusable Multi-Edge Line Switcher Modal Sheet

public struct LineSwitcherSheetTVView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    public let onSelected: ((EdgeLine) -> Void)?

    public init(onSelected: ((EdgeLine) -> Void)?) {
        self.onSelected = onSelected
    }

    public var body: some View {
        ZStack {
            Color.obsidianBg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 30) {
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("切换观影线路")
                            .font(.system(size: 42, weight: .bold))
                            .foregroundColor(Color.textPrimary)
                        Text("选择一条延迟更低的线路，可即时切换并继续播放")
                            .font(.system(size: 23))
                            .foregroundColor(Color.textSecondary)
                    }
                    Spacer()

                    Button {
                        Task { await store.measureAllActiveLines() }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "speedometer")
                            Text(store.isMeasuringLines ? "测速中…" : "一键测速")
                        }
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                    .disabled(store.isMeasuringLines)

                    Button("关闭") {
                        dismiss()
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }

                ScrollView {
                    VStack(spacing: 20) {
                        ForEach(store.activeProfile?.lines ?? []) { line in
                            let isActive = (line.id == store.activeLine?.id)
                            let latency = store.latencies[line.id]
                            Button {
                                store.switchActiveLine(line.id, silent: onSelected != nil)
                                onSelected?(line)
                                dismiss()
                            } label: {
                                HStack(spacing: 24) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                                        .font(.system(size: 34))
                                        .foregroundColor(isActive ? Color.champagneGold : Color.textSecondary)

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(line.name)
                                            .font(.system(size: 28, weight: .bold))
                                            .foregroundColor(Color.textPrimary)
                                        Text(line.url)
                                            .font(.system(size: 20))
                                            .foregroundColor(Color.textSecondary)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    if let latency {
                                        Text(latency.statusSummary)
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundColor(latency.ok ? Color.green : Color.red.opacity(0.9))
                                    }

                                    if isActive {
                                        Text("使用中")
                                            .font(.system(size: 20, weight: .bold))
                                            .foregroundColor(Color.obsidianBg)
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 6)
                                            .background(Color.champagneGold)
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(28)
                                .background(isActive ? Color.champagneGold.opacity(0.14) : Color.obsidianSurface)
                            }
                            .buttonStyle(CinemaCardButtonStyle(cornerRadius: 22))
                        }
                    }
                    .padding(.vertical, 16)
                    .padding(.horizontal, 8)
                }
            }
            .padding(68)
        }
        .task {
            await store.measureAllActiveLines()
        }
    }
}
