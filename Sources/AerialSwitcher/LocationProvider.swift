import AerialCore
import CoreLocation

/// Finds roughly where the Mac is, for sunrise and sunset times. Asks for location access
/// the first time, then only ever for one fix at a time (at launch, after waking, when the
/// time zone changes), at city precision.
@MainActor
final class LocationProvider: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum Status: Equatable {
        case unknown, locating, located, denied, failed
    }

    private(set) var status = Status.unknown
    /// The new status, with a fix when `.located`. Access turned off (`.denied`) means
    /// forgetting any fix kept from before.
    var onChange: @MainActor (Status, Coordinate?) -> Void = { _, _ in }

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        // A kilometer moves sunrise by seconds; no need for more.
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func refresh() {
        switch manager.authorizationStatus {
        case .notDetermined:
            report(.locating)
            // The answer arrives in locationManagerDidChangeAuthorization.
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            report(.denied)
        default:
            report(.locating)
            manager.requestLocation()
        }
    }

    private func report(_ status: Status, _ coordinate: Coordinate? = nil) {
        self.status = status
        onChange(status, coordinate)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Also called once right after the manager is made, before anyone asked for a fix:
        // act on an answer to our request, or on access changed later in System Settings.
        guard status != .unknown, manager.authorizationStatus != .notDetermined else { return }
        refresh()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        report(.located, Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No fix this time (offline, no Wi-Fi nearby) keeps the last one.
        report((error as? CLError)?.code == .denied ? .denied : .failed)
    }
}
