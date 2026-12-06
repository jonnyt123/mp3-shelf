import SwiftUI

struct SpotifyConnectView: View {
    @EnvironmentObject private var spotify: SpotifyService
    @EnvironmentObject private var library: MusicLibrary
    @State private var importingID: String?
    @State private var notice: String?
    @State private var playlistLink = ""
    @State private var resolvingLink = false
    @State private var selectedPlaylistID: UUID?
    @State private var showDownloadDashboard = false
    @State private var skippedEntryCount = 0

    var body: some View {
        Form {
            Section {
                HStack(spacing: 13) {
                    PremiumIcon(symbol: "square.stack.3d.up", color: ShelfTheme.coral, size: 54)
                    VStack(alignment: .leading, spacing: 5) {
                        PremiumEyebrow(title: "YOUR PLAYLISTS", color: ShelfTheme.coral)
                        Text("Connect your Spotify")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.vertical, 6)
                Text("Import your Spotify song list, then find and save matching public audio files to your iPhone. Songs without a matching downloadable file stay listed so you can retry or attach a file link.")
                    .font(.subheadline).foregroundStyle(ShelfTheme.subdued)
                Label("Save audio files for offline playback", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ShelfTheme.mint)
                if !spotify.isConnected {
                    TextField("Spotify Developer Client ID", text: $spotify.clientID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button { Task { await spotify.signIn() } } label: {
                        Label(spotify.isBusy ? "Connecting…" : "Sign in with Spotify", systemImage: "person.crop.circle")
                    }
                    .disabled(spotify.isBusy || spotify.clientID.isEmpty)
                    Text("For personal builds, create a Spotify developer app and register mp3shelf-auth://callback exactly. Spotify requires a Premium account and allowlisted testers in development mode.")
                        .font(.caption).foregroundStyle(ShelfTheme.subdued)
                } else {
                    Label("Connected", systemImage: "checkmark.shield.fill").foregroundStyle(.green)
                    Button("Refresh Spotify Playlists") { Task { await reload() } }
                    Button("Disconnect", role: .destructive) { spotify.disconnect() }
                }
            } header: { Text("ACCOUNT CONNECTION") }
            .listRowBackground(ShelfTheme.surface)
            if spotify.isConnected {
                Section("PASTE A SPOTIFY PLAYLIST LINK") {
                    TextField("Spotify playlist link or URI", text: $playlistLink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .accessibilityLabel("Spotify playlist share link")
                    Button {
                        Task { await importFromLink() }
                    } label: {
                        Label(resolvingLink ? "Loading playlist…" : "Find & Save Its MP3s",
                              systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(resolvingLink || importingID != nil ||
                        SpotifyPlaylistLinks.playlistID(from: playlistLink) == nil)
                    Text("Reads this playlist through Spotify, then searches public audio catalogs for matching files. Only playlists you own or collaborate on are readable in current Spotify Development Mode.")
                        .font(.caption).foregroundStyle(ShelfTheme.subdued)
                }
                .listRowBackground(ShelfTheme.surface)
                Section("YOUR AVAILABLE PLAYLISTS") {
                    if spotify.playlists.isEmpty {
                        Text("No accessible playlists returned. Spotify may restrict playlists you follow but do not own or collaborate on.")
                            .foregroundStyle(ShelfTheme.subdued)
                    }
                    ForEach(spotify.playlists) { playlist in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(playlist.name).font(.headline)
                            HStack {
                                Button(importingID == playlist.id ? "Finding music…" : "Find & Save Offline MP3s") {
                                    Task { await importPlaylist(playlist) }
                                }
                                .buttonStyle(.borderedProminent).tint(ShelfTheme.accent)
                                .disabled(importingID != nil || resolvingLink)
                                if let link = SpotifyPlaylistLinks.canonicalURL(forID: playlist.id), let url = URL(string: link) {
                                    Link("Open in Spotify", destination: url).font(.caption)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section("IMPORT WITHOUT LOGIN") {
                NavigationLink("Import CSV / TSV Playlist") { SpotifyImportView() }
                Text("CSV import remains available without Spotify sign-in or API access.")
                    .font(.caption).foregroundStyle(ShelfTheme.subdued)
            }
            Section("HOW IT WORKS") {
                Text("Spotify authentication and playlist lookup require internet access. MP3 Shelf's previously imported audio and playlists work offline.")
                    .font(.caption).foregroundStyle(ShelfTheme.subdued)
            }
        }
        .scrollContentBackground(.hidden)
        .background(PremiumBackdrop())
        .tint(ShelfTheme.accent)
        .navigationTitle("Spotify Playlists")
        .navigationDestination(isPresented: $showDownloadDashboard) {
            if let selectedPlaylistID {
                PlaylistDetailView(playlistID: selectedPlaylistID)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if skippedEntryCount > 0 {
                            Label("\(skippedEntryCount) unsupported or unavailable playlist entries were skipped during import.",
                                  systemImage: "info.circle")
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(.regularMaterial)
                                .accessibilityElement(children: .combine)
                        }
                    }
            }
        }
        .onChange(of: spotify.message) { _, new in
            if let new { notice = new; spotify.message = nil }
        }
        .alert("Spotify Import", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) { notice = nil }
        } message: { Text(notice ?? "") }
    }

    private func importFromLink() async {
        guard !resolvingLink && importingID == nil else { return }
        resolvingLink = true
        defer { resolvingLink = false }
        do {
            let selected = try await spotify.playlistFromLink(playlistLink)
            await importPlaylist(selected)
        } catch {
            notice = error.localizedDescription
        }
    }

    private func reload() async {
        do { try await spotify.refreshPlaylists() }
        catch { notice = error.localizedDescription }
    }

    private func importPlaylist(_ list: SpotifyPlaylist) async {
        guard importingID == nil else { return }
        importingID = list.id
        defer { importingID = nil }
        do {
            let imported = try await spotify.getTrackListReport(for: list)
            let report = library.importPlaylist(wishes: imported.wishes, name: list.name,
                sourceURL: SpotifyPlaylistLinks.canonicalURL(forID: list.id))
            if report.missing > 0 && library.discoveryJob(for: report.playlistID) == nil {
                // First-time import queues everything. Existing Spotify links
                // are synced incrementally inside MusicLibrary instead of
                // starting a full new search of previously unavailable songs.
                library.startAutomaticDownloads(for: report.playlistID)
            }
            skippedEntryCount = imported.skippedEntryCount
            selectedPlaylistID = report.playlistID
            // A successful import immediately opens the actual song-by-song
            // view. No second tap or dismissing a success alert is required.
            showDownloadDashboard = true
        } catch { notice = error.localizedDescription }
    }
}
