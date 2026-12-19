import XCTest
@testable import RetroKit

final class ButtonMapTests: XCTestCase {
    func testStandardMapChangesNothing() {
        var pad = PadState()
        pad.set(.a, true); pad.set(.start, true); pad.leftX = 1234
        XCTAssertEqual(ButtonMap().apply(pad), pad)
        XCTAssertTrue(ButtonMap().isStandard)
    }

    func testAssigningSwapsSoNothingIsLost() {
        var map = ButtonMap()
        map.assign(.a, to: .b)               // the bottom button now presses A...
        XCTAssertEqual(map.target(of: .b), .a)
        XCTAssertEqual(map.target(of: .a), .b, "...and the button that pressed A takes B's old job")
        var pad = PadState()
        pad.set(.b, true)
        let out = map.apply(pad)
        XCTAssertTrue(out.isPressed(.a))
        XCTAssertFalse(out.isPressed(.b))
    }

    func testEveryConsoleButtonStaysReachableAfterManyMoves() {
        var map = ButtonMap()
        let moves: [(PadState.Button, PadState.Button)] = [(.a, .y), (.start, .a), (.l, .start), (.y, .y), (.b, .l), (.a, .a)]
        for (target, physical) in moves { map.assign(target, to: physical) }
        let reached = Set(PadState.Button.allCases.map { map.target(of: $0) })
        XCTAssertEqual(reached.count, PadState.Button.allCases.count, "a reshuffle, never a loss")
    }

    func testPuttingAButtonBackMakesTheMapStandardAgain() {
        var map = ButtonMap()
        map.assign(.x, to: .y)
        map.assign(.y, to: .y)
        XCTAssertTrue(map.isStandard)
    }

    func testRoundTripsThroughJSON() throws {
        var map = ButtonMap()
        map.assign(.l2, to: .r)
        let back = try JSONDecoder().decode(ButtonMap.self, from: try JSONEncoder().encode(map))
        XCTAssertEqual(back, map)
    }

    func testLayoutsUseTheConsolesOwnNames() {
        XCTAssertEqual(ButtonMap.layout(for: .ps1).first?.name, "Cross")
        XCTAssertEqual(ButtonMap.layout(for: .n64).first { $0.button == .l2 }?.name, "Z")
        XCTAssertFalse(ButtonMap.layout(for: .nes).contains { $0.button == .up }, "no D-pad in the list")
    }
}
