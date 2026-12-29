//
//  CacheBuildDirectoryView.swift
//  FileBrowserClient
//

import SwiftUI
import AVFoundation

struct CacheBuildDirectoryView: View {
    @EnvironmentObject var auth: AuthManager
    @EnvironmentObject var viewModel: FileListViewModel

    let baseRequest: Request
    let title: String
    let extensionTypes: ExtensionTypes
    let advancedSettings: AdvancedSettings

    @State private var sheetPathStack: [FileItem] = []
    @State private var isBuilding = false
    @State private var buildProgress: Double = 0
    @State private var buildTotal: Int = 0
    @State private var buildCurrent: Int = 0
    @State private var buildCurrentFile: String = ""

    private var currentSheetPath: String {
        if sheetPathStack.isEmpty { return "/" }
        var path = "/"
        for item in sheetPathStack {
            if path != "/" { path += "/" }
            path += item.name
        }
        return path
    }

    private var thumbnailExtensions: [String] { extensionTypes.thumbnailExtensions }
    private var videoExtensions: [String] { extensionTypes.videoExtensions }

    var body: some View {
        NavigationStack {
            ZStack {
                VStack {
                    HStack {
                        Button(action: {
                            if !sheetPathStack.isEmpty {
                                sheetPathStack.removeLast()
                                viewModel.getFiles(baseRequest: baseRequest, at: currentSheetPath, modifySheet: true)
                            }
                        }) {
                            HStack { Image(systemName: "chevron.left"); Text("Back") }
                        }
                        .foregroundColor(sheetPathStack.isEmpty ? .gray : .primary)
                        .disabled(sheetPathStack.isEmpty)

                        Spacer()

                        Button(action: {
                            sheetPathStack.removeAll()
                            viewModel.getFiles(baseRequest: baseRequest, at: "/", modifySheet: true)
                        }) {
                            VStack { Image(systemName: "house"); Text("Home") }
                        }

                        Spacer()

                        Button(action: { startBuild(at: currentSheetPath) }) {
                            HStack { Text("Build").bold(); Image(systemName: "hammer") }
                        }
                        .disabled(isBuilding)
                    }
                    .padding(.horizontal)
                    .padding(.top)

                    Divider()

                    if viewModel.sheetIsLoading {
                        Spacer()
                        ProgressView("Loading folders...")
                            .padding()
                        Spacer()
                    } else {
                        let dirs = viewModel.sheetItems.filter { $0.isDir }
                        if dirs.isEmpty && viewModel.sheetItems.isEmpty {
                            Text("No folders found").foregroundColor(.gray).padding()
                        } else {
                            List {
                                ForEach(dirs, id: \.id) { file in
                                    Button(action: {
                                        sheetPathStack.append(file)
                                        viewModel.getFiles(baseRequest: baseRequest, at: currentSheetPath, modifySheet: true)
                                    }) {
                                        HStack {
                                            Image(systemName: "folder")
                                                .resizable().scaledToFit()
                                                .frame(width: ViewStyle.listIconSize, height: ViewStyle.listIconSize)
                                                .foregroundColor(Color(red: 0.2, green: 0.6, blue: 0.9))
                                            Text(file.name)
                                            Spacer()
                                            Image(systemName: "chevron.right").foregroundColor(.gray)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                if isBuilding {
                    VStack(spacing: 12) {
                        ProgressView(value: buildProgress, total: 1.0)
                            .progressViewStyle(.linear)
                            .frame(width: 260)
                        Text("\(buildCurrent)/\(buildTotal)")
                            .font(.caption)
                        Text(buildCurrentFile)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .padding()
                    .background(.ultraThinMaterial)
                    .cornerRadius(12)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                viewModel.getFiles(baseRequest: baseRequest, at: "/", modifySheet: true)
            }
        }
    }

    private func isMediaFile(_ file: FileItem) -> Bool {
        let name = file.name.lowercased()
        return thumbnailExtensions.contains { name.hasSuffix($0) }
    }

    private func isVideo(_ file: FileItem) -> Bool {
        let name = file.name.lowercased()
        return videoExtensions.contains { name.hasSuffix($0) }
    }

    private func fetchDirectory(at path: String, completion: @escaping ([FileItem]) -> Void) {
        guard let prepared = baseRequest.prepare(pathComponents: ["api", "resources", path]) else {
            completion([]); return
        }
        prepared.session.dataTask(with: prepared.request) { data, _, _ in
            guard let data = data,
                  let result = try? JSONDecoder().decode(ResourceResponse.self, from: data) else {
                completion([]); return
            }
            completion(result.items)
        }.resume()
    }

    private func collectMedia(at path: String, completion: @escaping ([FileItem]) -> Void) {
        var collected: [FileItem] = []
        let group = DispatchGroup()
        func walk(_ p: String) {
            group.enter()
            fetchDirectory(at: p) { items in
                for item in items {
                    if item.isDir {
                        walk(item.path.hasPrefix("/") ? item.path : "/" + item.path)
                    } else if isMediaFile(item) {
                        collected.append(item)
                    }
                }
                group.leave()
            }
        }
        walk(path)
        group.notify(queue: .main) { completion(collected) }
    }

    private func startBuild(at path: String) {
        isBuilding = true
        buildProgress = 0
        buildCurrent = 0
        buildTotal = 0
        buildCurrentFile = "Scanning..."
        collectMedia(at: path) { files in
            self.buildTotal = files.count
            self.buildCurrentFile = ""
            guard !files.isEmpty else { self.isBuilding = false; return }
            self.processNext(files: files, index: 0)
        }
    }

    private func processNext(files: [FileItem], index: Int) {
        guard index < files.count else {
            isBuilding = false
            buildProgress = 1.0
            return
        }
        let file = files[index]
        buildCurrent = index + 1
        buildCurrentFile = file.name
        buildProgress = Double(index) / Double(files.count)

        // Skip if cached
        if FileCache.shared.retrieve(for: auth.serverURL, path: file.path, modified: file.modified, fileID: "thumb") != nil {
            processNext(files: files, index: index + 1)
            return
        }

        if isVideo(file) {
            // generate via AVAsset
            guard let url = buildAPIURL(baseURL: auth.serverURL, pathComponents: ["api", "raw", file.path], queryItems: [URLQueryItem(name: "inline", value: "true")]) else {
                processNext(files: files, index: index + 1); return
            }
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": httpHeaders()])
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 320, height: 320)
            let time = CMTime(seconds: 1, preferredTimescale: 600)
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let cg = try gen.copyCGImage(at: time, actualTime: nil)
                    let ui = UIImage(cgImage: cg)
                    if let data = ui.jpegData(compressionQuality: 0.8) {
                        FileCache.shared.store(for: auth.serverURL, data: data, path: file.path, modified: file.modified, fileID: "thumb")
                    }
                } catch { }
                DispatchQueue.main.async { self.processNext(files: files, index: index + 1) }
            }
        } else {
            guard let prepared = baseRequest.prepare(pathComponents: ["api", "preview", "thumb", file.path], queryItems: [URLQueryItem(name: "inline", value: "true")], headers: [RequestHeader(key: "X-Auth", value: auth.token)], timeout: RequestTimeout(request: Constants.thumbnailRequestTimeout, resource: Constants.thumbnailResourceTimeout)) else {
                processNext(files: files, index: index + 1); return
            }
            prepared.session.dataTask(with: prepared.request) { data, _, _ in
                if let data = data {
                    FileCache.shared.store(for: auth.serverURL, data: data, path: file.path, modified: file.modified, fileID: "thumb")
                }
                DispatchQueue.main.async { self.processNext(files: files, index: index + 1) }
            }.resume()
        }
    }

    private func httpHeaders() -> [String: String] {
        var h = CustomHeaderStore.shared.merged(into: [:])
        h["X-Auth"] = auth.token
        return h
    }
}
