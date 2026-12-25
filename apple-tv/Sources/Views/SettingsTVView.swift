import SwiftUI

public struct SettingsTVView: View {
    @EnvironmentObject private var store: AppStore

    @State private var newLineName: String = ""
    @State private var newLineUrl: String = ""
    @State private var showAddLineSheet: Bool = false

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                headerBar
                linesManagementSection
                playbackPreferencesSection
                accountProfilesSection
            }
            .padding(.horizontal, 76)
            .padding(.vertical, 48)
        }
        .background(Color.obsidianBg.ignoresSafeArea())
        .sheet(isPresented: $showAddLineSheet) {
            addLineSheetContent
        }
        .task {
            await store.measureAllActiveLines()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("观影线路与设置")
                    .font(.system(size: 46, weight: .bold))
                    .foregroundColor(Color.textPrimary)
                if let profile = store.activeProfile, let line = store.activeLine {
                    Text("当前影库：\(profile.name) · 正在使用「\(line.name)」")
                        .font(.system(size: 24))
                        .foregroundColor(Color.champagneSoft)
                }
            }
            Spacer()

            Button {
                Task { await store.measureAllActiveLines() }
            } label: {
                HStack(spacing: 12) {
                    if store.isMeasuringLines {
                        ProgressView().tint(Color.obsidianBg)
                    } else {
                        Image(systemName: "speedometer")
                    }
                    Text(store.isMeasuringLines ? "正在测速…" : "全部线路测速")
                }
            }
            .buttonStyle(CinemaPrimaryButtonStyle())
            .disabled(store.isMeasuringLines)

            Button {
                newLineName = ""
                newLineUrl = ""
                showAddLineSheet = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill")
                    Text("新增线路")
                }
            }
            .buttonStyle(CinemaGhostButtonStyle())
        }
    }

    // MARK: - Multi-Edge Lines List

    private var linesManagementSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("多线路切换（可随时切换家里直连或云端加速节点）")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(Color.textPrimary)

            if let lines = store.activeProfile?.lines {
                VStack(spacing: 20) {
                    ForEach(lines) { line in
                        let isActive = (line.id == store.activeLine?.id)
                        let latency = store.latencies[line.id]
                        HStack(spacing: 26) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 14) {
                                    Text(line.name)
                                        .font(.system(size: 28, weight: .bold))
                                        .foregroundColor(Color.textPrimary)

                                    if isActive {
                                        Text("当前生效")
                                            .font(.system(size: 19, weight: .bold))
                                            .foregroundColor(Color.obsidianBg)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 5)
                                            .background(Color.champagneGold)
                                            .clipShape(Capsule())
                                    }

                                    if let latency {
                                        Text(latency.statusSummary)
                                            .font(.system(size: 20, weight: .semibold))
                                            .foregroundColor(latency.ok ? Color.green : Color.red.opacity(0.9))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 5)
                                            .background(Color.white.opacity(0.08))
                                            .clipShape(Capsule())
                                    }
                                }

                                Text(line.url)
                                    .font(.system(size: 21))
                                    .foregroundColor(Color.textSecondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            if !isActive {
                                Button("切到此线路") {
                                    store.switchActiveLine(line.id)
                                }
                                .buttonStyle(CinemaPrimaryButtonStyle())
                            }

                            Button("单条测速") {
                                Task { await store.measureLineLatency(line) }
                            }
                            .buttonStyle(CinemaGhostButtonStyle())

                            if lines.count > 1 {
                                Button("删除") {
                                    store.removeLine(line.id)
                                }
                                .buttonStyle(CinemaGhostButtonStyle())
                            }
                        }
                        .padding(28)
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(isActive ? Color.champagneGold.opacity(0.1) : Color.obsidianSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(isActive ? Color.champagneGold.opacity(0.6) : Color.white.opacity(0.1), lineWidth: 2)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Playback Mode Preferences

    private var playbackPreferencesSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("客厅播放画质策略")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(Color.textPrimary)

            HStack(spacing: 24) {
                ForEach(PlaybackTransportMode.allCases) { mode in
                    let isSelected = (store.preferredPlayMode == mode)
                    Button {
                        store.setPreferredPlayMode(mode)
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(mode.title)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundColor(isSelected ? Color.champagneSoft : Color.textPrimary)
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 26))
                                        .foregroundColor(Color.champagneGold)
                                }
                            }
                            Text(mode.subtitle)
                                .font(.system(size: 20))
                                .foregroundColor(Color.textSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(26)
                        .frame(maxWidth: .infinity, minHeight: 145, alignment: .topLeading)
                        .background(isSelected ? Color.champagneGold.opacity(0.12) : Color.obsidianSurface)
                    }
                    .buttonStyle(CinemaCardButtonStyle(cornerRadius: 22))
                }
            }
        }
    }

    // MARK: - Account & Saved Profiles

    private var accountProfilesSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("影库与账号管理")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(Color.textPrimary)

            HStack(spacing: 24) {
                if let profile = store.activeProfile {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("当前登录账号：\(profile.username)")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundColor(Color.textPrimary)
                        Text("设备标识：\(store.client.getDeviceIdentity().deviceName)")
                            .font(.system(size: 21))
                            .foregroundColor(Color.textSecondary)
                    }
                }

                Spacer()

                Button {
                    store.signOutToLogin()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.left.arrow.right")
                        Text("切换影库 / 添加新账号")
                    }
                }
                .buttonStyle(CinemaGhostButtonStyle())

                if let activeId = store.activeProfile?.id {
                    Button {
                        store.removeProfile(activeId)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                            Text("退出并移除此记录")
                        }
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }
            }
            .padding(28)
            .background(Color.obsidianSurface)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1.5)
            )
        }
    }

    // MARK: - Add Line Modal Sheet

    private var addLineSheetContent: some View {
        ZStack {
            Color.obsidianBg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 30) {
                Text("新增观影线路")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(Color.textPrimary)
                Text("可添加家里局域网地址或外网加速节点地址，添加后立即支持观影途中秒切")
                    .font(.system(size: 23))
                    .foregroundColor(Color.textSecondary)

                VStack(alignment: .leading, spacing: 12) {
                    Text("线路名称")
                        .font(.system(size: 22))
                        .foregroundColor(Color.textSecondary)
                    TextField("例如：香港边缘节点 / 家里直连", text: $newLineName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("观影服务地址")
                        .font(.system(size: 22))
                        .foregroundColor(Color.textSecondary)
                    TextField("例如：http://192.168.9.117:8097", text: $newLineUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                }

                HStack(spacing: 22) {
                    Button("保存并测速") {
                        if let added = store.addLine(name: newLineName, url: newLineUrl) {
                            showAddLineSheet = false
                            Task { await store.measureLineLatency(added) }
                        }
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())
                    .disabled(newLineUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button("取消") {
                        showAddLineSheet = false
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }
                .padding(.top, 12)

                Spacer()
            }
            .padding(72)
        }
    }
}
