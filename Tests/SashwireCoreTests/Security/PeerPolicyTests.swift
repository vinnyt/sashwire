import Testing

@testable import SashwireCore

@Suite("Peer policy")
struct PeerPolicyTests {
    private let policy = PeerPolicy(ownerUID: 501)

    @Test("a signed CLI inside an SSH session is allowed")
    func allowsSignedCLIInSSH() {
        #expect(policy.evaluate(facts()) == .allow)
    }

    @Test("a CLI under an older sshd, with no session process, is allowed")
    func allowsOlderSSHD() {
        let ancestors = [
            ancestor("/bin/bash", 501), ancestor("/usr/sbin/sshd", 0), ancestor("/sbin/launchd", 0),
        ]
        #expect(policy.evaluate(facts(ancestors: ancestors)) == .allow)
    }

    // OpenSSH 9.8 and later: no /usr/sbin/sshd above the session process.
    @Test("a CLI under sshd-session alone is allowed")
    func allowsSSHDSessionAlone() {
        let ancestors = [
            ancestor("/bin/zsh", 501), ancestor("/usr/libexec/sshd-session", 501),
            ancestor("/usr/libexec/sshd-session", 0), ancestor("/sbin/launchd", 0),
        ]
        #expect(policy.evaluate(facts(ancestors: ancestors)) == .allow)
    }

    @Test("the SSH server paths and user are exact")
    func sshServerExact() {
        #expect(PeerPolicy.sshExecutablePaths == ["/usr/libexec/sshd-session", "/usr/sbin/sshd"])
        #expect(PeerPolicy.sshUID == 0)
    }

    @Test("a peer of another user is denied")
    func deniesOtherUser() {
        #expect(policy.evaluate(facts(uid: 502)) == .deny(.otherUser(uid: 502)))
    }

    @Test("the user is checked before the signature and the ancestry")
    func uidCheckedFirst() {
        let stranger = facts(uid: 502, signature: .unsigned, ancestors: [])
        #expect(policy.evaluate(stranger) == .deny(.otherUser(uid: 502)))
    }

    @Test("an unsigned peer is denied")
    func deniesUnsigned() {
        #expect(policy.evaluate(facts(signature: .unsigned)) == .deny(.unsigned))
    }

    @Test("the signature is checked before the ancestry")
    func signatureCheckedBeforeAncestry() {
        let unsigned = facts(signature: .unsigned, ancestors: [])
        #expect(policy.evaluate(unsigned) == .deny(.unsigned))
    }

    @Test(
        "a peer signed by another team, or ad hoc, is denied",
        arguments: [
            (
                PeerSignature.failsRequirement(
                    teamID: "ABCDE12345", identifier: "org.vinnyt.sashwire.cli"),
                "ABCDE12345"
            ),
            (.failsRequirement(teamID: nil, identifier: "sashwire"), nil),
        ] as [(PeerSignature, String?)]
    )
    func deniesWrongTeam(signature: PeerSignature, team: String?) {
        #expect(policy.evaluate(facts(signature: signature)) == .deny(.wrongTeam(team)))
    }

    @Test("a peer of Sashwire's team with another identifier is denied")
    func deniesWrongIdentifier() {
        let signature = PeerSignature.failsRequirement(
            teamID: "6M4Q9X8ZTT", identifier: "org.vinnyt.sashwire")
        let verdict = policy.evaluate(facts(signature: signature))
        #expect(verdict == .deny(.wrongIdentifier("org.vinnyt.sashwire")))
    }

    // An Apple Development build of the CLI looks like this: Security
    // reports the team and identifier it names, but it fails the
    // requirement's Developer ID clause.
    @Test("a peer with the right names that fails the requirement is denied")
    func deniesBrokenSignature() {
        let signature = PeerSignature.failsRequirement(
            teamID: "6M4Q9X8ZTT", identifier: "org.vinnyt.sashwire.cli")
        #expect(policy.evaluate(facts(signature: signature)) == .deny(.invalidSignature))
    }

    @Test("a CLI without the hardened runtime is denied")
    func deniesNotHardened() {
        #expect(policy.evaluate(facts(runtime: .notHardened)) == .deny(.notHardened))
    }

    @Test("the runtime is checked after the signature and before the ancestry")
    func runtimeCheckedBetween() {
        let unsigned = facts(signature: .unsigned, runtime: .notHardened)
        #expect(policy.evaluate(unsigned) == .deny(.unsigned))

        let outside = facts(runtime: .notHardened, ancestors: [])
        #expect(policy.evaluate(outside) == .deny(.notHardened))
    }

