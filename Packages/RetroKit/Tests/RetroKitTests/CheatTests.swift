import XCTest
@testable import RetroKit

final class CheatTests: XCTestCase {
    func testCodesTypedOnATVAreTidied() {
        XCTAssertEqual(Cheat.tidy(" sxiopo \n  aeuukg "), "SXIOPO+AEUUKG")
        XCTAssertEqual(Cheat.tidy("7E0DBE:09, 7E0DBF:09"), "7E0DBE:09+7E0DBF:09")
        XCTAssertEqual(Cheat(name: "Lives", code: "pa ee ap").code, "PAEEAP")
    }

    func testRoundTripAndDamagedFiles() {
        let list = [Cheat(name: "Lives", code: "SXIOPO"), Cheat(name: "Off", code: "AAAA", enabled: false)]
        XCTAssertEqual(Cheat.decode(Cheat.encode(list)), list)
        XCTAssertEqual(Cheat.decode(Data("not json".utf8)), [], "a damaged file means no cheats, not a crash")
    }

    func testMesenTakesCheatsWithoutTrouble() throws {
        guard let dir = ProcessInfo.processInfo.environment["LIBRETRO_CORES_DIR"] else { throw XCTSkip("no cores") }
        let path = "\(dir)/mesen_libretro.so"
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("no Mesen") }
        let session = LibretroSession()
        let dirs = tempDir("cheat")
        try session.open(library: path, systemDirectory: dirs.path, saveDirectory: dirs.path)
        try session.load(data: tinyNESROM(), name: "test.nes")
        XCTAssertTrue(session.supportsCheats)
        session.applyCheats([Cheat(name: "Game Genie", code: "SXIOPO"), Cheat(name: "Off", code: "AAAAAA", enabled: false)])
        session.run(video: false, audio: false)
        session.applyCheats([])
        session.run(video: false, audio: false)
        session.close()
    }
}
