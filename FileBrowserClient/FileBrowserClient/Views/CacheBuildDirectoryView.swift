//
//  CacheBuildDirectoryView.swift
//  FileBrowserClient
//
//  Created by Vicky on 12/29/26.
//

import SwiftUI

struct CacheBuildDirectoryView: View {
    @EnvironmentObject var auth: AuthManager
    @EnvironmentObject var viewModel: FileListViewModel
    @ObservedObject private var manager = CacheBuildManager.shared

    let baseRequest: Request
    let title: String
    let extensionTypes: ExtensionTypes
    let advancedSettings: AdvancedSettings

    @State private var sheetPathStack: [FileItem] = []

    private var currentSheetPath: String {
        if sheetPathStack.isEmpty { return "/" }
        var path = "/"
        for item in sheetPathStack {
            if path != "/" { path += "/" }
            path += item.name
        }
        return path
    }

    private var buildingNow: Bool { manager.isBuilding(currentSheetPath) }

    private func folderPath(of file: FileItem) -> String {
        currentSheetPath == "/" ? "/" + file.name : currentSheetPath + "/" + file.name
    }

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

                        Button(action: { CacheBuildManager.shared.start(at: currentSheetPath, baseRequest: baseRequest, auth: auth, extensionTypes: extensionTypes) }) {
                            HStack { Text("Build").bold(); Image(systemName: "hammer") }
                        }
                        .disabled(buildingNow)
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
                                            if let prog = manager.progress(for: folderPath(of: file)) {
                                                Text("\(prog.current)/\(prog.total)")
                                                    .font(.caption)
                                                    .foregroundColor(prog.isBuilding ? .blue : .gray)
                                            }
                                            Image(systemName: "chevron.right").foregroundColor(.gray)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                if manager.isBuilding(currentSheetPath) {
                    VStack(spacing: 12) {
                        ProgressView(value: manager.progress(for: currentSheetPath)?.progress ?? 0, total: 1.0)
                            .progressViewStyle(.linear)
                            .frame(width: 260)
                        Text("\(manager.progress(for: currentSheetPath)?.current ?? 0)/\(manager.progress(for: currentSheetPath)?.total ?? 0)")
                            .font(.caption)
                        Text(manager.progress(for: currentSheetPath)?.currentFile ?? "")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Button("Cancel", role: .destructive) {
                            CacheBuildManager.shared.cancel(path: currentSheetPath)
                        }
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
}
