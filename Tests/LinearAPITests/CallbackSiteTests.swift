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

    @Test func callbackPageIsServedAtTheRedirectPath() throws {
        let page = siteFile(LinearRedirect.callbackPath + ".html")
        let html = try String(contentsOf: page, encoding: .utf8)
        #expect(html.contains("src=\"\(LinearRedirect.callbackPath).js\""))
    }

    @Test func callbackPageForwardsToTheRegisteredAppScheme() throws {
        let script = try String(contentsOf: siteFile(LinearRedirect.callbackPath + ".js"), encoding: .utf8)
        #expect(script.contains("\"\(LinearRedirect.appFallback.absoluteString)\""))
        #expect(script.contains("[\"code\", \"state\", \"error\", \"error_description\"]"))

        let plist = try infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == AppIdentity.bundleID)
        let urlTypes = try #require(plist["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes == [LinearRedirect.appScheme])
    }

    @Test func associationFileListsTheAppForWebCredentials() throws {
        let data = try Data(contentsOf: siteFile("/.well-known/apple-app-site-association"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let webcredentials = try #require(json["webcredentials"] as? [String: Any])
        #expect(webcredentials["apps"] as? [String] == [AppIdentity.applicationIdentifier])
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
}

private func siteFile(_ path: String) -> URL {
    repositoryRoot().appendingPathComponent("Site").appendingPathComponent(path)
}

private func infoPlist() throws -> [String: Any] {
    try plistDictionary(Data(contentsOf: repositoryRoot().appendingPathComponent("App/Info.plist")))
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
