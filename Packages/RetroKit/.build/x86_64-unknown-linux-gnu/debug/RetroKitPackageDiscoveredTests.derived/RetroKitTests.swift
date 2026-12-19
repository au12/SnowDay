import XCTest
@testable import RetroKitTests

fileprivate extension CoreHostTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__CoreHostTests = [
        ("testAudioQueueResamplesAndHoldsItsLevel", testAudioQueueResamplesAndHoldsItsLevel),
        ("testEveryCartridgeCoreLoadsAndReportsItself", testEveryCartridgeCoreLoadsAndReportsItself),
        ("testMesenRunsATinyGameFromMemory", testMesenRunsATinyGameFromMemory),
        ("testPixelFormats", testPixelFormats),
        ("testRewindStepsBackThroughStates", testRewindStepsBackThroughStates)
    ]
}

fileprivate extension LibraryTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__LibraryTests = [
        ("testBIOSCheckSaysWhatIsMissingAndWhere", asyncTest(testBIOSCheckSaysWhatIsMissingAndWhere)),
        ("testCartridgeChecksums", testCartridgeChecksums),
        ("testFolderHints", testFolderHints),
        ("testKeepRecentGamesUpToALimit", testKeepRecentGamesUpToALimit),
        ("testLibraryRecentsFavoritesSearch", testLibraryRecentsFavoritesSearch),
        ("testNames", testNames),
        ("testScanAMixedShare", asyncTest(testScanAMixedShare)),
        ("testSessionsAreDeletedOnQuitAndAtLaunch", testSessionsAreDeletedOnQuitAndAtLaunch),
        ("testSpeedAndFrameRateAreCountedSeparately", testSpeedAndFrameRateAreCountedSeparately)
    ]
}

fileprivate extension SMBIntegrationTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__SMBIntegrationTests = [
        ("testFilesAndFolders", asyncTest(testFilesAndFolders)),
        ("testFullDisk", asyncTest(testFullDisk)),
        ("testGuestIsRefusedCleanlyOrWorks", asyncTest(testGuestIsRefusedCleanlyOrWorks)),
        ("testListsShares", asyncTest(testListsShares)),
        ("testOddFileNames", asyncTest(testOddFileNames)),
        ("testParallelDownloadOfALargeFile", asyncTest(testParallelDownloadOfALargeFile)),
        ("testPasswordProtectedShare", asyncTest(testPasswordProtectedShare)),
        ("testReadOnlyShare", asyncTest(testReadOnlyShare)),
        ("testSavesSurviveAServerOutage", asyncTest(testSavesSurviveAServerOutage)),
        ("testServerDropsMidDownloadAndComesBack", asyncTest(testServerDropsMidDownloadAndComesBack))
    ]
}

fileprivate extension SaveVaultTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__SaveVaultTests = [
        ("testAChangeDuringAnUploadIsNotLost", asyncTest(testAChangeDuringAnUploadIsNotLost)),
        ("testBacksUpByItselfAfterTheDebounce", asyncTest(testBacksUpByItselfAfterTheDebounce)),
        ("testConnectionLostBetweenTheTwoRenamesIsRepaired", asyncTest(testConnectionLostBetweenTheTwoRenamesIsRepaired)),
        ("testDroppedConnectionMidWriteLeavesTheOldSaveWhole", asyncTest(testDroppedConnectionMidWriteLeavesTheOldSaveWhole)),
        ("testEmergencyStoreSurvivesAWipe", asyncTest(testEmergencyStoreSurvivesAWipe)),
        ("testFullDiskKeepsTheSaveLocally", asyncTest(testFullDiskKeepsTheSaveLocally)),
        ("testHistoryIsUsedWhenTheNewCopyNeverArrived", asyncTest(testHistoryIsUsedWhenTheNewCopyNeverArrived)),
        ("testKeepsTheLastFiveVersions", asyncTest(testKeepsTheLastFiveVersions)),
        ("testLargeSaveStates", asyncTest(testLargeSaveStates)),
        ("testNewerLocalCopyWinsAndTheShareCopyIsKept", asyncTest(testNewerLocalCopyWinsAndTheShareCopyIsKept)),
        ("testNewerShareCopyWinsAndTheLocalCopyIsKept", asyncTest(testNewerShareCopyWinsAndTheLocalCopyIsKept)),
        ("testNoSaveAnywhereIsNil", asyncTest(testNoSaveAnywhereIsNil)),
        ("testOfflineQueuesAndCatchesUp", asyncTest(testOfflineQueuesAndCatchesUp)),
        ("testQueueSurvivesARelaunch", asyncTest(testQueueSurvivesARelaunch)),
        ("testReadOnlyShareKeepsTheSaveLocallyAndSaysWhy", asyncTest(testReadOnlyShareKeepsTheSaveLocallyAndSaysWhy)),
        ("testRemovingASaveKeepsItAsAVersion", asyncTest(testRemovingASaveKeepsItAsAVersion)),
        ("testRestorePrefersANewerShareCopyOverAStaleLocalOne", asyncTest(testRestorePrefersANewerShareCopyOverAStaleLocalOne)),
        ("testRoundTrip", asyncTest(testRoundTrip)),
        ("testServerAwayAndNothingLocalIsAnErrorNotAnEmptySave", asyncTest(testServerAwayAndNothingLocalIsAnErrorNotAnEmptySave)),
        ("testServerAwayFallsBackToTheLastCopyThisAppleTVSaw", asyncTest(testServerAwayFallsBackToTheLastCopyThisAppleTVSaw))
    ]
}

fileprivate extension ShareTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__ShareTests = [
        ("testCancelledDownloadLeavesNothingBehind", asyncTest(testCancelledDownloadLeavesNothingBehind)),
        ("testChecksums", testChecksums),
        ("testDownloadToFileInParallelChunks", asyncTest(testDownloadToFileInParallelChunks)),
        ("testDownloadToMemory", asyncTest(testDownloadToMemory)),
        ("testFailedDownloadLeavesNothingBehind", asyncTest(testFailedDownloadLeavesNothingBehind)),
        ("testFileThatChangesDuringTheCopyIsRejected", asyncTest(testFileThatChangesDuringTheCopyIsRejected)),
        ("testLocalClientBasics", asyncTest(testLocalClientBasics)),
        ("testPaths", testPaths),
        ("testWalkSkipsHiddenAndSystemFolders", asyncTest(testWalkSkipsHiddenAndSystemFolders))
    ]
}

fileprivate extension ZipTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__ZipTests = [
        ("testReadsGamesOutOfAZip", testReadsGamesOutOfAZip)
    ]
}
@available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
func __RetroKitTests__allTests() -> [XCTestCaseEntry] {
    return [
        testCase(CoreHostTests.__allTests__CoreHostTests),
        testCase(LibraryTests.__allTests__LibraryTests),
        testCase(SMBIntegrationTests.__allTests__SMBIntegrationTests),
        testCase(SaveVaultTests.__allTests__SaveVaultTests),
        testCase(ShareTests.__allTests__ShareTests),
        testCase(ZipTests.__allTests__ZipTests)
    ]
}