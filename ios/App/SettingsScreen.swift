import SwiftUI

struct ProfileScreen: View {
    let connection: Connection

    @Environment(AppState.self) private var appState
    @State private var showConnectionSheet = false
    @State private var cacheBytes: Int64 = 0
    @State private var clearingCache = false
    @State private var newKeyword = ""

    var body: some View {
        @Bindable var state = appState

        NavigationStack {
            List {
                Section {
                    connectionHeroCard
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))

                    NavigationLink {
                        TikHubSettingsScreen(connection: connection)
                    } label: {
                        HStack {
                            Label("TikHub", systemImage: "link")
                            Spacer()
                            Text(tikHubStatusText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("tikhub-settings")
                }

                Section {
                    HStack(spacing: 8) {
                        TextField("添加屏蔽关键词（如：软广、种草）", text: $newKeyword)
                            .submitLabel(.done)
                            .onSubmit { submitKeyword() }
                        Button("添加") { submitKeyword() }
                            .font(.subheadline.weight(.semibold))
                            .disabled(newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !appState.blockedKeywords.isEmpty {
                        ForEach(appState.blockedKeywords, id: \.self) { keyword in
                            HStack {
                                Label(keyword, systemImage: "line.3.horizontal.decrease.circle")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Button("移除") {
                                    withAnimation(.snappy) { appState.removeBlockedKeyword(keyword) }
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !appState.blockedAuthors.isEmpty {
                        ForEach(Array(appState.blockedAuthors).sorted(), id: \.self) { author in
                            HStack {
                                AvatarView(name: author, avatarURL: nil, proxy: nil, size: 22)
                                Text(author)
                                Spacer()
                                Button("取消屏蔽") {
                                    withAnimation(.snappy) { appState.unblockAuthor(author) }
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } header: {
                    Text("内容屏蔽规则")
                } footer: {
                    Text("包含屏蔽关键词或来自已屏蔽作者的笔记会自动从推荐流和搜索结果中隐藏。也可在瀑布流长按任意卡片快速屏蔽作者。")
                }

                Section {
                    Picker("外观主题", selection: $state.appearance) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }

                    Picker("瀑布流密度", selection: $state.density) {
                        ForEach(FeedDensity.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    Toggle("自动加载评论", isOn: $state.automaticallyLoadsComments)
                } header: {
                    Text("阅读偏好")
                } footer: {
                    Text("开启后，打开笔记会请求第一页评论。使用 TikHub 时，请求可能计费。")
                }

                Section("本机数据") {
                    HStack {
                        Label("已收藏笔记", systemImage: "bookmark")
                        Spacer()
                        Text("\(appState.bookmarkedNotes.count)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    HStack {
                        Label("浏览记录", systemImage: "clock")
                        Spacer()
                        Text("\(appState.recentNotes.count)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    HStack {
                        Label("图片缓存", systemImage: "internaldrive")
                        Spacer()
                        Text(Formatters.byteSize(cacheBytes))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Button(role: .destructive) {
                        clearImageCache()
                    } label: {
                        HStack {
                            Label("清除图片缓存", systemImage: "trash")
                            Spacer()
                            if clearingCache {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(cacheBytes == 0 || clearingCache)
                }

                Section {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("Qing · iOS 26 原生客户端")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("所有笔记、评论与媒体请求均经由自建私有 HTTPS 代理中转，客户端不直连任何第三方接口，Bearer token 仅保存在系统钥匙串。")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.canvas.ignoresSafeArea())
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showConnectionSheet) {
                ConnectionSheet(connection: connection)
            }
            .task {
                await connection.refreshProfile()
                cacheBytes = await MediaCache.shared.diskUsageBytes()
            }
            .refreshable { await connection.refreshProfile() }
        }
    }

    private var tikHubStatusText: String {
        if connection.isTikHubActive {
            "已启用"
        } else if connection.hasSavedTikHubKey {
            "已停用"
        } else {
            "未配置"
        }
    }

    private func submitKeyword() {
        let trimmed = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(.snappy) {
            appState.addBlockedKeyword(trimmed)
        }
        newKeyword = ""
    }

    private var connectionHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let profile = connection.profile {
                    AvatarView(
                        name: profile.nickname,
                        avatarURL: profile.avatar,
                        proxy: connection.library.proxy,
                        size: 46
                    )
                } else {
                    ZStack {
                        Circle()
                            .fill(connection.library.isDemo ? Palette.accentSoft : Palette.online.opacity(0.16))
                            .frame(width: 46, height: 46)
                        Image(systemName: connection.library.isDemo ? "sparkles" : "lock.shield.fill")
                            .font(.title3)
                            .foregroundStyle(connection.library.isDemo ? Palette.accent : Palette.online)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(connection.profile?.nickname ?? (connection.library.isDemo ? "离线示例模式" : "小红书账号待验证"))
                        .font(.headline)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(connection.profile == nil ? Color.orange : Palette.online)
                            .frame(width: 7, height: 7)
                        Text(connection.hostDisplay)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button("配置") {
                    showConnectionSheet = true
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.glass)
            }

            if let error = connection.credentialError ?? connection.profileError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func clearImageCache() {
        clearingCache = true
        Task {
            await MediaCache.shared.clearAll()
            cacheBytes = await MediaCache.shared.diskUsageBytes()
            clearingCache = false
            appState.showToast(icon: "sparkles", text: "图片缓存已清空")
        }
    }
}

private struct TikHubSettingsScreen: View {
    let connection: Connection
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var error: String?

    private var tikHubEnabledBinding: Binding<Bool> {
        Binding(
            get: { connection.isTikHubActive },
            set: { setEnabled($0) }
        )
    }

    var body: some View {
        Form {
            if connection.library.proxy != nil {
                Section {
                    Toggle("启用 TikHub", isOn: tikHubEnabledBinding)
                        .disabled(!connection.hasSavedTikHubKey)
                        .accessibilityIdentifier("tikhub-enabled-toggle")
                } footer: {
                    Text(
                        connection.hasSavedTikHubKey
                            ? "关闭后会保留已保存的 API Key，评论改走私有代理原生接口，不再向 TikHub 发起计费请求。"
                            : "保存 API Key 后即可启用 TikHub。开启时评论和缺少直链的视频将通过 TikHub 读取。"
                    )
                }

                Section {
                    SecureField(
                        connection.hasSavedTikHubKey ? "更新 TikHub API Key" : "TikHub API Key",
                        text: $key
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    Button("保存 API Key") { save(key) }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if connection.hasSavedTikHubKey {
                        Button("移除 API Key", role: .destructive) { save("") }
                    }
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Link("获取 API Key", destination: URL(string: "https://user.tikhub.io/dashboard/api")!)
                } footer: {
                    Text("密钥保存在本机钥匙串，供当前代理按需读取公开评论和视频地址。TikHub 按请求计费。")
                }
            } else {
                Section {
                    Text("请先在「我的 → 配置」连接私有代理。")
                        .foregroundStyle(.secondary)
                    Link("获取 API Key", destination: URL(string: "https://user.tikhub.io/dashboard/api")!)
                } footer: {
                    Text("密钥保存在本机钥匙串，供当前代理按需读取公开评论和视频地址。TikHub 按请求计费。")
                }
            }
        }
        .navigationTitle("TikHub")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func setEnabled(_ enabled: Bool) {
        error = nil
        do {
            try connection.setTikHubEnabled(enabled)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save(_ value: String) {
        error = nil
        do {
            try connection.saveTikHubKey(value)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ConnectionSheet: View {
    let connection: Connection
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var error: String?
    @State private var verification: String?
    @State private var working = false
    @State private var webLogin: WebLoginPresentation?
    @State private var didCompleteWebLogin = false
    @State private var operation: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: connection.library.isDemo ? "rectangle.on.rectangle" : "checkmark.shield.fill")
                            .font(.title3)
                            .foregroundStyle(connection.library.isDemo ? Palette.accent : Palette.online)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(connection.library.isDemo ? "当前使用离线示例" : "当前已启用私有代理")
                                .font(.subheadline.weight(.semibold))
                            Text(connection.library.isDemo ? "配置 HTTPS 代理后即可浏览真实推荐、评论与搜索" : connection.hostDisplay)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section {
                    TextField("代理服务地址", text: $address, prompt: Text("https://notes.example.com"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(working)
                    SecureField("Bearer token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(working)

                    if let error {
                        Label(error, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                    if let verification {
                        Label(verification, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Palette.online)
                            .font(.footnote)
                    }
                } header: {
                    Text("私有代理")
                } footer: {
                    #if DEBUG
                    Text("局域网测试可使用 http://192.168.1.20:8000。")
                    #else
                    Text("代理需启用 HTTPS 并配置至少 32 位 Bearer token。Token 将安全存储在系统钥匙串中。")
                    #endif
                }

                Section {
                    Button("测试连接", systemImage: "antenna.radiowaves.left.and.right") {
                        run { client in
                            let result = try await connection.verifyAccount(using: client)
                            try Task.checkCancellation()
                            verification = "已验证 \(result.profile.nickname)（\(result.latencyMs) ms）"
                        }
                    }

                    Button {
                        run { client in
                            let result = try await connection.verifyAccount(using: client)
                            try Task.checkCancellation()
                            try connection.save(client: client, profile: result.profile)
                            dismiss()
                        }
                    } label: {
                        Label("连接代理已有账号", systemImage: "link")
                    }

                    Button {
                        run { client in
                            try await client.checkWebLogin()
                            try Task.checkCancellation()
                            webLogin = WebLoginPresentation(client: client)
                        }
                    } label: {
                        Label("登录小红书账号", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .fontWeight(.semibold)

                    if working { ProgressView("正在验证代理…") }
                } footer: {
                    Text("新登录的账号将替换这个代理当前使用的小红书账号。")
                }
                .disabled(working)

                Section {
                    Button("使用离线示例") {
                        if !connection.library.isDemo || connection.credentialError != nil {
                            connection.demo()
                        }
                        dismiss()
                    }
                    .disabled(working)
                }
            }
            .navigationTitle("连接设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                }
            }
            .onAppear {
                address = connection.address
                error = connection.credentialError
                do { token = try connection.savedToken() }
                catch { self.error = error.localizedDescription }
            }
            .onDisappear { operation?.cancel() }
            .onChange(of: address) { verification = nil }
            .onChange(of: token) { verification = nil }
            .sheet(item: $webLogin, onDismiss: {
                if didCompleteWebLogin { dismiss() }
            }) { login in
                XHSWebLogin(client: login.client) { profile in
                    try connection.save(client: login.client, profile: profile)
                    didCompleteWebLogin = true
                }
            }
        }
    }

    private struct WebLoginPresentation: Identifiable {
        let id = UUID()
        let client: ProxyClient
    }

    private func run(_ action: @escaping @MainActor (ProxyClient) async throws -> Void) {
        error = nil
        verification = nil
        working = true
        operation = Task {
            defer { working = false }
            do {
                let config = try ProxyConfiguration(address: address, token: token)
                try await action(ProxyClient(configuration: config))
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
