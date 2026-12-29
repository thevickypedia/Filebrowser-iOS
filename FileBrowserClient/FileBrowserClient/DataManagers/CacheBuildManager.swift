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

    struct Progress {
        var isBuilding: Bool = false
        var current: Int = 0
        var total: Int = 0
        var currentFile: String = ""
        var progress: Double = 0
    }

    @Published var progressMap: [String: Progress] = [:]

    private class Job {
        var cancelled = false
        var files: [FileItem] = []
        var baseRequest: Request?
        var auth: AuthManager?
        var extensionTypes: ExtensionTypes?
    }
    private var jobs: [String: Job] = [:]

    func progress(for path: String) -> Progress? { progressMap[path] }

    func isBuilding(_ path: String) -> Bool { progressMap[path]?.isBuilding == true }

    func start(at path: String, baseRequest: Request, auth: AuthManager, extensionTypes: ExtensionTypes) {
        if progressMap[path]?.isBuilding == true { return }
        let job = Job()
        job.baseRequest = baseRequest
        job.auth = auth
        job.extensionTypes = extensionTypes
        jobs[path] = job
        progressMap[path] = Progress(isBuilding: true, current: 0, total: 0, currentFile: "Scanning...", progress: 0)
        collectMedia(at: path, job: job) { collected in
            job.files = collected
            var p = self.progressMap[path] ?? Progress()
            p.total = collected.count
            p.currentFile = ""
            self.progressMap[path] = p
            guard !collected.isEmpty else {
                p.isBuilding = false
                self.progressMap[path] = p
                return
            }
            self.processNext(path: path, index: 0)
        }
    }

    func cancel(path: String) {
        jobs[path]?.cancelled = true
        var p = progressMap[path] ?? Progress()
        p.isBuilding = false
        p.currentFile = "Cancelled"
        progressMap[path] = p
    }

    private func isMediaFile(_ file: FileItem, ext: ExtensionTypes?) -> Bool {
        let name = file.name.lowercased()
        return ext?.thumbnailExtensions.contains { name.hasSuffix($0) } ?? false
    }

    private func isVideo(_ file: FileItem, ext: ExtensionTypes?) -> Bool {
        let name = file.name.lowercased()
        return ext?.videoExtensions.contains { name.hasSuffix($0) } ?? false
    }

    private func fetchDirectory(at path: String, baseRequest: Request, completion: @escaping ([FileItem]) -> Void) {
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

    private func collectMedia(at path: String, job: Job, completion: @escaping ([FileItem]) -> Void) {
        var collected: [FileItem] = []
        let group = DispatchGroup()
        func walk(_ p: String) {
            group.enter()
            fetchDirectory(at: p, baseRequest: job.baseRequest!) { items in
                for item in items {
                    if item.isDir {
                        walk(item.path.hasPrefix("/") ? item.path : "/" + item.path)
                    } else if self.isMediaFile(item, ext: job.extensionTypes) {
                        collected.append(item)
                    }
                }
                group.leave()
            }
        }
        walk(path)
        group.notify(queue: .main) { completion(collected) }
    }

    /// Processes the next uncached media file for a folder. Already-cached files are
    /// skipped with an iterative loop — never recursion, which overflowed the stack.
    private func processNext(path: String, index: Int) {
        guard let job = jobs[path], !job.cancelled, let auth = job.auth else { return }

        // Iterate (never recurse) until we find a file that needs work or run out.
        var index = index
        while index < job.files.count {
            let file = job.files[index]

            if FileCache.shared.exists(for: auth.serverURL, path: file.path,
                                       modified: file.modified, fileID: "thumb") {
                index += 1
                continue
            }

            if isVideo(file, ext: job.extensionTypes) {
                guard let url = buildAPIURL(baseURL: auth.serverURL, pathComponents: ["api", "raw", file.path], queryItems: [URLQueryItem(name: "inline", value: "true")]) else {
                    index += 1
                    continue
                }
                // Valid video file: kick off async generation and return.
                var p = progressMap[path] ?? Progress()
                p.current = index + 1
                p.currentFile = file.name
                p.progress = Double(index) / Double(job.files.count)
                progressMap[path] = p

                let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": httpHeaders(auth)])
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
                    DispatchQueue.main.async { if !job.cancelled { self.processNext(path: path, index: index + 1) } }
                }
                return
            }

            guard let prepared = job.baseRequest?.prepare(pathComponents: ["api", "preview", "thumb", file.path], queryItems: [URLQueryItem(name: "inline", value: "true")], headers: [RequestHeader(key: "X-Auth", value: auth.token)], timeout: RequestTimeout(request: Constants.thumbnailRequestTimeout, resource: Constants.thumbnailResourceTimeout)) else {
                index += 1
                continue
            }
            // Valid image file: kick off async request and return.
            var p = progressMap[path] ?? Progress()
            p.current = index + 1
            p.currentFile = file.name
            p.progress = Double(index) / Double(job.files.count)
            progressMap[path] = p

            prepared.session.dataTask(with: prepared.request) { data, response, _ in
                if let data = data, (response as? HTTPURLResponse)?.statusCode == 200 {
                    FileCache.shared.store(for: auth.serverURL, data: data, path: file.path, modified: file.modified, fileID: "thumb")
                }
                DispatchQueue.main.async { if !job.cancelled { self.processNext(path: path, index: index + 1) } }
            }.resume()
            return
        }

        // Reached the end of the list.
        var p = progressMap[path] ?? Progress()
        p.isBuilding = false
        p.current = job.files.count
        p.progress = 1.0
        p.currentFile = "Done"
        progressMap[path] = p
    }

    private func httpHeaders(_ auth: AuthManager) -> [String: String] {
        var h = CustomHeaderStore.shared.merged(into: [:])
        h["X-Auth"] = auth.token
        return h
    }
}
