import Foundation
import Testing
@testable import LicourCore

struct ProcessRunnerTests {
    /// Regression: output larger than the pipe buffer used to deadlock `waitUntilExit()`
    /// (Licour hung forever extracting the MetalSharp zip because `zipinfo -1` listed too much).
    @Test func largeOutputOnBothStreamsDoesNotDeadlock() throws {
        let result = try ProcessRunner.run("/bin/sh", ["-c", "head -c 3000000 /dev/zero | tr '\\0' a; head -c 3000000 /dev/zero | tr '\\0' b >&2; exit 3"])
        #expect(result.status == 3)
        #expect(result.stdout.count == 3_000_000)
        #expect(result.stderr.count == 3_000_000)
    }
}
