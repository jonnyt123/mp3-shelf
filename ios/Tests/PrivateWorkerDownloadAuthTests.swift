import Foundation

@main
enum PrivateWorkerDownloadAuthTests {
    static func main() {
        let token = String(repeating: "a", count: 40)
        let id = UUID(uuidString: "12345678-1234-1234-1234-123456789abc")!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let expected = "ShelfDownload 1700086400.30f59e2df1b85d0c0bcaa6e2e9475ea4c733a2613b8da54b1dc8aac5e3ff83f4"
        let actual = PrivateWorkerConfiguration.scopedDownloadAuthorization(token: token, jobID: id, now: now)
        precondition(actual == expected, "CryptoKit and Python/OpenSSL protocol vector disagree")
        precondition(!actual.contains(token))
        let next = PrivateWorkerConfiguration.scopedDownloadAuthorization(token: token, jobID: id, now: now.addingTimeInterval(1))
        precondition(next != actual && next.hasPrefix("ShelfDownload 1700086401."))
        let different = PrivateWorkerConfiguration.scopedDownloadAuthorization(token: token, jobID: UUID(), now: now)
        precondition(different != actual)
        print("PASS: scoped download credential matches server protocol")
    }
}
