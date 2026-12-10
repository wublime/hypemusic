import Foundation

enum AlertMusicLinks {
    /// Opens a release alert in the viewer's preferred music app.
    @MainActor
    static func openRelease(
        alert: AlertDTO,
        preferredService: AppUser.FeedMusicService?
    ) async {
        await CatalogAlbumLinks(alert: alert).open(preferredService: preferredService)
    }

    @MainActor
    static func canOpenRelease(
        alert: AlertDTO,
        preferredService: AppUser.FeedMusicService?
    ) -> Bool {
        CatalogAlbumLinks(alert: alert).canOpen(preferredService: preferredService)
    }
}
