import SwiftUI

struct SearchView: View {
    @ObservedObject var model: SearchViewModel
    @ObservedObject var updater: UpdateChecker
    @State private var showsSearchFilters = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            VStack(spacing: 0) {
                if model.shouldShowPermissionOnboarding {
                    PermissionOnboardingView(
                        paths: model.permissionWarningPaths,
                        onOpenSettings: openFullDiskAccessSettings,
                        onIgnore: model.ignoreCurrentPermissionWarnings,
                    onSkip: model.skipPermissionOnboarding
                )
                Divider()
                    .overlay(FindraPalette.separator(colorScheme))
                }
                toolbar
                Divider()
                    .overlay(FindraPalette.separator(colorScheme))
                ResultsView(
                    model: model,
                    actions: ResultActions(open: model.openSelected, reveal: model.revealSelected, copyPath: model.copySelectedPath)
                )
                Divider()
                    .overlay(FindraPalette.separator(colorScheme))
                StatusBarView(model: model, updater: updater)
            }
            .background(FindraPalette.windowBackground(colorScheme))
        }
        .background(FindraPalette.windowBackground(colorScheme))
        .task {
            model.startStatusSubscription()
            model.refreshStatus()
            await model.runSearch()
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(model.searchPlaceholder, text: $model.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16))
                        .onSubmit { model.openSelected() }
                        .onChange(of: model.query) { model.searchDebounced() }
                    if !model.query.isEmpty {
                        Button { model.query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear search")
                        .accessibilityLabel("Clear search")
                    }
                    if model.isSearching || model.isIndexing {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(8)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))

                Button { showsSearchFilters.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        if hasSearchFilters { Text("\(activeFilterCount)").monospacedDigit() }
                    }
                    .foregroundStyle(hasSearchFilters ? Color.accentColor : .secondary)
                }
                .help("Search filters")
                .accessibilityLabel("Search filters")
                .popover(isPresented: $showsSearchFilters) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Case sensitive", isOn: $model.caseSensitive)
                        Toggle("Exact name", isOn: $model.exactName)
                        Toggle("Pinyin", isOn: $model.pinyin)
                        Toggle("Regular expression", isOn: $model.regex)
                        Divider()
                        TextField("Path starts with", text: $model.pathFilter)
                        TextField("Extensions, e.g. swift,md", text: $model.extensionFilter)
                        Button("Reset filters", action: resetFilters).disabled(!hasSearchFilters)
                    }
                    .textFieldStyle(.roundedBorder)
                    .padding()
                    .frame(width: 300)
                }
                Button(action: model.rebuildSelectedIndexPath) { Image(systemName: "arrow.clockwise") }
                    .help("Rebuild selected index")
                    .accessibilityLabel("Rebuild selected index")
                    .disabled(model.selectedIndexPath == nil && model.stats?.watchStatus.first == nil)
                Button(action: model.revealSelected) { Image(systemName: "folder") }
                    .help("Reveal in Finder (⌘R)")
                    .accessibilityLabel("Reveal in Finder")
                    .disabled(model.selectedEntry == nil)
                    .keyboardShortcut("r", modifiers: .command)
            }
            .controlSize(.small)
            if hasSearchFilters {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if model.caseSensitive { filterPill("Case") { model.caseSensitive = false } }
                        if model.exactName { filterPill("Exact") { model.exactName = false } }
                        if model.pinyin { filterPill("Pinyin") { model.pinyin = false } }
                        if model.regex { filterPill("Regex") { model.regex = false } }
                        if !model.pathFilter.isEmpty { filterPill("Path: \(model.pathFilter)") { model.pathFilter = "" } }
                        if !model.extensionFilter.isEmpty { filterPill("Ext: \(model.extensionFilter)") { model.extensionFilter = "" } }
                        if model.selectedFileType != .all { filterPill(model.selectedFileType.title) { model.selectedFileType = .all } }
                        Button("Clear", action: resetFilters).buttonStyle(.plain)
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(FindraPalette.toolbar(colorScheme))
    }

    private func filterPill(_ title: String, clear: @escaping () -> Void) -> some View {
        Button(action: clear) {
            HStack(spacing: 4) {
                Text(title).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 8, weight: .semibold))
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Clear \(title)")
    }

    private var activeFilterCount: Int {
        [model.caseSensitive, model.exactName, model.pinyin, model.regex,
         !model.pathFilter.isEmpty, !model.extensionFilter.isEmpty, model.selectedFileType != .all]
            .filter { $0 }.count
    }

    private var hasSearchFilters: Bool { activeFilterCount > 0 }

    private func resetFilters() {
        model.caseSensitive = false
        model.exactName = false
        model.pinyin = false
        model.regex = false
        model.pathFilter = ""
        model.extensionFilter = ""
        model.selectedFileType = .all
    }

    private func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}

