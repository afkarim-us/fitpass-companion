import XCTest
@testable import FPCompanion

final class ReviewTests: XCTestCase {
    private func lesson(status: String = "attended", review: JSON = .null, date: String = "2026-11-08T12:00:00Z") -> JSON {
        .object(["schedule": .object(["lesson_time": .string(date), "reservation": .object([
            "id": .number(12), "status": .string(status), "review": review
        ])])])
    }
    func testOnlyAttendedUnreviewedClassesInCycleCanBeRated() {
        let now = apiDate("2026-11-09T12:00:00Z")!
        let cycle = apiDate("2026-11-01T00:00:00Z")!
        XCTAssertTrue(ReviewEligibility.canReview(lesson(), cycleStart: cycle, now: now))
        XCTAssertTrue(ReviewEligibility.canReview(lesson(review: .bool(false)), cycleStart: cycle, now: now))
        for status in ["reserved", "cancelled", "missed", ""] {
            XCTAssertFalse(ReviewEligibility.canReview(lesson(status: status), cycleStart: cycle, now: now))
        }
        for review: JSON in [.bool(true), .object(["grade": .number(5)]), .number(25)] {
            XCTAssertFalse(ReviewEligibility.canReview(lesson(review: review), cycleStart: cycle, now: now))
        }
        XCTAssertFalse(ReviewEligibility.canReview(lesson(date: "2026-10-10T12:00:00Z"), cycleStart: cycle, now: now))
        XCTAssertFalse(ReviewEligibility.canReview(lesson(date: "2026-11-10T12:00:00Z"), cycleStart: cycle, now: now))
        XCTAssertFalse(ReviewEligibility.canReview(.null, cycleStart: cycle, now: now))
    }
    func testMapRejectsInvalidCoordinatesAndAcceptsStrings() {
        XCTAssertNil(studioCoordinate(.object(["latitude": .number(100), "longitude": .number(-99)])))
        XCTAssertNil(studioCoordinate(.object(["latitude": .number(0), "longitude": .number(0)])))
        XCTAssertNotNil(studioCoordinate(.object(["latitude": .string("19.4"), "longitude": .number(-99.1)])))
    }
}

extension ReviewTests {
    func testStudioFiltersUsePhysicalStudiosAndCombineCriteria() {
        let studio: JSON = .object([
            "name": .string("Studio Condesa"), "address": .string("Av. Sonora 180"),
            "suburb": .string("Hipódromo"), "pro": .bool(true), "virtual": .bool(false),
            "categories": .array([.object(["id": .number(4), "name": .string("Cardio")])]),
            "services": .array([.object(["name": .string("Regaderas")])])
        ])
        var filter = StudioFilters()
        XCTAssertTrue(filter.matches(studio, search: "hipodromo"))
        XCTAssertTrue(filter.matches(studio, search: "Sonora"))
        filter.category = "4"; filter.neighborhood = "Hipódromo"; filter.membership = 2; filter.showers = true
        XCTAssertEqual(filter.count, 4)
        XCTAssertTrue(filter.matches(studio, search: "Condesa"))
        filter.category = "8"
        XCTAssertFalse(filter.matches(studio, search: ""))
        filter.category = "4"; filter.membership = 1
        XCTAssertFalse(filter.matches(studio, search: ""))
        XCTAssertFalse(StudioFilters().matches(.object(["virtual": .bool(true)]), search: ""))
        XCTAssertFalse(StudioFilters().matches(.object(["disabled": .bool(true)]), search: ""))
    }
}
