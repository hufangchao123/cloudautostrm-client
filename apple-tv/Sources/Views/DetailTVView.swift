import SwiftUI

public struct DetailTVView: View {
    @EnvironmentObject private var store: AppStore
    public let itemId: String

    @State private var item: EmbyItem?
    @State private var seasons: [EmbyItem] = []
    @State private var selectedSeasonId: String?
    @State private var episodes: [EmbyItem] = []
    @State private var selectedMediaSourceId: String?
    @State private var isLoading: Bool = true
    @State private var isLoadingEpisodes: Bool = false
    @State private var errorMessage: String?
    @State private var showLineSwitcher: Bool = false

    public init(itemId: String) {
        self.itemId = itemId
    }

    private var detailBackdropURL: URL? {
        guard let ctx = store.authContext,
              let sourceItem = item ?? store.heroItem else { return nil }
        return store.client.backdropURL(ctx: ctx, item: sourceItem, maxWidth: 1280)
    }

    public var body: some View {
        ZStack {
            CinemaAmbientBackdropView(imageURL: detailBackdropURL, intensity: 0.48)

            if isLoading && item == nil {
                VStack(spacing: 20) {
                    ProgressView()
                        .scaleEffect(1.6)
                        .tint(Color.champagneGold)
                    Text("正在加载影片详情…")
                        .font(.system(size: 26))
                        .foregroundColor(Color.textSecondary)
                }
                .padding(48)
                .cinemaGlassSurface(.thin, cornerRadius: 28, tint: Color.obsidianBg.opacity(0.32))
            } else if let errorMessage, item == nil {
                VStack(spacing: 24) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 56))
                        .foregroundColor(Color.champagneGold)
                    Text(errorMessage)
                        .font(.system(size: 26))
                        .foregroundColor(Color.textPrimary)
                    Button("重试加载") {
                        Task { await loadDetail() }
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())
                }
                .padding(52)
                .cinemaGlassSurface(.thin, cornerRadius: 28, tint: Color.obsidianBg.opacity(0.34))
            } else if let item {
                ScrollView {
                    VStack(alignment: .leading, spacing: 46) {
                        detailHeroSection(item: item)

                        if let sources = item.mediaSources, sources.count > 1 {
                            mediaSourcePickerSection(sources: sources)
                        }

                        if item.isSeries {
                            seasonsAndEpisodesSection(series: item)
                        }

                        if let people = item.people, !people.isEmpty {
                            castSection(people: Array(people.prefix(12)))
                        }
                    }
                    .padding(.bottom, 80)
                }
            }
        }
        .sheet(isPresented: $showLineSwitcher) {
            LineSwitcherSheetTVView(onSelected: nil)
                .environmentObject(store)
        }
        .task(id: itemId) {
            await loadDetail()
        }
    }

    // MARK: - Detail Hero Backdrop + Metadata

    private func detailHeroSection(item: EmbyItem) -> some View {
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

            LinearGradient(
                colors: [Color.obsidianBg.opacity(0.84), Color.obsidianBg.opacity(0.46), Color.obsidianBg.opacity(0.14)],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                colors: [Color.obsidianBg.opacity(0.95), Color.obsidianBg.opacity(0.36), Color.clear],
                startPoint: .bottom,
                endPoint: .top
            )

            HStack(alignment: .bottom, spacing: 44) {
                // Poster
                if let ctx = store.authContext,
                   let posterUrl = store.client.posterURL(ctx: ctx, item: item, maxWidth: 500) {
                    AsyncImage(url: posterUrl) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            Color.obsidianCard
                        }
                    }
                    .frame(width: 280, height: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(LinearGradient.cinemaGlassSpecular, lineWidth: 1.5)
                    )
                    .shadow(color: Color.black.opacity(0.62), radius: 26, y: 14)
                }

                // Frosted Glass Detail Action Deck & Info Panel
                VStack(alignment: .leading, spacing: 18) {
                    // Top Status Pills
                    HStack(spacing: 12) {
                        if let rating = item.formattedRating {
                            HStack(spacing: 6) {
                                Image(systemName: "star.fill").foregroundColor(Color.champagneGold)
                                Text(rating).fontWeight(.bold).foregroundColor(Color.white)
                            }
                            .font(.system(size: 20))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .cinemaGlassPill(.ultraThin, tint: Color.obsidianBg.opacity(0.32))
                        }

                        if let badge = activeMediaSource(for: item)?.resolutionBadge {
                            Text(badge)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(Color.champagneSoft)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 7)
                                .cinemaGlassPill(
                                    .ultraThin,
                                    tint: Color.champagneGold.opacity(0.16),
                                    isHighlighted: true
                                )
                        }

                        if let line = store.activeLine {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color.champagneGold)
                                    .frame(width: 8, height: 8)
                                Text("线路：\(line.name)")
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundColor(Color.textPrimary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .cinemaGlassPill(.ultraThin, tint: Color.obsidianBg.opacity(0.32))
                        }
                    }

                    Text(item.name)
                        .font(.system(size: 50, weight: .bold))
                        .foregroundColor(Color.white)
                        .lineLimit(2)

                    if let original = item.originalTitle, !original.isEmpty, original != item.name {
                        Text(original)
                            .font(.system(size: 23, weight: .medium))
                            .foregroundColor(Color.textSecondary)
                    }

                    HStack(spacing: 20) {
                        if let year = item.productionYear {
                            Text("\(year)")
                        }
                        if !item.formattedRuntime.isEmpty {
                            Text(item.formattedRuntime)
                        }
                        if let genres = item.genres, !genres.isEmpty {
                            Text(genres.joined(separator: " · "))
                                .foregroundColor(Color.champagneSoft.opacity(0.92))
                        }
                    }
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(Color.textSecondary)

                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 23))
                            .foregroundColor(Color.textPrimary.opacity(0.92))
                            .lineLimit(4)
                            .frame(maxWidth: 1020, alignment: .leading)
                    }

                    HStack(spacing: 22) {
                        Button {
                            Task { await triggerPrimaryPlay(item: item) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.fill")
                                Text(primaryPlayTitle(for: item))
                            }
                        }
                        .buttonStyle(CinemaPrimaryButtonStyle())

                        Button {
                            showLineSwitcher = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                Text("切换观影线路")
                            }
                        }
                        .buttonStyle(CinemaGhostButtonStyle())
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cinemaGlassSurface(
                    .ultraThin,
                    cornerRadius: 28,
                    tint: Color.obsidianBg.opacity(0.32)
                )
            }
            .padding(.horizontal, 76)
            .padding(.bottom, 50)
        }
        .frame(minHeight: 650)
    }

    // MARK: - Multiple Versions Selector

    private func mediaSourcePickerSection(sources: [EmbyMediaSource]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("选择片源版本")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(Color.textPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(sources) { src in
                        let isSelected = (src.id == (selectedMediaSourceId ?? sources.first?.id))
                        Button(src.friendlySourceTitle) {
                            selectedMediaSourceId = src.id
                        }
                        .buttonStyle(CinemaGhostButtonStyle(isHighlighted: isSelected))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .cinemaGlassSurface(.ultraThin, cornerRadius: 24, tint: Color.obsidianBg.opacity(0.24))
        }
        .padding(.horizontal, 76)
    }

    // MARK: - Seasons & Episodes Picker

    private func seasonsAndEpisodesSection(series: EmbyItem) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 24) {
                Text("剧集选集")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(Color.textPrimary)
                if !episodes.isEmpty {
                    Text("本季共 \(episodes.count) 集")
                        .font(.system(size: 22))
                        .foregroundColor(Color.textSecondary)
                }
            }
            .padding(.horizontal, 76)

            if !seasons.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        ForEach(seasons) { season in
                            let isSelected = (season.id == selectedSeasonId)
                            Button(season.name) {
                                selectedSeasonId = season.id
                                Task { await loadEpisodes(seriesId: series.id, seasonId: season.id) }
                            }
                            .buttonStyle(CinemaGhostButtonStyle(isHighlighted: isSelected))
                        }
                    }
                    .padding(.horizontal, 76)
                    .padding(.vertical, 12)
                }
            }

            if isLoadingEpisodes {
                ProgressView()
                    .scaleEffect(1.4)
                    .tint(Color.champagneGold)
                    .padding(.horizontal, 76)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 32) {
                        ForEach(episodes) { ep in
                            Button {
                                Task {
                                    await store.startPlayback(item: ep, episodeQueue: episodes)
                                }
                            } label: {
                                episodeCardContent(episode: ep)
                            }
                            .buttonStyle(CinemaCardButtonStyle(cornerRadius: 20))
                        }
                    }
                    .padding(.horizontal, 76)
                    .padding(.vertical, 26)
                }
            }
        }
    }

    private func episodeCardContent(episode: EmbyItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                if let ctx = store.authContext,
                   let url = store.client.backdropURL(ctx: ctx, item: episode, maxWidth: 640) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            Color.obsidianSurface
                        }
                    }
                } else {
                    Color.obsidianSurface
                }

                LinearGradient(
                    colors: [Color.black.opacity(0.8), Color.clear],
                    startPoint: .bottom,
                    endPoint: .center
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if let epNum = episode.indexNumber {
                            Text("第 \(epNum) 集")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(Color.obsidianBg)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(Color.champagneGold)
                                .clipShape(Capsule())
                        }
                        Spacer()
                        if episode.userData?.played == true {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 24))
                                .foregroundColor(Color.green)
                        }
                    }

                    if episode.progressPercent > 0 {
                        GeometryReader { barGeo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.25))
                                Capsule()
                                    .fill(Color.champagneGold)
                                    .frame(width: barGeo.size.width * CGFloat(episode.progressPercent / 100.0))
                            }
                        }
                        .frame(height: 5)
                    }
                }
                .padding(14)
            }
            .frame(width: 400, height: 225)
            .clipped()

            VStack(alignment: .leading, spacing: 6) {
                Text(episode.name)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(Color.textPrimary)
                    .lineLimit(1)
                Text(episode.overview?.isEmpty == false ? (episode.overview ?? "") : episode.formattedRuntime)
                    .font(.system(size: 18))
                    .foregroundColor(Color.textSecondary)
                    .lineLimit(2)
            }
            .padding(16)
            .frame(width: 400, height: 108, alignment: .topLeading)
            .background(
                ZStack {
                    Rectangle().fill(.thinMaterial)
                    Color.obsidianBg.opacity(0.42)
                }
            )
        }
        .frame(width: 400)
    }

    // MARK: - Cast & Crew

    private func castSection(people: [EmbyPerson]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("演职人员")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(Color.textPrimary)
                .padding(.horizontal, 76)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                    ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(person.name)
                                .font(.system(size: 23, weight: .semibold))
                                .foregroundColor(Color.textPrimary)
                                .lineLimit(1)
                            if let role = person.role, !role.isEmpty {
                                Text(role)
                                    .font(.system(size: 19))
                                    .foregroundColor(Color.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .frame(minWidth: 220, alignment: .leading)
                        .cinemaGlassSurface(.ultraThin, cornerRadius: 18, tint: Color.obsidianBg.opacity(0.26))
                    }
                }
                .padding(.horizontal, 76)
            }
        }
    }

    // MARK: - Helpers & Loading

    private func activeMediaSource(for item: EmbyItem) -> EmbyMediaSource? {
        guard let list = item.mediaSources, !list.isEmpty else { return nil }
        if let id = selectedMediaSourceId, let matched = list.first(where: { $0.id == id }) {
            return matched
        }
        return list.first
    }

    private func primaryPlayTitle(for item: EmbyItem) -> String {
        if item.isSeries {
            if let nextEp = nextPlayableEpisode() {
                let tag = nextEp.indexNumber.map { "第 \($0) 集" } ?? nextEp.name
                return "播放 \(tag)"
            }
            return "开始追剧"
        }
        if let resume = item.formattedResumeTime {
            return "从 \(resume) 继续播放"
        }
        return "立即播放"
    }

    private func nextPlayableEpisode() -> EmbyItem? {
        episodes.first(where: { ($0.userData?.played ?? false) == false }) ?? episodes.first
    }

    private func triggerPrimaryPlay(item: EmbyItem) async {
        if item.isSeries, let ep = nextPlayableEpisode() {
            await store.startPlayback(item: ep, episodeQueue: episodes)
            return
        }
        await store.startPlayback(item: item, preferredMediaSourceId: selectedMediaSourceId)
    }

    private func loadDetail() async {
        guard let ctx = store.authContext else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let loaded = try await store.client.fetchItemDetail(ctx: ctx, itemId: itemId)
            self.item = loaded
            self.selectedMediaSourceId = loaded.mediaSources?.first?.id

            if loaded.isSeries {
                let fetchedSeasons = try await store.client.fetchSeriesSeasons(ctx: ctx, seriesId: loaded.id)
                self.seasons = fetchedSeasons
                if let firstSeason = fetchedSeasons.first {
                    self.selectedSeasonId = firstSeason.id
                    await loadEpisodes(seriesId: loaded.id, seasonId: firstSeason.id)
                } else {
                    await loadEpisodes(seriesId: loaded.id, seasonId: nil)
                }
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func loadEpisodes(seriesId: String, seasonId: String?) async {
        guard let ctx = store.authContext else { return }
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        episodes = (try? await store.client.fetchSeasonEpisodes(ctx: ctx, seriesId: seriesId, seasonId: seasonId)) ?? []
    }
}
