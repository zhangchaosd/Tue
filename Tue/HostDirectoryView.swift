import SwiftUI
import UniformTypeIdentifiers

struct HostDirectoryView: View {
    @Environment(HostStore.self) private var store
    @Environment(TueStorageBootstrap.self) private var bootstrap
    @Environment(CopyFeedbackState.self) private var copyFeedback
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var selectedLabelIDs: Set<UUID> = []
    @State private var query = ""
    @State private var sheet: HostSheet?
    @State private var isExportingProfile = false
    @State private var isImportingProfile = false
    @State private var exportDocument = ProfileJSONDocument()
    @State private var transferAlert: ProfileTransferAlert?
    @State private var pendingDeleteHostIDs: [UUID] = []
    @State private var isConfirmingProfileDelete = false
    @State private var selectedHostID: UUID?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        navigationContainer
            .hostSheets(sheet: $sheet)
            .fileExporter(
                isPresented: $isExportingProfile,
                document: exportDocument,
                contentType: .json,
                defaultFilename: exportDefaultFilename,
                onCompletion: handleExportResult
            )
            .fileImporter(
                isPresented: $isImportingProfile,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false,
                onCompletion: handleImportResult
            )
            .alert(item: $transferAlert) { alert in
                Alert(
                    title: Text(verbatim: alert.title),
                    message: Text(verbatim: alert.message),
                    dismissButton: .default(Text("OK"))
                )
            }
            .alert("Delete Host", isPresented: isConfirmingHostDelete) {
                Button("Delete", role: .destructive) {
                    deletePendingHosts()
                }

                Button("Cancel", role: .cancel) {
                    pendingDeleteHostIDs = []
                }
            } message: {
                Text(verbatim: hostDeleteMessage)
            }
            .alert("Delete Profile", isPresented: $isConfirmingProfileDelete) {
                Button("Delete", role: .destructive) {
                    deleteCurrentProfile()
                }

                Button("Cancel", role: .cancel) {}
            } message: {
                Text(verbatim: profileDeleteMessage)
            }
            .task {
                if bootstrap.consumePendingSettingsReopen() {
                    sheet = .settings
                }
                #if DEBUG
                applyScreenshotScene()
                #endif
            }
    }

    @ViewBuilder
    private var navigationContainer: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarRoot
                .navigationSplitViewColumnWidth(min: 340, ideal: 380, max: 440)
        } detail: {
            NavigationStack {
                Group {
                    if let selectedHostID, store.host(id: selectedHostID) != nil {
                        HostDetailView(hostID: selectedHostID)
                            .id(selectedHostID)
                    } else {
                        ContentUnavailableView {
                            Label("Select a Host", systemImage: "server.rack")
                        } description: {
                            Text("Choose a host from the list to view and copy its details.")
                        }
                    }
                }
                .navigationDestination(for: UUID.self) { hostID in
                    HostDetailView(hostID: hostID)
                }
            }
        }
        .onAppear {
            selectInitialHostIfRegular()
        }
        .onChange(of: horizontalSizeClass) { _, _ in
            selectInitialHostIfRegular()
        }
        .onChange(of: store.currentProfile?.id) { _, _ in
            if horizontalSizeClass == .regular {
                selectedHostID = store.currentProfile?.hosts.first?.id
            } else {
                selectedHostID = nil
            }
        }
        .onChange(of: store.profiles) { _, _ in
            if let selectedHostID, store.host(id: selectedHostID) == nil {
                self.selectedHostID = nil
            }
        }
    }

    private func selectInitialHostIfRegular() {
        guard horizontalSizeClass == .regular, selectedHostID == nil else { return }
        selectedHostID = store.currentProfile?.hosts.first?.id
    }

    private var sidebarRoot: some View {
        HostDirectoryContentView(
            selectedLabelIDs: $selectedLabelIDs,
            query: $query,
            sheet: $sheet,
            selectedHostID: $selectedHostID,
            pendingDeleteHostIDs: $pendingDeleteHostIDs,
            isConfirmingProfileDelete: $isConfirmingProfileDelete,
            isImportingProfile: $isImportingProfile,
            onExportProfile: exportCurrentProfile,
            onOpenHost: openHost
        )
    }

    private func openHost(_ hostID: UUID) {
        selectedHostID = hostID
    }

    #if DEBUG
    private func applyScreenshotScene() {
        guard let scene = ScreenshotScene.current, let profile = store.currentProfile else { return }
        let firstHost = profile.hosts.first
        switch scene {
        case .list:
            if horizontalSizeClass != .regular {
                selectedHostID = nil
            }
        case .detail:
            if let firstHost {
                openHost(firstHost.id)
            }
        case .filter:
            selectedLabelIDs = [HostGroup.testingID]
        case .search:
            query = "prod"
        case .editor:
            if let firstHost {
                sheet = .editHost(hostID: firstHost.id)
            }
        case .labels:
            sheet = .editGroups(profileID: profile.id)
        }
    }
    #endif

    private var exportDefaultFilename: String {
        guard let profile = store.currentProfile else { return "profile.json" }
        return "\(safeFilename(profile.name))-profile.json"
    }

    private var isConfirmingHostDelete: Binding<Bool> {
        Binding {
            !pendingDeleteHostIDs.isEmpty
        } set: { isPresented in
            if !isPresented {
                pendingDeleteHostIDs = []
            }
        }
    }

    private var hostDeleteMessage: String {
        let hostnames = pendingDeleteHostIDs.compactMap { store.host(id: $0)?.hostname }
        if pendingDeleteHostIDs.count == 1, let hostname = hostnames.first {
            return String(localized: "Delete “\(hostname)”? This can’t be undone.")
        }
        return String(localized: "Delete \(pendingDeleteHostIDs.count) selected hosts? This can’t be undone.")
    }

    private var profileDeleteMessage: String {
        guard let profile = store.currentProfile else { return "" }
        return String(localized: "Delete “\(profile.name)” and its \(profile.hosts.count) hosts? This can’t be undone.")
    }

    private func deletePendingHosts() {
        let hostIDs = pendingDeleteHostIDs
        pendingDeleteHostIDs = []
        if let selectedHostID, hostIDs.contains(selectedHostID) {
            self.selectedHostID = nil
        }
        hostIDs.forEach { store.deleteHost(id: $0) }
    }

    private func deleteCurrentProfile() {
        guard let profile = store.currentProfile else { return }
        selectedHostID = nil
        selectedLabelIDs = []
        query = ""
        store.deleteProfile(id: profile.id)
    }

    private func exportCurrentProfile() {
        guard let profile = store.currentProfile else { return }

        do {
            exportDocument = try ProfileJSONDocument(profile: profile)
            isExportingProfile = true
        } catch {
            transferAlert = ProfileTransferAlert(title: String(localized: "Export Failed"), message: error.localizedDescription)
        }
    }

    private func handleExportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            transferAlert = ProfileTransferAlert(
                title: String(localized: "Profile Exported"),
                message: String(localized: "The JSON file was saved to the selected location.")
            )
        case .failure(let error):
            guard !isUserCancellation(error) else { return }
            transferAlert = ProfileTransferAlert(title: String(localized: "Export Failed"), message: error.localizedDescription)
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importProfile(from: url)
        case .failure(let error):
            guard !isUserCancellation(error) else { return }
            transferAlert = ProfileTransferAlert(title: String(localized: "Import Failed"), message: error.localizedDescription)
        }
    }

    private func importProfile(from url: URL) {
        let canAccess = url.startAccessingSecurityScopedResource()
        defer {
            if canAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url)
            let profile = try store.importProfile(from: data)
            selectedLabelIDs = []
            query = ""
            selectedHostID = horizontalSizeClass == .regular ? profile.hosts.first?.id : nil
            transferAlert = ProfileTransferAlert(
                title: String(localized: "Profile Imported"),
                message: String(localized: "“\(profile.name)” was added with \(profile.hosts.count) hosts.")
            )
        } catch {
            transferAlert = ProfileTransferAlert(title: String(localized: "Import Failed"), message: error.localizedDescription)
        }
    }

    private func safeFilename(_ name: String) -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let components = trimmedName
            .components(separatedBy: invalidCharacters)
            .filter { !$0.isEmpty }
        return components.joined(separator: "-").isEmpty ? "profile" : components.joined(separator: "-")
    }

    private func isUserCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.Code.userCancelled.rawValue
    }
}

