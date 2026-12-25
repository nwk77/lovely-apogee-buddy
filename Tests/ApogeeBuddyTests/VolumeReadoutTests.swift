import Testing
@testable import ApogeeBuddy

struct VolumeReadoutTests {
    @Test func theChangedChannelIsReported() {
        #expect(VolumeReadout.changedChannel(sp: -20, lastSP: -21, hp: -30, lastHP: -30) == .speaker)
        #expect(VolumeReadout.changedChannel(sp: -20, lastSP: -20, hp: -29, lastHP: -30) == .headphone)
    }

    @Test func headphoneWinsWhenBothChanged() {
        #expect(VolumeReadout.changedChannel(sp: -20, lastSP: -21, hp: -29, lastHP: -30) == .headphone)
    }

    @Test func nothingIsReportedWithoutAChangeOrAPreviousValue() {
        #expect(VolumeReadout.changedChannel(sp: -20, lastSP: -20, hp: -30, lastHP: -30) == nil)
        #expect(VolumeReadout.changedChannel(sp: -20, lastSP: nil, hp: nil, lastHP: nil) == nil)
        #expect(VolumeReadout.changedChannel(sp: -20, lastSP: -20, hp: -30, lastHP: nil) == nil)
    }
}
