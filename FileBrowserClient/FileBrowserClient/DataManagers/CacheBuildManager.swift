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
        var existingKeys: Set<String> = []
        var lock = NSLock()
        var completedCount = 0
        var activeCount = 0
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
        job.existingKeys = FileCache.shared.allCacheKeys()
        jobs[path] = job
        
        progressMap[path] = Progress(isBuilding: true, current: 0, total: 0, currentFile: "Scanning...", progress: 0)
        
        collectMedia(at: path, job: job) { collected in
            job.files = collected
            self.updateProgress(path: path, current: 0, total: collected.count, file: "")
            
            guard !collected.isEmpty else {
                self.finish(path: path)
                return
            }
            
            // Start concurrent downloads up to the limit
            self.dispatchNext(path: path)
        }
    }

    func cancel(path: String) {
        jobs[path]?.cancelled = true
        finish(path: path, label: "Cancelled")
    }

    private func dispatchNext(path: String) {
        guard let job = jobs[path], !job.cancelled else { return }
        
        job.lock.lock()
        let max = Constants.maxConcurrentThumbnailRender
        while job.activeCount < max && (job.completedCount + job.activeCount) < job.files.count {
            let index = job.completedCount + job.activeCount
            job.activeCount += 1
            let file = job.files[index]
            job.lock.unlock()
            
            processFile(file, at: path, index: index)
            
            job.lock.lock()
        }
        job.lock.unlock()
    }

    private func processFile(_ file: FileItem, at path: String, index: Int) {
        guard let job = jobs[path], !job.cancelled else { return }
        
        let auth = job.auth!
        let key = FileCache.shared.cacheKey(path: file.path, modified: file.modified, fileID: "thumb")
        
        if job.existingKeys.contains(key) {
            self.handleCompletion(path: path, file: file, index: index)
            return
        }

        if isVideo(file, ext: job.extensionTypes) {
            generateVideoThumbnail(file, at: path, index: index, job: job)
        } else {
            downloadImageThumbnail(file, at: path, index: index, job: job)
        }
    }

    private func handleCompletion(path: String, file: FileItem, index: Int) {
        guard let job = jobs[path] else { return }
        
        job.lock.lock()
        job.completedCount += 1
        job.activeCount -= 1
        let count = job.completedCount
        let total = job.files.count
        job.lock.unlock()
        
        DispatchQueue.main.async {
            self.updateProgress(path: path, current: count, total: total, file: file.name)
            if count >= total {
                self.finish(path: path)
            } else {
                self.dispatchNext(path: path)
            }
        }
    }

    private func updateProgress(path: String, current: Int, total: Int, file: String) {
        var p = progressMap[path] ?? Progress()
        p.current = current
        p.total = total
        p.currentFile = file
        p.progress = total > 0 ? Double(current) / Double(total) : 0
        progressMap[path] = p
    }

    private func finish(path: String, label: String = "Done") {
        var p = progressMap[path] ?? Progress()
        p.isBuilding = false
        p.currentFile = label
        progressMap[path] = p
    }

    private func generateVideoThumbnail(_ file: FileItem, at path: String, index: Int, job: Job) {
        let auth = job.auth!
        guard let url = buildAPIURL(baseURL: auth.serverURL, pathComponents: ["api", "raw", file.path], queryItems: [URLQueryItem(name: "inline", value: "true")]) else {
            handleCompletion(path: path, file: file, index: index); return
        }
        
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": httpHeaders(auth)])
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: Constants.maxThumbnailSize, height: Constants.maxThumbnailSize)
        let time = CMTime(seconds: 1, preferredTimescale: 600)
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let cg = try gen.copyCGImage(at: time, actualTime: nil)
                let ui = UIImage(cgImage: cg)
                if let data = ui.jpegData(compressionQuality: Constants.thumbnailQuality) {
                    FileCache.shared.store(for: auth.serverURL, data: data, path: file.path, modified: file.modified, fileID: "thumb")
                }
            } catch { }
            self.handleCompletion(path: path, file: file, index: index)
        }
    }

    private func downloadImageThumbnail(_ file: FileItem, at path: String, index: Int, job: Job) {
        let auth = job.auth!
        guard let prepared = job.baseRequest?.prepare(
            pathComponents: ["api", "preview", "thumb", file.path],
            queryItems: [URLQueryItem(name: "inline", value: "true")],
            headers: [RequestHeader(key: "X-Auth", value: auth.token)],
            timeout: RequestTimeout(request: Constants.thumbnailRequestTimeout, resource: Constants.thumbnailResourceTimeout)
        ) else {
            handleCompletion(path: path, file: file, index: index); return
        }
        
        prepared.session.dataTask(with: prepared.request) { data, response, _ in
            if let data = data, (response as? HTTPURLResponse)?.statusCode == 200 {
                // Downsample image thumbnails to match RemoteThumbnail behavior & quality constants
                if let img = self.downsampleImage(data: data, maxDimension: Constants.maxThumbnailSize),
                   let compressed = img.jpegData(compressionQuality: Constants.thumbnailQuality) {
                    FileCache.shared.store(for: auth.serverURL, data: compressed, path: file.path, modified: file.modified, fileID: "thumb")
                }
            }
            self.handleCompletion(path: path, file: file, index: index)
        }.resume()
    }

    private func downsampleImage(data: Data, maxDimension: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let downsampleOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func isMediaFile(_ file: FileItem, ext: ExtensionTypes?) -> Bool {
        let name = file.name.lowercased()
        return ext?.thumbnailExtensions.contains { name.hasSuffix($0) } ?? false
    }

    private func isVideo(_ file: FileItem, ext: ExtensionTypes?) -> Bool {
        let name = file.name.lowercased()
        return ext?.videoExtensions.contains { name.hasSuffix($0) } ?? false
    }

    private func collectMedia(at path: String, job: Job, completion: @escaping ([FileItem]) -> Void) {
        var collected: [FileItem] = []
        let group = DispatchGroup()
        func walk(_ p: String) {
            group.enter()
            guard let prepared = job.baseRequest?.prepare(pathComponents: ["api", "resources", p]) else {
                group.leave(); return
            }
            prepared.session.dataTask(with: prepared.request) { data, _, _ in
                if let data = data, let result = try? JSONDecoder().decode(ResourceResponse.self, from: data) {
                    for item in result.items {
                        if item.isDir {
                            walk(item.path.hasPrefix("/") ? item.path : "/" + item.path)
                        } else if self.isMediaFile(item, ext: job.extensionTypes) {
                            collected.append(item)
                        }
                    }
                }
                group.leave()
            }.resume()
        }
        walk(path)
        group.notify(queue: .main) { completion(collected) }
    }

    private func httpHeaders(_ auth: AuthManager) -> [String: String] {
        var h = CustomHeaderStore.shared.merged(into: [:])
        h["X-Auth"] = auth.token
        return h
    }
}
