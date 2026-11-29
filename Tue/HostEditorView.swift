import SwiftUI

struct HostEditorView: View {
    @Environment(HostStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let profileID: UUID
    let host: HostRecord?

    @State private var hostname: String
    @State private var domainName: String
    @State private var ipAddress: String
    @State private var port: String
    @State private var groupIDs: Set<UUID>
    @State private var accounts: [HostAccount]
    @State private var note: String
    @State private var isConfirmingDiscard = false
    @FocusState private var focusedField: Field?

    @State private var initialGroupIDs: Set<UUID>
    @State private var hasNormalizedInitialGroups = false
    private let initialHostname: String
    private let initialDomainName: String
    private let initialIPAddress: String
    private let initialPort: String
    private let initialAccounts: [HostAccount]
    private let initialNote: String

    private enum Field: Hashable {
        case hostname
        case domain
        case ipAddress
        case port
        case note
    }

    init(profileID: UUID, host: HostRecord?) {
        self.profileID = profileID
        self.host = host
        let startingAccounts: [HostAccount]
        if let accounts = host?.accounts, !accounts.isEmpty {
            startingAccounts = accounts
        } else {
            startingAccounts = [HostAccount(username: "", password: "")]
        }
        let startingHostname = host?.hostname ?? ""
        let startingDomainName = host?.domainName ?? ""
        let startingIPAddress = host?.ipAddress ?? ""
        let startingPort = host?.port ?? "22"
        let startingGroupIDs = Set(host?.groupIDs ?? [HostGroup.developmentID])
        let startingNote = host?.note ?? ""

        self.initialHostname = startingHostname
        self.initialDomainName = startingDomainName
        self.initialIPAddress = startingIPAddress
        self.initialPort = startingPort
        self.initialAccounts = startingAccounts
        self.initialNote = startingNote

        _initialGroupIDs = State(initialValue: startingGroupIDs)
        _hostname = State(initialValue: startingHostname)
        _domainName = State(initialValue: startingDomainName)
        _ipAddress = State(initialValue: startingIPAddress)
        _port = State(initialValue: startingPort)
        _groupIDs = State(initialValue: startingGroupIDs)
        _accounts = State(initialValue: startingAccounts)
        _note = State(initialValue: startingNote)
    }

    var body: some View {
        let groups = store.groups(in: profileID)

        Form {
            Section {
                LabeledContent("Hostname") {
                    TextField("prod-web-01", text: $hostname)
                        .focused($focusedField, equals: .hostname)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .domain }
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                LabeledContent("Domain") {
                    TextField("Optional", text: $domainName)
                        .focused($focusedField, equals: .domain)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .ipAddress }
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                LabeledContent("IP Address") {
                    TextField("10.0.2.21", text: $ipAddress)
                        .focused($focusedField, equals: .ipAddress)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .port }
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                LabeledContent("Port") {
                    TextField("22", text: $port)
                        .focused($focusedField, equals: .port)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                        .onChange(of: port) { _, nextPort in
                            let digits = String(nextPort.filter { $0.isASCII && $0.isNumber }.prefix(5))
                            if digits != nextPort {
                                port = digits
                            }
                        }
                }
            } header: {
                Text("Basic Info")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !missingFields.isEmpty {
                        Text("Required: \(missingFields.formatted(.list(type: .and)))")
                    }
                    if !isPortValid {
                        Text("Port must be between 1 and 65535.")
                            .foregroundStyle(.red)
                    }
                }
            }

            Section {
                LabelSelectionRows(groups: groups, selection: $groupIDs)
            } header: {
                Text("Labels")
            } footer: {
                Text("A host can have several labels.")
            }

            Section("Accounts") {
                ForEach($accounts) { $account in
                    HostAccountEditorRow(
                        account: $account,
                        showsDelete: account.id != accounts.first?.id
                    ) {
                        deleteAccount(id: account.id)
                    }
                }

                Button {
                    withAnimation {
                        accounts.append(HostAccount(username: "", password: ""))
                    }
                } label: {
                    Label("Add Account", systemImage: "plus.circle.fill")
                }
            }

            Section("Notes") {
                TextField("Add a note", text: $note, axis: .vertical)
                    .focused($focusedField, equals: .note)
                    .lineLimit(3...6)
            }
        }
        .navigationTitle(host == nil ? Text("Add Host") : Text("Edit Host"))
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(hasUnsavedChanges)
        .onAppear {
            selectFallbackGroupsIfNeeded(groups)
            ensureAccountRow()
        }
        .onChange(of: groups) { _, nextGroups in
            selectFallbackGroupsIfNeeded(nextGroups)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if hasUnsavedChanges {
                        isConfirmingDiscard = true
                    } else {
                        dismiss()
                    }
                }
            }

            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    saveHost()
                }
                .disabled(!canSave)
            }
        }
        .confirmationDialog(
            Text("Discard Changes?"),
            isPresented: $isConfirmingDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard Changes", role: .destructive) {
                dismiss()
            }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private var isPortValid: Bool {
        HostRecord.isValidPort(port)
    }

    private var canSave: Bool {
        missingFields.isEmpty && isPortValid && !groupIDs.isEmpty
    }

    private var hasUnsavedChanges: Bool {
        hostname != initialHostname ||
            domainName != initialDomainName ||
            ipAddress != initialIPAddress ||
            port != initialPort ||
            groupIDs != initialGroupIDs ||
            accounts != initialAccounts ||
            note != initialNote
    }

    private var missingFields: [String] {
        var fields: [String] = []
        if trimmed(hostname).isEmpty {
            fields.append(String(localized: "Hostname"))
        }
        if trimmed(ipAddress).isEmpty {
            fields.append(String(localized: "IP Address"))
        }
        if !accounts.contains(where: { !trimmed($0.username).isEmpty }) {
            fields.append(String(localized: "Username"))
        }
        return fields
    }

    private func saveHost() {
        let nextHost = HostRecord(
            id: host?.id ?? UUID(),
            hostname: trimmed(hostname),
            domainName: trimmed(domainName),
            ipAddress: trimmed(ipAddress),
            port: trimmed(port),
            groupIDs: orderedGroupIDs(),
            accounts: accounts,
            note: trimmed(note)
        )
        store.upsertHost(nextHost, in: profileID)
        dismiss()
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func selectFallbackGroupsIfNeeded(_ groups: [HostGroup]) {
        let validGroupIDs = Set(groups.map(\.id))
        groupIDs = groupIDs.intersection(validGroupIDs)
        if groupIDs.isEmpty, let fallbackGroupID = groups.first?.id {
            groupIDs = [fallbackGroupID]
        }
        if !hasNormalizedInitialGroups {
            initialGroupIDs = groupIDs
            hasNormalizedInitialGroups = true
        }
    }

    private func orderedGroupIDs() -> [UUID] {
        store.groups(in: profileID)
            .map(\.id)
            .filter { groupIDs.contains($0) }
    }

    private func deleteAccount(id: UUID) {
        guard accounts.count > 1 else { return }
        withAnimation {
            accounts.removeAll { $0.id == id }
        }
        ensureAccountRow()
    }

    private func ensureAccountRow() {
        if accounts.isEmpty {
            accounts = [HostAccount(username: "", password: "")]
        }
    }
}

