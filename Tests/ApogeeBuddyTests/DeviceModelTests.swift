import Testing
@testable import ApogeeBuddy

struct DeviceModelTests {
    @Test func matchesSupportedInterfaces() {
        #expect(DeviceModel.match(manufacturer: "Apogee Electronics", name: "Duet 3", modelUID: "") == .duet)
        #expect(DeviceModel.match(manufacturer: "Apogee Electronics", name: "JAM Plus", modelUID: "JAM Plus:0C60:0028") == .jamPlus)
    }

    @Test func jamPlusMatchesByProductIDWhenRenamed() {
        #expect(DeviceModel.match(manufacturer: "Apogee Electronics", name: "My Guitar", modelUID: "My Guitar:0C60:0028") == .jamPlus)
    }

    @Test func ignoresOtherDevices() {
        #expect(DeviceModel.match(manufacturer: "Apple Inc.", name: "Duet", modelUID: "") == nil)
        #expect(DeviceModel.match(manufacturer: "Apogee Electronics", name: "Quartet", modelUID: "Quartet:0C60:0001") == nil)
    }

    @Test func onlyDuetUsesGlue() {
        #expect(DeviceModel.duet.usesGlue)
        #expect(!DeviceModel.jamPlus.usesGlue)
    }
}
