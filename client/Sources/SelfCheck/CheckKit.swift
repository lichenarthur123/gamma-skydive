import Foundation

/// Minimal assertion recorder. `swift test` needs XCTest, which the
/// Command Line Tools alone do not ship, so the checks run as a plain binary.
final class Checks {
    static let shared = Checks()

    private(set) var passed = 0
    private(set) var failed = 0

    func expect(_ ok: Bool, _ message: @autoclosure () -> String,
                file: String = #fileID, line: Int = #line)
    {
        if ok {
            passed += 1
        } else {
            failed += 1
            print("FAIL \(file):\(line)  \(message())")
        }
    }

    func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ what: @autoclosure () -> String = "",
                                   file: String = #fileID, line: Int = #line)
    {
        let label = what()
        expect(actual == expected,
               "\(label.isEmpty ? "" : label + ": ")expected \(expected), got \(actual)",
               file: file, line: line)
    }

    func expectNil<T>(_ value: T?, _ what: @autoclosure () -> String = "",
                      file: String = #fileID, line: Int = #line)
    {
        let label = what()
        expect(value == nil, "\(label.isEmpty ? "" : label + ": ")expected nil, got \(String(describing: value))",
               file: file, line: line)
    }

    func expectThrows<T>(_ what: @autoclosure () -> String = "", file: String = #fileID, line: Int = #line,
                         _ body: () throws -> T) -> Error?
    {
        do {
            _ = try body()
            expect(false, "\(what()): expected an error", file: file, line: line)
            return nil
        } catch {
            expect(true, "", file: file, line: line)
            return error
        }
    }
}

let check = Checks.shared

func suite(_ name: String, _ body: () -> Void) {
    body()
}

func suite(_ name: String, _ body: () async -> Void) async {
    await body()
}

func summary() -> Int32 {
    print("\(check.passed) passed, \(check.failed) failed")
    return check.failed == 0 ? 0 : 1
}
