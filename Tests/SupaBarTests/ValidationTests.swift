import XCTest
@testable import SupaBarCore

final class ValidationTests: XCTestCase {
    func testValidNames() throws {
        try Validation.validateName("a")
        try Validation.validateName("firstapp")
        try Validation.validateName("a-b")
        try Validation.validateName("a" + String(repeating: "b", count: 30))
    }

    func testInvalidNames() {
        let rejected = [
            "",
            "A",
            "9abc",
            "-abc",
            "a b",
            "a;id",
            "$(id)",
            "abc ",
            "a\n",
            "a" + String(repeating: "b", count: 31),
            "--force",
        ]
        for name in rejected {
            XCTAssertThrowsError(try Validation.validateName(name)) { error in
                XCTAssertEqual(error as? AppError, .invalidName)
            }
        }
    }

    func testHostAndUserCannotLookLikeOptions() {
        XCTAssertThrowsError(try Validation.validateHost("-oProxyCommand=x")) { error in
            XCTAssertEqual(error as? AppError, .invalidHost)
        }
        XCTAssertThrowsError(try Validation.validateHost("user@host")) { error in
            XCTAssertEqual(error as? AppError, .invalidHost)
        }
        XCTAssertThrowsError(try Validation.validateHost("")) { error in
            XCTAssertEqual(error as? AppError, .invalidHost)
        }
        XCTAssertNoThrow(try Validation.validateHost("vps.example"))
        XCTAssertNoThrow(try Validation.validateHost("10.0.0.5"))

        XCTAssertThrowsError(try Validation.validateUser("-rf")) { error in
            XCTAssertEqual(error as? AppError, .invalidUser)
        }
        XCTAssertThrowsError(try Validation.validateUser("a b")) { error in
            XCTAssertEqual(error as? AppError, .invalidUser)
        }
        XCTAssertNoThrow(try Validation.validateUser("root"))
    }

    func testPortRange() {
        XCTAssertThrowsError(try Validation.validatePort(0))
        XCTAssertThrowsError(try Validation.validatePort(65536))
        XCTAssertNoThrow(try Validation.validatePort(22))
        XCTAssertNoThrow(try Validation.validatePort(65535))
    }

    func testServiceRejectsLeadingDash() {
        XCTAssertThrowsError(try Validation.validateService("-rf"))
        XCTAssertNoThrow(try Validation.validateService("db"))
    }

    func testNormalizeTrimsHostAndUser() throws {
        let settings = Validation.normalize(ConnectionSettings(host: " vps.example ", user: " root ", port: 22))
        XCTAssertEqual(settings.host, "vps.example")
        XCTAssertEqual(settings.user, "root")
        try Validation.validate(settings)
    }
}
