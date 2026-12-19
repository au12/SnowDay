import XCTest
@testable import RetroKit

final class SaveVaultTests: XCTestCase {
    var shareDir: URL!
    var localDir: URL!
    var faulty: FaultyShareClient!
    let key = SaveKey(folder: "saves/snes/moss-temple", name: "battery.srm")
    let live = "Snow Day/saves/snes/moss-temple/battery.srm"
    let folder = "Snow Day/saves/snes/moss-temple"

    override func setUp() {
        shareDir = tempDir("share")
        localDir = tempDir("local")
        faulty = FaultyShareClient(LocalShareClient(root: shareDir))
    }

    func vault(local: URL? = nil, emergency: EmergencyStore? = nil, attach: Bool = true) async -> SaveVault {
        let v = SaveVault(root: "Snow Day", local: local ?? localDir, debounce: 0.05, emergency: emergency)
        if attach { await v.attach(faulty) }
        return v
    }

    func testRoundTrip() async throws {
        let v = await vault()
        await v.record(key, data: bytes("save one"))
        let status = await v.flush()
        XCTAssertEqual(status.pending, 0)
        XCTAssertNil(status.lastError)
        XCTAssertEqual(read(shareDir, live), bytes("save one"))
        let restored = try await v.restore(key)
        XCTAssertEqual(restored?.data, bytes("save one"))
        XCTAssertEqual(restored?.source, .share)
        XCTAssertFalse(names(shareDir, folder).contains { $0.contains(".part-") })
    }

    func testBacksUpByItselfAfterTheDebounce() async throws {
        let v = await vault()
        await v.record(key, data: bytes("auto"))
        for _ in 0..<100 where read(shareDir, live) == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(read(shareDir, live), bytes("auto"))
        let pending = await v.status().pending
        XCTAssertEqual(pending, 0)
    }

    func testNoSaveAnywhereIsNil() async throws {
        let v = await vault()
        let restored = try await v.restore(key)
        XCTAssertNil(restored)
    }

