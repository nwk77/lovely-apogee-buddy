import Testing
@testable import ApogeeBuddy

struct GlueRecoveryTests {
    private let header = "User jason may run the following commands on MadBook:\n"

    @Test func detectsTheInstalledRule() {
        let listing = header + """
            (ALL) ALL
            (root) NOPASSWD: /bin/launchctl kickstart -k system/com.apogeedigital.apogeeglue
        """
        #expect(GlueRecovery.hasPasswordlessRule(in: listing))
    }

    // An admin's `(ALL) ALL` needs a password, so it must not count as the rule being installed.
    @Test func adminAccessAloneIsNotTheRule() {
        #expect(!GlueRecovery.hasPasswordlessRule(in: header + "    (ALL) ALL\n"))
        #expect(!GlueRecovery.hasPasswordlessRule(in: ""))
    }

    @Test func otherPasswordlessCommandsDoNotCount() {
        let listing = header + "    (root) NOPASSWD: /bin/launchctl kickstart -k system/com.example.other\n"
        #expect(!GlueRecovery.hasPasswordlessRule(in: listing))
        #expect(GlueRecovery.hasPasswordlessRule(in: header + "    (ALL) NOPASSWD: ALL\n"))
    }
}
