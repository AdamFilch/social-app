import Foundation

final class SignedRequestsOnly: URLProtocol {
    static func network(_ configuration: URLSessionConfiguration = .default) -> URLSession {
        URLCache.shared.removeAllCachedResponses()
        configuration.urlCache = nil
        configuration.protocolClasses = [SignedRequestsOnly.self] + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }

    override static func canInit(with request: URLRequest) -> Bool {
        guard let key = request.value(forHTTPHeaderField: "apikey"),
              request.url?.path().hasPrefix("/auth/") == false else { return false }
        return request.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
    }

    override func stopLoading() {}
}
