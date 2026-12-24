#if DEBUG
import CloudKit
#endif
import CoreData
import Foundation
import Observation
import SwiftData

/// CloudKit-safe SwiftData model for a host profile.
/// Every stored property has a default or is optional; relationships are optional with explicit inverse.
@Model
final class StoredHostProfile {
    var profileID: UUID = UUID()
    var name: String = ""
    var sortOrder: Int = 0
    var groupsData: Data? = nil
    var hostOrderData: Data? = nil
    var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \StoredHostRecord.profile)
    var hosts: [StoredHostRecord]? = []

    init(
        profileID: UUID = UUID(),
        name: String = "",
        sortOrder: Int = 0,
        groupsData: Data? = nil,
        hostOrderData: Data? = nil,
        updatedAt: Date = Date()
    ) {
        self.profileID = profileID
        self.name = name
        self.sortOrder = sortOrder
        self.groupsData = groupsData
        self.hostOrderData = hostOrderData
        self.updatedAt = updatedAt
        self.hosts = []
    }

    var safeHosts: [StoredHostRecord] {
        (hosts ?? []).filter { !$0.isDeleted }
    }
}

/// CloudKit-safe SwiftData model for a host entry belonging to a profile.
@Model
final class StoredHostRecord {
    var recordID: UUID = UUID()
    var hostname: String = ""
    var domainName: String = ""
    var ipAddress: String = ""
    var port: String = ""
    var groupIDsData: Data? = nil
    var accountsData: Data? = nil
    var note: String = ""
    var updatedAt: Date = Date()

    var profile: StoredHostProfile? = nil

    init(
        recordID: UUID = UUID(),
        hostname: String = "",
        domainName: String = "",
        ipAddress: String = "",
        port: String = "",
        groupIDsData: Data? = nil,
        accountsData: Data? = nil,
        note: String = "",
        updatedAt: Date = Date(),
        profile: StoredHostProfile? = nil
    ) {
        self.recordID = recordID
        self.hostname = hostname
        self.domainName = domainName
        self.ipAddress = ipAddress
        self.port = port
        self.groupIDsData = groupIDsData
        self.accountsData = accountsData
        self.note = note
        self.updatedAt = updatedAt
        self.profile = profile
    }
}

enum TueSyncState: Equatable {
    static let preferenceKey = "iCloudSyncEnabled"
    static let selectedProfileKey = "tue.selectedProfileID"
    static let defaultContainerID = "iCloud.dev.zhangchao.tue"

    case unavailable
    case disabled
    case enabled(containerID: String)
    case startFailed

    var isEnabled: Bool {
        if case .enabled = self { true } else { false }
    }
}

@MainActor
enum TuePersistence {
    static let modelTypes: [any PersistentModel.Type] = [
        StoredHostProfile.self,
        StoredHostRecord.self
    ]

    static var schema: Schema { Schema(modelTypes) }

    nonisolated static var storeDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Tue", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated static var defaultStoreURL: URL {
        storeDirectoryURL.appendingPathComponent("Tue.store")
    }

    nonisolated static var legacyJSONURL: URL {
        storeDirectoryURL.appendingPathComponent("hosts.json")
    }

    nonisolated static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static var cloudContainerID: String {
        if let id = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainer") as? String,
           !id.isEmpty,
           !id.contains("$(") {
            return id
        }
        return TueSyncState.defaultContainerID
    }

    static func makeInMemoryContainer() throws -> ModelContainer {
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    struct Opened {
        let container: ModelContainer
        let syncState: TueSyncState
    }

    static func open(cloudSyncRequested: Bool, allowSchemaInit: Bool = false) throws -> Opened {
        if isRunningUnitTests {
            return Opened(container: try makeInMemoryContainer(), syncState: .unavailable)
        }

        let storeURL = defaultStoreURL
        let containerID = cloudContainerID
        let localConfig = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)

        #if DEBUG
        if allowSchemaInit, ProcessInfo.processInfo.arguments.contains("-initialize-cloudkit-schema") {
            try? initializeCloudSchema(storeURL: storeURL, containerID: containerID)
        }
        #endif

        guard cloudSyncRequested else {
            return Opened(
                container: try ModelContainer(for: schema, configurations: [localConfig]),
                syncState: .disabled
            )
        }

        let cloudConfig = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .private(containerID))
        do {
            let container = try ModelContainer(for: schema, configurations: [cloudConfig])
            return Opened(container: container, syncState: .enabled(containerID: containerID))
        } catch {
            let fallback = try ModelContainer(for: schema, configurations: [localConfig])
            return Opened(container: fallback, syncState: .startFailed)
        }
    }

    #if DEBUG
    private static func initializeCloudSchema(storeURL: URL, containerID: String) throws {
        try autoreleasepool {
            guard let model = NSManagedObjectModel.makeManagedObjectModel(for: modelTypes) else {
                throw CocoaError(.persistentStoreInvalidType)
            }
            let description = NSPersistentStoreDescription(url: storeURL)
            description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: containerID)
            description.shouldAddStoreAsynchronously = false
            let container = NSPersistentCloudKitContainer(name: "Tue", managedObjectModel: model)
            container.persistentStoreDescriptions = [description]
            container.loadPersistentStores { _, _ in }
            guard let store = container.persistentStoreCoordinator.persistentStores.first else {
                throw CocoaError(.persistentStoreOpen)
            }
            defer { try? container.persistentStoreCoordinator.remove(store) }
            try container.initializeCloudKitSchema()
        }
    }
    #endif
}

