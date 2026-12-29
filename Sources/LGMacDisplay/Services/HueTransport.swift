import Foundation
import Network
import Security

protocol HueTransportProtocol: Sendable {
    func request(host: String, bridge: String?, path: String, method: String, key: String?, body: Data?) async throws -> Data
}

/// A discovery request carries no credentials. Pairing and authenticated calls
/// additionally require a certificate issued for the expected bridge ID.
final class HueTransport: HueTransportProtocol {
    func request(host: String, bridge: String?, path: String, method: String, key: String?, body: Data?) async throws -> Data {
        guard DeskTarget.local(host), bridge != nil || (path == "/api/config" && method == "GET" && key == nil),
              let url = URL(string: "https://\(host)\(path)") else { throw LightError.bridge }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 6
        configuration.timeoutIntervalForRequest = 4
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        let session = URLSession(configuration: configuration, delegate: HueTrust(bridge: bridge), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue(key, forHTTPHeaderField: "hue-application-key") }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LightError.bridge }
            if [401, 403].contains(http.statusCode) { throw LightError.link }
            guard http.statusCode == 200, data.count < 4_000_000 else { throw LightError.rejected }
            return data
        } catch let error as LightError { throw error }
        catch let error as URLError where error.code == .timedOut || error.code == .cannotConnectToHost {
            throw LightError.unavailable
        } catch { throw LightError.bridge }
    }
}

final class HueTrust: NSObject, URLSessionTaskDelegate {
    let bridge: String?
    init(bridge: String?) { self.bridge = bridge }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        var name: CFString?
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, nil)) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, Self.roots as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil),
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              SecCertificateCopyCommonName(leaf, &name) == errSecSuccess, let cn = name as String?,
              HueClient.validID(cn), bridge == nil || cn.lowercased() == bridge else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    // Public Philips Hue / Signify trust anchors, not application credentials.
    // https://developers.meethue.com/develop/application-design-guidance/using-https/
    // Certificate distribution: https://github.com/openhue/openhue-go/blob/main/certs.go
    static var roots: [SecCertificate] {
        [
            """
            MIICMjCCAdigAwIBAgIUO7FSLbaxikuXAljzVaurLXWmFw4wCgYIKoZIzj0EAwIw
            OTELMAkGA1UEBhMCTkwxFDASBgNVBAoMC1BoaWxpcHMgSHVlMRQwEgYDVQQDDAty
            b290LWJyaWRnZTAiGA8yMDE3MDEwMTAwMDAwMFoYDzIwMzgwMTE5MDMxNDA3WjA5
            MQswCQYDVQQGEwJOTDEUMBIGA1UECgwLUGhpbGlwcyBIdWUxFDASBgNVBAMMC3Jv
            b3QtYnJpZGdlMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEjNw2tx2AplOf9x86
            aTdvEcL1FU65QDxziKvBpW9XXSIcibAeQiKxegpq8Exbr9v6LBnYbna2VcaK0G22
            jOKkTqOBuTCBtjAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwIBhjAdBgNV
            HQ4EFgQUZ2ONTFrDT6o8ItRnKfqWKnHFGmQwdAYDVR0jBG0wa4AUZ2ONTFrDT6o8
            ItRnKfqWKnHFGmShPaQ7MDkxCzAJBgNVBAYTAk5MMRQwEgYDVQQKDAtQaGlsaXBz
            IEh1ZTEUMBIGA1UEAwwLcm9vdC1icmlkZ2WCFDuxUi22sYpLlwJY81Wrqy11phcO
            MAoGCCqGSM49BAMCA0gAMEUCIEBYYEOsa07TH7E5MJnGw557lVkORgit2Rm1h3B2
            sFgDAiEA1Fj/C3AN5psFMjo0//mrQebo0eKd3aWRx+pQY08mk48=
            """,
            """
            MIIBzDCCAXOgAwIBAgICEAAwCgYIKoZIzj0EAwIwPDELMAkGA1UEBhMCTkwxFDAS
            BgNVBAoMC1NpZ25pZnkgSHVlMRcwFQYDVQQDDA5IdWUgUm9vdCBDQSAwMTAgFw0y
            NTAyMjUwMDAwMDBaGA8yMDUwMTIzMTIzNTk1OVowPDELMAkGA1UEBhMCTkwxFDAS
            BgNVBAoMC1NpZ25pZnkgSHVlMRcwFQYDVQQDDA5IdWUgUm9vdCBDQSAwMTBZMBMG
            ByqGSM49AgEGCCqGSM49AwEHA0IABFfOO0jfSAUXGQ9kjEDzyBrcMQ3ItyA5krE+
            cyvb1Y3xFti7KlAad8UOnAx0FBLn7HZrlmIwm1QnX0fK3LPM13mjYzBhMB0GA1Ud
            DgQWBBTF1pSpsCASX/z0VHLigxU2CAaqoTAfBgNVHSMEGDAWgBTF1pSpsCASX/z0
            VHLigxU2CAaqoTAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAKBggq
            hkjOPQQDAgNHADBEAiAk7duT+IHbOGO4UUuGLAEpyYejGZK9Z7V9oSfnvuQ5BQIg
            IYSgwwxHXm73/JgcU9lAM6c8Bmu3UE3kBIUwBs1qXFw=
            """,
        ].compactMap {
            guard let bytes = Data(base64Encoded: $0, options: .ignoreUnknownCharacters) else { return nil }
            return SecCertificateCreateWithData(nil, bytes as CFData)
        }
    }
}

@MainActor
final class HueBrowser {
    private var connections: [NWEndpoint: NWConnection] = [:]
    private var hosts = Set<String>()

    func discover() async throws -> [String] {
        let browser = NWBrowser(for: .bonjour(type: "_hue._tcp", domain: "local."), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                for result in results { self?.resolve(result.endpoint) }
            }
        }
        browser.start(queue: .main)
        defer {
            browser.cancel()
            for connection in connections.values { connection.cancel() }
        }
        try await Task.sleep(for: .seconds(3))
        return hosts.sorted()
    }

    private func resolve(_ endpoint: NWEndpoint) {
        guard connections[endpoint] == nil else { return }
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        connections[endpoint] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard case .ready = state, case let .hostPort(.ipv4(address), _) = connection?.currentPath?.remoteEndpoint else { return }
            let host = address.debugDescription.split(separator: "%").first.map(String.init) ?? ""
            if DeskTarget.local(host) { Task { @MainActor in self?.hosts.insert(host) } }
        }
        connection.start(queue: .main)
    }
}
