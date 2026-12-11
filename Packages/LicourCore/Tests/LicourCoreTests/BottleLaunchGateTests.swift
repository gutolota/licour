import Foundation
import Testing
@testable import LicourCore

@Test @MainActor func pendingPlayDropsDuplicatesWithoutBlockingOtherBottles() async {
    let gate = BottleLaunchGate()
    let bottle = UUID(), other = UUID()
    let (hold, release) = AsyncStream<Void>.makeStream()
    var launches = 0
    let first = gate.start(bottle) {
        launches += 1
        for await _ in hold {}
    }
    #expect(gate.start(bottle) { launches += 1 } == nil)
    await gate.start(other) {}?.value
    #expect(gate.contains(bottle))
    #expect(!gate.contains(other))
    #expect(gate.start(bottle) { launches += 1 } == nil)
    release.finish()
    await first?.value
    #expect(!gate.contains(bottle))
    #expect(launches == 1)
    await gate.start(bottle) { launches += 1 }?.value
    #expect(launches == 2)
}
