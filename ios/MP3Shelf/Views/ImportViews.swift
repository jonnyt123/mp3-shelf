import SwiftUI
import UniformTypeIdentifiers
import Security
import CryptoKit

struct DownloadView: View {
    @EnvironmentObject private var library: MusicLibrary
    @State private var remoteURL = ""
    @State private var notice: String?
    @State private var isDownloading = false
    @State private var showImporter = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 5) {
                    PremiumEyebrow(title: "BUILD YOUR COLLECTION", color: ShelfTheme.mint)
                    Text("Bring the music.")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Everything you love, ready to play offline.")
                        .font(.subheadline).foregroundStyle(ShelfTheme.subdued)
                }
                .padding(.top, 12)

                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        PremiumIcon(symbol: "folder.fill", color: ShelfTheme.mint, size: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("From your iPhone")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                            Text("MP3, M4A, AAC, WAV and more")
                                .font(.caption).foregroundStyle(ShelfTheme.subdued)
                        }
                        Spacer()
                    }
                    Text("Import your files once. We keep a local copy, so your music plays even without a connection.")
                        .font(.subheadline)
                        .foregroundStyle(ShelfTheme.subdued)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { showImporter = true } label: {
                        Label(library.isImporting ? "Adding your music…" : "Choose audio files",
                              systemImage: "plus")
                            .font(.system(.subheadline, design: .rounded, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShelfTheme.accent)
                    .disabled(library.isImporting)
                }
                .padding(19)
                .premiumCard(radius: 25)

                NavigationLink { SpotifyConnectView() } label: {
                    HStack(spacing: 14) {
                        PremiumIcon(symbol: "square.stack.3d.up", color: ShelfTheme.coral, size: 55)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Your Spotify playlists")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(.white)
                            Text("Import song lists and find matching audio files")
                                .font(.caption).foregroundStyle(ShelfTheme.subdued)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .foregroundStyle(ShelfTheme.coral)
                    }
                    .padding(19)
                    .premiumCard(radius: 25)
                }
                .buttonStyle(.plain)

                NavigationLink { AppleMusicImportView() } label: {
                    HStack(spacing: 14) {
                        PremiumIcon(symbol: "music.note.list", color: ShelfTheme.coral, size: 55)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Your Apple Music playlists")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(.white)
                            Text("Read your Music library and find matching MP3s")
                                .font(.caption).foregroundStyle(ShelfTheme.subdued)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").foregroundStyle(ShelfTheme.coral)
                    }
                    .padding(19)
                    .premiumCard(radius: 25)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 12) {
                        PremiumIcon(symbol: "link", color: ShelfTheme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Have a direct download link?")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                            Text("Save audio files straight to your shelf")
                                .font(.caption).foregroundStyle(ShelfTheme.subdued)
                        }
                    }
                    TextField("Paste a direct MP3 file URL", text: $remoteURL,
                              axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .lineLimit(2...3)
                        .font(.subheadline)
                        .padding(14)
                        .background(ShelfTheme.background,
                                    in: RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15)
                            .strokeBorder(ShelfTheme.border, lineWidth: 1))
                    Button {
                        guard let url = URL(string: remoteURL.trimmingCharacters(
                            in: .whitespacesAndNewlines)) else {
                            notice = "Enter a valid HTTPS URL to an audio file."
                            return
                        }
                        isDownloading = true
                        Task {
                            defer { isDownloading = false }
                            do { notice = try await library.downloadAudio(from: url).description }
                            catch { notice = error.localizedDescription }
                        }
                    } label: {
                        HStack {
                            if isDownloading { ProgressView().tint(.white) }
                            Label(isDownloading ? "Downloading…" : "Download audio file",
                                  systemImage: "arrow.down.circle")
                        }
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                    .tint(ShelfTheme.mint)
                    .disabled(isDownloading || library.isImporting || remoteURL.isEmpty)
                    Text("Use a direct audio-file link. A playlist or player-page link does not contain the audio file.")
                        .font(.caption2)
                        .foregroundStyle(ShelfTheme.subdued)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(19)
                .premiumCard(radius: 25)

                NavigationLink { PrivateMediaWorkerView() } label: {
                    HStack(spacing: 12) {
                        PremiumIcon(symbol: "server.rack", color: ShelfTheme.mint, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Private media worker").font(.subheadline.bold()).foregroundStyle(.white)
                            Text("Process approved audio and save original quality or MP3")
                                .font(.caption).foregroundStyle(ShelfTheme.subdued)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(ShelfTheme.mint)
                    }
                    .padding(15)
                    .premiumCard(radius: 19)
                }
                .buttonStyle(.plain)

                NavigationLink { DownloadManagerView() } label: {
                    HStack(spacing: 12) {
                        PremiumIcon(symbol: "arrow.down.circle",
                                    color: ShelfTheme.mint, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Your downloads")
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .foregroundStyle(.white)
                            Text(library.pendingBackgroundDownloads == 0
                                 ? "See transfer history and saved files"
                                 : "\(library.pendingBackgroundDownloads) transfers in progress")
                                .font(.caption)
                                .foregroundStyle(ShelfTheme.subdued)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(ShelfTheme.subdued)
                    }
                    .padding(15)
                    .premiumCard(radius: 19)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Download Manager")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background(PremiumBackdrop())
        .navigationTitle("Add Music")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { notice = await library.importAudio(urls: urls).description }
            case .failure(let error): notice = error.localizedDescription
            }
        }
        .alert("Import", isPresented: Binding(
            get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) { notice = nil }
        } message: { Text(notice ?? "") }
    }
}

private final class WorkerRejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct WorkerJobResponse: Decodable {
    struct Recording: Decodable {
        let title: String
        let artist: String
        let album: String
        let duration: Double
    }
    let id: UUID
    let state: String
    let recording: Recording
    let output: String
    let fileExtension: String?
    let error: String?
    let artifactSHA256: String?

    enum CodingKeys: String, CodingKey {
        case id, state, recording, output, error
        case fileExtension = "extension"
        case artifactSHA256 = "artifact_sha256"
    }
}

/// Store origin and bearer token together so a changed origin cannot inherit a secret.
struct PrivateWorkerConfiguration: Codable, Equatable {
    let origin: String
    let token: String
    let output: String
    let automatic: Bool
    // An opaque identifier binds persisted transfer tickets to the saved
    // credential generation, without persisting a token or its hash.
    var credentialID: UUID? = nil

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.jonnyt.mp3shelf.private-worker",
         kSecAttrAccount as String: "configuration"]
    }

    static func load() -> Self? {
        var query = Self.query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = try? JSONDecoder().decode(Self.self, from: data),
              (try? value.request("/v1/jobs")) != nil else { return nil }
        return value
    }

    func save() throws {
        _ = try request("/v1/jobs")
        guard ["original", "mp3"].contains(output) else { throw URLError(.badURL) }
        var stored = self
        let previous = Self.load()
        stored.credentialID = previous?.origin == origin && previous?.token == token
            ? (previous?.credentialID ?? UUID()) : UUID()
        let data = try JSONEncoder().encode(stored)
        let status = SecItemUpdate(Self.query as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = Self.query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
                throw URLError(.cannotWriteToFile)
            }
        } else if status != errSecSuccess { throw URLError(.cannotWriteToFile) }
    }

    static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw URLError(.cannotWriteToFile)
        }
        UserDefaults.standard.removeObject(forKey: "privateWorker.lastJob")
    }

    func request(_ path: String, method: String = "GET", body: Data? = nil,
                 allowsCellular: Bool = true) throws -> URLRequest {
        guard var components = URLComponents(string: origin.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              ["", "/"].contains(components.path),
              token.count >= 32, token.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else {
            throw URLError(.badURL)
        }
        components.path = path
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = method
        request.allowsCellularAccess = allowsCellular
        request.allowsExpensiveNetworkAccess = allowsCellular
        request.allowsConstrainedNetworkAccess = allowsCellular
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    static func scopedDownloadAuthorization(token: String, jobID: UUID, now: Date = .now) -> String {
        let expires = Int64(now.timeIntervalSince1970) + 86_400
        let path = "/v1/jobs/" + jobID.uuidString.lowercased() + "/audio"
        let message = "mp3-shelf-download-v1\nGET\n\(path)\n\(expires)"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8),
                                                  using: SymmetricKey(data: Data(token.utf8)))
        let signature = mac.map { String(format: "%02x", $0) }.joined()
        return "ShelfDownload \(expires).\(signature)"
    }

    func downloadRequest(jobID: UUID, allowsCellular: Bool) throws -> URLRequest {
        var result = try request("/v1/jobs/" + jobID.uuidString.lowercased() + "/audio",
                                 allowsCellular: allowsCellular)
        result.setValue(Self.scopedDownloadAuthorization(token: token, jobID: jobID),
                        forHTTPHeaderField: "Authorization")
        result.httpShouldHandleCookies = false
        return result
    }

    func remember(_ id: UUID) {
        guard Self.load() == self else { return }
        UserDefaults.standard.set(id.uuidString.lowercased(), forKey: "privateWorker.lastJob")
    }
}

