import Foundation
import XCTest
@testable import RetroKit

func tempDir(_ name: String = "t") -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("retrokit-\(name)-\(UUID().uuidString.prefix(8))")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func bytes(_ text: String) -> Data { Data(text.utf8) }

func randomData(_ count: Int, seed: UInt64 = 1) -> Data {
    var state = seed &* 6364136223846793005 &+ 1442695040888963407
    var out = [UInt8](repeating: 0, count: count)
    for i in 0..<count {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        out[i] = UInt8(truncatingIfNeeded: state >> 33)
    }
    return Data(out)
}

extension XCTestCase {
    func read(_ url: URL, _ path: String) -> Data? { try? Data(contentsOf: url.appendingPathComponent(path)) }

    func names(_ url: URL, _ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent(path).path)) ?? []).sorted()
    }

    func setModified(_ url: URL, _ path: String, _ date: Date) {
        try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.appendingPathComponent(path).path)
    }
}