    func testKeepsTheLastFiveVersions() async throws {
        let v = await vault()
        for i in 1...8 {
            await v.record(key, data: bytes("save \(i)"))
            await v.flush()
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertEqual(read(shareDir, live), bytes("save 8"))
        let versions = try await v.versions(of: key)
        XCTAssertEqual(versions.count, 4, "live copy plus four older ones")
        let newest = try await v.data(of: versions[0])
        XCTAssertEqual(newest, bytes("save 7"))
        let oldest = try await v.data(of: versions[3])
        XCTAssertEqual(oldest, bytes("save 4"))
    }

    func testDroppedConnectionMidWriteLeavesTheOldSaveWhole() async throws {
        let v = await vault()
        await v.record(key, data: bytes("good save"))
        await v.flush()
        faulty.set(.truncateWrites(to: 3))
        await v.record(key, data: bytes("newer save that gets cut off"))
        let status = await v.flush()
        XCTAssertEqual(status.pending, 1)
        XCTAssertEqual(status.lastError, .connectionLost)
        XCTAssertTrue(status.pendingFolders.contains("saves/snes/moss-temple"))
        XCTAssertEqual(read(shareDir, live), bytes("good save"), "the share still has the whole old save")
        faulty.clear()
        let after = await v.flush()
        XCTAssertEqual(after.pending, 0)
        XCTAssertEqual(read(shareDir, live), bytes("newer save that gets cut off"))
        XCTAssertFalse(names(shareDir, folder).contains { $0.contains(".part-") })
    }

    func testConnectionLostBetweenTheTwoRenamesIsRepaired() async throws {
        let v = await vault()
        await v.record(key, data: bytes("one"))
        await v.flush()
        faulty.set(.failMoves(after: 1))     // old copy moves to history, then the cable is pulled
        await v.record(key, data: bytes("two"))
        _ = await v.flush()
        XCTAssertNil(read(shareDir, live), "no live copy: the rename into place never happened")
        faulty.clear()
        // The Apple TV was wiped in the meantime: a new vault with nothing local.
        let fresh = await vault(local: tempDir("wiped"))
        let restored = try await fresh.restore(key)
        XCTAssertEqual(restored?.data, bytes("two"))
        XCTAssertEqual(read(shareDir, live), bytes("two"))
        XCTAssertFalse(names(shareDir, folder).contains { $0.contains(".part-") })
    }

    func testHistoryIsUsedWhenTheNewCopyNeverArrived() async throws {
        let share = LocalShareClient(root: shareDir)
        try await share.makeDirectory(folder + "/.history")
        try await share.write(folder + "/.history/battery.srm.1700000000000", data: bytes("older"))
        try await share.write(folder + "/.history/battery.srm.1700000005000", data: bytes("newest version"))
        try await share.write(folder + "/battery.srm.part-999-DEADBEEF-abcd1234", data: bytes("cut off"))
        let v = await vault()
        let restored = try await v.restore(key)
        XCTAssertEqual(restored?.data, bytes("newest version"))
        XCTAssertEqual(names(shareDir, folder).filter { $0.contains(".part-") }, [])
    }

    func testOfflineQueuesAndCatchesUp() async throws {
        let v = await vault()
        faulty.set(.offline)
        await v.record(key, data: bytes("played offline"))
        let status = await v.flush()
        XCTAssertEqual(status.pending, 1)
        XCTAssertFalse(status.online)
        let waiting = try await v.restore(key)
        XCTAssertEqual(waiting?.source, .waitingCopy)
        XCTAssertEqual(waiting?.data, bytes("played offline"))
        faulty.clear()
        await v.attach(faulty)
        for _ in 0..<100 where read(shareDir, live) == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(read(shareDir, live), bytes("played offline"))
        let pending = await v.status().pending
        XCTAssertEqual(pending, 0)
    }

    func testQueueSurvivesARelaunch() async throws {
        faulty.set(.offline)
        let first = await vault()
        await first.record(key, data: bytes("before the app was killed"))
        _ = await first.flush()
        faulty.clear()
        let second = await vault()
        let status = await second.flush()
        XCTAssertEqual(status.pending, 0)
        XCTAssertEqual(read(shareDir, live), bytes("before the app was killed"))
    }

    func testEmergencyStoreSurvivesAWipe() async throws {
        let emergency = MemoryEmergencyStore()
        faulty.set(.offline)
        let first = await vault(emergency: emergency)
        await first.record(key, data: bytes("small battery save"))
        _ = await first.flush()
        XCTAssertNotNil(emergency.load())
        try FileManager.default.removeItem(at: localDir)       // tvOS clears the app's files
        faulty.clear()
        let second = await vault(local: tempDir("after-wipe"), emergency: emergency)
        let status = await second.flush()
        XCTAssertEqual(status.pending, 0)
        XCTAssertEqual(read(shareDir, live), bytes("small battery save"))
        XCTAssertNil(emergency.load(), "cleared once everything is on the share")
    }

    func testNewerLocalCopyWinsAndTheShareCopyIsKept() async throws {
        let v = await vault()
        await v.record(key, data: bytes("mine v1"))
        await v.flush()
        // Another Apple TV saves to the share, an hour ago by its clock.
        try bytes("theirs").write(to: shareDir.appendingPathComponent(live))
        setModified(shareDir, live, Date().addingTimeInterval(-3600))
        await v.record(key, data: bytes("mine v2"))
        await v.flush()
        XCTAssertEqual(read(shareDir, live), bytes("mine v2"))
        let versions = try await v.versions(of: key)
        var kept: [Data] = []
        for version in versions { kept.append(try await v.data(of: version)) }
        XCTAssertTrue(kept.contains(bytes("theirs")), "the copy that lost is still there")
    }

    func testNewerShareCopyWinsAndTheLocalCopyIsKept() async throws {
        let v = await vault()
        await v.record(key, data: bytes("mine v1"))
        await v.flush()
        faulty.set(.offline)
        await v.record(key, data: bytes("mine, played offline"), at: Date().addingTimeInterval(-7200))
        _ = await v.flush()
        // Meanwhile another Apple TV saved something newer.
        try bytes("theirs, newer").write(to: shareDir.appendingPathComponent(live))
        faulty.clear()
        await v.attach(faulty)
        let status = await v.flush()
        XCTAssertEqual(status.pending, 0)
        XCTAssertEqual(read(shareDir, live), bytes("theirs, newer"))
        let versions = try await v.versions(of: key)
        let conflict = versions.first { $0.isConflict }
        XCTAssertNotNil(conflict)
        if let conflict {
            let data = try await v.data(of: conflict)
            XCTAssertEqual(data, bytes("mine, played offline"))
        }
        let restored = try await v.restore(key)
        XCTAssertEqual(restored?.data, bytes("theirs, newer"))
    }

    func testRestorePrefersANewerShareCopyOverAStaleLocalOne() async throws {
        let v = await vault()
        await v.record(key, data: bytes("v1"))
        await v.flush()
        faulty.set(.offline)
        await v.record(key, data: bytes("stale local"), at: Date().addingTimeInterval(-7200))
        _ = await v.flush()
        try bytes("fresh from elsewhere").write(to: shareDir.appendingPathComponent(live))
        faulty.clear()
        let restored = try await v.restore(key)
        XCTAssertEqual(restored?.data, bytes("fresh from elsewhere"))
        XCTAssertEqual(restored?.source, .share)
    }

    func testReadOnlyShareKeepsTheSaveLocallyAndSaysWhy() async throws {
        let v = await vault()
        faulty.set(.readOnly)
        await v.record(key, data: bytes("cannot go up"))
        let status = await v.flush()
        XCTAssertEqual(status.lastError, .readOnly)
        XCTAssertEqual(status.pending, 1)
        let restored = try await v.restore(key)
        XCTAssertEqual(restored?.data, bytes("cannot go up"))
        let writable = await faulty.canWrite(in: "Snow Day")
        XCTAssertFalse(writable)
    }

    func testFullDiskKeepsTheSaveLocally() async throws {
        let v = await vault()
        await v.record(key, data: bytes("first"))
        await v.flush()
        faulty.set(.diskFull)
        await v.record(key, data: bytes("second"))
        let status = await v.flush()
        XCTAssertEqual(status.lastError, .diskFull)
        XCTAssertEqual(read(shareDir, live), bytes("first"))
        faulty.clear()
        await v.flush()
        XCTAssertEqual(read(shareDir, live), bytes("second"))
    }

    func testServerAwayFallsBackToTheLastCopyThisAppleTVSaw() async throws {
        let v = await vault()
        await v.record(key, data: bytes("known"))
        await v.flush()
        faulty.set(.offline)
        let restored = try await v.restore(key)
        XCTAssertEqual(restored?.source, .lastKnownCopy)
        XCTAssertEqual(restored?.data, bytes("known"))
    }

    func testServerAwayAndNothingLocalIsAnErrorNotAnEmptySave() async throws {
        let v = await vault()
        faulty.set(.offline)
        do {
            _ = try await v.restore(key)
            XCTFail("should not pretend there is no save")
        } catch let error as SaveVault.VaultError {
            XCTAssertEqual(error, .unknownWhileOffline)
        }
    }

    func testRemovingASaveKeepsItAsAVersion() async throws {
        let v = await vault()
        await v.record(key, data: bytes("delete me"))
        await v.flush()
        try await v.remove(key)
        XCTAssertNil(read(shareDir, live))
        let versions = try await v.versions(of: key)
        XCTAssertEqual(versions.count, 1)
        let gone = try await v.restore(SaveKey(folder: key.folder, name: "other.srm"))
        XCTAssertNil(gone)
    }

    func testAChangeDuringAnUploadIsNotLost() async throws {
        let v = await vault()
        faulty.set(.slow(seconds: 0.05))
        await v.record(key, data: bytes("first"))
        async let flushing = v.flush()
        try await Task.sleep(nanoseconds: 30_000_000)
        await v.record(key, data: bytes("second, written while the first was going up"))
        _ = await flushing
        faulty.clear()
        await v.flush()
        XCTAssertEqual(read(shareDir, live), bytes("second, written while the first was going up"))
    }

    func testLargeSaveStates() async throws {
        let v = await vault()
        let state = randomData(3 << 20, seed: 7)
        let stateKey = SaveKey(folder: "saves/gba/starlane", name: "slot1.state")
        await v.record(stateKey, data: state)
        await v.flush()
        let restored = try await v.restore(stateKey)
        XCTAssertEqual(restored?.data, state)
        let names = await v.names(in: "saves/gba/starlane")
        XCTAssertEqual(names, ["slot1.state"])
    }
}
