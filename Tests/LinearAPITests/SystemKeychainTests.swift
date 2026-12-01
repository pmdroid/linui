#if os(macOS)
    import Foundation
    @testable import LinearAPI
    import Testing

    /// Writes real items to the login keychain under a throwaway service.
    /// Off by default: CI runners and locked keychains can prompt or refuse.
    /// Run with `LINUI_KEYCHAIN_TESTS=1 swift test --filter SystemKeychainTests`.
    @Suite(.enabled(if: ProcessInfo.processInfo.environment["LINUI_KEYCHAIN_TESTS"] == "1"))
    struct SystemKeychainTests {
        private let service = "com.pmdroid.linui.tests.\(UUID().uuidString)"

        @Test func loginKeychainRoundTrip() throws {
            let keychain = SystemKeychain()
            let item = KeychainItem(
                service: service,
                account: "linear",
                label: "LinUI test item",
                backend: keychain
            )
            defer { try? item.delete() }

            try item.write(Data("first".utf8))
            try item.write(Data("second".utf8))

            #expect(try item.read() == Data("second".utf8))
            let record = try keychain.read(service: service, account: "linear", in: .login)
            #expect(record?.isCurrentLayout == true)
            #expect(try keychain.accounts(service: service, in: .login) == ["linear"])

            try item.delete()
            #expect(try item.read() == nil)
        }

        /// A test runner has no keychain access group, so this exercises the
        /// login keychain fallback an ad-hoc build uses.
        @Test func combinedItemRoundTripWithoutTheAccessGroup() throws {
            let first = KeychainCredentials(backend: SystemKeychain(), service: service, legacyServices: [])
            defer { try? first.item.delete() }

            try first.write(Data("tokens".utf8), service: "linear", account: "org-1")
            try first.write(Data("credential".utf8), service: "github", account: "github")

            let relaunched = KeychainCredentials(
                backend: SystemKeychain(),
                service: service,
                legacyServices: []
            )
            #expect(try relaunched.accounts(service: "linear") == ["org-1"])
            #expect(try relaunched.read(service: "github", account: "github") == Data("credential".utf8))
            #expect(try relaunched.item.readLocated()?.location == .login)
        }
    }
#endif
