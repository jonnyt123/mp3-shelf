import SwiftUI
import UniformTypeIdentifiers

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

private struct WorkerJobResponse: Decodable {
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

    enum CodingKeys: String, CodingKey {
        case id, state, recording, output, error
        case fileExtension = "extension"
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
                Text("Use your own trusted HTTPS worker. The token is kept only in this screen, never in a download link.")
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
                Text("Keep the job UUID to reconnect after closing the app. Processing continues on the private server.")
                    .font(.caption)
            }
            if busy { ProgressView("Contacting worker…") }
            if !notice.isEmpty { Text(notice).font(.subheadline) }
        }
        .navigationTitle("Media worker")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy || library.isImporting)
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

    private func request(_ path: String, method: String = "GET", body: Data? = nil) throws -> URLRequest {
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
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    private func perform(_ operation: Operation) {
        guard !busy else { return }
        busy = true
        notice = ""
        workerTask = Task {
            defer { busy = false; workerTask = nil }
            let session = URLSession(configuration: .ephemeral, delegate: WorkerRejectRedirects(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            do {
                var request: URLRequest
                switch operation {
                case .submit:
                    guard let asset = UUID(uuidString: assetID) else { throw URLError(.badURL) }
                    request = try self.request("/v1/jobs", method: "POST", body: JSONEncoder().encode(
                        ["asset_id": asset.uuidString.lowercased(), "output": output]))
                case .refresh, .save:
                    guard let id = UUID(uuidString: jobID) else { throw URLError(.badURL) }
                    request = try self.request("/v1/jobs/" + id.uuidString.lowercased())
                }
                let (data, response) = try await session.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse,
                      [200, 202].contains(http.statusCode), http.url == request.url,
                      data.count <= 8192 else { throw URLError(.badServerResponse) }
                let current = try JSONDecoder().decode(WorkerJobResponse.self, from: data)
                if operation != .submit && current.id != UUID(uuidString: jobID) {
                    throw URLError(.badServerResponse)
                }
                job = current
                jobID = current.id.uuidString.lowercased()
                guard operation == .save else { return }
                guard current.state == "ready", let ext = current.fileExtension,
                      [".m4a", ".mp3"].contains(ext), current.recording.duration.isFinite,
                      current.recording.duration > 0, current.recording.duration <= 3600,
                      !current.recording.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !current.recording.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw URLError(.cannotDecodeContentData)
                }
                request = try self.request("/v1/jobs/" + jobID + "/audio")
                let (file, audioResponse) = try await session.download(for: request)
                defer { try? FileManager.default.removeItem(at: file) }
                guard let audioHTTP = audioResponse as? HTTPURLResponse, audioHTTP.statusCode == 200,
                      audioHTTP.url == request.url,
                      audioHTTP.value(forHTTPHeaderField: "Content-Range") == nil,
                      audioHTTP.mimeType == (ext == ".mp3" ? "audio/mpeg" : "audio/mp4"),
                      let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      bytes > 0, bytes <= 100 * 1024 * 1024,
                      audioHTTP.expectedContentLength == Int64(bytes) else {
                    throw URLError(.badServerResponse)
                }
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
