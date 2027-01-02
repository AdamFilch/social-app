import Foundation

final class SignedRequestsOnly: URLProtocol {
    static func network(
        _ configuration: URLSessionConfiguration = .default, purging cache: URLCache = .shared
    ) -> URLSession {
        cache.removeAllCachedResponses()
        configuration.urlCache = nil
        configuration.protocolClasses = [SignedRequestsOnly.self] + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }

    override static func canInit(with request: URLRequest) -> Bool {
        guard let key = request.value(forHTTPHeaderField: "apikey"), let path = request.url?.path(),
              !path.hasPrefix("/auth/"), !path.hasPrefix("/realtime/") else { return false }
        return request.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let response = Self.unauthorized(url) else { return }
        let body = #"{"code":"PGRST301","message":"Not signed in","statusCode":"401","error":"Unauthorized"}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func unauthorized(_ url: URL) -> HTTPURLResponse? {
        HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)
    }
}
