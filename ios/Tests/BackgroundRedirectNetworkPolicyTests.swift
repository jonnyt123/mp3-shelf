import Foundation

// Deterministic, offline policy fixture compiled with production downloader.
@main
enum BackgroundRedirectNetworkPolicyTests {
    static func main() {
        func request(_ url: String, _ cellular: Bool) -> URLRequest {
            var r = URLRequest(url: URL(string: url)!)
            r.allowsCellularAccess = cellular
            r.allowsExpensiveNetworkAccess = cellular
            r.allowsConstrainedNetworkAccess = cellular
            return r
        }
        func check(_ condition: Bool, _ label: String) {
            guard condition else { fatalError("FAIL: \(label)") }
            print("PASS: \(label)")
        }
        let wifi = request("https://example.org/a.mp3", false)
        let cellular = request("https://example.org/a.mp3", true)
        let redirected = request("https://cdn.example.org/a.mp3", true)
        let strict = BackgroundAudioDownloader.safeRedirectRequest(redirected, original: wifi)
        check(strict?.allowsCellularAccess == false, "Wi-Fi-only remains Wi-Fi-only")
        check(strict?.allowsExpensiveNetworkAccess == false, "expensive networks remain disallowed")
        check(strict?.allowsConstrainedNetworkAccess == false, "constrained networks remain disallowed")
        check(BackgroundAudioDownloader.safeRedirectRequest(redirected, original: nil)?.allowsCellularAccess == false,
              "missing restored request does not imply consent")
        check(BackgroundAudioDownloader.safeRedirectRequest(redirected, original: cellular)?.allowsCellularAccess == true,
              "explicit cellular consent remains permitted")
        check(BackgroundAudioDownloader.safeRedirectRequest(wifi, original: cellular)?.allowsCellularAccess == false,
              "redirect cannot relax its own restrictions")
        check(BackgroundAudioDownloader.safeRedirectRequest(request("http://example.org/a.mp3", true),
              original: cellular) == nil, "HTTPS downgrade is rejected")
        var authorized = request("https://worker.example/v1/jobs/123/audio", false)
        authorized.setValue("Bearer fixture-secret", forHTTPHeaderField: "Authorization")
        check(BackgroundAudioDownloader.safeRedirectRequest(redirected, original: authorized) == nil,
              "worker bearer token cannot follow a redirect")
        check(BackgroundAudioDownloader.safeRedirectRequest(authorized, original: nil) == nil,
              "restored redirect with authorization is rejected")
        authorized.setValue(nil, forHTTPHeaderField: "Authorization")
        check(BackgroundAudioDownloader.safeRedirectRequest(redirected, original: authorized) == nil,
              "worker route rejects redirects even without restored auth headers")
        let workerURL = authorized.url!
        func accepts(_ original: URL? = workerURL, _ final: URL? = workerURL,
                     status: Int = 200, mime: String? = "audio/mp4",
                     range: String? = nil, length: Int64 = 100, bytes: Int64 = 100) -> Bool {
            BackgroundAudioDownloader.workerResponseIsComplete(originalURL: original, responseURL: final,
                status: status, mimeType: mime, contentRange: range, expectedBytes: length, actualBytes: bytes)
        }
        check(accepts(), "complete worker audio accepted")
        check(accepts(mime: "audio/mpeg"), "complete worker MP3 accepted")
        check(!accepts(nil), "unknown original worker URL rejected")
        check(!accepts(workerURL, redirected.url), "redirected worker response rejected")
        check(!accepts(status: 206) && !accepts(range: "bytes 0-99/100"), "partial response rejected")
        check(!accepts(length: -1) && !accepts(length: 101), "unknown or mismatched content length rejected")
        check(!accepts(mime: "application/octet-stream"), "worker requires exact audio MIME")
        check(!accepts(length: 0, bytes: 0), "empty worker audio rejected")
        check(!accepts(length: 104857601, bytes: 104857601), "oversized worker audio rejected")
    }
}
