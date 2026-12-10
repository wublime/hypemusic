import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var auth: AuthManager
    @StateObject private var networkManager = NetworkManager()
    @State private var selectedTab = 0
    @State private var discoveryFriendsMode = 0
    @State private var showSearchSheet = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var isFeedTab: Bool { selectedTab == 1 }

    /// Restarts Apple listening sync when token or music-service connection/preference changes.
    private var listeningSyncTaskKey: String {
        let token = auth.accessToken ?? ""
        let user = auth.currentUser
        let apple = user?.apple_music_connected == true ? "1" : "0"
        let spotify = user?.spotify_connected == true ? "1" : "0"
        let primary = user?.primary_music_service ?? ""
        return "\(token)|\(apple)|\(spotify)|\(primary)"
    }

    private var feedPollTaskKey: String {
        auth.accessToken ?? ""
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if !isFeedTab {
                    palette.background(for: colorScheme).ignoresSafeArea()
                }

                Group {
                    switch selectedTab {
                    case 0:
                        HomeView(
                            networkManager: networkManager,
                            discoveryFriendsMode: $discoveryFriendsMode
                        )
                    case 1:
                        TapInFeedView(networkManager: networkManager)
                    case 3:
                        AlertsView()
                            .environmentObject(auth)
                    case 4:
                        ProfileView()
                    default:
                        HomeView(
                            networkManager: networkManager,
                            discoveryFriendsMode: $discoveryFriendsMode
                        )
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomTabBar(
                    selectedTab: $selectedTab,
                    colorScheme: colorScheme,
                    useTranslucentBackground: isFeedTab,
                    searchAction: {
                        showSearchSheet = true
                    }
                )
            }
            .task {
                async let releases: Void = networkManager.fetchReleases(
                    accessToken: auth.accessToken,
                    scope: UserDefaults.standard.string(forKey: "droppingSoonScope") ?? "popular"
                )
                async let reviews: Void = networkManager.fetchAllReviewFeeds(
                    accessToken: auth.accessToken
                )
                _ = await (releases, reviews)
            }
            .task(id: listeningSyncTaskKey) {
                await AppleMusicPlaybackPublisher.shared.runPublishingLoop(auth: auth)
            }
            .task(id: feedPollTaskKey) {
                async let feed: Void = networkManager.pollFriendFeedWhileSignedIn(accessToken: auth.accessToken)
                async let presence: Void = networkManager.pollPresenceWhileSignedIn(accessToken: auth.accessToken)
                _ = await (feed, presence)
            }
            .sheet(isPresented: $showSearchSheet) {
                SearchView(onReviewPosted: {
                    Task {
                        await networkManager.fetchAllReviewFeeds(accessToken: auth.accessToken)
                    }
                })
                .environmentObject(auth)
            }
            .toolbar {
                if !isFeedTab {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Image(systemName: "calendar")
                            .foregroundColor(palette.primaryText(for: colorScheme))
                    }
                    ToolbarItem(placement: .principal) {
                        Text(principalTitle)
                            .font(.system(size: 22, weight: .black))
                            .foregroundColor(palette.primaryText(for: colorScheme))
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Image(systemName: "gearshape")
                            .foregroundColor(palette.primaryText(for: colorScheme))
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isFeedTab ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(homeToolbarBackgroundVisibility, for: .navigationBar)
            .toolbarBackground(palette.background(for: colorScheme), for: .navigationBar)
            .toolbarColorScheme(colorScheme, for: .navigationBar)
        }
    }

    private var principalTitle: String {
        switch selectedTab {
        case 3: return "alerts"
        case 4: return "profile"
        default: return "tap in"
        }
    }

    /// Opaque bar on Home so pinned review headers don't show through the title row.
    private var homeToolbarBackgroundVisibility: Visibility {
        selectedTab == 0 ? .visible : .hidden
    }
}

struct BottomTabBar: View {
    @Binding var selectedTab: Int
    var colorScheme: ColorScheme
    var useTranslucentBackground: Bool = false
    var searchAction: () -> Void
    @Environment(\.appPalette) private var palette

    private var accent: Color { palette.accent }

    var body: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: FeedLayout.searchButtonProtrusion)

            ZStack(alignment: .top) {
                HStack(alignment: .center, spacing: 0) {
                    TabButton(index: 0, title: "Home", system: "house", selectedTab: $selectedTab, accent: accent, colorScheme: colorScheme)
                    TabButton(index: 1, title: "Tap In", system: "hand.tap.fill", selectedTab: $selectedTab, accent: accent, colorScheme: colorScheme)
                    Spacer().frame(width: FeedLayout.centerButtonDiameter + 16)
                    TabButton(index: 3, title: "Alerts", system: "bell", selectedTab: $selectedTab, accent: accent, colorScheme: colorScheme)
                    TabButton(index: 4, title: "Profile", system: "person", selectedTab: $selectedTab, accent: accent, colorScheme: colorScheme)
                }
                .padding(.horizontal, 16)
                .frame(height: FeedLayout.tabBarContentHeight)
                .background { tabBarCapsuleBackground }
                .overlay {
                    Capsule()
                        .stroke(palette.tabBarTopHairline(for: colorScheme), lineWidth: 0.5)
                }
                .padding(.horizontal, FeedLayout.tabBarHorizontalInset)

                searchButton
                    .frame(maxWidth: .infinity)
                    .offset(y: -FeedLayout.searchButtonProtrusion)
            }

            Spacer().frame(height: FeedLayout.tabBarBottomPadding)
        }
        .frame(height: FeedLayout.bottomChromeHeight)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var tabBarCapsuleBackground: some View {
        if useTranslucentBackground {
            Capsule().fill(.ultraThinMaterial)
        } else {
            Capsule().fill(palette.tabBarSurface(for: colorScheme))
        }
    }

    private var searchButton: some View {
        Button(action: searchAction) {
            ZStack {
                Circle()
                    .fill(accent)
                    .frame(
                        width: FeedLayout.centerButtonDiameter,
                        height: FeedLayout.centerButtonDiameter
                    )
                Image(systemName: "magnifyingglass")
                    .font(.system(size: FeedLayout.searchButtonIconSize, weight: .black))
                    .foregroundColor(.black)
            }
        }
        .accessibilityLabel("Search albums")
        .shadow(color: Color.black.opacity(0.4), radius: 10, x: 0, y: 6)
    }
}

struct TabButton: View {
    let index: Int
    let title: String
    let system: String
    @Binding var selectedTab: Int
    let accent: Color
    var colorScheme: ColorScheme
    @Environment(\.appPalette) private var palette

    private var muted: Color { palette.secondaryText(for: colorScheme) }

    var body: some View {
        let isActive = selectedTab == index
        Button {
            selectedTab = index
        } label: {
            VStack(spacing: 4) {
                Image(systemName: system)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(isActive ? accent : muted)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(isActive ? accent : muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    ContentView()
        .environmentObject(AuthManager())
}
