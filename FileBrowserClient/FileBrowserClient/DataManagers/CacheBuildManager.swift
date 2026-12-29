//
//  CacheBuildManager.swift
//  FileBrowserClient
//
//  Created by Vicky on 12/29/26.
//

import Foundation
import SwiftUI
import AVFoundation

final class CacheBuildManager: ObservableObject {
    static let shared = CacheBuildManager()

    @Published var isBuilding = false
    @Published var current = 0
    @Published var total = 0
    @Published var currentFile = ""
    @Published var progress: Double = 0

    private var cancelled = false
    private var files: [FileItem] = []
    private var baseRequest: Request?
    private var auth: AuthManager?
    private var extensionTypes: ExtensionTypes?

    func start(at path: String, baseRequest: Request, auth: AuthManager, extensionTypes: ExtensionTypes) {
        if isBuilding { return }
        self.baseRequest = baseRequest
        self.auth = auth
        self.extensionTypes = extensionTypes
        self.cancelled = false
        self.files = []
        self.isBuilding = true
        self.current = 0
        self.total = 0
        self.currentFile = "Scanning..."
        self.progress = 0
        collectMedia(at: path) { collected in
            self.files = collected
            self.total = collected.count
            self.currentFile = ""
            guard !collected.isEmpty else { self.isBuilding = false; return }
            self.processNext(index: 0)
        }
    }

    func cancel() {
        cancelled = true
        isBuilding = false
        currentFile = "Cancelled"
    }

    private func isMediaFile(_ file: FileItem) -> Bool {
        let name = file.name.lowercased()
        return extensionTypes?.thumbnailExtensions.contains { name.hasSuffix($0) } ?? false
    }

    private func isVideo(_ file: FileItem) -> Bool {
        let name = file.name.lowercased()
        return extensionTypes?.videoExtensions.contains { name.hasSuffix($0) } ?? false
    }

    private func fetchDirectory(at path: String, completion: @escaping ([FileItem]) -> Void) {
        guard let prepared = baseRequest?.prepare(pathComponents: ["api", "resources", path]) else {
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
                    } else if self.isMediaFile(item) {
                        collected.append(item)
                    }
                }
                group.leave()
            }
        }
        walk(path)
        group.notify(queue: .main) { completion(collected) }
    }

    private func processNext(index: Int) {
        guard !cancelled else { return }
        guard index < files.count else {
            isBuilding = false
            progress = 1.0
            currentFile = "Done"
            return
        }
        let file = files[index]
        current = index + 1
        currentFile = file.name
        progress = Double(index) / Double(files.count)

        if FileCache.shared.retrieve(for: auth?.serverURL ?? "", path: file.path, modified: file.modified, fileID: "thumb") != nil {
            processNext(index: index + 1)
            return
        }

        if isVideo(file) {
            guard let url = buildAPIURL(baseURL: auth?.serverURL ?? "", pathComponents: ["api", "raw", file.path], queryItems: [URLQueryItem(name: "inline", value: "true")]) else {
                processNext(index: index + 1); return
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
                        FileCache.shared.store(for: self.auth?.serverURL ?? "", data: data, path: file.path, modified: file.modified, fileID: "thumb")
                    }
                } catch { }
                DispatchQueue.main.async { if !self.cancelled { self.processNext(index: index + 1) } }
            }
        } else {
            guard let prepared = baseRequest?.prepare(pathComponents: ["api", "preview", "thumb", file.path], queryItems: [URLQueryItem(name: "inline", value: "true")], headers: [RequestHeader(key: "X-Auth", value: auth?.token ?? "")], timeout: RequestTimeout(request: Constants.thumbnailRequestTimeout, resource: Constants.thumbnailResourceTimeout)) else {
                processNext(index: index + 1); return
            }
            prepared.session.dataTask(with: prepared.request) { data, _, _ in
                if let data = data {
                    FileCache.shared.store(for: self.auth?.serverURL ?? "", data: data, path: file.path, modified: file.modified, fileID: "thumb")
                }
                DispatchQueue.main.async { if !self.cancelled { self.processNext(index: index + 1) } }
            }.resume()
        }
    }

    private func httpHeaders() -> [String: String] {
        var h = CustomHeaderStore.shared.merged(into: [:])
        h["X-Auth"] = auth?.token ?? ""
        return h
    }
}