enum PrivateWorkerLookupError: LocalizedError, SourceLookupRetryableError, Equatable {
    case pending, capacity
    var shouldRetrySourceLookup: Bool { true }
    var errorDescription: String? {
        switch self {
        case .pending: return "The private worker is still processing the approved recording."
        case .capacity: return "The private worker is busy; retrying when capacity permits."
        }
    }
}

enum PrivateWorkerArtifactIntegrity {
    static func validDigest(_ value: String?) -> Bool {
        guard let value, value.utf8.count == 64 else { return false }
        return value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func verify(_ url: URL, expected: String?) throws {
        guard validDigest(expected) else { throw URLError(.cannotDecodeContentData) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        var bytes = 0
        while let chunk = try file.read(upToCount: 65_536), !chunk.isEmpty {
            try Task.checkCancellation()
            bytes += chunk.count
            guard bytes <= 100 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
            hash.update(data: chunk)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard bytes > 0, actual == expected else { throw URLError(.cannotDecodeContentData) }
    }
}

enum PrivateWorkerClient {
    struct MatchRequest: Encodable {
        struct Recording: Encodable {
            let title: String
            let artist: String
            let album: String
            let duration: Double
        }
        let recording: Recording
        let output: String
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: WorkerRejectRedirects(), delegateQueue: nil)
    }

    static func response(_ request: URLRequest, in session: URLSession,
                         matching: Bool = false) async throws -> WorkerJobResponse? {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            throw URLError(.badServerResponse)
        }
        if matching && [404, 409].contains(http.statusCode) { return nil }
        if [429, 503].contains(http.statusCode) { throw PrivateWorkerLookupError.capacity }
        guard [200, 202].contains(http.statusCode) else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < 8192 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try JSONDecoder().decode(WorkerJobResponse.self, from: data)
    }

    static func matches(_ job: WorkerJobResponse, wish: PlaylistWish) -> Bool {
        func key(_ value: String) -> String {
            value.precomposedStringWithCompatibilityMapping
                .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        guard let duration = wish.durationSeconds,
              RecordingDurationPolicy.agrees(measured: job.recording.duration, expected: duration) else { return false }
        return key(job.recording.title) == key(wish.title) &&
            key(job.recording.artist) == key(wish.artist) &&
            (wish.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
             key(job.recording.album) == key(wish.album))
    }

    static func match(_ wish: PlaylistWish, configuration: PrivateWorkerConfiguration,
                      allowsCellular: Bool, in session: URLSession) async throws -> WorkerJobResponse? {
        guard let duration = wish.durationSeconds, duration.isFinite, duration > 0, duration <= 3600 else { return nil }
        let recording = MatchRequest.Recording(title: wish.title, artist: wish.artist,
                                               album: wish.album, duration: duration)
        func lookup(_ output: String) async throws -> WorkerJobResponse? {
            let request = try configuration.request("/v1/match", method: "POST",
                body: JSONEncoder().encode(MatchRequest(recording: recording, output: output)),
                allowsCellular: allowsCellular)
            guard let job = try await response(request, in: session, matching: true) else { return nil }
            guard matches(job, wish: wish), job.output == output else { throw URLError(.cannotDecodeContentData) }
            return job
        }
        guard var job = try await lookup(configuration.output) else { return nil }
        // Do not publish an Opus artifact to an unverified native player.
        if job.state == "ready", job.fileExtension == ".opus" {
            guard let compatible = try await lookup("mp3") else { return nil }
            job = compatible
        }
        if ["queued", "running"].contains(job.state) { throw PrivateWorkerLookupError.pending }
        guard job.state == "ready", [".mp3", ".m4a"].contains(job.fileExtension ?? ""),
              PrivateWorkerArtifactIntegrity.validDigest(job.artifactSHA256) else { return nil }
        return job
    }

    static func download(_ job: WorkerJobResponse, configuration: PrivateWorkerConfiguration,
                         allowsCellular: Bool, in session: URLSession) async throws -> URL {
        guard job.state == "ready", let ext = job.fileExtension,
              [".mp3", ".m4a"].contains(ext) else { throw URLError(.cannotDecodeContentData) }
        guard PrivateWorkerArtifactIntegrity.validDigest(job.artifactSHA256) else {
            throw URLError(.cannotDecodeContentData)
        }
        let request = try configuration.downloadRequest(jobID: job.id, allowsCellular: allowsCellular)
        let (file, response) = try await session.download(for: request)
        do {
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == request.url, http.value(forHTTPHeaderField: "Content-Range") == nil,
                  http.mimeType == (ext == ".mp3" ? "audio/mpeg" : "audio/mp4"),
                  let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  bytes > 0, bytes <= 100 * 1024 * 1024,
                  http.expectedContentLength == Int64(bytes) else { throw URLError(.badServerResponse) }
            try PrivateWorkerArtifactIntegrity.verify(file, expected: job.artifactSHA256)
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}

@MainActor
private struct PrivateMediaWorkerView: View {
    @EnvironmentObject private var library: MusicLibrary
    @State private var origin = ""
    @State private var token = ""
    @State private var assetID = ""
    @State private var jobID = ""
    @State private var output = "original"
    @State private var automatic = false
    @State private var job: WorkerJobResponse?
    @State private var notice = ""
    @State private var busy = false
    @State private var workerTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section("Private server") {
                TextField("https://your-worker.example", text: $origin)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("Worker access token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Use for automatic playlist matching", isOn: $automatic)
                Button("Save private server configuration") {
                    do {
                        let previous = PrivateWorkerConfiguration.load()
                        try configuration.save()
                        if previous?.origin != configuration.origin || previous?.token != configuration.token {
                            UserDefaults.standard.removeObject(forKey: "privateWorker.lastJob")
                            BackgroundAudioDownloader.shared.cancelPrivateWorkerTransfers()
                            jobID = ""
                            job = nil
                        }
                        notice = "Saved on this device."
                        library.resumePendingDiscovery()
                    } catch { notice = "Could not save a valid HTTPS configuration to Keychain." }
                }
                Button("Forget private server", role: .destructive) {
                    do {
                        try PrivateWorkerConfiguration.forget()
                        BackgroundAudioDownloader.shared.cancelPrivateWorkerTransfers()
                        origin = ""; token = ""; automatic = false; jobID = ""; job = nil
                        notice = "Private server configuration removed."
                    } catch { notice = "Could not remove the configuration." }
                }
                Text("Save to device-only Keychain. Automatic matching sends song metadata to your private server; no bearer token is placed in a URL.")
                    .font(.caption)
            }
            Section("Process approved audio") {
                TextField("Approved asset UUID", text: $assetID)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("Output quality", selection: $output) {
                    Text("Original quality").tag("original")
                    Text("MP3 V0").tag("mp3")
                }
                Button("Submit processing job") { perform(.submit) }
                Text("The server must already have the authorized recording and metadata. Original Opus needs a separate MP3 job for playback on this iPhone.")
                    .font(.caption)
            }
            Section("Recover or import a job") {
                TextField("Job UUID", text: $jobID)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Refresh job status") { perform(.refresh) }
                if let job {
                    Text(job.recording.title).font(.headline)
                    Text(job.recording.artist)
                    Text("Status: " + job.state.capitalized)
                    if let error = job.error { Text(error).font(.caption) }
                    Text(job.id.uuidString.lowercased()).font(.caption.monospaced()).textSelection(.enabled)
                    if job.state == "ready" {
                        if [".m4a", ".mp3"].contains(job.fileExtension ?? "") {
                            Button("Save to offline library") { perform(.save) }
                        } else {
                            Text("This format is not yet supported by native playback. Submit an MP3 job.")
                                .font(.caption)
                        }
                    }
                }
                Text("The last job UUID is restored for a saved server. Processing continues on the private server; refresh or reopen to reconnect.")
                    .font(.caption)
            }
            if busy { ProgressView("Contacting worker…") }
            if !notice.isEmpty { Text(notice).font(.subheadline) }
        }
        .navigationTitle("Media worker")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy || library.isImporting)
        .onAppear {
            if let saved = PrivateWorkerConfiguration.load() {
                origin = saved.origin; token = saved.token; output = saved.output; automatic = saved.automatic
                jobID = UserDefaults.standard.string(forKey: "privateWorker.lastJob") ?? ""
                if !jobID.isEmpty { perform(.refresh) }
            }
        }
        .onDisappear {
            workerTask?.cancel()
            token = ""
            job = nil
        }
        .onChange(of: origin) { _ in job = nil }
        .onChange(of: jobID) { _ in
            if job?.id != UUID(uuidString: jobID) { job = nil }
        }
    }

    private enum Operation: Equatable { case submit, refresh, save }

    private var configuration: PrivateWorkerConfiguration {
        let saved = PrivateWorkerConfiguration.load()
        return .init(origin: origin, token: token, output: output, automatic: automatic,
                     credentialID: saved?.origin == origin && saved?.token == token ? saved?.credentialID : nil)
    }

    private func perform(_ operation: Operation) {
        guard !busy else { return }
        busy = true
        notice = ""
        workerTask = Task {
            defer { busy = false; workerTask = nil }
            let configuration = self.configuration
            let session = PrivateWorkerClient.session()
            defer { session.invalidateAndCancel() }
            do {
                var request: URLRequest
                switch operation {
                case .submit:
                    guard let asset = UUID(uuidString: assetID) else { throw URLError(.badURL) }
                    request = try configuration.request("/v1/jobs", method: "POST", body: JSONEncoder().encode(
                        ["asset_id": asset.uuidString.lowercased(), "output": output]))
                case .refresh, .save:
                    guard let id = UUID(uuidString: jobID) else { throw URLError(.badURL) }
                    request = try configuration.request("/v1/jobs/" + id.uuidString.lowercased())
                }
                guard var current = try await PrivateWorkerClient.response(request, in: session) else {
                    throw URLError(.badServerResponse)
                }
                if operation != .submit && current.id != UUID(uuidString: jobID) {
                    throw URLError(.badServerResponse)
                }
                job = current
                jobID = current.id.uuidString.lowercased()
                configuration.remember(current.id)
                if operation != .save {
                    // Bound visible polling to one minute; the durable server job
                    // remains available even after this screen closes.
                    for _ in 0..<30 where ["queued", "running"].contains(current.state) {
                        try await Task.sleep(nanoseconds: 2_000_000_000)
                        let poll = try configuration.request("/v1/jobs/" + current.id.uuidString.lowercased())
                        guard let updated = try await PrivateWorkerClient.response(poll, in: session),
                              updated.id == current.id else { throw URLError(.badServerResponse) }
                        current = updated
                        job = current
                    }
                    return
                }
                guard current.state == "ready", let ext = current.fileExtension,
                      [".m4a", ".mp3"].contains(ext), current.recording.duration.isFinite,
                      current.recording.duration > 0, current.recording.duration <= 3600,
                      !current.recording.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !current.recording.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw URLError(.cannotDecodeContentData)
                }
                let file = try await PrivateWorkerClient.download(current, configuration: configuration,
                                                                 allowsCellular: true, in: session)
                defer { try? FileManager.default.removeItem(at: file) }
                try Task.checkCancellation()
                let wish = PlaylistWish(title: current.recording.title, artist: current.recording.artist,
                    album: current.recording.album, spotifyURL: nil, durationSeconds: current.recording.duration)
                notice = try library.importWorkerArtifact(from: file,
                    extensionName: String(ext.dropFirst()), matching: wish).description
            } catch {
                guard !Task.isCancelled else { return }
                notice = "The private worker request or audio validation failed. Check the HTTPS address, access token, job ID and server status."
            }
        }
    }
}