    @Test(
        "a peer outside an SSH session is denied",
        arguments: [
            // A local terminal: Ghostty runs login, which runs the shell.
            [
                ancestor("/bin/zsh", 501), ancestor("/usr/bin/login", 0),
                ancestor("/Applications/Ghostty.app/Contents/MacOS/ghostty", 501),
                ancestor("/sbin/launchd", 0),
            ],
            // tmux's server is a daemon, so it isn't under sshd even when
            // the client was started over SSH.
            [
                ancestor("/bin/zsh", 501), ancestor("/opt/homebrew/bin/tmux", 501),
                ancestor("/sbin/launchd", 0),
            ],
            [],
        ]
    )
    func deniesOutsideSSH(ancestors: [PeerAncestor]) {
        #expect(policy.evaluate(facts(ancestors: ancestors)) == .deny(.notInSSHSession))
    }

    // Each candidate is the only possible sshd in the chain. Names and
    // user-run copies never count: only root running the real path does.
    @Test(
        "an ancestor that only resembles sshd doesn't count",
        arguments: [
            ancestor("/tmp/sshd-session", 501),
            ancestor("/usr/libexec/sshd-session", 501),
            ancestor("/usr/sbin/sshd", 501),
            ancestor("/usr/local/sbin/sshd", 0),
            ancestor("/usr/libexec/sshd-session/", 0),
            ancestor(nil, 0),
        ]
    )
    func deniesFakeSSHAncestor(candidate: PeerAncestor) {
        let ancestors = [ancestor("/bin/zsh", 501), candidate, ancestor("/sbin/launchd", 0)]
        #expect(policy.evaluate(facts(ancestors: ancestors)) == .deny(.notInSSHSession))
    }

    // The Developer ID marker keeps out the team's other certificates, such
    // as the Apple Development one Xcode signs debuggable builds with. The
    // CLI's entitlement refusals keep out a Developer ID build that lets a
    // debugger or another library in despite the hardened runtime.
    @Test("the code requirements and identifiers are exact")
    func requirementsExact() {
        let anchor =
            "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13]"
            + #" and certificate leaf[subject.OU] = "6M4Q9X8ZTT""#
        let refusals =
            #" and !(entitlement["com.apple.security.get-task-allow"] exists)"#
            + #" and !(entitlement["com.apple.security.cs.disable-library-validation"] exists)"#
            + #" and !(entitlement["com.apple.security.cs.allow-dyld-environment-variables"] exists)"#
        #expect(
            CodeRequirements.cli
                == anchor + #" and identifier "org.vinnyt.sashwire.cli""# + refusals)
        #expect(CodeRequirements.app == anchor + #" and identifier "org.vinnyt.sashwire""#)
        #expect(CodeRequirements.teamID == "6M4Q9X8ZTT")
        #expect(CodeRequirements.appIdentifier == "org.vinnyt.sashwire")
        #expect(CodeRequirements.cliIdentifier == "org.vinnyt.sashwire.cli")
    }

    @Test(
        "every denial explains itself",
        arguments: [
            (
                PeerDenial.otherUser(uid: 502),
                "Sashwire.app only accepts connections from its own user."
            ),
            (.unsigned, signatureMessage),
            (.wrongTeam("ABCDE12345"), signatureMessage),
            (.wrongTeam(nil), signatureMessage),
            (.wrongIdentifier("org.vinnyt.sashwire"), signatureMessage),
            (.wrongIdentifier(nil), signatureMessage),
            (.invalidSignature, signatureMessage),
            (.notHardened, signatureMessage),
            (
                .notInSSHSession,
                "sashwire must run inside an SSH session to this Mac (not inside tmux or screen)."
            ),
            (.unverifiable, "Sashwire.app couldn't verify this connection. Try again."),
        ] as [(PeerDenial, String)]
    )
    func denialMessages(denial: PeerDenial, message: String) {
        #expect(denial.message == message)
    }

    // MARK: - Session process

    @Test("the session process is the user's SSH server process under the root one")
    func sessionProcessUnderRoot() {
        let ancestors = [
            ancestor("/bin/zsh", 501, pid: 900),
            ancestor("/usr/libexec/sshd-session", 501, pid: 800),
            ancestor("/usr/libexec/sshd-session", 0, pid: 700),
            ancestor("/sbin/launchd", 0, pid: 1),
        ]

        #expect(PeerPolicy.sessionProcess(of: 501, among: ancestors)?.pid == 800)
    }

