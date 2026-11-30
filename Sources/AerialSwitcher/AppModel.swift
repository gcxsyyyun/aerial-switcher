import AerialCore
import AppKit
import Observation
import ServiceManagement

@MainActor @Observable
final class AppModel {
    struct Download {
        var index: Int
        var count: Int
        var fraction: Double
        var totalBytes: Int64?
    }

    private(set) var sets: [AerialSet] = []
    private(set) var config: Config
    private(set) var result: SyncResult?
    /// Each kind of failure on its own, so a sync that works doesn't hide one from elsewhere.
    private(set) var problems = Problems()
    private(set) var download: Download?
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var now = Date()

    private let paths = Paths.live
    private let switcher: Switcher
    private let locator = LocationProvider()
    private(set) var locationStatus = LocationProvider.Status.unknown
    /// The time zone's main city, for when the Mac's own location isn't known.
    private(set) var timeZoneLocation = TimeZoneLocation.coordinate()
    /// The phase last put on screen. The wallpaper is only touched again when the phase
    /// changes (or after waking), so picking another wallpaper by hand isn't undone a minute later.
    private var shownPhase: DayPhase?
    private var downloadTask: Task<Void, Never>?
    private var downloadID = UUID()

    init() {
        config = Config.load(from: paths.config)
        switcher = Switcher(paths: paths)
        loadSets()
        locator.onChange = { [weak self] status, coordinate in self?.locationChanged(status, coordinate) }
        startClock()
        observeSystemEvents()
        sync(force: true)
        downloadMissing()
        if config.followsSun { locator.refresh() }
    }

    var error: String? { problems.first }
    var manifestError: String? { problems[.manifest] }

    var selectedSet: AerialSet? { sets.first { $0.id == config.setID } }

    /// Where the sun's times are taken for: the Mac's location, or its time zone's city.
    var location: Coordinate? { config.location ?? timeZoneLocation }
    var locationSource: LocationSource {
        if config.location != nil { return .device }
        if timeZoneLocation != nil { return locationStatus == .denied ? .timeZoneDenied : .timeZone }
        return .none
    }

    enum LocationSource { case device, timeZone, timeZoneDenied, none }

    /// The times in effect today, and whether they follow the sun (they don't when it's
    /// turned off, or no location is known, or the sun doesn't rise or set today).
    var activeSchedule: (schedule: Schedule, followsSun: Bool)? {
        selectedSet.map { config.activeSchedule(for: $0, at: now, location: location) }
    }
    var schedule: Schedule? { activeSchedule?.schedule }
    var currentPhase: DayPhase? { schedule?.phase(at: now) }
    var nextChange: (date: Date, phase: DayPhase)? { schedule?.nextChange(after: now) }

    // MARK: - Actions

    func selectSet(_ id: String) {
        guard id != config.setID else { return }
        config.setID = id
        // Picking a set means wanting to see it.
        config.enabled = true
        config.paused = false
        save()
        cancelDownload()
        downloadMissing()
    }

    /// While dragging, `commit` is false: the schedule on screen follows, but it's only saved,
    /// and the wallpaper only switched, once the drag ends.
    func setTime(_ time: TimeOfDay, for phase: DayPhase, commit: Bool = true) {
        guard let set = selectedSet else { return }
        var schedule = config.schedule(for: set)
        schedule.times[phase] = time
        config.schedules[set.id] = schedule
        if commit { save() }
    }

    /// Following the sun, start times come from sunrise and sunset; off, from the bar.
    func setFollowsSun(_ followsSun: Bool) {
        guard followsSun != config.followsSun else { return }
        config.followsSun = followsSun
        save()
        if followsSun { locator.refresh() }
    }

    private func locationChanged(_ status: LocationProvider.Status, _ coordinate: Coordinate?) {
        locationStatus = status
        switch status {
        case .located: updateLocation(coordinate)
        // Access turned off: don't keep using where the Mac was.
        case .denied: updateLocation(nil)
        default: break
        }
    }

    private func updateLocation(_ coordinate: Coordinate?) {
        let rounded = coordinate?.rounded
        // A fix that moved less than a few kilometers changes sunrise by seconds.
        if let rounded, let old = config.location,
           abs(rounded.latitude - old.latitude) < 0.05, abs(rounded.longitude - old.longitude) < 0.05 { return }
        guard rounded != config.location else { return }
        config.location = rounded
        save()
    }