struct SpotifyImportView: View {
    @EnvironmentObject private var library: MusicLibrary
    @State private var showDocumentPicker = false
    @State private var optionalSpotifyURL = ""
    @State private var notice: String?
    @State private var latest: PlaylistImportReport?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 13) {
                        PremiumIcon(symbol: "square.stack.3d.up", color: ShelfTheme.mint, size: 49)
                        VStack(alignment: .leading, spacing: 5) {
                            PremiumEyebrow(title: "PLAYLIST IMPORT")
                            Text("A playlist that travels.")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                        }
                    }
                    Text("Import a CSV or TSV song list. MP3 Shelf matches your local music, then uses its recording engine to find missing songs.")
                        .foregroundStyle(ShelfTheme.subdued).font(.subheadline)
                    Text("Playlist files contain song details. Matching recordings appear in the song-by-song download results.")
                        .font(.caption).foregroundStyle(ShelfTheme.subdued)
                }
                .padding(.vertical, 8)
            }
            Section("Optional Spotify Source Link") {
                TextField("https://open.spotify.com/playlist/…", text: $optionalSpotifyURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Text("Keeps a link back to the original playlist. Importing the link alone cannot retrieve its songs.")
                    .font(.caption).foregroundStyle(ShelfTheme.subdued)
            }
            Section("Playlist Track List") {
                Button { showDocumentPicker = true } label: {
                    Label("Choose CSV or TSV Playlist", systemImage: "doc.badge.plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Recognized columns: Track Name, Artist Name, Album Name, and optional Track URI. Commas inside quoted song titles are supported.")
                    .font(.caption).foregroundStyle(ShelfTheme.subdued)
            }
            if let latest {
                Section("Import Complete") {
                    Label(latest.playlistName, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("\(latest.matched) songs are ready to play offline.")
                    Text("\(latest.missing) songs queued for automatic license-declared source lookup.")
                        .foregroundStyle(ShelfTheme.subdued)
                    Text("Open the imported playlist for download progress, results, and retry controls.")
                        .font(.caption).foregroundStyle(ShelfTheme.subdued)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(PremiumBackdrop())
        .tint(ShelfTheme.accent)
        .navigationTitle("Import Playlist")
        .fileImporter(isPresented: $showDocumentPicker,
                      allowedContentTypes: [.commaSeparatedText, .plainText],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let baseName = url.deletingPathExtension().lastPathComponent
                    latest = try library.importPlaylistCSV(data: data, name: baseName, spotifyURL: optionalSpotifyURL)
                    if let latest, latest.missing > 0 {
                        library.startAutomaticDownloads(for: latest.playlistID)
                    }
                } catch { notice = error.localizedDescription }
            case .failure(let error): notice = error.localizedDescription
            }
        }
        .alert("Could Not Import Playlist", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) { notice = nil }
        } message: { Text(notice ?? "") }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var library: MusicLibrary
    @EnvironmentObject private var playback: PlaybackController
    @State private var portableBackupURL: URL?
    @State private var showPortableImporter = false
    @State private var portableStatus: String?
    @State private var portableBusy = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 15) {
                    PremiumIcon(symbol: "internaldrive.fill", color: ShelfTheme.mint, size: 58)
                    VStack(alignment: .leading, spacing: 6) {
                        PremiumEyebrow(title: "STORED LOCALLY")
                        Text(library.totalStorageBytes == 0
                             ? "0 MB"
                             : ByteCountFormatter.string(
                                 fromByteCount: library.totalStorageBytes, countStyle: .file))
                            .font(.system(.title2, design: .rounded, weight: .bold))
                        Text("Ready even in airplane mode")
                            .font(.caption).foregroundStyle(ShelfTheme.subdued)
                    }
                    Spacer()
                }
                .padding(.vertical, 12)
                LabeledContent("Songs in library", value: "\(library.tracks.count)")
                LabeledContent("Your playlists", value: "\(library.playlists.count)")
            } header: { Text("YOUR MUSIC") }
            .listRowBackground(ShelfTheme.surface)

            Section {
                NavigationLink { DownloadManagerView() } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Download Manager")
                            Text("Track every song")
                                .font(.caption).foregroundStyle(ShelfTheme.subdued)
                        }
                    } icon: {
                        PremiumIcon(symbol: "arrow.down.circle", color: ShelfTheme.accent, size: 40)
                    }
                }
                NavigationLink { MusicStorageView() } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Manage storage")
                            Text("Review and remove local files")
                                .font(.caption).foregroundStyle(ShelfTheme.subdued)
                        }
                    } icon: {
                        PremiumIcon(symbol: "externaldrive", color: ShelfTheme.coral, size: 40)
                    }
                }
                LabeledContent("Background transfers", value: "\(library.pendingBackgroundDownloads)")
            } header: { Text("DOWNLOADS & STORAGE") }
            .listRowBackground(ShelfTheme.surface)

            Section {
                HStack(spacing: 12) {
                    PremiumIcon(symbol: "externaldrive.badge.icloud", color: ShelfTheme.mint, size: 48)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Your music, wherever you go")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                        Text("Save songs, artwork, lyrics and playlists in one portable file.")
                            .font(.caption)
                            .foregroundStyle(ShelfTheme.subdued)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 7)
                Button {
                    portableBusy = true
                    portableStatus = nil
                    portableBackupURL = nil
                    Task {
                        do {
                            portableBackupURL = try await library.exportPortableBackup()
                            portableStatus = "Your backup is ready. Share it to Files or another device to keep a copy."
                        } catch {
                            portableStatus = error.localizedDescription
                        }
                        portableBusy = false
                    }
                } label: {
                    Label("Prepare portable backup", systemImage: "archivebox")
                }
                .disabled(portableBusy)

                if let url = portableBackupURL {
                    ShareLink(item: url) {
                        Label("Share Backup to Files or another device",
                              systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    showPortableImporter = true
                } label: {
                    Label("Restore .mp3shelf backup", systemImage: "square.and.arrow.down")
                }
                .disabled(portableBusy)
                if portableBusy {
                    ProgressView("Working with your music library…")
                        .tint(ShelfTheme.mint)
                        .accessibilityLabel("Processing portable backup")
                }
                if let portableStatus {
                    Text(portableStatus)
                        .font(.caption)
                        .foregroundStyle(ShelfTheme.subdued)
                }
                Text("Works with web MP3 Shelf archives. Restore adds missing music and playlists without deleting existing songs.")
                    .font(.caption)
                    .foregroundStyle(ShelfTheme.subdued)
            } header: { Text("PORTABLE BACKUP & RESTORE") }
            .listRowBackground(ShelfTheme.surface)

            Section {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("Song crossfade", systemImage: "waveform.path")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(Int(playback.crossfadeSeconds))s")
                            .font(.subheadline.monospacedDigit().bold())
                            .foregroundStyle(ShelfTheme.mint)
                    }
                    Slider(value: $playback.crossfadeSeconds, in: 0...10, step: 1)
                        .tint(ShelfTheme.accent)
                    Text("Blend the end of one track into the start of the next.")
                        .font(.caption).foregroundStyle(ShelfTheme.subdued)
                }
                .padding(.vertical, 7)
                Label("Offline synced lyrics supported", systemImage: "text.quote")
                Label("Lock Screen & headphone controls", systemImage: "headphones")
            } header: { Text("LISTENING EXPERIENCE") }
            .listRowBackground(ShelfTheme.surface)

            Section {
                Label("Your tracks are stored on your iPhone", systemImage: "lock.shield")
                Text("Find imported files in Files → On My iPhone → MP3 Shelf when file sharing is available. Back up your device to preserve playlist metadata.")
                    .font(.caption).foregroundStyle(ShelfTheme.subdued)
                Text("Spotify and Apple Music supply playlist details. MP3 Shelf finds matching audio through its recording engine and saves files for offline playback.")
                    .font(.caption).foregroundStyle(ShelfTheme.subdued)
            } header: { Text("PRIVACY & FILES") }
            .listRowBackground(ShelfTheme.surface)

            Section {
                HStack {
                    Spacer()
                    Text("MP3 SHELF  ·  MADE FOR OFFLINE")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .tracking(1.7)
                        .foregroundStyle(ShelfTheme.subdued)
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(PremiumBackdrop())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .tint(ShelfTheme.accent)
        .fileImporter(isPresented: $showPortableImporter,
                      allowedContentTypes: [UTType(filenameExtension: "mp3shelf", conformingTo: .data) ?? .data],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                portableBusy = true
                portableStatus = nil
                Task {
                    do {
                        let report = try await library.importPortableBackup(from: url)
                        portableStatus = report.description
                    } catch {
                        portableStatus = error.localizedDescription
                    }
                    portableBusy = false
                }
            case .failure(let error):
                portableStatus = error.localizedDescription
            }
        }
    }
}
