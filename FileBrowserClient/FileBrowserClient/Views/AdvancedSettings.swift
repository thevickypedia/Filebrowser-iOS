//
//  AdvancedSettings.swift
//  FileBrowserClient
//
//  Created by Vignesh Rao on 8/17/25.
//

import SwiftUI

struct AdvancedSettings {
    // Controlled with file extensions
    let cacheImage: Bool
    let cachePDF: Bool
    let cacheText: Bool
    // Controlled with individual condition blocks
    let displayThumbnail: Bool
    let cacheThumbnail: Bool
    let animateGIF: Bool
    let chunkSize: Int
    let logOption: LogOptions
    let logLevel: LogLevel
    let verboseLogging: Bool
    let customHeaders: [CustomHeader]
}

struct AdvancedSettingsView: View {
    enum Section {
        case advancedSettings
        case loggingSettings
        case customHeaders
    }

    @Binding var cacheImage: Bool
    @Binding var cachePDF: Bool
    @Binding var cacheText: Bool

    @Binding var displayThumbnail: Bool
    @Binding var cacheThumbnail: Bool
    @Binding var animateGIF: Bool
    @Binding var chunkSize: Int
    @Binding var logOption: LogOptions
    @Binding var logLevel: LogLevel
    @Binding var verboseLogging: Bool
    @Binding var customHeaders: [CustomHeader]

    @State private var headerKey = ""
    @State private var headerValue = ""

    @State private var expandedSection: Section?

    var body: some View {
        DisclosureGroup("Custom Headers", isExpanded: Binding(
            get: { expandedSection == .customHeaders },
            set: { isExpanding in
                expandedSection = isExpanding ? .customHeaders : nil
            }
        )) {
            ForEach($customHeaders) { $header in
                HStack(spacing: 8) {
                    TextField("Header Key", text: $header.key)
                        .autocapitalization(.none)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                    TextField("Header Value", text: $header.value)
                        .autocapitalization(.none)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                    Button(role: .destructive) {
                        if let index = customHeaders.firstIndex(where: { $0.id == header.id }) {
                            customHeaders.remove(at: index)
                            syncCustomHeaders()
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(BorderlessButtonStyle())
                }
            }

            HStack(spacing: 8) {
                TextField("Header Key", text: $headerKey)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Header Value", text: $headerValue)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Button("Add") {
                    let key = headerKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    let value = headerValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !key.isEmpty else { return }
                    customHeaders.append(CustomHeader(key: key, value: value))
                    headerKey = ""
                    headerValue = ""
                    syncCustomHeaders()
                }
                .disabled(headerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .onSubmit {
                let key = headerKey.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { return }
                customHeaders.append(CustomHeader(key: key, value: headerValue.trimmingCharacters(in: .whitespacesAndNewlines)))
                headerKey = ""
                headerValue = ""
                syncCustomHeaders()
            }
        }
        .onAppear(perform: syncCustomHeaders)

        DisclosureGroup("Advanced Settings", isExpanded: Binding(
            get: { expandedSection == .advancedSettings },
            set: { isExpanding in
                expandedSection = isExpanding ? .advancedSettings : nil
            }
        )) {
            HStack {
                Text("Chunk Size (MB)")
                Spacer()
                Picker("", selection: $chunkSize) {
                    ForEach([1, 2, 5, 10, 20], id: \.self) {
                        Text("\($0)").tag($0)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 120)
            }
            Toggle("Cache Images", isOn: $cacheImage)
            Toggle("Cache PDFs", isOn: $cachePDF)
            Toggle("Cache Text Files", isOn: $cacheText)
            Toggle("Display Thumbnails", isOn: $displayThumbnail)
            Toggle("Cache Thumbnails", isOn: $cacheThumbnail)
            Toggle("Animate GIF Files", isOn: $animateGIF)
        }

        DisclosureGroup("Logging Settings", isExpanded: Binding(
            get: { expandedSection == .loggingSettings },
            set: { isExpanding in
                expandedSection = isExpanding ? .loggingSettings : nil
            }
        )) {
            HStack {
                Text("Log Option")
                Spacer()
                Picker("", selection: $logOption) {
                    ForEach([LogOptions.stdout, .file, .both], id: \.self) { option in
                        Text(String(describing: option)).tag(option)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 120)
            }
            HStack {
                Text("Log Level")
                Spacer()
                Picker("", selection: $logLevel) {
                    ForEach([LogLevel.trace, .debug, .info, .warning, .error], id: \.self) { level in
                        Text(String(describing: level)).tag(level)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 120)
            }
            Toggle("Verbose Logging", isOn: $verboseLogging)
        }
    }

    /// Pushes the current editor state into the session-wide store so the headers are
    /// applied to every egress request and persisted across app restarts.
    private func syncCustomHeaders() {
        CustomHeaderStore.shared.set(customHeaders)
        Log.debug("[CustomHeaders] Applied: \(customHeaders.map { "\($0.key): \($0.value)" }.joined(separator: ", "))")
    }
}