    @Test("under an older sshd, the session process is the user's sshd")
    func sessionProcessOlderSSHD() {
        let ancestors = [
            ancestor("/bin/bash", 501, pid: 900), ancestor("/usr/sbin/sshd", 501, pid: 800),
            ancestor("/usr/sbin/sshd", 0, pid: 700), ancestor("/sbin/launchd", 0, pid: 1),
        ]

        #expect(PeerPolicy.sessionProcess(of: 501, among: ancestors)?.pid == 800)
    }

    // The user can run the system's sshd as themselves, on a port of
    // theirs, and log in to it from anywhere, loopback included.
    @Test("an SSH server the user started inside the session isn't the session's")
    func userStartedServerSkipped() {
        let ancestors = [
            ancestor("/bin/zsh", 501, pid: 960),
            ancestor("/usr/libexec/sshd-session", 501, pid: 950),
            ancestor("/usr/sbin/sshd", 501, pid: 940),
            ancestor("/bin/zsh", 501, pid: 900),
            ancestor("/usr/libexec/sshd-session", 501, pid: 800),
            ancestor("/usr/libexec/sshd-session", 0, pid: 700),
            ancestor("/sbin/launchd", 0, pid: 1),
        ]

        #expect(PeerPolicy.sessionProcess(of: 501, among: ancestors)?.pid == 800)
    }

    @Test("of two root SSH servers, the nearest one's session is taken")
    func nearestRootServer() {
        let ancestors = [
            ancestor("/bin/zsh", 501, pid: 920),
            ancestor("/usr/libexec/sshd-session", 501, pid: 820),
            ancestor("/usr/libexec/sshd-session", 0, pid: 720),
            ancestor("/usr/sbin/sshd", 0, pid: 620),
            ancestor("/bin/zsh", 501, pid: 900),
            ancestor("/usr/libexec/sshd-session", 501, pid: 800),
            ancestor("/usr/libexec/sshd-session", 0, pid: 700),
        ]

        #expect(PeerPolicy.sessionProcess(of: 501, among: ancestors)?.pid == 820)
    }

    @Test(
        "there is no session process unless the user's SSH server process is under the root one",
        arguments: [
            // The root SSH server is the CLI's parent.
            [ancestor("/usr/libexec/sshd-session", 0), ancestor("/sbin/launchd", 0)],
            // Under the root SSH server: not an SSH server.
            [
                ancestor("/bin/zsh", 501), ancestor("/usr/libexec/sshd-session", 0),
                ancestor("/sbin/launchd", 0),
            ],
            [ancestor("/bin/zsh", 501), ancestor(nil, 501), ancestor("/usr/sbin/sshd", 0)],
            // Under the root SSH server: another user's.
            [
                ancestor("/bin/zsh", 501), ancestor("/usr/libexec/sshd-session", 502),
                ancestor("/usr/libexec/sshd-session", 0),
            ],
            // Under the nearest root SSH server: a shell, not the user's.
            [
                ancestor("/bin/zsh", 501), ancestor("/usr/libexec/sshd-session", 0),
                ancestor("/usr/libexec/sshd-session", 0),
            ],
            // No SSH server.
            [
                ancestor("/bin/zsh", 501), ancestor("/usr/bin/login", 0),
                ancestor("/sbin/launchd", 0),
            ],
            [],
        ]
    )
    func noSessionProcess(ancestors: [PeerAncestor]) {
        #expect(PeerPolicy.sessionProcess(of: 501, among: ancestors) == nil)
    }
}

// MARK: - Fixtures

private let signatureMessage =
    "Sashwire.app only accepts the sashwire tool signed by its developer. "
    + "Run Sashwire.app/Contents/Helpers/sashwire."

// A shell under OpenSSH's per-session process, under the listener sshd.
private let ssh = [
    ancestor("/bin/zsh", 501),
    ancestor("/usr/libexec/sshd-session", 501),
    ancestor("/usr/libexec/sshd-session", 0),
    ancestor("/usr/sbin/sshd", 0),
    ancestor("/sbin/launchd", 0),
]

private func ancestor(_ path: String?, _ uid: UInt32, pid: Int32 = 0) -> PeerAncestor {
    PeerAncestor(pid: pid, path: path, uid: uid)
}

private func facts(
    uid: UInt32 = 501,
    signature: PeerSignature = .satisfiesRequirement,
    runtime: PeerRuntime = .hardened,
    ancestors: [PeerAncestor] = ssh
) -> PeerFacts {
    PeerFacts(uid: uid, signature: signature, runtime: runtime, ancestors: ancestors)
}
