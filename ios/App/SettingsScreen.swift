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

                Section("阅读偏好") {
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
                        Text("随阅 · iOS 26 原生客户端")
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
            .task(id: connection.revision) {
                await connection.refreshProfile()
                cacheBytes = await MediaCache.shared.diskUsageBytes()
            }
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
                    Text(connection.profile?.nickname ?? (connection.library.isDemo ? "离线示例模式" : "已连接私有代理"))
                        .font(.headline)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(connection.library.isDemo ? Color.orange : Palette.online)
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

            if let error = connection.credentialError {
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

struct ConnectionSheet: View {
    let connection: Connection
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var error: String?
    @State private var testStatus: String?
    @State private var testing = false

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
                    TextField("HTTPS 服务地址", text: $address, prompt: Text("https://notes.example.com"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Bearer token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if let error {
                        Label(error, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }

                    if let testStatus {
                        Label(testStatus, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Palette.online)
                            .font(.footnote)
                    }
                } header: {
                    Text("私有代理")
                } footer: {
                    Text("代理需启用 HTTPS 并配置至少 32 位 Bearer token。Token 将安全存储在系统钥匙串中。")
                }

                Section {
                    Button {
                        runConnectionTest()
                    } label: {
                        HStack {
                            Label("测试连接", systemImage: "antenna.radiowaves.left.and.right")
                            Spacer()
                            if testing { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(testing)

                    Button("保存并连接") {
                        error = nil
                        testStatus = nil
                        do {
                            try connection.save(address: address, token: token)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .fontWeight(.semibold)
                }

                Section {
                    Button("使用离线示例") {
                        if !connection.library.isDemo || connection.credentialError != nil {
                            connection.demo()
                        }
                        dismiss()
                    }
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
        }
    }

    private func runConnectionTest() {
        error = nil
        testStatus = nil
        testing = true
        Task {
            defer { testing = false }
            do {
                let result = try await connection.testConnection(address: address, token: token)
                let account = result.profile?.nickname ?? "代理可用"
                testStatus = "连接成功（\(account)，\(result.latencyMs) ms）"
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
