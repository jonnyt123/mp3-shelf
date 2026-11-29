import Foundation

@main
enum PrivateWorkerArtifactIntegrityTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("fixture")
        let expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        precondition(PrivateWorkerArtifactIntegrity.validDigest(expected))
        precondition(!PrivateWorkerArtifactIntegrity.validDigest(nil))
        precondition(!PrivateWorkerArtifactIntegrity.validDigest(String(repeating: "z", count: 64)))
        precondition(!PrivateWorkerArtifactIntegrity.validDigest(expected.uppercased()))
        try Data("abc".utf8).write(to: url)
        try PrivateWorkerArtifactIntegrity.verify(url, expected: expected)
        func rejects(_ expected: String?) {
            do {
                try PrivateWorkerArtifactIntegrity.verify(url, expected: expected)
                fatalError("Invalid worker file admitted")
            } catch {}
        }
        rejects(nil)
        rejects(String(repeating: "0", count: 64))
        try Data("abd".utf8).write(to: url)
        rejects(expected)
        try Data().write(to: url)
        rejects("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        print("PASS: worker artifact digest admission")
    }
}
