import SwiftUI

private struct DraftEdgeLine: Identifiable, Hashable {
    let id: String
    var name: String
    var url: String
}

public struct LoginView: View {
    @EnvironmentObject private var store: AppStore

    @State private var profileName: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var draftLines: [DraftEdgeLine] = [
        DraftEdgeLine(id: "line_lan", name: "家里局域网直连", url: "http://192.168.9.117:8097"),
        DraftEdgeLine(id: "line_aliyun", name: "云端边缘加速", url: "http://139.224.169.65:8097"),
    ]
    @State private var selectedLineId: String = "line_lan"
    @State private var pingNotes: [String: (ok: Bool, text: String)] = [:]
    @State private var testingLineId: String?
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?

    private let quickPresets: [(name: String, url: String)] = [
        ("家里直连 :8097", "http://192.168.9.117:8097"),
        ("局域网常用", "http://192.168.1.100:8097"),
        ("阿里云边缘", "http://139.224.169.65:8097"),
    ]

    public init() {}

    private var selectedLineIndex: Int {
        draftLines.firstIndex(where: { $0.id == selectedLineId }) ?? 0
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                headerSection

                if !store.profiles.isEmpty {
                    savedProfilesSection
                }

                HStack(alignment: .top, spacing: 44) {
                    leftLinesColumn
                        .frame(maxWidth: .infinity)

                    rightCredentialsColumn
                        .frame(width: 660)
                }
            }
            .padding(.horizontal, 76)
            .padding(.vertical, 52)
        }
        .background(
            ZStack {
                Color.obsidianBg.ignoresSafeArea()
                Circle()
                    .fill(Color.champagneGold.opacity(0.18))
                    .frame(width: 720, height: 720)
                    .blur(radius: 120)
                    .offset(x: -520, y: -320)
                Circle()
                    .fill(Color(hex: 0x293B62).opacity(0.32))
                    .frame(width: 820, height: 820)
                    .blur(radius: 130)
                    .offset(x: 560, y: 240)
                RadialGradient(
                    colors: [Color.champagneGold.opacity(0.12), Color.clear],
                    center: .top,
                    startRadius: 40,
                    endRadius: 720
                )
                .ignoresSafeArea()
            }
            .allowsHitTesting(false)
        )
    }

    // MARK: - Brand Header

    private var headerSection: some View {
        HStack(spacing: 24) {
            ZStack {
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundColor(Color.champagneGold)
            }
            .frame(width: 84, height: 84)
            .cinemaGlassSurface(
                .thin,
                cornerRadius: 22,
                tint: Color.obsidianBg.opacity(0.32),
                isHighlighted: true
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    Text("CloudAutoStrm 私享影院")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundColor(Color.textPrimary)
                    Text("v0.4.0 影院版")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(Color.champagneSoft)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .cinemaGlassPill(.ultraThin, tint: Color.champagneGold.opacity(0.14), isHighlighted: true)
                }
                Text("为大屏客厅打造的原生观影应用 · 支持家里直连与多条云端线路随时秒切")
                    .font(.system(size: 24))
                    .foregroundColor(Color.textSecondary)
            }
            Spacer()
        }
    }

    // MARK: - Saved Profiles

    private var savedProfilesSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("已保存的影库（按确定键直接进入）")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(Color.champagneSoft)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 24) {
                    ForEach(store.profiles) { profile in
                        Button {
                            store.enterProfile(profile.id)
                        } label: {
                            HStack(spacing: 20) {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.system(size: 40))
                                    .foregroundColor(Color.champagneGold)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(profile.name)
                                        .font(.system(size: 26, weight: .bold))
                                        .foregroundColor(Color.textPrimary)
                                    Text("账号：\(profile.username) · \(profile.lines.count) 条线路")
                                        .font(.system(size: 20))
                                        .foregroundColor(Color.textSecondary)
                                }
                                Spacer(minLength: 12)
                                Text("直接进入")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(Color.champagneGold)
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 22)
                            .frame(minWidth: 440)
                            .background(
                                ZStack {
                                    Rectangle().fill(.thinMaterial)
                                    Color.obsidianBg.opacity(0.32)
                                }
                            )
                        }
                        .buttonStyle(CinemaCardButtonStyle(cornerRadius: 22))
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 8)
            }
        }
    }

    // MARK: - Left Column: Multi-Edge Lines

    private var leftLinesColumn: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("第一步 · 选择或填写影库线路")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(Color.textPrimary)
                Text("您可以一次配置家里局域网和云端加速两条线路，看片时随时无卡顿切换")
                    .font(.system(size: 22))
                    .foregroundColor(Color.textSecondary)
            }

            // Quick LAN / Edge preset fill buttons
            HStack(spacing: 16) {
                Text("快捷填入：")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(Color.textSecondary)
                ForEach(quickPresets, id: \.name) { preset in
                    Button(preset.name) {
                        applyPreset(name: preset.name, url: preset.url)
                    }
                    .buttonStyle(CinemaGhostButtonStyle())
                }
            }

            // Draft line selector cards
            VStack(spacing: 18) {
                ForEach($draftLines) { $line in
                    let isSelected = (line.id == selectedLineId)
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 16) {
                            Button {
                                selectedLineId = line.id
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    Text(isSelected ? "当前选用此线路登录" : "选为登录线路")
                                }
                            }
                            .buttonStyle(CinemaGhostButtonStyle(isHighlighted: isSelected))

                            Button {
                                Task { await testLine(line) }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "waveform.path.ecg")
                                    Text(testingLineId == line.id ? "测速中…" : "测试连通")
                                }
                            }
                            .buttonStyle(CinemaGhostButtonStyle())
                            .disabled(testingLineId == line.id)

                            Spacer()

                            if draftLines.count > 1 {
                                Button {
                                    removeDraftLine(line.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(CinemaGhostButtonStyle())
                            }
                        }

                        HStack(spacing: 16) {
                            TextField("线路名称（如：家里直连）", text: $line.name)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .frame(width: 300)

                            TextField("观影服务地址（如 http://192.168.9.117:8097）", text: $line.url)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                        }

                        if let note = pingNotes[line.id] {
                            HStack(spacing: 10) {
                                Image(systemName: note.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                Text(note.text)
                            }
                            .font(.system(size: 21, weight: .medium))
                            .foregroundColor(note.ok ? Color.green : Color.red.opacity(0.9))
                        }
                    }
                    .padding(24)
                    .cinemaGlassSurface(
                        .thin,
                        cornerRadius: 22,
                        tint: isSelected ? Color.champagneGold.opacity(0.10) : Color.obsidianBg.opacity(0.26),
                        isHighlighted: isSelected
                    )
                }
            }

            Button {
                let nextId = "line_\(UUID().uuidString.prefix(6))"
                draftLines.append(DraftEdgeLine(id: nextId, name: "备用线路 \(draftLines.count + 1)", url: ""))
                selectedLineId = nextId
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill")
                    Text("再添加一条备用线路")
                }
            }
            .buttonStyle(CinemaGhostButtonStyle())
        }
    }

    // MARK: - Right Column: Account Credentials

    private var rightCredentialsColumn: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 8) {
                Text("第二步 · 输入观影账号")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(Color.textPrimary)
                Text("请输入您影库中创建的用户名与密码")
                    .font(.system(size: 22))
                    .foregroundColor(Color.textSecondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("影库备注名（可留空，将自动读取影库名）")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(Color.textSecondary)
                TextField("例如：客厅私人影院", text: $profileName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("用户名")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(Color.textSecondary)
                TextField("请输入影库账号名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("密码（若账号未设置密码可留空）")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(Color.textSecondary)
                SecureField("请输入密码", text: $password)
            }

            if let errorMessage, !errorMessage.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundColor(Color.red)
                    Text(errorMessage)
                        .font(.system(size: 22))
                        .foregroundColor(Color.white)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.22))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            Button {
                Task { await submitLogin() }
            } label: {
                HStack(spacing: 14) {
                    if isSubmitting {
                        ProgressView()
                            .tint(Color.obsidianBg)
                    } else {
                        Image(systemName: "arrow.right.circle.fill")
                    }
                    Text(isSubmitting ? "正在连接影库…" : "登录进入影院")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(CinemaPrimaryButtonStyle())
            .disabled(isSubmitting)
            .padding(.top, 10)
        }
        .padding(36)
        .cinemaGlassSurface(.regular, cornerRadius: 28, tint: Color.obsidianBg.opacity(0.28))
    }

    // MARK: - Actions

    private func applyPreset(name: String, url: String) {
        if let existing = draftLines.first(where: { $0.url.trimmingCharacters(in: .whitespacesAndNewlines) == url }) {
            selectedLineId = existing.id
            return
        }
        let idx = selectedLineIndex
        if idx < draftLines.count {
            draftLines[idx].name = name
            draftLines[idx].url = url
        }
    }

    private func removeDraftLine(_ id: String) {
        guard draftLines.count > 1 else { return }
        draftLines.removeAll { $0.id == id }
        if selectedLineId == id, let first = draftLines.first {
            selectedLineId = first.id
        }
    }

    private func testLine(_ line: DraftEdgeLine) async {
        testingLineId = line.id
        defer { testingLineId = nil }
        let res = await store.client.pingLine(baseUrl: line.url)
        if res.ok {
            let label = res.serverName ?? "已连通"
            let msText = res.ms.map { "\($0) 毫秒" } ?? "连通正常"
            pingNotes[line.id] = (true, "\(label) · 延迟 \(msText)")
            if profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let sName = res.serverName {
                profileName = sName
            }
        } else {
            pingNotes[line.id] = (false, res.error ?? "暂时连不上该线路")
        }
    }

    private func submitLogin() async {
        errorMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }

        let lines = draftLines.map { EdgeLine(id: $0.id, name: $0.name, url: $0.url) }
        if let err = await store.login(
            profileName: profileName,
            username: username,
            password: password,
            lines: lines,
            selectedLineId: selectedLineId
        ) {
            errorMessage = err
        }
    }
}
