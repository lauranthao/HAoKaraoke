import XCTest

final class HAoKaraokeTests: XCTestCase {
    func testAppVersionIsSet() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        XCTAssertNotNil(version)
        XCTAssertFalse(version?.isEmpty ?? true)
    }
}
