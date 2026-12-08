import Foundation
@testable import LinearAPI
import Testing

/// Keeps the callback site, the app bundle files, and the Swift constants in
/// agreement, so changing the domain or app ID in one place fails loudly.
struct CallbackSiteTests {
    @Test func redirectURIsMatchWhatIsRegisteredInLinear() throws {
        #expect(
            LinearRedirect.production.absoluteString
                == "https://\(LinearRedirect.callbackHost)/linear/callback"
        )
        #expect(LinearRedirect.development.absoluteString == "http://localhost:8787/oauth/callback")
        #expect(LinearRedirect.appFallback.absoluteString == "com.pmdroid.linui://oauth/callback")

        for config in [OAuthClientConfig.production, .development] {
            try config.validate()
            #expect(config.linearClientID == LinearOAuthApp.clientID)
            let request = OAuthAuthorizeRequest(config: config, state: "s", codeChallenge: "c")
            let url = try #require(request.url())
            let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let sent = items.first { $0.name == "redirect_uri" }?.value
            #expect(sent == config.linearRedirectURI)
        }
        #expect(OAuthClientConfig.production.linearRedirectURI == LinearRedirect.production.absoluteString)
        #expect(OAuthClientConfig.development.linearRedirectURI == LinearRedirect.development.absoluteString)
    }

    @Test func appSignsInWithTheRegisteredClientOverLoopback() throws {
        // The client ID of the LinUI app in Linear (public; no secret anywhere).
        #expect(LinearOAuthApp.clientID == "dee6ce5b011df551f3e6fec5a669654c")
        // Until the https host serves Site/, builds return through localhost.
        #expect(OAuthClientConfig.bundled == .development)
        try OAuthClientConfig.bundled.validate()
        #expect(!OAuthClientConfig.bundled.isPlaceholder)

        let request = OAuthAuthorizeRequest(config: .bundled, state: "s", codeChallenge: "c")
        let url = try #require(request.url())
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "client_id" }?.value == LinearOAuthApp.clientID)
        #expect(items.first { $0.name == "redirect_uri" }?.value == "http://localhost:8787/oauth/callback")
    }

    @Test func exampleConfigUsesTheSameLoopbackRedirect() throws {
        let url = repositoryRoot().appendingPathComponent("Config/oauth.example.json")
        let example = try OAuthClientConfig.load(from: Data(contentsOf: url))
        #expect(example.linearRedirectURI == LinearRedirect.development.absoluteString)
    }

    @Test func callbackPageIsServedAtTheRedirectPath() throws {
        let page = siteFile(LinearRedirect.callbackPath + ".html")
        let html = try String(contentsOf: page, encoding: .utf8)
        #expect(html.contains("src=\"\(LinearRedirect.callbackPath).js\""))
    }

    @Test func callbackPageForwardsToTheRegisteredAppScheme() throws {
        let script = try String(contentsOf: siteFile(LinearRedirect.callbackPath + ".js"), encoding: .utf8)
        #expect(script.contains("\"\(LinearRedirect.appFallback.absoluteString)\""))
        #expect(script.contains("[\"code\", \"state\", \"error\", \"error_description\"]"))

        let mac = try infoPlist("App/Info.plist")
        #expect(mac["CFBundleIdentifier"] as? String == AppIdentity.bundleID)
        for plist in try [mac, infoPlist("iOS/Info.plist")] {
            let urlTypes = try #require(plist["CFBundleURLTypes"] as? [[String: Any]])
            let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
            #expect(schemes.contains(LinearRedirect.appScheme))
        }
    }

    @Test func agentsRegistersItsOwnLoopbackForwardingScheme() throws {
        let agents = try infoPlist("App/LinUIAgents-Info.plist")
        #expect(agents["CFBundleIdentifier"] as? String == AppIdentity.agentsBundleID)
        #expect(agents["CFBundleExecutable"] as? String == "LinUIAgents")
        let urlTypes = try #require(agents["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes == [AppIdentity.agentsBundleID])
        #expect(LinearRedirect.agentsFallback.scheme == AppIdentity.agentsBundleID)
    }

    @Test func associationFileListsTheAppForWebCredentials() throws {
        let data = try Data(contentsOf: siteFile("/.well-known/apple-app-site-association"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let webcredentials = try #require(json["webcredentials"] as? [String: Any])
        #expect(webcredentials["apps"] as? [String] == [AppIdentity.applicationIdentifier])
        #expect(AppIdentity.applicationIdentifier == "W363QN58YY.com.pmdroid.linui")
        #expect(AppIdentity.teamID.count == 10)
        #expect(AppIdentity.teamID.allSatisfy { $0.isUppercase || $0.isNumber })
    }

    @Test func associationFileIsServedAsJSON() throws {
        let headers = try String(contentsOf: siteFile("/_headers"), encoding: .utf8)
        let rules = headerRules(headers)
        let aasa = try #require(rules["/.well-known/apple-app-site-association"])
        #expect(aasa["content-type"] == "application/json")
        let callback = try #require(rules[LinearRedirect.callbackPath])
        #expect(callback["cache-control"] == "no-store")
        #expect(callback["referrer-policy"] == "no-referrer")
    }

    @Test func entitlementsAssociateTheCallbackHost() throws {
        let url = repositoryRoot().appendingPathComponent("App/LinUI.entitlements")
        let plist = try plistDictionary(Data(contentsOf: url))
        let domains = plist["com.apple.developer.associated-domains"] as? [String]
        #expect(domains == ["webcredentials:\(LinearRedirect.callbackHost)"])
    }

    /// The access group the data protection keychain items live in, which
    /// `Scripts/codesign-app.sh` signs with when a profile allows it.
    @Test func entitlementsGrantTheAppsKeychainAccessGroup() throws {
        for (target, bundleID) in [
            ("LinUI", AppIdentity.bundleID),
            ("LinUIAgents", AppIdentity.agentsBundleID),
        ] {
            let plist = try infoPlist("App/\(target).entitlements")
            #expect(plist["keychain-access-groups"] as? [String] == [AppIdentity.applicationIdentifier])
            #expect(plist["com.apple.application-identifier"] as? String ==
                "\(AppIdentity.teamID).\(bundleID)")
            #expect(plist["com.apple.developer.team-identifier"] as? String == AppIdentity.teamID)
        }
        let script = try String(
            contentsOf: repositoryRoot().appendingPathComponent("Scripts/codesign-app.sh"),
            encoding: .utf8
        )
        #expect(script.contains("team_id=\"\(AppIdentity.teamID)\""))
        #expect(script.contains("access_group=\"${team_id}.\(AppIdentity.bundleID)\""))
    }
}

private func siteFile(_ path: String) -> URL {
    repositoryRoot().appendingPathComponent("Site").appendingPathComponent(path)
}

private func infoPlist(_ path: String) throws -> [String: Any] {
    try plistDictionary(Data(contentsOf: repositoryRoot().appendingPathComponent(path)))
}

private func plistDictionary(_ data: Data) throws -> [String: Any] {
    let object = try PropertyListSerialization.propertyList(from: data, format: nil)
    return try #require(object as? [String: Any])
}

/// Parses the Cloudflare Pages / Netlify `_headers` format: an unindented path
/// line followed by indented `Name: value` lines. Header names are lowercased.
private func headerRules(_ text: String) -> [String: [String: String]] {
    var rules: [String: [String: String]] = [:]
    var current: String?
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") {
            continue
        }
        if line.first?.isWhitespace == false {
            current = trimmed
            rules[trimmed, default: [:]] = [:]
        } else if let path = current, let colon = trimmed.firstIndex(of: ":") {
            let name = trimmed[..<colon].lowercased()
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            rules[path, default: [:]][name] = value
        }
    }
    return rules
}