    func resetSchedule() {
        guard let set = selectedSet else { return }
        config.schedules[set.id] = nil
        save()
    }

    func setPaused(_ paused: Bool) {
        guard paused != config.paused else { return }
        config.paused = paused
        save()
    }

    /// Turning off puts back the wallpaper from before the app took over; turning on again
    /// takes over again (keeping a fresh copy of whatever is showing then).
    func setEnabled(_ enabled: Bool) {
        guard enabled != config.enabled else { return }
        config.enabled = enabled
        // Pause keeps an Aerial on screen; off and back on there is none to keep.
        config.paused = false
        save()
        guard !enabled else { return }
        do {
            if try switcher.store.restoreBackup() { WallpaperStore.reloadAgent() }
            problems.set(nil, for: .wallpaper)
        } catch {
            problems.set(error.localizedDescription, for: .wallpaper)
        }
    }

    func setLanguage(_ language: AppLanguage) {
        Localization.shared.language = language
        // The set names come from macOS, in the language asked for.
        loadSets()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problems.set(nil, for: .launchAtLogin)
        } catch {
            problems.set(tr("Couldn't change Launch at Login: %@", error.localizedDescription), for: .launchAtLogin)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Syncing

    private func save() {
        do {
            try config.save(to: paths.config)
            problems.set(nil, for: .settings)
        } catch {
            problems.set(tr("Couldn't save settings: %@", error.localizedDescription), for: .settings)
        }
        sync(force: true)
    }

    func sync(force: Bool = false) {
        now = Date()
        let phase = currentPhase
        guard force || phase != shownPhase else { return }
        do {
            result = try switcher.sync(set: selectedSet, config: config, at: now, location: location)
            // Only this sync's own error: the others stay until their own next success.
            problems.set(nil, for: .sync)
            switch result {
            case .switched, .alreadyShowing: shownPhase = phase
            default: shownPhase = nil
            }
        } catch {
            problems.set(error.localizedDescription, for: .sync)
            shownPhase = nil
        }
    }

    private func loadSets() {
        do {
            sets = try Manifest.load(from: paths.manifests, preferredLanguages: Localization.shared.preferredLanguages).sets
            problems.set(sets.isEmpty ? "The Aerial manifest has no sets filmed at different times of day." : nil, for: .manifest)
        } catch {
            sets = []
            problems.set(error.localizedDescription, for: .manifest)
        }
    }

    private func startClock() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                self?.sync()
            }
        }
    }

    private func observeSystemEvents() {
        let names: [(NotificationCenter, Notification.Name)] = [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidBecomeActiveNotification),
            (.default, .NSSystemClockDidChange),
            (.default, .NSSystemTimeZoneDidChange),
        ]
        for (center, name) in names {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemEventHappened() }
            }
        }
    }

    /// After waking or a time zone change the Mac may be somewhere else: look again.
    private func systemEventHappened() {
        NSTimeZone.resetSystemTimeZone()
        timeZoneLocation = TimeZoneLocation.coordinate(for: .current)
        sync(force: true)
        if config.followsSun { locator.refresh() }
    }

    // MARK: - Downloads

    /// Downloads the chosen set's missing videos one by one, then switches.
    func downloadMissing() {
        guard downloadTask == nil, let set = selectedSet else { return }
        let missing = switcher.videos.missing(in: set)
        guard !missing.isEmpty else {
            problems.set(nil, for: .download)
            return
        }
        problems.set(nil, for: .download)

        let id = UUID()
        downloadID = id
        download = Download(index: 0, count: missing.count, fraction: 0)
        downloadTask = Task {
            let videos = switcher.videos
            let total = await videos.downloadSize(of: missing)
            if downloadID == id { download?.totalBytes = total }

            var failure: String?
            for (index, aerial) in missing.enumerated() {
                guard downloadID == id else { return }
                download?.index = index
                download?.fraction = 0
                do {
                    try await videos.download(aerial) { fraction in
                        Task { @MainActor in
                            guard self.downloadID == id else { return }
                            self.download?.fraction = fraction
                        }
                    }
                } catch {
                    failure = tr("Downloading %1$@ failed: %2$@", aerial.label, error.localizedDescription)
                    break
                }
            }

            guard downloadID == id else { return }
            downloadTask = nil
            download = nil
            problems.set(failure, for: .download)
            sync(force: true)
        }
    }

    private func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        download = nil
        downloadID = UUID()
    }
}
