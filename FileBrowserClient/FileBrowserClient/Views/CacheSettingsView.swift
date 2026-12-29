//
//  CacheSettingsView.swift
//  FileBrowserClient
//
//  Created by Vicky on 12/29/26.
//

import SwiftUI

struct CacheSettingsView: View {
    @EnvironmentObject var auth: AuthManager

    let logoutHandler: (Bool) -> Void

    let extensionTypes: ExtensionTypes
    let backgroundLogin: BackgroundLogin

    @State private var fileCacheSize: Int64 = 0
    @State private var showClearCacheConfirmation = false

    @State private var knownServers: [String] = KeychainHelper.loadKnownServers()

    // Display as alerts
    @State private var errorTitle: String?
    @State private var errorMessage: String?

    // Display as disappearing labels
    @State private var settingsMessage: ToastMessagePayload?

    func fetchClientStorageInfo() {
        fileCacheSize = FileCache.shared.diskCacheSize()
    }

    private var shouldConfirmClearCache: Bool {
        knownServers.count > 1 && fileCacheSize > 0
    }

    private func clearLocalCache() {
        GlobalThumbnailLoader.shared.clearFailedPath()
        FileCache.shared.clearDiskCache(auth.serverURL)
        fetchClientStorageInfo()

        settingsMessage = ToastMessagePayload(
            text: "🗑️ Cache cleared",
            color: .yellow
        )
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Client Storage")) {
                    SelectableTextView(text: "File Cache: \(formatBytes(fileCacheSize))")
                }

                Section {
                    Button(role: .destructive) {
                        if shouldConfirmClearCache {
                            showClearCacheConfirmation = true
                        } else {
                            clearLocalCache()
                        }
                    } label: {
                        Label("Clear Local Cache", systemImage: "trash")
                    }
                }
                .alert("Clear Local Cache?", isPresented: $showClearCacheConfirmation) {
                    Button("Proceed", role: .destructive) {
                        clearLocalCache()
                    }
                    Button("Cancel", role: .cancel) { }
                } message: {
                    Text("This will remove the stored cache from \(knownServers.count) servers.")
                }
            }
            .navigationTitle("Cache Management")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        // dismiss via sheet binding externally
                    }
                }
            }
            .modifier(ToastMessage(payload: $settingsMessage))
            .modifier(ErrorAlert(title: $errorTitle, message: $errorMessage))
            .onAppear {
                fetchClientStorageInfo()
            }
        }
    }
}
