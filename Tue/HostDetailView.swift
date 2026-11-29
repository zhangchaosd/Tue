import SwiftUI

struct HostDetailView: View {
    @Environment(HostStore.self) private var store
    @Environment(CopyFeedbackState.self) private var copyFeedback
    @Environment(\.dismiss) private var dismiss

    let hostID: UUID

    @State private var sheet: HostSheet?
    @State private var isConfirmingDelete = false

    var body: some View {
        Group {
            if let host = store.host(id: hostID) {
                let profileID = store.profileID(containing: host.id)
                let groups = profileID.map { store.groups(for: host, in: $0) } ?? [HostGroup.fallback]
                let sameNamedHosts = profileID.map { store.hosts(namedLike: host, in: $0) } ?? []

                List {
                    Section {
                        HostHeaderView(host: host, groups: groups) {
                            if let account = host.accounts.first {
                                copyFeedback.copy(host.sshCommand(for: account), label: String(localized: "SSH Command"))
                            }
                        } onCopyIP: {
                            copyFeedback.copy(host.ipAddress, label: String(localized: "IP Address"))
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }

                    Section {
                        DetailFieldRow(
                            title: "Hostname",
                            label: String(localized: "Hostname"),
                            value: host.hostname,
                            systemImage: "server.rack",
                            isMonospaced: true
                        )

                        if host.hasDomain {
                            DetailFieldRow(
                                title: "Domain",
                                label: String(localized: "Domain"),
                                value: host.domainName,
                                systemImage: "globe",
                                isMonospaced: true
                            )
                        }

                        DetailFieldRow(
                            title: "IP Address",
                            label: String(localized: "IP Address"),
                            value: host.ipAddress,
                            systemImage: "point.3.connected.trianglepath.dotted",
                            isMonospaced: true
                        )

                        if host.hasPort {
                            DetailFieldRow(
                                title: "Port",
                                label: String(localized: "Port"),
                                value: host.port,
                                systemImage: "number",
                                isMonospaced: true
                            )
                        }
                    } footer: {
                        Text("Tap any field to copy it.")
                    }

                    ForEach(Array(host.accounts.enumerated()), id: \.element.id) { index, account in
                        Section {
                            DetailFieldRow(
                                title: "Username",
                                label: String(localized: "Username"),
                                value: account.username,
                                systemImage: "person",
                                isMonospaced: true
                            )

                            if !account.password.isEmpty {
                                DetailFieldRow(
                                    title: "Password",
                                    label: String(localized: "Password"),
                                    value: account.password,
                                    systemImage: "key",
                                    isSecret: true,
                                    isMonospaced: true
                                )
                            }

                            DetailFieldRow(
                                title: "SSH Command",
                                label: String(localized: "SSH Command"),
                                value: host.sshCommand(for: account),
                                systemImage: "terminal",
                                isMonospaced: true
                            )
                        } header: {
                            if host.accounts.count > 1 {
                                Text("Account \(index + 1)")
                            } else {
                                Text("Account")
                            }
                        }
                    }

                    if let profileID, sameNamedHosts.count > 1 {
                        Section {
                            ForEach(sameNamedHosts) { sameNamedHost in
                                let sameNamedGroups = store.groups(for: sameNamedHost, in: profileID)

                                if sameNamedHost.id == host.id {
                                    SameNamedHostRow(host: sameNamedHost, groups: sameNamedGroups, isCurrent: true)
                                } else {
                                    NavigationLink(value: sameNamedHost.id) {
                                        SameNamedHostRow(host: sameNamedHost, groups: sameNamedGroups, isCurrent: false)
                                    }
                                }
                            }
                        } header: {
                            Text("Same-Name Hosts")
                        } footer: {
                            Text("Other hosts in this Profile with the same hostname.")
                        }
                    }

                    if host.hasNote {
                        Section("Notes") {
                            Text(verbatim: host.note)
                                .textSelection(.enabled)
                        }
                    }

                    Section {
                        Button {
                            if let duplicated = store.duplicateHost(id: host.id) {
                                sheet = .editHost(hostID: duplicated.id)
                            }
                        } label: {
                            Label("Duplicate Host", systemImage: "doc.on.doc")
                        }

                        Button(role: .destructive) {
                            isConfirmingDelete = true
                        } label: {
                            Label("Delete Host", systemImage: "trash")
                                .foregroundStyle(.red)
                        }
                    }
                }
                .navigationTitle(host.hostname)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Edit") {
                            sheet = .editHost(hostID: host.id)
                        }
                        .keyboardShortcut("e", modifiers: .command)
                    }
                }
                .confirmationDialog(
                    Text("Delete “\(host.hostname)”?"),
                    isPresented: $isConfirmingDelete,
                    titleVisibility: .visible
                ) {
                    Button("Delete Host", role: .destructive) {
                        dismiss()
                        store.deleteHost(id: host.id)
                    }
                } message: {
                    Text("This can’t be undone.")
                }
            } else {
                ContentUnavailableView("Host Not Found", systemImage: "questionmark.folder")
            }
        }
        .hostSheets(sheet: $sheet)
    }
}