private struct PermissionOnboardingView: View {
    let paths: [WatchStatus]
    let onOpenSettings: () -> Void
    let onIgnore: () -> Void
    let onSkip: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Some indexed paths need permission")
                    .font(.headline)
                Text(paths.map(\.path).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Open Settings", action: onOpenSettings)
            Button("Don't warn for these", action: onIgnore)
            Button("Dismiss", action: onSkip)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(FindraPalette.toolbar(colorScheme))
    }
}

private struct ResultActions {
    let open: () -> Void
    let reveal: () -> Void
    let copyPath: () -> Void
}

private struct SidebarView: View {
    @ObservedObject var model: SearchViewModel
    @State private var selectedItem: String?

    var body: some View {
        List(selection: Binding<String?>(
            get: { selectedItem ?? "type:\(model.selectedFileType.rawValue)" },
            set: { value in
                selectedItem = value
                guard let value else { return }
                if value.hasPrefix("type:"), let type = FileTypeFilter(rawValue: String(value.dropFirst(5))) {
                    model.selectedFileType = type
                } else if value.hasPrefix("index:") {
                    model.selectedIndexPath = String(value.dropFirst(6))
                } else if value.hasPrefix("exclude:") {
                    model.selectedExcludedPath = String(value.dropFirst(8))
                }
            }
        )) {
            Section("File types") {
                ForEach(FileTypeFilter.allCases, id: \.self) { type in
                    Button {
                        selectedItem = "type:\(type.rawValue)"
                        model.selectedFileType = type
                    } label: {
                        Label(type.title, systemImage: type.systemImage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .tag("type:\(type.rawValue)")
                }
            }

            Section {
                if let paths = model.stats?.watchStatus, !paths.isEmpty {
                    ForEach(paths, id: \.path) { item in
                        Button {
                            selectedItem = "index:\(item.path)"
                            model.selectedIndexPath = item.path
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder").frame(width: 18)
                                Text(SearchViewModel.abbreviatedPath(item.path))
                                    .lineLimit(1)
                                if !item.live {
                                    Image(systemName: "clock.badge.exclamationmark")
                                        .foregroundStyle(.orange)
                                        .help("This path is not currently receiving live filesystem events.")
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(item.path)
                        .tag("index:\(item.path)")
                    }
                } else {
                    Text("No indexed paths reported")
                        .foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Indexed paths")
                    Spacer()
                    Button {
                        model.promptForIndexPath()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Type an index path")
                    Button {
                        model.chooseIndexPath()
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Choose a folder to index")
                    Button {
                        model.removeSelectedIndexPath()
                    } label: {
                        Image(systemName: "minus")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove selected index path")
                    .disabled(model.selectedIndexPath == nil)
                }
            }

            Section {
                if model.excludedPaths.isEmpty {
                    Text("No excluded paths")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.excludedPaths, id: \.self) { path in
                        Button {
                            selectedItem = "exclude:\(path)"
                            model.selectedExcludedPath = path
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "nosign")
                                    .frame(width: 18)
                                    .foregroundStyle(.secondary)
                                Text(SearchViewModel.abbreviatedPath(path))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(path)
                        .tag("exclude:\(path)")
                    }
                }
            } header: {
                HStack {
                    Text("Excluded paths")
                    Spacer()
                    Button {
                        model.promptForExcludedPath()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Type an excluded path")
                    Button {
                        model.chooseExcludedPath()
                    } label: {
                        Image(systemName: "folder.badge.minus")
                    }
                    .buttonStyle(.borderless)
                    .help("Choose a file or folder to exclude")
                    Button {
                        model.removeSelectedExcludedPath()
                    } label: {
                        Image(systemName: "minus")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove selected excluded path")
                    .disabled(model.selectedExcludedPath == nil && model.excludedPaths.isEmpty)
                }
            }
        }
        .navigationTitle("Findra")
        .listStyle(.sidebar)
        .onChange(of: model.selectedFileType) {
            selectedItem = "type:\(model.selectedFileType.rawValue)"
        }
    }
}

private struct ResultsView: View {
    @ObservedObject var model: SearchViewModel
    let actions: ResultActions
    @Environment(\.colorScheme) private var colorScheme

    private var selection: Binding<UInt64?> {
        Binding(
            get: { model.selectedEntry?.id },
            set: { id in model.selectedEntry = model.entries.first { $0.id == id } }
        )
    }

    private var sortOrder: Binding<[FileEntrySortComparator]> {
        Binding(get: { model.tableSortOrder }, set: { model.tableSortOrder = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            Table(model.entries, selection: selection, sortOrder: sortOrder) {
                TableColumn("Name", sortUsing: FileEntrySortComparator(field: .name)) { entry in
                    Label(entry.name, systemImage: symbol(for: entry.kind))
                        .lineLimit(1)
                        .onAppear {
                            model.ensureOwnerLoaded(for: entry)
                            model.loadNextPageIfNeeded(current: entry)
                        }
                }
                .width(min: 160, ideal: 260)
                TableColumn("Path", sortUsing: FileEntrySortComparator(field: .path)) { entry in
                    Text(entry.path ?? "")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .width(min: 200, ideal: 360)
                TableColumn("Size", sortUsing: FileEntrySortComparator(field: .size)) { entry in
                    Text(entry.kind == .directory ? "-" : SearchViewModel.byteString(entry.size))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 65, ideal: 86)
                TableColumn("Modified", sortUsing: FileEntrySortComparator(field: .modTime)) { entry in
                    Text(SearchViewModel.dateString(entry.modifiedAt)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 120, ideal: 170)
                TableColumn("Created", sortUsing: FileEntrySortComparator(field: .cTime)) { entry in
                    Text(SearchViewModel.dateString(entry.createdAt)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 120, ideal: 170)
                TableColumn("Owner", sortUsing: FileEntrySortComparator(field: .owner)) { entry in
                    Text(model.owner(for: entry))
                        .foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 120)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .controlSize(.small)
            .font(.callout)
            .contextMenu(forSelectionType: UInt64.self) { ids in
                if let id = ids.first {
                    Button("Open") {
                        selection.wrappedValue = id
                        actions.open()
                    }
                    Button("Reveal in Finder") {
                        selection.wrappedValue = id
                        actions.reveal()
                    }
                    Button("Copy Path") {
                        selection.wrappedValue = id
                        actions.copyPath()
                    }
                }
            } primaryAction: { ids in
                guard let id = ids.first else { return }
                selection.wrappedValue = id
                actions.open()
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard press.modifiers.isEmpty else { return .ignored }
                if press.key == .downArrow {
                    model.selectNext()
                } else {
                    model.selectPrevious()
                }
                return .handled
            }
            .onKeyPress(.return) {
                actions.open()
                return .handled
            }
            .onKeyPress("c", phases: .down) { press in
                guard press.modifiers == .command else { return .ignored }
                actions.copyPath()
                return .handled
            }
            .overlay {
                if model.entries.isEmpty {
                    ContentUnavailableView {
                        Label("No files to show yet", systemImage: "tray")
                    } description: {
                        Text(model.emptyResultsMessage)
                    }
                }
            }
        }
        .background(FindraPalette.surface(colorScheme))
    }

    private func symbol(for kind: EntryKind) -> String {
        switch kind {
        case .file: "doc"
        case .directory: "folder"
        case .symlink: "arrow.triangle.branch"
        }
    }
}

private struct StatusBarView: View {
    @ObservedObject var model: SearchViewModel
    @ObservedObject var updater: UpdateChecker
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack {
            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if let compatibility = model.compatibilityMessage {
                Label(compatibility, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                Label(model.resultSummary, systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            if model.isLoadingNextPage {
                ProgressView().controlSize(.mini)
                Text("Loading more").foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(action: model.revealIndexDatabase) { Text(model.indexStoreSummary) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(model.indexStoreHelp)

            Spacer()
            switch updater.state {
            case .available(let update):
                Button {
                    Task { await updater.downloadUpdate() }
                } label: {
                    Label("Update v\(update.version)", systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Download and install Findra v\(update.version)")
            case .downloading(let update, let progress):
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(progress.map { "Downloading v\(update.version) (\(Int(($0 * 100).rounded()))%)" } ?? "Downloading v\(update.version)...")
                        .foregroundStyle(.secondary)
                }
            case .readyToInstall(let update, _):
                Button {
                    updater.restartAndInstall()
                } label: {
                    Label("Restart to Update v\(update.version)", systemImage: "arrow.clockwise.circle.fill")
                        .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
                .help("Restart Findra to replace with v\(update.version)")
            default:
                EmptyView()
            }
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(nsColor: model.daemonStatus.color))
                    .frame(width: 8, height: 8)
                Text("\(model.daemonStatus.label) · \(model.versionSummary)")
            }
            .foregroundStyle(.secondary)
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(FindraPalette.statusBar(colorScheme))
    }
}
