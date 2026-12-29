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

    let baseRequest: Request
    let title: String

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

    var body: some View {
        NavigationStack {
            VStack {
                HStack {
                    Button(action: {
                        if !sheetPathStack.isEmpty {
                            sheetPathStack.removeLast()
                            viewModel.getFiles(baseRequest: baseRequest, at: currentSheetPath, modifySheet: true)
                        }
                    }) {
                        HStack {
                            Image(systemName: "chevron.left")
                            Text("Back")
                        }
                    }
                    .foregroundColor(sheetPathStack.isEmpty ? .gray : .primary)
                    .disabled(sheetPathStack.isEmpty)

                    Spacer()

                    Button(action: {
                        sheetPathStack.removeAll()
                        viewModel.getFiles(baseRequest: baseRequest, at: "/", modifySheet: true)
                    }) {
                        VStack {
                            Image(systemName: "house")
                            Text("Home")
                        }
                    }

                    Spacer()

                    Button(action: {
                        // Build action to be implemented later
                    }) {
                        HStack {
                            Text("Build").bold()
                            Image(systemName: "hammer")
                        }
                    }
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
                    if dirs.isEmpty {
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
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: ViewStyle.listIconSize, height: ViewStyle.listIconSize)
                                            .foregroundColor(Color(red: 0.2, green: 0.6, blue: 0.9))
                                        Text(file.name)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .foregroundColor(.gray)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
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
