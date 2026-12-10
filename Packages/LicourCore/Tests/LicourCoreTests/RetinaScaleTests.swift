import Foundation
import Testing
@testable import LicourCore

struct RetinaScaleTests {
    @Test func restoresPriorLogPixels() {
        #expect(retinaDPIRestore(previous: nil, applied: 192, current: 192) == .deleteValue)
        #expect(retinaDPIRestore(previous: 120, applied: 192, current: 192) == .write(120))
    }

    @Test func preservesManualChanges() {
        #expect(retinaDPIRestore(previous: 120, applied: 192, current: 144) == .unchanged)
        #expect(retinaDPIRestore(previous: 120, applied: 192, current: nil) == .unchanged)
    }
}
