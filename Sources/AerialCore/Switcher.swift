import Foundation

public enum SyncResult: Equatable, Sendable {
    case switched(to: Aerial)
    case alreadyShowing(Aerial)
    case disabled
    case paused
    case noSetChosen
    /// The Aerial for the current phase isn't on disk yet; switching now would show the
    /// macOS default wallpaper instead.
    case notDownloaded(Aerial)
}

/// Puts the wallpaper in line with the schedule. Safe to call any time — on a timer,
/// after waking, at login — because it does nothing when the right Aerial is already showing.
public struct Switcher: Sendable {
    public let store: WallpaperStore
    public let videos: VideoLibrary
    let reload: @Sendable () -> Void

    public init(paths: Paths = .live, reload: @escaping @Sendable () -> Void = WallpaperStore.reloadAgent) {
        store = WallpaperStore(paths: paths)
        videos = VideoLibrary(paths: paths)
        self.reload = reload
    }

    /// `location` is where the sun's times are taken for when the config follows the sun.
    public func aerial(for set: AerialSet, config: Config, at date: Date, calendar: Calendar = .current, location: Coordinate? = nil) -> Aerial? {
        config.activeSchedule(for: set, at: date, calendar: calendar, location: location).schedule
            .phase(at: date, calendar: calendar).flatMap(set.aerial(for:))
    }

    public func sync(set: AerialSet?, config: Config, at date: Date = Date(), calendar: Calendar = .current, location: Coordinate? = nil) throws -> SyncResult {
        guard config.enabled else { return .disabled }
        guard !config.paused else { return .paused }
        guard let set, let target = aerial(for: set, config: config, at: date, calendar: calendar, location: location) else { return .noSetChosen }
        guard videos.isDownloaded(target) else { return .notDownloaded(target) }
        if try store.state() == .aerial(assetID: target.id) { return .alreadyShowing(target) }
        try store.setAerial(target.id, now: date)
        reload()
        return .switched(to: target)
    }
}
