import XCTest
@testable import FPCompanion

final class ModelTests: XCTestCase {
    func testMixedAPIValuesAndMissingFields() throws {
        let data = Data(#"{"id":39327,"latitude":"19.425305","disabled":false,"schedule":{"id":92971066,"reservation":null},"services":[{"id":1,"name":"Shower"}]}"#.utf8)
        let item = try JSONDecoder().decode(JSON.self, from: data)
        XCTAssertEqual(item.id, "39327")
        XCTAssertEqual(item["latitude"].double, 19.425305)
        XCTAssertFalse(item["disabled"].flag)
        XCTAssertEqual(item["schedule"].id, "92971066")
        XCTAssertTrue(item["schedule"]["reservation"].isNull)
        XCTAssertEqual(item["missing"]["nested"].text, "")
        XCTAssertEqual(item["services"].list.first?.name, "Shower")
        XCTAssertEqual(try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(item)), item)
    }
    func testDateFormatsAndInvalidDate() {
        XCTAssertEqual(apiDate("2026-11-09T19:55:00.000Z"), apiDate("2026-11-09T19:55:00Z"))
        XCTAssertNotNil(apiDate("2026-11-09T19:55:00.000Z"))
        XCTAssertNil(apiDate(""))
        XCTAssertNil(apiDate("not-a-date"))
    }
    func testCapacityIsNotRemainingAvailability() {
        let full: JSON = .object(["lesson_availability": .number(6), "reservations": .number(6)])
        XCTAssertEqual(ClassAvailability(schedule: full), .full)
        let remaining: JSON = .object(["lesson_availability": .string("6"), "reservations": .number(2)])
        XCTAssertEqual(ClassAvailability(schedule: remaining), .available(4))
        let overbooked: JSON = .object(["lesson_availability": .number(2), "reservations": .number(3)])
        XCTAssertEqual(ClassAvailability(schedule: overbooked), .full)
        XCTAssertEqual(ClassAvailability(schedule: .object(["lesson_availability": .number(6)])), .unknown)
        XCTAssertEqual(ClassAvailability(schedule: .object(["lesson_availability": .number(6), "reservations": .number(-1)])), .unknown)
    }
    func testEveningClassUsesUnambiguousLocalTime() {
        let date = apiDate("2026-11-10T01:05:00.000Z")!
        XCTAssertEqual(classTime(date, timeZone: TimeZone(identifier: "America/Mexico_City")!), "19:05")
    }
}
