import XCTest
@testable import SupaBarCore

final class SupaParserTests: XCTestCase {
    func testParseListSample() throws {
        let output = """
        NOM                 ÉTAT            API    DB     RAM
        firstapp            actif (10/10)   8101   5501   1187 Mo
        test1               arrêté          8100   5500   0 Mo
        """
        let instances = try SupaParser.parseList(output)
        XCTAssertEqual(
            instances,
            [
                Instance(name: "firstapp", state: .running(ready: 10, total: 10), apiPort: 8101, dbPort: 5501, ramMo: 1187),
                Instance(name: "test1", state: .stopped, apiPort: 8100, dbPort: 5500, ramMo: 0),
            ]
        )
        XCTAssertFalse(instances[0].state.isPartial)
        XCTAssertFalse(instances[1].state.isPartial)
    }

    func testPartialInstanceStaysListed() throws {
        let output = """
        NOM    ÉTAT          API   DB    RAM
        demo   actif (7/10)  8102  5502  900 Mo
        """
        let instances = try SupaParser.parseList(output)
        XCTAssertEqual(instances.count, 1)
        XCTAssertEqual(instances[0].state, .running(ready: 7, total: 10))
        XCTAssertTrue(instances[0].state.isPartial)
        XCTAssertEqual(instances[0].state.label, "running (7/10)")
    }

    func testEmptyList() throws {
        let output = """
        NOM    ÉTAT    API    DB    RAM
        """
        XCTAssertEqual(try SupaParser.parseList(output), [])
    }

    func testUnexpectedList() {
        XCTAssertThrowsError(try SupaParser.parseList("")) { error in
            XCTAssertEqual(error as? AppError, .unexpectedFormat)
        }
        XCTAssertThrowsError(try SupaParser.parseList("pas un tableau")) { error in
            XCTAssertEqual(error as? AppError, .unexpectedFormat)
        }
        XCTAssertThrowsError(try SupaParser.parseList("NOM ÉTAT API DB RAM\nBad actif (1/1) 1 2 3 Mo")) { error in
            XCTAssertEqual(error as? AppError, .unexpectedFormat)
        }
    }

    func testParseFree() throws {
        let output = """
                       total        used        free      shared  buff/cache   available
        Mem:            8192        3000         200         100        4000        4500
        Swap:           2048         100        1948
        """
        let memory = try SupaParser.parseFree(output)
        XCTAssertEqual(memory, ServerMemory(ramAvailableMo: 4500, swapFreeMo: 1948))
    }

    func testParseFreeWithoutSwap() {
        let output = """
                       total        used        free      shared  buff/cache   available
        Mem:            8192        3000         200         100        4000        4500
        """
        XCTAssertThrowsError(try SupaParser.parseFree(output)) { error in
            XCTAssertEqual(error as? AppError, .unexpectedFormat)
        }
    }

    func testParseInfoIgnoresTunnelExample() throws {
        // Valeurs factices, jamais de vrais secrets.
        let output = """
        Instance          firstapp
        URL API + Studio  http://localhost:8101
        Studio login      supabase / EXEMPLE_STUDIO
        ANON_KEY          EXEMPLE_ANON
        SERVICE_ROLE_KEY  EXEMPLE_SERVICE
        Postgres          postgresql://postgres:EXEMPLE_PG@localhost:5501/postgres
        Dossier           /opt/supabase/instances/firstapp
        Exemple de tunnel, à ignorer
        ssh -L 8101:127.0.0.1:8101 root@vps
        """
        let info = try SupaParser.parseInfo(output, expectedName: "firstapp")
        XCTAssertEqual(info.name, "firstapp")
        XCTAssertEqual(info.apiURL, "http://localhost:8101")
        XCTAssertEqual(info.studioUser, "supabase")
        XCTAssertEqual(info.studioPassword, "EXEMPLE_STUDIO")
        XCTAssertEqual(info.anonKey, "EXEMPLE_ANON")
        XCTAssertEqual(info.serviceRoleKey, "EXEMPLE_SERVICE")
        XCTAssertEqual(info.postgresURL, "postgresql://postgres:EXEMPLE_PG@localhost:5501/postgres")
        XCTAssertEqual(info.directory, "/opt/supabase/instances/firstapp")
        XCTAssertFalse(String(describing: info).contains("EXEMPLE"))
    }

    func testEnglishListAndInfo() throws {
        let output = """
        NAME                STATE           API    DB     RAM
        firstapp            running (10/10) 8101   5501   1187 MB
        test1               stopped         8100   5500   0 MB
        """
        let instances = try SupaParser.parseList(output)
        XCTAssertEqual(instances[0].state, .running(ready: 10, total: 10))
        XCTAssertEqual(instances[0].state.label, "running (10/10)")
        XCTAssertEqual(instances[1].state, .stopped)
        XCTAssertEqual(instances[1].state.label, "stopped")

        let infoText = """
        Instance            firstapp
        API and Studio URL  http://localhost:8101
        Studio login        supabase / EXEMPLE_STUDIO
        ANON_KEY            EXEMPLE_ANON
        SERVICE_ROLE_KEY    EXEMPLE_SERVICE
        Postgres            postgresql://postgres:EXEMPLE_PG@localhost:5501/postgres
        Directory           /opt/supabase/instances/firstapp

        Tunnel from your computer:
          ssh -N -L 8101:localhost:8101 -L 5501:localhost:5501 root@YOUR_SERVER
        """
        let info = try SupaParser.parseInfo(infoText, expectedName: "firstapp")
        XCTAssertEqual(info.apiURL, "http://localhost:8101")
        XCTAssertEqual(info.directory, "/opt/supabase/instances/firstapp")
        XCTAssertEqual(info.studioPassword, "EXEMPLE_STUDIO")
        XCTAssertFalse(String(describing: info).contains("EXEMPLE"))
    }

    func testParseInfoMissingField() {
        let output = """
        Instance          firstapp
        URL API + Studio  http://localhost:8101
        """
        XCTAssertThrowsError(try SupaParser.parseInfo(output, expectedName: "firstapp")) { error in
            XCTAssertEqual(error as? AppError, .unexpectedFormat)
            XCTAssertEqual(userFacingMessage(error), "Unexpected output format.")
            XCTAssertFalse(userFacingMessage(error).contains("8101"))
        }
    }
}
