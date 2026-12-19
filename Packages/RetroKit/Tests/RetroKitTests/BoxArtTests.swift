import XCTest
@testable import RetroKit

final class BoxArtTests: XCTestCase {
    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])

    func testNamesStartWithTheFileNameAndFallBackToTitleAndRegion() {
        let game = GameFile(console: .ps1, path: "PlayStation/Frostbite Rally (USA) (Disc 1) [!].chd", size: 1, modified: nil)
        let names = BoxArt.names(for: game)
        XCTAssertEqual(names.first, "Frostbite Rally (USA) (Disc 1) [!]")
        XCTAssertEqual(names[1], "Frostbite Rally (USA)")
        XCTAssertTrue(names.contains("Frostbite Rally (Europe)"))
        XCTAssertTrue(names.contains("Frostbite Rally (USA) (Disc 1)"), "disc art is filed under the first disc")
        XCTAssertEqual(Set(names).count, names.count, "no name is tried twice")
    }

    func testLeadingArticleMovesToTheEndLikeTheServerSpellsIt() {
        let game = GameFile(console: .snes, path: "SNES/The Moss Temple.sfc", size: 1, modified: nil)
        XCTAssertTrue(BoxArt.names(for: game).contains("Moss Temple, The (USA)"))
    }

    func testURLUsesTheConsoleFolderAndTheServersCharacterRule() {
        let game = GameFile(console: .n64, path: "N64/Glacier: Golf? 64 (USA).z64", size: 1, modified: nil)
        let url = BoxArt.urls(for: game)[0]
        XCTAssertEqual(url.host, "raw.githubusercontent.com")
        XCTAssertTrue(url.path.hasPrefix("/libretro-thumbnails/Nintendo_-_Nintendo_64/master/Named_Boxarts/"), url.path)
        XCTAssertTrue(url.path.hasSuffix("Glacier_ Golf_ 64 (USA).png"), url.path)
    }

    func testFirstHitIsKeptLocallyAndOnTheShare() async throws {
        let dir = tempDir("art")
        let shareRoot = tempDir("art-share")
        let share = LocalShareClient(root: shareRoot)
        let asked = Counter()
        let png = self.png
        let cache = ArtCache(directory: dir) { url in
            await asked.add()
            return url.path.hasSuffix("(USA).png") ? png : nil
        }
        await cache.attach(share, folder: "Snow Day/art")
        let game = GameFile(console: .nes, path: "NES/Snowball Fight.nes", size: 1, modified: nil)
        let art = await cache.art(for: game)
        XCTAssertEqual(art, png)
        let tries = await asked.value
        XCTAssertGreaterThan(tries, 1, "the plain file name misses, then a region hits")
        let again = await cache.art(for: game)
        XCTAssertEqual(again, png)
        let after = await asked.value
        XCTAssertEqual(after, tries, "the second look never leaves the Apple TV")
        let onShare = try await share.readAll("Snow Day/art/nes/\(game.id).png")
        XCTAssertEqual(onShare, png)

        // A wiped Apple TV gets it back from the share, not the server.
        try FileManager.default.removeItem(at: dir)
        let fresh = ArtCache(directory: dir) { _ in XCTFail("asked the server"); return nil }
        await fresh.attach(share, folder: "Snow Day/art")
        let restored = await fresh.art(for: game)
        XCTAssertEqual(restored, png)
    }

    func testAMissIsRememberedAndRetriedLater() async {
        let dir = tempDir("art-miss")
        let asked = Counter()
        let clock = Clock(Date(timeIntervalSince1970: 1_000_000))
        let cache = ArtCache(directory: dir, fetch: { _ in await asked.add(); return Data("<html>not found</html>".utf8) },
                             now: { clock.now })
        let game = GameFile(console: .gb, path: "Game Boy/Pocket Penguin.gb", size: 1, modified: nil)
        let none = await cache.art(for: game)
        XCTAssertNil(none, "a page that isn't a PNG is no art")
        let first = await asked.value
        _ = await cache.art(for: game)
        let second = await asked.value
        XCTAssertEqual(second, first, "a known miss isn't asked again")
        clock.now = clock.now.addingTimeInterval(ArtCache.retryAfter + 1)
        _ = await cache.art(for: game)
        let third = await asked.value
        XCTAssertGreaterThan(third, first, "after two weeks it asks again")
    }
}

actor Counter {
    var value = 0
    func add() { value += 1 }
}

final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}
