import Foundation
import Testing
@testable import ApogeeBuddy

// Byte sequences below were captured from Apogee Control 2 talking to ApogeeGlue.
struct GlueProtocolTests {
    let uid = "duet3391781D2677EFFD1"

    @Test func propertyIndexMatchesJuceStringHash() {
        #expect(GlueProtocol.propertyIndex("/dev/\(uid)/hwout/hwout1/gain") == 0x83C3_AC36)
        #expect(GlueProtocol.propertyIndex("/dev/\(uid)/hwout/hwout1/mute") == 0x83C6_B2D0)
        #expect(GlueProtocol.propertyIndex("/dev/\(uid)/hwout/hwout0/gain") == 0x820E_D397)
    }

    @Test func encodesSetPropertyMessagesLikeControl2() {
        let gain = GlueProtocol.setPropertyFrame(path: "/dev/\(uid)/hwout/hwout1/gain", double: -45.778999999999996)
        #expect(gain.dropFirst(8) == hex("030d1c0436acc383c0caa145b6e346c010"))
        #expect(gain.prefix(8) == hex("2c9eb4f211000000"))

        let mute = GlueProtocol.setPropertyFrame(path: "/dev/\(uid)/hwout/hwout1/mute", bool: true)
        #expect(mute.dropFirst(8) == hex("03062d03d0b2c68301dc"))
        #expect(GlueProtocol.helloFrame.dropFirst(8) == hex("2100bb00"))
    }

    @Test func readerDecodesSplitFramesAndPropertyUpdates() throws {
        var reader = GlueProtocol.FrameReader()
        let frame = hex("2c9eb4f211000000030d1c0436acc383c0caa145b6e346c010")
        let partial = reader.append(frame.prefix(10))
        #expect(partial?.isEmpty == true)
        let rest = reader.append(frame.dropFirst(10))
        let messages = try #require(rest)
        #expect(messages.count == 1)
        let update = try #require(GlueProtocol.propertyUpdate(messages[0].body))
        #expect(update.index == 0x83C3_AC36)
        #expect(update.value.double == -45.778999999999996)
    }

    @Test func readerRejectsCorruptData() {
        var badCRC = GlueProtocol.FrameReader()
        let crcResult = badCRC.append(hex("2c9eb4f20a00000003062d03d0b2c68301dd"))
        #expect(crcResult == nil)
        var badMagic = GlueProtocol.FrameReader()
        let magicResult = badMagic.append(hex("00000000040000002100bb00"))
        #expect(magicResult == nil)
    }

    @Test func parsesZlibValueTree() throws {
        let blob = hex("789c2bcacf2f616060644c492d0353a5a925c621aec1210c8c4c7989b9a90c8c1cac2e4031056386dcfc94d41c06465646560690ca8cf2fc52904e2630c380819119a29e85353880213d31338f81919325a0777a9e50b3f381dcd212a01423330358b12192620f846255b6c6a9ceafdd608a99180029ea254d")
        let root = try #require(GlueProtocol.tree(fromZlib: blob))
        let device = try #require(root.child("dev")?.children.first)
        #expect(device.type == "duet3TEST")
        #expect(device.properties["name"]?.string == "Duet 3")
        let hp = try #require(device.child("hwout")?.child("hwout1"))
        #expect(hp.properties["gain"]?.double == -45.838)
        #expect(hp.properties["mute"]?.bool == true)
        #expect(device.child("hwout")?.child("hwout0")?.properties["mute"]?.bool == false)
    }

    private func hex(_ string: String) -> Data {
        var data = Data()
        var index = string.startIndex
        while index < string.endIndex {
            let next = string.index(index, offsetBy: 2)
            data.append(UInt8(string[index..<next], radix: 16)!)
            index = next
        }
        return data
    }
}

struct GlueMeterTests {
    private func body(uid: String, triples: [[Float]]) -> Data {
        var data = Data(uid.utf8) + [0]
        for value in triples.flatMap({ $0 }) {
            data.append(contentsOf: withUnsafeBytes(of: value.bitPattern.littleEndian, Array.init))
        }
        return data
    }

    @Test func extractsInputAndOutputLevels() {
        var triples = [[Float]](repeating: [0, -.infinity, -.infinity], count: 14)
        triples[4] = [0, -34.2, -34.2]
        triples[5] = [0, -84.3, -84.3]
        triples[8] = [0, -12, -12]
        triples[9] = [0, -9, -9]
        triples[10] = [0, -20, -20]
        let frame = GlueProtocol.meterLevels(body(uid: "duetX", triples: triples), deviceUID: "duetX")
        #expect(frame?.inputs == [-34.2, -84.3])
        #expect(frame?.outputs == [
            GlueProtocol.StereoLevel(left: -12, right: -9),
            GlueProtocol.StereoLevel(left: -20, right: -.infinity),
        ])
    }

    @Test func ignoresOtherDevicesAndShortMessages() {
        let triples = [[Float]](repeating: [0, -20, -20], count: 14)
        #expect(GlueProtocol.meterLevels(body(uid: "other", triples: triples), deviceUID: "duetX") == nil)
        #expect(GlueProtocol.meterLevels(body(uid: "duetX", triples: Array(triples.prefix(3))), deviceUID: "duetX") == nil)
        let inputsOnly = GlueProtocol.meterLevels(body(uid: "duetX", triples: Array(triples.prefix(6))), deviceUID: "duetX")
        #expect(inputsOnly?.inputs.count == 2)
        #expect(inputsOnly?.outputs.isEmpty == true)
    }
}

struct InputKindTests {
    @Test func mapsAnalogRefLevelValues() {
        #expect(GlueProtocol.InputKind(analogRefLevel: 1) == .mic)
        #expect(GlueProtocol.InputKind(analogRefLevel: 2) == .line)
        #expect(GlueProtocol.InputKind(analogRefLevel: 3) == .line)
        #expect(GlueProtocol.InputKind(analogRefLevel: 4) == .instrument)
        #expect(GlueProtocol.InputKind(analogRefLevel: 9) == .unknown)
    }
}