private struct LabelSelectionRows: View {
    let groups: [HostGroup]
    @Binding var selection: Set<UUID>

    var body: some View {
        ForEach(groups) { group in
            Button {
                toggle(group.id)
            } label: {
                HStack {
                    Label {
                        Text(verbatim: group.displayName)
                            .foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: group.symbolName)
                            .foregroundStyle(group.tint.color)
                    }

                    Spacer()

                    Image(systemName: selection.contains(group.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selection.contains(group.id) ? AnyShapeStyle(group.tint.color) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection.contains(group.id) ? .isSelected : [])
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func toggle(_ groupID: UUID) {
        if selection.contains(groupID) {
            // Keep at least one label selected.
            if selection.count > 1 {
                selection.remove(groupID)
            }
        } else {
            selection.insert(groupID)
        }
    }
}

private struct HostAccountEditorRow: View {
    @Binding var account: HostAccount

    let showsDelete: Bool
    let delete: () -> Void

    @State private var isPasswordVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "person")
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                TextField("Username", text: $account.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if showsDelete {
                    Button(role: .destructive, action: delete) {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                            .frame(minWidth: 36, minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete Account")
                }
            }

            Divider()

            HStack {
                Image(systemName: "key")
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                Group {
                    if isPasswordVisible {
                        TextField("Password (Optional)", text: $account.password)
                    } else {
                        SecureField("Password (Optional)", text: $account.password)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Button {
                    isPasswordVisible.toggle()
                } label: {
                    Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 36, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isPasswordVisible ? Text("Hide Password") : Text("Show Password"))
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    let store = HostStore(storageURL: nil)
    let profileID = store.profiles[0].id
    return NavigationStack {
        HostEditorView(profileID: profileID, host: nil)
            .environment(store)
    }
}
