import UIKit

/// Switches the home screen icon for the holidays: winter for all of
/// December, Christmas on Dec 24-26, fireworks on New Year's Eve, and the
/// default icon the rest of the year.
///
/// iOS only lets the app change its icon while it is open, so the icon
/// catches up the next time the app is opened.
enum SeasonalIcon: String, CaseIterable {
    case winter = "AppIcon-Winter"
    case christmas = "AppIcon-Christmas"
    case newYear = "AppIcon-NewYear"

    static let christmasDays = 24 ... 26
    static let newYearsEve = 31

    /// Tests switch this off so they do not change the simulator's icon.
    static var isEnabled = true

    /// Pure planner: which icon should be showing on this date? `nil` is the default icon.
    static func icon(for date: Date, calendar: Calendar) -> SeasonalIcon? {
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard parts.month == 12, let day = parts.day else { return nil }

        if christmasDays.contains(day) { return .christmas }
        if day == newYearsEve { return .newYear }
        return .winter
    }

    static func apply(now: Date = Date(), calendar: Calendar = .current) {
        let app = UIApplication.shared
        guard isEnabled, app.supportsAlternateIcons else { return }

        let wanted = icon(for: now, calendar: calendar)?.rawValue
        guard app.alternateIconName != wanted else { return }

        // On failure the next activation simply tries again.
        app.setAlternateIconNameSilently(wanted)
    }
}

extension UIApplication {
    /// The public `setAlternateIconName` always shows a "You have changed the icon" alert.
    /// The private `_setAlternateIconName:completionHandler:` does the same without it
    /// (shipping App Store apps such as NewsBlur use it). Falls back to the public API,
    /// alert and all, if the private selector ever goes away.
    fileprivate func setAlternateIconNameSilently(_ name: String?) {
        let selector = NSSelectorFromString("_setAlternateIconName:completionHandler:")
        guard responds(to: selector) else {
            setAlternateIconName(name)
            return
        }

        typealias SetIcon = @convention(c) (NSObject, Selector, NSString?, @escaping (NSError?) -> Void) -> Void
        let setIcon = unsafeBitCast(method(for: selector), to: SetIcon.self)
        setIcon(self, selector, name as NSString?) { _ in }
    }
}