private struct HostDirectoryContentView: View {
    @Environment(HostStore.self) private var store
    @Environment(CopyFeedbackState.self) private var copyFeedback
    @Environment(\.editMode) private var editMode

    @Binding var selectedLabelIDs: Set<UUID>
    @Binding var query: String
    @Binding var sheet: HostSheet?
    @Binding var selectedHostID: UUID?
    @Binding var pendingDeleteHostIDs: [UUID]
    @Binding var isConfirmingProfileDelete: Bool
    @Binding var isImportingProfile: Bool

    let onExportProfile: () -> Void
    let onOpenHost: (UUID) -> Void

    var body: some View {
        Group {
            if let profile = store.currentProfile {
                directoryContent(for: profile)
            } else {
                ContentUnavailableView("No Profiles", systemImage: "person.crop.square")
            }
        }
        .navigationTitle("Hosts")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                profileMenu
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if selectedLabelIDs.count == 1 && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    EditButton()
                }

                Menu {
                    Button {
                        if let profileID = store.currentProfile?.id {
                            sheet = .renameProfile(profileID: profileID)
                        }
                    } label: {
                        Label("Rename Profile", systemImage: "pencil")
                    }

                    Button {
                        if let profileID = store.currentProfile?.id {
                            sheet = .editGroups(profileID: profileID)
                        }
                    } label: {
                        Label("Edit Labels", systemImage: "tag")
                    }

                    Button(action: onExportProfile) {
                        Label("Export Profile", systemImage: "square.and.arrow.up")
                    }

                    Divider()

                    Button {
                        sheet = .settings
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }

                    if store.profiles.count > 1 {
                        Divider()

                        Button(role: .destructive) {
                            isConfirmingProfileDelete = true
                        } label: {
                            Label("Delete Profile", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
                .disabled(store.currentProfile == nil)

                Button {
                    if let profileID = store.currentProfile?.id {
                        sheet = .addHost(profileID: profileID)
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Host")
                .keyboardShortcut("n", modifiers: .command)
                .disabled(store.currentProfile == nil)
            }
        }
    }

    @ViewBuilder
    private func directoryContent(for profile: HostProfile) -> some View {
        let groups = store.groups(in: profile.id)
        let hosts = store.hosts(in: profile.id, matchingLabelIDs: selectedLabelIDs, query: query)
        let selectedLabelID = selectedLabelIDs.first
        let canMoveHosts = selectedLabelIDs.count == 1 && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let groupCounts = Dictionary(
            groups.map { group in
                (group.id, profile.hosts.filter { $0.groupIDs.contains(group.id) }.count)
            },
            uniquingKeysWith: { first, _ in first }
        )

        VStack(spacing: 0) {
            HostLabelFilterBar(groups: groups, counts: groupCounts, selection: $selectedLabelIDs)
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .background(Color(.systemGroupedBackground))

            hostsList(
                profile: profile,
                hosts: hosts,
                selectedLabelID: selectedLabelID,
                canMoveHosts: canMoveHosts
            )
        }
        .searchable(text: $query, prompt: Text("Search hosts"))
        .onChange(of: profile.id) { _, _ in
            selectedLabelIDs = []
            editMode?.wrappedValue = .inactive
        }
        .onChange(of: groups) { _, nextGroups in
            let validLabelIDs = Set(nextGroups.map(\.id))
            let nextSelection = selectedLabelIDs.intersection(validLabelIDs)
            if nextSelection != selectedLabelIDs {
                selectedLabelIDs = nextSelection
                editMode?.wrappedValue = .inactive
            }
        }
        .onChange(of: selectedLabelIDs) { _, _ in
            editMode?.wrappedValue = .inactive
        }
        .onChange(of: query) { _, _ in
            editMode?.wrappedValue = .inactive
        }
    }

    @ViewBuilder
    private func hostsList(
        profile: HostProfile,
        hosts: [HostRecord],
        selectedLabelID: UUID?,
        canMoveHosts: Bool
    ) -> some View {
        List(selection: $selectedHostID) {
            listSections(profile: profile, hosts: hosts, selectedLabelID: selectedLabelID, canMoveHosts: canMoveHosts)
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func listSections(
        profile: HostProfile,
        hosts: [HostRecord],
        selectedLabelID: UUID?,
        canMoveHosts: Bool
    ) -> some View {
        if hosts.isEmpty {
            Section {
                emptyState(profileID: profile.id)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        } else {
            Section {
                ForEach(hosts) { host in
                    hostRow(for: host, profileID: profile.id)
                        .tag(host.id)
                        .contextMenu {
                            hostContextMenu(for: host)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            if let account = host.accounts.first {
                                Button {
                                    copyFeedback.copy(host.sshCommand(for: account), label: String(localized: "SSH Command"))
                                } label: {
                                    Label("SSH", systemImage: "terminal")
                                }
                                .tint(.accentColor)
                            }

                            Button {
                                copyFeedback.copy(host.ipAddress, label: String(localized: "IP Address"))
                            } label: {
                                Label("IP", systemImage: "network")
                            }
                            .tint(.indigo)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDeleteHostIDs = [host.id]
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }

                            Button {
                                sheet = .editHost(hostID: host.id)
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            .tint(.orange)
                        }
                }
                .onDelete { offsets in
                    pendingDeleteHostIDs = offsets.map { hosts[$0].id }
                }
                .onMove { source, destination in
                    guard canMoveHosts, let selectedLabelID else { return }
                    store.moveHosts(in: profile.id, groupID: selectedLabelID, hosts: hosts, from: source, to: destination)
                }
                .moveDisabled(!canMoveHosts)
            } header: {
                HStack {
                    Text(sectionTitle(shownCount: hosts.count, totalCount: profile.hosts.count))
                    Spacer()
                    if canMoveHosts && hosts.count > 1 && editMode?.wrappedValue.isEditing != true {
                        Text("Tap Edit to reorder")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func hostRow(for host: HostRecord, profileID: UUID) -> some View {
        let rowContent = HostRowView(
            host: host,
            groups: store.groups(for: host, in: profileID),
            onCopySSH: {
                if let account = host.accounts.first {
                    copyFeedback.copy(host.sshCommand(for: account), label: String(localized: "SSH Command"))
                }
            },
            onCopyIP: {
                copyFeedback.copy(host.ipAddress, label: String(localized: "IP Address"))
            }
        )

        NavigationLink(value: host.id) {
            rowContent
        }
    }

    private func sectionTitle(shownCount: Int, totalCount: Int) -> String {
        if shownCount == totalCount {
            return String(localized: "\(totalCount) hosts")
        }
        return String(localized: "\(shownCount) of \(totalCount) hosts")
    }

    private var profileMenu: some View {
        Menu {
            ForEach(store.profiles) { profile in
                Button {
                    selectedHostID = nil
                    store.selectProfile(profile.id)
                } label: {
                    Label {
                        Text(verbatim: profile.name)
                    } icon: {
                        Image(systemName: profile.id == store.currentProfile?.id ? "checkmark.circle.fill" : "person.crop.square")
                    }
                }
            }

            Divider()

            Button {
                sheet = .addProfile
            } label: {
                Label("New Profile", systemImage: "plus")
            }

            Button {
                isImportingProfile = true
            } label: {
                Label("Import Profile", systemImage: "square.and.arrow.down")
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: store.currentProfile?.name ?? String(localized: "Profile"))
                    .fontWeight(.semibold)
                    .lineLimit(1)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
        .accessibilityLabel(Text("Switch Profile"))
    }

    @ViewBuilder
    private func emptyState(profileID: UUID) -> some View {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView.search(text: query)
        } else if !selectedLabelIDs.isEmpty {
            ContentUnavailableView {
                Label {
                    selectedLabelIDs.count == 1 ? Text("No Hosts with This Label") : Text("No Hosts with These Labels")
                } icon: {
                    Image(systemName: "tag.slash")
                }
            } description: {
                Text("Hosts that have every selected label appear here.")
            } actions: {
                Button("Clear Filters") {
                    selectedLabelIDs = []
                }
            }
        } else {
            ContentUnavailableView {
                Label("No Hosts Yet", systemImage: "server.rack")
            } description: {
                Text("Save a hostname, IP, port, and login once, then copy them with a tap.")
            } actions: {
                Button("Add Host") {
                    sheet = .addHost(profileID: profileID)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func hostContextMenu(for host: HostRecord) -> some View {
        Section {
            Button {
                copyFeedback.copy(host.ipAddress, label: String(localized: "IP Address"))
            } label: {
                Label("Copy IP", systemImage: "network")
            }

            if host.hasDomain {
                Button {
                    copyFeedback.copy(host.domainName, label: String(localized: "Domain"))
                } label: {
                    Label("Copy Domain", systemImage: "globe")
                }
            }

            if let account = host.accounts.first {
                Button {
                    copyFeedback.copy(account.username, label: String(localized: "Username"))
                } label: {
                    Label("Copy Username", systemImage: "person")
                }

                Button {
                    copyFeedback.copy(host.sshCommand(for: account), label: String(localized: "SSH Command"))
                } label: {
                    Label("Copy SSH Command", systemImage: "terminal")
                }
            }
        }

        Section {
            Button {
                sheet = .editHost(hostID: host.id)
            } label: {
                Label("Edit Host", systemImage: "pencil")
            }

            Button {
                if let duplicated = store.duplicateHost(id: host.id) {
                    onOpenHost(duplicated.id)
                }
            } label: {
                Label("Duplicate Host", systemImage: "doc.on.doc")
            }

            Button(role: .destructive) {
                pendingDeleteHostIDs = [host.id]
            } label: {
                Label("Delete Host", systemImage: "trash")
            }
        }
    }
}

private struct ProfileTransferAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

private struct HostLabelFilterBar: View {
    let groups: [HostGroup]
    let counts: [UUID: Int]
    @Binding var selection: Set<UUID>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !selection.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                            selection = []
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .background(.secondary.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear label filters")
                }

                ForEach(groups) { group in
                    HostGroupFilterButton(
                        title: group.displayName,
                        systemImage: group.symbolName,
                        count: counts[group.id] ?? 0,
                        tint: group.tint.color,
                        isSelected: selection.contains(group.id)
                    ) {
                        toggle(group.id)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func toggle(_ groupID: UUID) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
            if selection.contains(groupID) {
                selection.remove(groupID)
            } else {
                selection.insert(groupID)
            }
        }
    }
}

private struct HostGroupFilterButton: View {
    let title: String
    let systemImage: String
    let count: Int
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                Text(verbatim: title)
                Text("\(count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .opacity(isSelected ? 0.85 : 0.72)
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? .white : tint)
            .background(isSelected ? tint : tint.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(title): \(count) hosts"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct HostRowView: View {
    let host: HostRecord
    let groups: [HostGroup]
    let onCopySSH: () -> Void
    let onCopyIP: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 38

    private var primaryGroup: HostGroup {
        groups.first ?? HostGroup.fallback
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: primaryGroup.symbolName)
                .font(.body.weight(.medium))
                .foregroundStyle(primaryGroup.tint.color)
                .frame(width: iconSize, height: iconSize)
                .background(primaryGroup.tint.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: host.hostname)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                Text(verbatim: host.loginSummary)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                LabelChipRow(groups: groups)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Copy IP")) {
            onCopyIP()
        }
        .accessibilityAction(named: Text("Copy SSH Command")) {
            onCopySSH()
        }
    }
}

private struct LabelChipRow: View {
    let groups: [HostGroup]

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 4) {
            ForEach(groups.prefix(3)) { group in
                Text(verbatim: group.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(group.tint.color)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(group.tint.color.opacity(0.12), in: Capsule())
            }

            if groups.count > 3 {
                Text(verbatim: "+\(groups.count - 3)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.secondary.opacity(0.12), in: Capsule())
            }
        }
    }
}

#Preview {
    HostDirectoryView()
        .environment(HostStore(storageURL: nil))
        .environment(CopyFeedbackState())
}
