import ServiceManagement
import XCTest

@testable import SenseControl

@MainActor
final class LoginItemTests: XCTestCase {
    private final class Service: LoginItemService {
        var status: SMAppService.Status = .notRegistered
        var afterRegistration: SMAppService.Status = .enabled
        var error: Error?
        var requests = [Bool]()

        func register() throws {
            requests.append(true)
            if let error { throw error }
            status = afterRegistration
        }

        func unregister() throws {
            requests.append(false)
            if let error { throw error }
            status = .notRegistered
        }
    }

    func testReflectsSystemChangesWithoutModifyingRegistration() {
        let service = Service()
        let item = LoginItem(service: service, openSettings: { XCTFail("Unexpected prompt") })
        for status in [SMAppService.Status.enabled, .requiresApproval, .notFound, .notRegistered] {
            service.status = status
            item.refresh()
            XCTAssertEqual(item.status, status)
            XCTAssertEqual(item.enabled, status == .enabled)
        }
        XCTAssertTrue(service.requests.isEmpty)
    }

    func testOnlyActualChangesRegisterAndUnregister() {
        let service = Service()
        let item = LoginItem(service: service, openSettings: { XCTFail("Unexpected prompt") })
        item.setEnabled(true)
        XCTAssertTrue(item.enabled)
        item.setEnabled(true)
        item.setEnabled(false)
        XCTAssertFalse(item.enabled)
        item.setEnabled(false)
        XCTAssertEqual(service.requests, [true, false])
        XCTAssertNil(item.failure)
    }

    func testPendingApprovalAndRevokedConsentNeedSystemSettings() {
        let service = Service()
        service.afterRegistration = .requiresApproval
        var prompts = 0
        let item = LoginItem(service: service, openSettings: { prompts += 1 })
        item.setEnabled(true)
        XCTAssertFalse(item.enabled)
        XCTAssertEqual(item.status, .requiresApproval)
        XCTAssertNil(item.failure)
        XCTAssertEqual(prompts, 0)
        item.setEnabled(true)
        XCTAssertEqual(prompts, 1)
        service.status = .enabled
        item.refresh()
        XCTAssertTrue(item.enabled)
        service.status = .requiresApproval
        item.refresh()
        XCTAssertFalse(item.enabled)
        XCTAssertEqual(service.requests, [true])
    }

    func testFailedRegistrationOrRemovalKeepsSystemStateAndAllowsRetry() {
        let service = Service()
        let item = LoginItem(service: service, openSettings: { XCTFail("Unexpected prompt") })
        for requested in [true, false] {
            service.error = NSError(domain: "test", code: 7)
            item.setEnabled(requested)
            XCTAssertEqual(item.enabled, !requested)
            XCTAssertNotNil(item.failure)
            service.error = nil
            item.setEnabled(requested)
            XCTAssertEqual(item.enabled, requested)
            XCTAssertNil(item.failure)
        }
    }

    func testNoSuccessClaimWhenRegistrationDoesNotTakeEffect() {
        let service = Service()
        service.afterRegistration = .notRegistered
        let item = LoginItem(service: service, openSettings: { XCTFail("Unexpected prompt") })
        item.setEnabled(true)
        XCTAssertFalse(item.enabled)
        XCTAssertNotNil(item.failure)
        service.status = .enabled
        item.refresh()
        XCTAssertNil(item.failure)
        XCTAssertTrue(item.enabled)
    }
}
