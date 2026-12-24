import Foundation
import SwiftData
import Testing
@testable import Tue

@MainActor
struct TueSyncTests {
    @Test func legacyJSONMigratesLosslesslyToSwiftData() throws {
        let tempDir = URL.temporaryDirectory.appendingPathComponent("TueMigrationTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let jsonURL = tempDir.appendingPathComponent("hosts.json")
        let profileID = UUID()
        let hostID = UUID()
        let accountID = UUID()
        let archive = HostArchive(
            selectedProfileID: profileID,
            profiles: [
                HostProfile(
                    id: profileID,
                    name: "Migrated Ops",
                    groups: HostGroup.defaultGroups,
                    hosts: [
                        HostRecord(
                            id: hostID,
                            hostname: "edge-01",
                            domainName: "edge.internal",
                            ipAddress: "10.10.0.1",
                            port: "2222",
                            groupID: HostGroup.productionID,
                            accounts: [HostAccount(id: accountID, username: "ops", password: "secret-pass")],
                            note: "Primary edge"
                        )
                    ],
                    hostOrderByGroupID: [HostGroup.productionID.uuidString: [hostID]]
                )
            ]
        )
        let data = try JSONEncoder().encode(archive)
        try data.write(to: jsonURL, options: [.atomic])

        let suiteName = "TueMigrationDefaults.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let container = try TuePersistence.makeInMemoryContainer()
        let store = HostStore(modelContainer: container, legacyJSONURL: jsonURL, defaults: defaults)

        #expect(store.profiles.count == 1)
        #expect(store.profiles[0].id == profileID)
        #expect(store.profiles[0].name == "Migrated Ops")
        #expect(store.selectedProfileID == profileID)
        #expect(store.profiles[0].hosts.count == 1)
        #expect(store.profiles[0].hosts[0].id == hostID)
        #expect(store.profiles[0].hosts[0].accounts.first?.password == "secret-pass")

        // Verify persisted inside SwiftData and survives reload
        let reloaded = HostStore(modelContainer: container, legacyJSONURL: nil, defaults: defaults)
        #expect(reloaded.profiles.count == 1)
        #expect(reloaded.profiles[0].hosts[0].hostname == "edge-01")
    }

    @Test func swiftDataMutationsPersistAndReload() throws {
        let suiteName = "TueCRUDDefaults.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let container = try TuePersistence.makeInMemoryContainer()
        let store = HostStore(modelContainer: container, legacyJSONURL: nil, defaults: defaults)
        let initialCount = store.profiles.count
        #expect(initialCount == 2)

        store.addProfile(name: "Lab")
        let labID = try #require(store.profiles.last?.id)
        let newHost = HostRecord(
            hostname: "gpu-node",
            ipAddress: "192.168.10.50",
            port: "22",
            groupID: HostGroup.developmentID,
            accounts: [HostAccount(username: "ml", password: "pw")],
            note: "Training box"
        )
        store.upsertHost(newHost, in: labID)

        let reloaded = HostStore(modelContainer: container, legacyJSONURL: nil, defaults: defaults)
        #expect(reloaded.profiles.count == initialCount + 1)
        #expect(reloaded.host(id: newHost.id)?.hostname == "gpu-node")

        reloaded.deleteHost(id: newHost.id)
        store.reloadFromSwiftData()
        #expect(store.host(id: newHost.id) == nil)
    }

    @Test func bootstrapDefaultsOffAndHotReopens() async throws {
        let suiteName = "TueBootstrapDefaults.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var calls: [(cloudSync: Bool, allowSchemaInit: Bool)] = []
        let bootstrap = TueStorageBootstrap(defaults: defaults, reopenDelay: .zero) { requested, allowSchemaInit in
            calls.append((requested, allowSchemaInit))
            let container = try TuePersistence.makeInMemoryContainer()
            let state: TueSyncState = requested ? .enabled(containerID: "iCloud.test") : .disabled
            return TuePersistence.Opened(container: container, syncState: state)
        }

        #expect(!defaults.bool(forKey: TueSyncState.preferenceKey))
        #expect(bootstrap.generation == 0)
        #expect(bootstrap.syncState == .disabled)
        #expect(calls.count == 1)
        #expect(calls[0] == (false, true))

        await bootstrap.reopen(cloudSync: true)
        #expect(defaults.bool(forKey: TueSyncState.preferenceKey))
        #expect(bootstrap.generation == 1)
        #expect(bootstrap.syncState == .enabled(containerID: "iCloud.test"))
        #expect(bootstrap.consumePendingSettingsReopen())
        #expect(!bootstrap.consumePendingSettingsReopen())

        await bootstrap.reopen(cloudSync: false, reopenSettings: false)
        #expect(!defaults.bool(forKey: TueSyncState.preferenceKey))
        #expect(bootstrap.generation == 2)
        #expect(bootstrap.syncState == .disabled)
        #expect(!bootstrap.consumePendingSettingsReopen())
    }

    @Test func bootstrapIgnoresConcurrentToggle() async throws {
        let suiteName = "TueConcurrentDefaults.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var reopenCount = 0
        let bootstrap = TueStorageBootstrap(defaults: defaults, reopenDelay: .milliseconds(60)) { requested, allowSchemaInit in
            if !allowSchemaInit { reopenCount += 1 }
            let container = try TuePersistence.makeInMemoryContainer()
            let state: TueSyncState = requested ? .enabled(containerID: "iCloud.test") : .disabled
            return TuePersistence.Opened(container: container, syncState: state)
        }

        let first = Task { await bootstrap.reopen(cloudSync: true) }
        await Task.yield()
        #expect(bootstrap.isReopening)
        await bootstrap.reopen(cloudSync: false)
        await first.value

        #expect(reopenCount == 1)
        #expect(bootstrap.generation == 1)
        #expect(defaults.bool(forKey: TueSyncState.preferenceKey))
    }

    @Test func deduplicatorMergesDuplicateProfilesAndHosts() throws {
        let container = try TuePersistence.makeInMemoryContainer()
        let context = container.mainContext
        let profileID = UUID()
        let sharedHostID = UUID()
        let uniqueHostID = UUID()

        let older = StoredHostProfile(profileID: profileID, name: "Work", updatedAt: Date(timeIntervalSince1970: 100))
        let newer = StoredHostProfile(profileID: profileID, name: "Work Updated", updatedAt: Date(timeIntervalSince1970: 200))
        context.insert(older)
        context.insert(newer)

        let h1 = StoredHostRecord(recordID: sharedHostID, hostname: "api", updatedAt: Date(timeIntervalSince1970: 200), profile: newer)
        let h1Dup = StoredHostRecord(recordID: sharedHostID, hostname: "api-old", updatedAt: Date(timeIntervalSince1970: 100), profile: older)
        let h2 = StoredHostRecord(recordID: uniqueHostID, hostname: "db", updatedAt: Date(timeIntervalSince1970: 150), profile: older)
        context.insert(h1)
        context.insert(h1Dup)
        context.insert(h2)
        try context.save()

        let removed = try TueDeduplicator.removeDuplicates(in: context)
        #expect(removed == 2)

        let profiles = try context.fetch(FetchDescriptor<StoredHostProfile>())
        let hosts = try context.fetch(FetchDescriptor<StoredHostRecord>())
        #expect(profiles.count == 1)
        #expect(profiles[0].name == "Work Updated")
        #expect(hosts.count == 2)
        #expect(profiles[0].safeHosts.count == 2)
    }
}