@MainActor
enum TueDeduplicator {
    /// Merges duplicate `StoredHostProfile` and `StoredHostRecord` entries sharing the same UUID
    /// after concurrent multi-device iCloud sync.
    @discardableResult
    static func removeDuplicates(in context: ModelContext) throws -> Int {
        var removed = 0

        let profiles = try context.fetch(FetchDescriptor<StoredHostProfile>())
        for group in Dictionary(grouping: profiles, by: \.profileID).values where group.count > 1 {
            let ordered = group.sorted { $0.updatedAt > $1.updatedAt }
            let keeper = ordered[0]
            var keptHostIDs = Set(keeper.safeHosts.map(\.recordID))
            for duplicate in ordered.dropFirst() {
                let hosts = duplicate.hosts ?? []
                duplicate.hosts = []
                for host in hosts where !host.isDeleted {
                    if keptHostIDs.insert(host.recordID).inserted {
                        host.profile = keeper
                    } else {
                        host.profile = nil
                        context.delete(host)
                        removed += 1
                    }
                }
                context.delete(duplicate)
                removed += 1
            }
        }

        let records = try context.fetch(FetchDescriptor<StoredHostRecord>()).filter { !$0.isDeleted }
        for group in Dictionary(grouping: records, by: \.recordID).values where group.count > 1 {
            let ordered = group.sorted { $0.updatedAt > $1.updatedAt }
            let keeper = ordered[0]
            for duplicate in ordered.dropFirst() {
                if keeper.profile == nil { keeper.profile = duplicate.profile }
                duplicate.profile = nil
                context.delete(duplicate)
                removed += 1
            }
        }

        if removed > 0 {
            try context.save()
        }
        return removed
    }
}

@MainActor
@Observable
final class TueStorageBootstrap {
    enum State {
        case ready(ModelContainer, HostStore, TueSyncState)
        case reopening
    }

    private(set) var state: State
    private(set) var generation = 0
    private var pendingSettingsReopen = false
    private let defaults: UserDefaults
    private let reopenDelay: Duration
    private let openStore: @MainActor (Bool, Bool) throws -> TuePersistence.Opened

    var isReopening: Bool {
        if case .reopening = state { true } else { false }
    }

    var syncState: TueSyncState {
        if case let .ready(_, _, sync) = state { sync } else { .disabled }
    }

    init(
        defaults: UserDefaults = .standard,
        reopenDelay: Duration = .milliseconds(350),
        openStore: @escaping @MainActor (Bool, Bool) throws -> TuePersistence.Opened = TuePersistence.open
    ) {
        self.defaults = defaults
        self.reopenDelay = reopenDelay
        self.openStore = openStore

        let requested = defaults.bool(forKey: TueSyncState.preferenceKey)
        do {
            let opened = try openStore(requested, true)
            if opened.syncState.isEnabled {
                _ = try? TueDeduplicator.removeDuplicates(in: opened.container.mainContext)
            }
            let store = HostStore(
                modelContainer: opened.container,
                legacyJSONURL: TuePersistence.legacyJSONURL,
                defaults: defaults
            )
            self.state = .ready(opened.container, store, opened.syncState)
        } catch {
            let memory = try! TuePersistence.makeInMemoryContainer()
            let store = HostStore(modelContainer: memory, legacyJSONURL: nil, defaults: defaults)
            self.state = .ready(memory, store, .unavailable)
        }
    }

    func consumePendingSettingsReopen() -> Bool {
        guard pendingSettingsReopen else { return false }
        pendingSettingsReopen = false
        return true
    }

    /// Switches between local-only and private iCloud-mirrored SwiftData store without app restart.
    func reopen(cloudSync: Bool, reopenSettings: Bool = true) async {
        if case .reopening = state { return }
        if case let .ready(container, _, _) = state {
            try? container.mainContext.save()
        }
        defaults.set(cloudSync, forKey: TueSyncState.preferenceKey)
        pendingSettingsReopen = reopenSettings
        state = .reopening
        if reopenDelay > .zero {
            try? await Task.sleep(for: reopenDelay)
        }
        do {
            let opened = try openStore(cloudSync, false)
            if opened.syncState.isEnabled {
                _ = try? TueDeduplicator.removeDuplicates(in: opened.container.mainContext)
            }
            let store = HostStore(
                modelContainer: opened.container,
                legacyJSONURL: TuePersistence.legacyJSONURL,
                defaults: defaults
            )
            state = .ready(opened.container, store, opened.syncState)
            generation += 1
        } catch {
            let memory = try! TuePersistence.makeInMemoryContainer()
            let store = HostStore(modelContainer: memory, legacyJSONURL: nil, defaults: defaults)
            state = .ready(memory, store, .startFailed)
            generation += 1
        }
    }
}
