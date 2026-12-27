import Foundation
import Testing
@testable import ApogeeBuddy

@MainActor
struct OutputLimitsTests {
    private func makeDefaults() -> UserDefaults {
        let name = "OutputLimitsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func aLevelIsHeldAtTheLimit() {
        #expect(OutputLimits.clamp(-10, limit: -20) == -20)
        #expect(OutputLimits.clamp(-30, limit: -20) == -30)
        #expect(OutputLimits.clamp(0, limit: nil) == 0)
    }

    @Test func aReadingJustAboveTheLimitIsNotCorrected() {
        #expect(!OutputLimits.exceeds(-20, limit: -20))
        #expect(!OutputLimits.exceeds(-19.75, limit: -20))
        #expect(OutputLimits.exceeds(-19, limit: -20))
        #expect(!OutputLimits.exceeds(0, limit: nil))
    }

    @Test func limitsAreKeptPerModelAndChannelAndSurviveARestart() {
        let defaults = makeDefaults()
        let limits = OutputLimits(defaults: defaults)
        limits.set(-20, model: .duet, channel: .main)
        limits.set(-31.6, model: .duet, channel: .headphone)

        let reloaded = OutputLimits(defaults: defaults)
        #expect(reloaded.limit(.duet, .main) == -20)
        #expect(reloaded.limit(.duet, .headphone) == -32)
        #expect(reloaded.limit(.jamPlus, .main) == nil)
    }

    @Test func clearingALimitRemovesIt() {
        let defaults = makeDefaults()
        let limits = OutputLimits(defaults: defaults)
        limits.set(-20, model: .jamPlus, channel: .main)
        limits.set(nil, model: .jamPlus, channel: .main)

        #expect(limits.limit(.jamPlus, .main) == nil)
        #expect(OutputLimits(defaults: defaults).limit(.jamPlus, .main) == nil)
    }
}
