import SwiftUI

@main
struct SuiyueApp: App {
    @State private var connection = Connection()
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            MainTabView(connection: connection)
                .environment(appState)
                .tint(Palette.accent)
                .preferredColorScheme(appState.appearance.colorScheme)
        }
    }
}

private struct MainTabView: View {
    let connection: Connection
    @Environment(AppState.self) private var appState

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { appState.selectedTab },
            set: { appState.selectTab($0) }
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: tabSelection) {
                Tab("发现", systemImage: "safari", value: AppTab.feed) {
                    FeedScreen(connection: connection, library: connection.library)
                        .id(connection.revision)
                }

                Tab("收藏", systemImage: "bookmark", value: AppTab.bookmarks) {
                    BookmarksScreen(library: connection.library)
                }

                Tab("我的", systemImage: "person.crop.circle", value: AppTab.profile) {
                    ProfileScreen(connection: connection)
                }

                Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                    SearchScreen(library: connection.library)
                        .id(connection.revision)
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)

            if let toast = appState.toast {
                ToastPill(
                    icon: toast.icon,
                    message: toast.text,
                    actionTitle: toast.actionTitle,
                    action: toast.action
                )
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(100)
            }
        }
    }
}