private struct HostHeaderView: View {
    let host: HostRecord
    let groups: [HostGroup]
    let onCopySSH: () -> Void
    let onCopyIP: () -> Void

    @ScaledMetric(relativeTo: .title) private var heroIconSize: CGFloat = 68

    private var primaryGroup: HostGroup {
        groups.first ?? HostGroup.fallback
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: primaryGroup.symbolName)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: heroIconSize, height: heroIconSize)
                .background(primaryGroup.tint.color.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: primaryGroup.tint.color.opacity(0.25), radius: 10, y: 4)

            VStack(spacing: 4) {
                Text(verbatim: host.hostname)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                Text(verbatim: host.loginSummary)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            FlowLayout(spacing: 6, lineSpacing: 6, alignment: .center) {
                ForEach(groups) { group in
                    HStack(spacing: 4) {
                        Image(systemName: group.symbolName)
                            .imageScale(.small)
                        Text(verbatim: group.displayName)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(group.tint.color)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(group.tint.color.opacity(0.14), in: Capsule())
                }
            }

            HStack(spacing: 10) {
                if host.accounts.first != nil {
                    Button(action: onCopySSH) {
                        HStack(spacing: 6) {
                            Image(systemName: "terminal")
                            Text("Copy SSH")
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }

                Button(action: onCopyIP) {
                    HStack(spacing: 6) {
                        Image(systemName: "network")
                        Text("Copy IP")
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct SameNamedHostRow: View {
    let host: HostRecord
    let groups: [HostGroup]
    let isCurrent: Bool

    private var primaryGroup: HostGroup {
        groups.first ?? HostGroup.fallback
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: primaryGroup.symbolName)
                .foregroundStyle(primaryGroup.tint.color)
                .frame(width: 32, height: 32)
                .background(primaryGroup.tint.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: groups.map(\.displayName).formatted(.list(type: .and, width: .narrow)))
                        .font(.headline)
                        .lineLimit(1)

                    if isCurrent {
                        Text("Current")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.secondary.opacity(0.12), in: Capsule())
                    }
                }

                Text(verbatim: host.loginSummary)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct DetailFieldRow: View {
    @Environment(CopyFeedbackState.self) private var copyFeedback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let title: LocalizedStringKey
    let label: String
    let value: String
    let systemImage: String
    var isSecret = false
    var isMonospaced = false

    @State private var didCopy = false
    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: copy) {
                HStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .foregroundStyle(.tint)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Group {
                            if isSecret && !isRevealed {
                                Text(verbatim: String(repeating: "•", count: min(max(value.count, 6), 12)))
                            } else {
                                Text(verbatim: value)
                            }
                        }
                        .font(isMonospaced || isSecret ? .callout.monospaced() : .body)
                        .foregroundStyle(.primary)
                        .contentTransition(.opacity)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: didCopy ? "checkmark.circle.fill" : "doc.on.doc")
                        .foregroundStyle(didCopy ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Copies to the clipboard"))
            .accessibilityValue(isSecret && !isRevealed ? Text("Hidden") : Text(verbatim: value))

            if isSecret {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                        isRevealed.toggle()
                    }
                } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isRevealed ? Text("Hide Password") : Text("Show Password"))
            }
        }
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                didCopy = false
            }
        }
        .task(id: isRevealed) {
            guard isSecret && isRevealed else { return }
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                isRevealed = false
            }
        }
    }

    private func copy() {
        copyFeedback.copy(value, label: label, showDetail: !isSecret)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            didCopy = true
        }
    }
}

#Preview {
    let store = HostStore(storageURL: nil)
    let hostID = store.profiles[0].hosts[0].id
    return NavigationStack {
        HostDetailView(hostID: hostID)
            .environment(store)
            .environment(CopyFeedbackState())
    }
}
