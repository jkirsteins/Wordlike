@testable import Wordlike
import XCTest

final class SeasonalIconTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Riga") ?? .current
        return c
    }

    private func icon(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) throws -> SeasonalIcon? {
        let date = try XCTUnwrap(cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)))
        return SeasonalIcon.icon(for: date, calendar: cal)
    }

    func testDefaultIconOutsideDecember() throws {
        XCTAssertNil(try icon(2026, 11, 30, 23, 59))
        XCTAssertNil(try icon(2027, 1, 1, 0, 0))
        XCTAssertNil(try icon(2027, 6, 15))
    }

    func testWinterThroughDecember() throws {
        XCTAssertEqual(try icon(2026, 12, 1, 0, 0), .winter)
        XCTAssertEqual(try icon(2026, 12, 23, 23, 59), .winter)
        XCTAssertEqual(try icon(2026, 12, 27, 0, 0), .winter)
        XCTAssertEqual(try icon(2026, 12, 30), .winter)
    }

    func testChristmasOnTwentyFourthToTwentySixth() throws {
        XCTAssertEqual(try icon(2026, 12, 24, 0, 0), .christmas)
        XCTAssertEqual(try icon(2026, 12, 25), .christmas)
        XCTAssertEqual(try icon(2026, 12, 26, 23, 59), .christmas)
    }

    func testFireworksOnNewYearsEve() throws {
        XCTAssertEqual(try icon(2026, 12, 31, 0, 0), .newYear)
        XCTAssertEqual(try icon(2026, 12, 31, 23, 59), .newYear)
    }

    func testEveryIconIsInTheBundle() {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let alternates = icons?["CFBundleAlternateIcons"] as? [String: Any] ?? [:]
        for icon in SeasonalIcon.allCases {
            XCTAssertNotNil(alternates[icon.rawValue], "\(icon.rawValue) missing from CFBundleAlternateIcons")
        }
    }
}
