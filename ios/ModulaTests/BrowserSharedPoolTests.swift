import XCTest
import WebKit
@testable import Modula

/// Browser speed (shared process pool): the page configuration and the warm-up
/// view must run in the same WKProcessPool, so the warm view's process IS the
/// page's process. `ModulaWebPage` builds its configuration through
/// `ModulaBrowserWarmup.makeConfiguration()`, so asserting on the factory
/// covers the page side.
@MainActor
final class BrowserSharedPoolTests: XCTestCase {
    func testPageConfigurationsShareOneProcessPool() {
        let first = ModulaBrowserWarmup.makeConfiguration()
        let second = ModulaBrowserWarmup.makeConfiguration()
        XCTAssertTrue(first.processPool === ModulaBrowserWarmup.sharedProcessPool)
        XCTAssertTrue(second.processPool === ModulaBrowserWarmup.sharedProcessPool)
        XCTAssertTrue(first.processPool === second.processPool)
    }

    func testSharedPoolConfigurationKeepsPrivateStore() {
        // PR scope: the data store is unchanged — private, non-persistent.
        // (The persistent-cache switch is a separate PR.)
        let configuration = ModulaBrowserWarmup.makeConfiguration()
        XCTAssertTrue(configuration.websiteDataStore === ModulaBrowserWarmup.sharedStore)
        XCTAssertFalse(configuration.websiteDataStore.isPersistent)
    }

    func testWarmUpViewSharesThePagePool() {
        ModulaBrowserWarmup.warm()
        XCTAssertNotNil(ModulaBrowserWarmup.warmedViewProcessPool)
        XCTAssertTrue(ModulaBrowserWarmup.warmedViewProcessPool === ModulaBrowserWarmup.sharedProcessPool)
    }
}
