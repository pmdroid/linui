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
    }
#endif
