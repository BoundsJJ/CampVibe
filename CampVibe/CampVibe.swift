import SwiftUI
import Combine
import MapKit
import CoreLocation
import EventKit
import PhotosUI
import PassKit
import AppIntents
import UserNotifications
import LinkPresentation
import AVKit
import AVFoundation
import VisionKit
import Photos
import UIKit
import DeviceCheck
import CryptoKit
import UniformTypeIdentifiers
import OSLog
internal import Vision


// MARK: - Entry Point
@main
struct CampVibeApp: App {
    @UIApplicationDelegateAdaptor(CampVibeAppDelegate.self) private var appDelegate

    init() {
        NotificationAuthorizationCoordinator.shared.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootAppView()
        }
    }
}

private let appLogger = Logger(subsystem: "app.CampVibe.CampVibe", category: "App")

final class CampVibeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in
            AppStore.shared.updatePushDeviceToken(token)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        appLogger.error("Push registration failed: \(error.localizedDescription, privacy: .public)")
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable : Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            await AppStore.shared.handlePushTriggeredRefresh(userInfo: userInfo)
            completionHandler(.newData)
        }
    }
}

// MARK: - Root
@MainActor
struct RootAppView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: AppStore
    @AppStorage("didRequestCampVibeNotificationPermission") private var didRequestNotificationPermission = false
    @AppStorage("didRequestCampVibePhotoLibraryPermission") private var didRequestPhotoLibraryPermission = false

    init() {
        _store = StateObject(wrappedValue: AppStore.shared)
    }

    var body: some View {
        Group {
            if store.isSignedIn || store.isDemoMode || store.hasCampVibeTechnicalAccess {
                if store.currentCampgroundHasAccess {
                    TabView(selection: $store.selectedTab) {
                        NavigationStack {
                            HomeView()
                                .environmentObject(store)
                        }
                        .tag(AppTab.home)
                        .tabItem {
                            Label("Home", systemImage: "house.fill")
                        }

                        if store.isFeatureEnabled(.map) {
                            NavigationStack {
                                MapView()
                                    .environmentObject(store)
                            }
                            .tag(AppTab.map)
                            .tabItem {
                                Label("Map", systemImage: "map.fill")
                            }
                        }

                        if store.isFeatureEnabled(.events) {
                            NavigationStack {
                                EventsView()
                                    .environmentObject(store)
                            }
                            .tag(AppTab.events)
                            .tabItem {
                                Label("Events", systemImage: "calendar")
                            }
                        }

                        if store.isFeatureEnabled(.messages) {
                            NavigationStack {
                                MessagesView()
                                    .environmentObject(store)
                            }
                            .tag(AppTab.messages)
                            .tabItem {
                                Label("Messages", systemImage: "message.fill")
                            }
                        }

                        NavigationStack {
                            ProfileView()
                                .environmentObject(store)
                        }
                        .tag(AppTab.profile)
                        .tabItem {
                            Label("Profile", systemImage: "person.crop.circle")
                        }
                    }
                } else {
                    NavigationStack {
                        BillingLockedView()
                            .environmentObject(store)
                    }
                }
            } else {
                NavigationStack {
                    SignInView()
                        .environmentObject(store)
                }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { store.passwordChangeRequiredEmail != nil },
            set: { isPresented in
                if isPresented == false {
                    store.passwordChangeRequiredEmail = nil
                }
            }
        )) {
            if let email = store.passwordChangeRequiredEmail {
                PasswordChangeRequiredView(email: email)
                    .environmentObject(store)
                    .interactiveDismissDisabled()
            }
        }
        .tint(store.selectedTheme.tint)
        .task {
            if didRequestNotificationPermission == false {
                didRequestNotificationPermission = true
                await NotificationAuthorizationCoordinator.shared.requestAuthorizationIfNeeded()
            }
            if didRequestPhotoLibraryPermission == false {
                didRequestPhotoLibraryPermission = true
                await MediaLibraryCoordinator.shared.requestAuthorizationIfNeeded()
            }
            await store.refreshForAppLaunch()
            await store.syncPushRegistrationIfPossible()
        }
        .task(id: store.pushRegistrationSignature) {
            await store.syncPushRegistrationIfPossible()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await store.refreshForForegroundActivation()
            }
        }
    }
}

// MARK: - Models
enum CamperRole: String, CaseIterable, Identifiable, Hashable {
    case member = "Member"
    case dayPasser = "Day Passer"
    case extendedDayPasser = "Extended Day Passer"
    case multiPasser = "Multi Passer"
    case nightlyCamper = "Nightly Camper"
    case seasonalCamper = "Seasonal Camper"
    case moderatorCamper = "Moderator Camper"
    case parkRanger = "Park Ranger"
    case campgroundManager = "Campground Manager"
    case maintenanceCamper = "Maintenance"
    case staffCamper = "Staff Camper"
    case adminCamper = "Admin Camper"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .adminCamper: return .red
        case .campgroundManager: return .brown
        case .staffCamper: return .orange
        case .maintenanceCamper: return .mint
        case .parkRanger: return .green
        case .moderatorCamper: return .purple
        case .seasonalCamper: return .blue
        case .nightlyCamper: return .teal
        case .member: return .indigo
        default: return .gray
        }
    }
}

enum AppTab: Hashable {
    case home
    case map
    case events
    case messages
    case profile
}

enum HomeShortcutDestination: String, Hashable, Identifiable {
    case directory
    case board
    case forms
    case packages

    var id: String { rawValue }
}

enum CampFeature: String, CaseIterable, Identifiable, Hashable {
    case directory
    case map
    case messageBoards
    case messages
    case events
    case packages
    case forms
    case digitalMemberIDCards
    case campgroundTheme

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .directory: return "Directory"
        case .map: return "Map"
        case .messageBoards: return "Message Boards"
        case .messages: return "Messages"
        case .events: return "Events"
        case .packages: return "Packages"
        case .forms: return "Forms"
        case .digitalMemberIDCards: return "Digital Member ID Cards"
        case .campgroundTheme: return "Campground Theme"
        }
    }
}

enum AppRefreshDomain: String, CaseIterable, Hashable {
    case home
    case directory
    case map
    case events
    case messages
    case board
    case packages
    case forms
    case notifications
    case profile
    case communication
    case safety
    case licensing
}

struct CampFeatureSettings: Hashable, Codable {
    var directory = true
    var map = true
    var messageBoards = true
    var messages = true
    var events = true
    var packages = true
    var forms = true
    var digitalMemberIDCards = true
    var campgroundTheme = true

    func isEnabled(_ feature: CampFeature) -> Bool {
        switch feature {
        case .directory: return directory
        case .map: return map
        case .messageBoards: return messageBoards
        case .messages: return messages
        case .events: return events
        case .packages: return packages
        case .forms: return forms
        case .digitalMemberIDCards: return digitalMemberIDCards
        case .campgroundTheme: return campgroundTheme
        }
    }

    mutating func set(_ feature: CampFeature, isEnabled: Bool) {
        switch feature {
        case .directory: directory = isEnabled
        case .map: map = isEnabled
        case .messageBoards: messageBoards = isEnabled
        case .messages: messages = isEnabled
        case .events: events = isEnabled
        case .packages: packages = isEnabled
        case .forms: forms = isEnabled
        case .digitalMemberIDCards: digitalMemberIDCards = isEnabled
        case .campgroundTheme: campgroundTheme = isEnabled
        }
    }
}

enum CampVibeShortcutSection: String, AppEnum {
    case home
    case map
    case events
    case messages
    case profile
    case directory
    case messageBoard
    case forms
    case packages
    case notifications

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "CampVibe Section")

    static var caseDisplayRepresentations: [CampVibeShortcutSection: DisplayRepresentation] = [
        .home: DisplayRepresentation(title: "Home"),
        .map: DisplayRepresentation(title: "Map"),
        .events: DisplayRepresentation(title: "Events"),
        .messages: DisplayRepresentation(title: "Messages"),
        .profile: DisplayRepresentation(title: "Profile"),
        .directory: DisplayRepresentation(title: "Directory"),
        .messageBoard: DisplayRepresentation(title: "Message Board"),
        .forms: DisplayRepresentation(title: "Forms"),
        .packages: DisplayRepresentation(title: "Packages"),
        .notifications: DisplayRepresentation(title: "Notifications")
    ]
}

struct Campground: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var campCode: String
    var email: String
    var phoneNumber: String
    var physicalAddress: String
    var website: String
    var bookingURL: String
    var latitude: Double?
    var longitude: Double?
    var isPrivateMembersOnly: Bool
    var license: CampgroundLicense
    var logoData: Data?
    var walletPassURLTemplate: String?
    var locations: [CampLocation]
    var boundaryPoints: [CampgroundBoundaryPoint]
    var featureSettings: CampFeatureSettings = CampFeatureSettings()
}

struct CampgroundBoundaryPoint: Identifiable, Hashable {
    let id = UUID()
    var latitude: Double
    var longitude: Double
}

enum CampgroundBillingStatus: String, CaseIterable, Identifiable, Hashable {
    case trial = "Trial"
    case active = "Active"
    case pastDue = "Past Due"
    case suspended = "Suspended"
    case canceled = "Canceled"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .trial: return .blue
        case .active: return .green
        case .pastDue: return .orange
        case .suspended, .canceled: return .red
        }
    }

    var allowsAccess: Bool {
        self == .trial || self == .active
    }

    var userFacingSummary: String {
        switch self {
        case .trial: return "This campground is in an active trial."
        case .active: return "This campground has an active paid license."
        case .pastDue: return "This campground needs billing attention before access can continue."
        case .suspended: return "This campground is suspended until billing is resolved."
        case .canceled: return "This campground license has been canceled."
        }
    }
}

enum CampgroundBillingInterval: String, CaseIterable, Identifiable, Hashable {
    case monthly = "Monthly"
    case annual = "Annual"
    case lifetime = "Lifetime"

    var id: String { rawValue }
}

enum CampgroundLicenseTier: String, CaseIterable, Identifiable, Hashable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"
    case xl = "XL"

    var id: String { rawValue }
}

struct CampgroundLicense: Hashable {
    var status: CampgroundBillingStatus
    var tier: CampgroundLicenseTier
    var interval: CampgroundBillingInterval
    var renewalDate: Date?
    var trialEndsAt: Date?
    var billingPortalURL: String?
    var licenseKey: String?
    var customSiteLimit: Int?
    var seatLimit: Int?

    private var normalizedLicenseKey: String {
        licenseKey?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
    }

    var siteLimit: Int? {
        guard let prefix = normalizedLicenseKey.first else { return nil }
        switch prefix {
        case "S": return 49
        case "M": return 100
        case "L": return 200
        case "C": return customSiteLimit
        default: return nil
        }
    }

    var siteLimitSummary: String {
        guard let prefix = normalizedLicenseKey.first else {
            return "No campground license key has been configured yet."
        }

        switch prefix {
        case "S":
            return "Small campground license: up to 49 campsites."
        case "M":
            return "Medium campground license: up to 100 campsites."
        case "L":
            return "Large campground license: up to 200 campsites."
        case "C":
            if let customSiteLimit {
                return "XL campground license: manually set to \(customSiteLimit) campsites."
            }
            return "XL campground license: CampVibe Technical Team must manually set the campsite limit."
        default:
            return "This campground license key does not map to a supported campsite limit."
        }
    }

    var headline: String {
        "\(tier.rawValue) \(interval.rawValue)"
    }
}

struct CampLocation: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var subtitle: String
    var icon: PublicLocationIcon = .landmark
    var latitude: Double
    var longitude: Double
}

enum PublicLocationIcon: String, CaseIterable, Identifiable, Hashable {
    case bathhouse = "Bathhouse"
    case store = "Camp Store"
    case dumpStation = "Camper/RV Dump Station"
    case club = "Club"
    case clubhouse = "Clubhouse"
    case eventField = "Event Field"
    case firePit = "Fire Pit"
    case forrest = "Forrest"
    case fort = "Fort"
    case gameRoom = "Game Room"
    case garbageDump = "Garbage Dump"
    case golfCartParking = "Golf Cart Parking"
    case landmark = "Landmark"
    case lakePond = "Lake/Pond"
    case marina = "Marina"
    case messHall = "Mess Hall"
    case office = "Office"
    case pavilion = "Pavilion"
    case playground = "Playground"
    case pool = "Pool"
    case recycling = "Recycling"
    case stage = "Stage"
    case trails = "Trails"
    case vehicleParking = "Vehicle Parking"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .landmark: return "building.2.crop.circle.fill"
        case .messHall: return "fork.knife.circle.fill"
        case .gameRoom: return "gamecontroller.fill"
        case .vehicleParking: return "parkingsign.steeringwheel"
        case .golfCartParking: return "parkingsign.radiowaves.right.and.safetycone"
        case .trails: return "figure.hiking"
        case .fort: return "shield.fill"
        case .dumpStation: return "water.waves.and.arrow.down"
        case .garbageDump: return "trash.circle.fill"
        case .recycling: return "arrow.triangle.2.circlepath.circle.fill"
        case .eventField: return "flag.pattern.checkered"
        case .pool: return "figure.pool.swim"
        case .pavilion: return "tent.fill"
        case .lakePond: return "water.waves"
        case .club: return "figure.socialdance"
        case .clubhouse: return "house.lodge.fill"
        case .firePit: return "flame.fill"
        case .forrest: return "tree.fill"
        case .bathhouse: return "shower.fill"
        case .playground: return "figure.play"
        case .store: return "storefront.fill"
        case .office: return "clipboard.fill"
        case .marina: return "ferry.fill"
        case .stage: return "music.mic"
        }
    }

    private var fallbackSystemImage: String {
        switch self {
        case .bathhouse: return "shower.fill"
        case .store: return "storefront.fill"
        case .dumpStation: return "water.waves.and.arrow.down"
        case .club: return "music.note"
        case .clubhouse: return "house.fill"
        case .eventField: return "flag.fill"
        case .firePit: return "flame.fill"
        case .forrest: return "leaf.fill"
        case .fort: return "shield.fill"
        case .gameRoom: return "gamecontroller.fill"
        case .garbageDump: return "trash.circle.fill"
        case .golfCartParking: return "car.side.fill"
        case .landmark: return "building.2.crop.circle.fill"
        case .lakePond: return "drop.fill"
        case .marina: return "ferry.fill"
        case .messHall: return "fork.knife.circle.fill"
        case .office: return "clipboard.fill"
        case .pavilion: return "tent.fill"
        case .playground: return "figure.play"
        case .pool: return "figure.pool.swim"
        case .recycling: return "arrow.3.trianglepath.circle.fill"
        case .stage: return "music.mic"
        case .trails: return "figure.hiking"
        case .vehicleParking: return "parkingsign.circle.fill"
        }
    }

    var resolvedSystemImage: String {
        UIImage(systemName: systemImage) == nil ? fallbackSystemImage : systemImage
    }

    var color: Color {
        switch self {
        case .landmark: return .orange
        case .messHall: return .yellow
        case .gameRoom: return .purple
        case .vehicleParking: return .gray
        case .golfCartParking: return .mint
        case .trails: return .green
        case .fort: return .brown
        case .dumpStation: return .teal
        case .garbageDump: return .black
        case .recycling: return .cyan
        case .eventField: return .indigo
        case .lakePond: return .blue
        case .pool: return .blue
        case .pavilion: return .green
        case .club: return .pink
        case .clubhouse: return .brown
        case .firePit: return .red
        case .forrest: return .green
        case .bathhouse: return .teal
        case .playground: return .pink
        case .store: return .purple
        case .office: return .indigo
        case .marina: return .cyan
        case .stage: return .mint
        }
    }
}

struct Site: Identifiable, Hashable {
    let id = UUID()
    var number: String
    var occupancy: String
    var camperName: String?
    var pendingApproval: Bool
    var latitude: Double
    var longitude: Double
}

struct VehicleInfo: Hashable {
    var make: String
    var model: String
    var color: String
    var licensePlate: String
    var licensePlateState: String

    var isEmpty: Bool {
        make.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        color.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        licensePlate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        licensePlateState.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct Camper: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var roles: [CamperRole]
    var siteNumber: String?
    var directoryVisible: Bool
    var dateOfBirth: Date
    var memberNumber: String = ""
    var profilePhotoData: Data?
    var profilePhotoSymbolName: String
    var profilePhotoVisibleInDirectory: Bool
    var phoneNumber: String
    var phoneVisibleInDirectory: Bool
    var emailAddress: String
    var emailVisibleInDirectory: Bool
    var facebookUsername: String
    var facebookVisibleInDirectory: Bool
    var instagramUsername: String
    var instagramVisibleInDirectory: Bool
    var snapchatUsername: String
    var snapchatVisibleInDirectory: Bool
    var blueskyUsername: String
    var blueskyVisibleInDirectory: Bool
    var xUsername: String
    var xVisibleInDirectory: Bool
    var blockedCamperNames: [String]
    var moderationRestriction: ModerationRestriction?
    var vehicleInfo: VehicleInfo?
    var vehicleVisibleInDirectory: Bool
    var camperVehicleInfo: VehicleInfo?
    var camperVehicleVisibleInDirectory: Bool
    var doesNotHaveVehicle: Bool = false
    var doesNotHaveCamperVehicle: Bool = false
    var linkedGuardianNames: [String] = []
    var under18InteractionMode: MinorInteractionMode = .allCampers
    var customUnder18AllowedCamperNames: [String] = []
    var canUseMessageBoard: Bool = true
    var lastKnownLatitude: Double? = nil
    var lastKnownLongitude: Double? = nil
}

enum MinorInteractionMode: String, CaseIterable, Identifiable, Hashable {
    case allCampers = "All Campers"
    case minorsAndGuardiansOnly = "Only Under 18 Campers And Linked Parents/Guardians"
    case customGroup = "Custom Group"

    var id: String { rawValue }
}

enum SocialPlatform: String, CaseIterable, Identifiable {
    case facebook
    case instagram
    case snapchat
    case bluesky
    case x

    var id: String { rawValue }

    var title: String {
        switch self {
        case .facebook: return "Facebook"
        case .instagram: return "Instagram"
        case .snapchat: return "Snapchat"
        case .bluesky: return "Bluesky"
        case .x: return "X"
        }
    }

    var icon: String {
        switch self {
        case .facebook: return "f.cursive.circle.fill"
        case .instagram: return "camera.circle.fill"
        case .snapchat: return "message.circle.fill"
        case .bluesky: return "cloud.circle.fill"
        case .x: return "x.circle.fill"
        }
    }
}

enum DirectoryField: Hashable {
    case text(label: String, value: String)
    case social(platform: SocialPlatform, username: String, appURL: URL?, webURL: URL)
}

enum EventStatus: String, CaseIterable, Identifiable {
    case approved = "Approved"
    case pendingApproval = "Pending Approval"
    case cancelled = "Cancelled"
    case rejected = "Rejected"

    var id: String { rawValue }
}

enum EventType: String, CaseIterable, Identifiable {
    case site = "Site Event"
    case publicEvent = "Public Event"

    var id: String { rawValue }
}

enum EventCategory: String, CaseIterable, Identifiable, Hashable {
    case social = "Social"
    case staffNotice = "Staff Notice"
    case activity = "Activity"
    case maintenance = "Maintenance"
    case marketplace = "Marketplace"
    case emergency = "Emergency"

    var id: String { rawValue }
}

enum RSVPStatus: String, CaseIterable, Identifiable, Hashable {
    case going = "Going"
    case maybe = "Maybe"
    case notGoing = "Not Going"

    var id: String { rawValue }
}

enum CalendarEventSyncMode: String, CaseIterable, Identifiable, Hashable {
    case automatic = "Automatically"
    case manual = "Manually"

    var id: String { rawValue }

    var description: String {
        switch self {
        case .automatic:
            return "Campground events are added to your default calendar automatically, and CampVibe keeps the linked event updated."
        case .manual:
            return "CampVibe asks after you RSVP whether you want to add that event to your calendar."
        }
    }
}

enum EmergencyNotificationAudience: String, CaseIterable, Identifiable, Hashable {
    case everyone = "Everyone"
    case allCampers = "All Campers"
    case dayPassers = "Day Passers"
    case extendedDayPassers = "Extended Day Passers"
    case multiPassers = "Multi Passers"
    case nightlyCampers = "Nightly Campers"
    case seasonalCampers = "Seasonal Campers"
    case moderators = "Moderators"
    case parkRangers = "Park Rangers"
    case staff = "Staff"
    case admins = "Admins"
    case campgroundManagement = "Campground Management"

    var id: String { rawValue }

    var displayName: String { rawValue }
}

struct EventRSVP: Identifiable, Hashable {
    let id = UUID()
    var camperName: String
    var status: RSVPStatus
    var guestCount: Int
}

struct CalendarEventLink: Codable, Hashable {
    var eventIdentifier: String
    var lastKnownAvailabilityRawValue: Int?
    var lastKnownModifiedAt: TimeInterval?
}

struct CampEvent: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var type: EventType
    var category: EventCategory = .social
    var creatorName: String
    var hostLabel: String
    var locationLabel: String
    var dateLabel: String
    var startsAt: Date = Date()
    var endsAt: Date? = nil
    var descriptionText: String = ""
    var maxGuests: Int? = nil
    var coverPhotoName: String
    var coverPhotoData: Data? = nil
    var status: EventStatus
    var photoCountForPosts: Int
    var postPhotoData: [Data] = []
    var rsvps: [EventRSVP] = []
}

struct NotificationItem: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var body: String
    var targetEventTitle: String? = nil
    var targetBoardPostID: UUID? = nil
    var targetMinorChatRequestID: UUID? = nil
    var targetChatThreadID: UUID? = nil
    var requestsLocationShareResponse: Bool = false
    var timestamp: String
    var unread: Bool
    var recipientNames: [String] = []
    var audienceRoles: [CamperRole] = []
}

struct ChatThread: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var lastMessage: String
    var unreadCount: Int
    var participantNames: [String]
    var isGroupChat: Bool
    var isArchived: Bool = false
    var customGroupName: String?
    var groupPhotoData: Data?
    var groupPhotoSymbolName: String
    var pendingGuardianApprovalRequestID: UUID? = nil
}

struct ChatMessage: Identifiable, Hashable {
    let id = UUID()
    var senderName: String
    var text: String
    var photoData: [Data] = []
    var videoData: [Data] = []
    var poll: Poll? = nil
    var sentAt: Date
    var deletedForNames: [String]
}

struct LiveLocationShare: Identifiable, Hashable {
    let id = UUID()
    var sharerName: String
    var recipientName: String
    var latitude: Double
    var longitude: Double
    var startedAt: Date
    var expiresAt: Date? = nil
    var isActive: Bool = true

    var isCurrentlyActive: Bool {
        guard isActive else { return false }
        guard let expiresAt else { return true }
        return expiresAt > Date()
    }
}

struct AppAccount: Identifiable, Hashable {
    let id = UUID()
    var campgroundCode: String
    var email: String
    var passwordHash: String
    var passwordResetRequired: Bool = false
    var camperName: String?
    var displayName: String
}

struct BoardComment: Identifiable, Hashable {
    let id = UUID()
    var authorName: String
    var body: String
    var createdAt: Date
    var photoData: [Data] = []
    var videoData: [Data] = []
}

struct PollOption: Identifiable, Hashable {
    let id = UUID()
    var text: String
}

struct PollVote: Identifiable, Hashable {
    let id = UUID()
    var voterName: String
    var optionIDs: [UUID]
}

enum PollResultsVisibility: String, CaseIterable, Identifiable, Hashable {
    case publicResults = "Public Results"
    case privateResults = "Private Results"

    var id: String { rawValue }
}

struct Poll: Identifiable, Hashable {
    let id = UUID()
    var creatorName: String
    var question: String
    var options: [PollOption]
    var votes: [PollVote] = []
    var allowsMultipleSelections: Bool = false
    var resultsVisibility: PollResultsVisibility = .publicResults
}

enum BoardPostCategory: String, CaseIterable, Identifiable, Hashable {
    case general = "General"
    case announcement = "Announcement"
    case question = "Question"
    case lostAndFound = "Lost & Found"
    case marketplace = "Marketplace"
    case event = "Event"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general:
            return "text.bubble"
        case .announcement:
            return "megaphone.fill"
        case .question:
            return "questionmark.bubble.fill"
        case .lostAndFound:
            return "magnifyingglass"
        case .marketplace:
            return "tag.fill"
        case .event:
            return "calendar"
        }
    }
}

struct BoardPost: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var postBody: String
    var category: BoardPostCategory = .general
    var photoCount: Int
    var photoData: [Data]
    var videoData: [Data] = []
    var important: Bool
    var authorName: String
    var createdAt: Date
    var editedAt: Date? = nil
    var commentsLocked: Bool = false
    var hiddenByModeration: Bool = false
    var poll: Poll? = nil
    var comments: [BoardComment]
    var reportedByNames: [String] = []
}

enum CreateChatResult {
    case success(UUID)
    case failure(String)
}

enum SendMessageResult {
    case sent
    case pendingGuardianApproval(String)
    case failure(String)
}

private enum ChatParticipantResolutionResult {
    case success([String])
    case failure(String)
}

enum MinorChatPermissionRequestStatus: String, CaseIterable, Identifiable, Hashable {
    case pending = "Pending"
    case approved = "Approved"
    case denied = "Denied"
    case deniedAndReported = "Denied And Reported"

    var id: String { rawValue }
}

struct MinorChatPermissionRequest: Identifiable, Hashable {
    let id = UUID()
    var threadID: UUID
    var minorName: String
    var initiatingCamperName: String
    var guardianNames: [String]
    var requestedAt: Date
    var status: MinorChatPermissionRequestStatus
    var followUpRequested: Bool? = nil
}

enum ModerationRestrictionKind: String, CaseIterable, Identifiable {
    case posting = "Posting Only"
    case commenting = "Commenting Only"
    case events = "Events Only"
    case both = "Posting And Commenting"
    case postsCommentsAndEvents = "Posting, Commenting, And Events"

    var id: String { rawValue }
}

struct ModerationRestriction: Hashable {
    var kind: ModerationRestrictionKind
    var expiresAt: Date?

    var description: String {
        if let expiresAt {
            return "\(kind.rawValue) suspended until \(expiresAt.formatted(date: .abbreviated, time: .omitted))"
        }
        return "\(kind.rawValue) suspended indefinitely"
    }
}

struct Package: Identifiable, Hashable {
    let id = UUID()
    var recipientName: String
    var carrier: String
    var trackingNumber: String
    var siteNumber: String?
    var notes: String?
    var timestamp: Date
    var status: PackageStatus
    var loggedByName: String?
    var pickedUpByName: String?
    var pickedUpAt: Date?
    var photoData: [Data] = []
}

enum FormFieldKind: String, CaseIterable, Identifiable, Hashable {
    case singleLineText = "Short Text"
    case multiLineText = "Long Text"
    case date = "Date"
    case dateTime = "Date & Time"
    case toggle = "Yes / No"
    case picker = "Options"

    var id: String { rawValue }
}

struct FormField: Identifiable, Hashable {
    let id = UUID()
    var label: String
    var kind: FormFieldKind
    var isRequired: Bool
    var options: [String] = []
    var fieldKey: String? = nil
    var dependsOnFieldKey: String? = nil
    var optionsByDependencyValue: [String: [String]] = [:]
    var visibleWhenParentValues: [String] = []
}

enum FormSubmissionStatus: String, CaseIterable, Identifiable, Hashable {
    case draft = "Draft"
    case submitted = "Submitted"
    case inProgress = "In Progress"
    case approved = "Approved"
    case rejected = "Rejected"
    case closed = "Closed"
    case reopened = "Reopened"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .draft:
            return .gray
        case .submitted:
            return .blue
        case .inProgress:
            return .orange
        case .approved:
            return .green
        case .rejected:
            return .red
        case .closed:
            return .teal
        case .reopened:
            return .yellow
        }
    }
}

struct CampForm: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var description: String
    var createdByName: String
    var isStaffOnly: Bool
    var allowsAttachments: Bool = false
    var fields: [FormField]
}

struct FormAnswer: Identifiable, Hashable {
    let id = UUID()
    var fieldID: UUID
    var value: String
}

struct FormSubmission: Identifiable, Hashable {
    let id = UUID()
    var formID: UUID
    var formTitle: String
    var submittedByName: String
    var submittedByCamperID: UUID? = nil
    var submittedBySiteNumber: String? = nil
    var submittedAt: Date
    var status: FormSubmissionStatus
    var answers: [FormAnswer]
    var closeoutNotes: String? = nil
    var closeoutPhotoData: [Data] = []
    var closeoutVideoData: [Data] = []
    var guestRegistration: GuestRegistrationRecord? = nil
    var photoData: [Data] = []
    var videoData: [Data] = []
}

struct GuestRegistrationRecord: Identifiable, Hashable {
    let id = UUID()
    var linkedCamperID: UUID
    var linkedCamperName: String
    var linkedSiteNumber: String?
    var guestName: String
    var guestEmail: String
    var guestDateOfBirth: Date
    var guestDoesNotHaveVehicle: Bool
    var matchedGuestCamperID: UUID? = nil
    var matchedGuestCamperName: String? = nil
    var accountCreationRegistrationLink: String? = nil
    var arrivalDate: Date
    var departureDate: Date
    var vehicleType: String
    var vehicleMake: String
    var model: String
    var modelNumber: String
    var plateState: String
    var plateNumber: String
}

struct IncidentContactEntry: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var phone: String
    var email: String

    init(id: UUID = UUID(), name: String = "", phone: String = "", email: String = "") {
        self.id = id
        self.name = name
        self.phone = phone
        self.email = email
    }
}

struct IncidentDriverEntry: Identifiable, Hashable, Codable {
    let id: UUID
    var fullName: String
    var address: String
    var identificationType: String
    var otherIdentificationType: String
    var identificationNumber: String
    var phone: String
    var email: String

    init(
        id: UUID = UUID(),
        fullName: String = "",
        address: String = "",
        identificationType: String = "Driver's License",
        otherIdentificationType: String = "",
        identificationNumber: String = "",
        phone: String = "",
        email: String = ""
    ) {
        self.id = id
        self.fullName = fullName
        self.address = address
        self.identificationType = identificationType
        self.otherIdentificationType = otherIdentificationType
        self.identificationNumber = identificationNumber
        self.phone = phone
        self.email = email
    }
}

struct IncidentPropertyTypeEntry: Identifiable, Hashable, Codable {
    let id: UUID
    var propertyType: String
    var otherPropertyType: String

    init(id: UUID = UUID(), propertyType: String = "Vehicle", otherPropertyType: String = "") {
        self.id = id
        self.propertyType = propertyType
        self.otherPropertyType = otherPropertyType
    }
}

enum GuestRegistrationOptions {
    static let vehicleTypes = ["Car", "Truck", "Motorcycle"]

    static let vehicleMakesByType: [String: [String]] = [
        "Car": [
            "Acura", "Alfa Romeo", "Audi", "BMW", "Buick", "Cadillac", "Chevrolet", "Chrysler",
            "Dodge", "Fiat", "Ford", "Genesis", "GMC", "Honda", "Hyundai", "Infiniti", "Jaguar",
            "Kia", "Lexus", "Lincoln", "Mazda", "Mercedes-Benz", "Mini", "Mitsubishi", "Nissan",
            "Polestar", "Porsche", "Ram", "Subaru", "Tesla", "Toyota", "Volkswagen", "Volvo"
        ],
        "Truck": [
            "Chevrolet", "Ford", "GMC", "Honda", "Isuzu", "Jeep", "Nissan", "Ram", "Rivian",
            "Tesla", "Toyota"
        ],
        "Motorcycle": [
            "Aprilia", "BMW", "Can-Am", "Ducati", "Harley-Davidson", "Honda", "Indian",
            "Kawasaki", "KTM", "Moto Guzzi", "Royal Enfield", "Suzuki", "Triumph", "Yamaha",
            "Zero"
        ]
    ]

    static let statePlateOptions = [
        "AL", "AK", "AZ", "AR", "CA", "CO", "CT", "DE", "FL", "GA",
        "HI", "ID", "IL", "IN", "IA", "KS", "KY", "LA", "ME", "MD",
        "MA", "MI", "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ",
        "NM", "NY", "NC", "ND", "OH", "OK", "OR", "PA", "RI", "SC",
        "SD", "TN", "TX", "UT", "VT", "VA", "WA", "WV", "WI", "WY",
        "DC"
    ]
}

enum PackageStatus: String, CaseIterable, Identifiable {
    case arrived = "Arrived"
    case readyForPickup = "Ready for Pickup"
    case pickedUp = "Picked Up"
    case problem = "Problem"
    case returned = "Returned"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .arrived:
            return "shippingbox.fill"
        case .readyForPickup:
            return "bell.badge.fill"
        case .pickedUp:
            return "checkmark.circle.fill"
        case .problem:
            return "exclamationmark.triangle.fill"
        case .returned:
            return "arrow.uturn.backward.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .arrived:
            return .blue
        case .readyForPickup:
            return .orange
        case .pickedUp:
            return .green
        case .problem:
            return .red
        case .returned:
            return .gray
        }
    }
}

struct CampgroundContent: Hashable {
    var campers: [Camper]
    var sites: [Site]
    var events: [CampEvent]
    var notifications: [NotificationItem]
    var minorChatPermissionRequests: [MinorChatPermissionRequest]
    var liveLocationShares: [LiveLocationShare]
    var accounts: [AppAccount]
    var chats: [ChatThread]
    var typingActivityByThreadID: [UUID: [String: Date]]
    var chatMessages: [UUID: [ChatMessage]]
    var boardPosts: [BoardPost]
    var packages: [Package]
    var forms: [CampForm]
    var formSubmissions: [FormSubmission]
}

// Theme model and selection support
enum CampTheme: String, CaseIterable, Identifiable {
    case forest
    case ocean
    case sunset
    case desert
    case mountain
    case meadow

    var id: String { rawValue }

    var name: String {
        switch self {
        case .forest: return "Forest"
        case .ocean: return "Ocean"
        case .sunset: return "Sunset"
        case .desert: return "Desert"
        case .mountain: return "Mountain"
        case .meadow: return "Meadow"
        }
    }

    // Primary tint color that works in both light/dark
    var tint: Color {
        switch self {
        case .forest: return Color.green
        case .ocean: return Color.cyan
        case .sunset: return Color.orange
        case .desert: return Color.brown
        case .mountain: return Color.indigo
        case .meadow: return Color.teal
        }
    }

    // Optional accent for chips/badges
    var accent: Color {
        switch self {
        case .forest: return Color.green.opacity(0.18)
        case .ocean: return Color.cyan.opacity(0.18)
        case .sunset: return Color.orange.opacity(0.18)
        case .desert: return Color.brown.opacity(0.18)
        case .mountain: return Color.indigo.opacity(0.18)
        case .meadow: return Color.teal.opacity(0.18)
        }
    }
}

enum WalletPassError: LocalizedError {
    case passKitUnavailable
    case passEndpointNotConfigured
    case invalidPassURL
    case downloadFailed
    case invalidPassData

    var errorDescription: String? {
        switch self {
        case .passKitUnavailable:
            return "Apple Wallet is not available on this device."
        case .passEndpointNotConfigured:
            return "This campground does not have a Wallet pass endpoint configured yet."
        case .invalidPassURL:
            return "The Wallet pass URL is not valid."
        case .downloadFailed:
            return "The Wallet pass could not be downloaded right now."
        case .invalidPassData:
            return "The downloaded Wallet pass was not valid."
        }
    }
}

private func normalizedImageData(from rawData: Data) -> Data? {
    guard let image = UIImage(data: rawData) else { return nil }
    return image.jpegData(compressionQuality: 0.88) ?? image.pngData()
}

private func normalizedImageData(from item: PhotosPickerItem) async -> Data? {
    guard let rawData = try? await item.loadTransferable(type: Data.self) else { return nil }
    return normalizedImageData(from: rawData)
}

private func seededAssetImageData(named assetName: String) -> Data? {
    guard let image = UIImage(named: assetName) else { return nil }
    return image.jpegData(compressionQuality: 0.9) ?? image.pngData()
}

private func seededAssetImageData(named assetNames: [String]) -> [Data] {
    assetNames.compactMap { seededAssetImageData(named: $0) }
}

private func hashedPassword(_ password: String) -> String {
    let digest = SHA256.hash(data: Data(password.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
}

private func randomCampVibePassword(length: Int = 14) -> String {
    let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%")
    var generator = SystemRandomNumberGenerator()
    return String((0..<length).map { _ in
        alphabet.randomElement(using: &generator) ?? "A"
    })
}

private struct PasswordResetEmailPayload: Encodable {
    var campgroundCode: String
    var email: String
    var newPassword: String
}

private struct GuestAccountInviteEmailPayload: Encodable {
    var campgroundCode: String
    var campgroundName: String
    var guestEmail: String
    var guestFirstName: String
    var camperName: String
    var camperSiteNumber: String
    var accountCreationLink: String
}

private struct PushDeviceRegistrationPayload: Encodable {
    var campgroundCode: String
    var email: String
    var camperName: String
    var roleNames: [String]
    var deviceToken: String
    var pushEnabled: Bool
    var platform: String = "ios"
    var appBundleID: String = "app.CampVibe.CampVibe"
}

private struct EmergencyPushPayload: Encodable {
    var campgroundCode: String
    var title: String
    var body: String
    var audience: String
}

struct EmergencySecurityChallengePayload: Encodable {
    var campgroundCode: String
    var senderEmail: String
    var senderName: String
    var senderRoleNames: [String]
    var deviceToken: String
}

struct EmergencySecurityChallengeResponse: Decodable {
    var ok: Bool
    var challengeID: String
    var challenge: String
    var expiresAt: String
}

struct DeviceTrustEvidencePayload: Encodable {
    var provider: String
    var challenge: String
    var keyID: String?
    var attestationObject: String?
    var assertion: String?
    var deviceCheckToken: String?
}

struct EmergencySenderTokenRequestPayload: Encodable {
    var campgroundCode: String
    var senderEmail: String
    var senderName: String
    var senderRoleNames: [String]
    var deviceToken: String
    var challengeID: String
    var deviceTrust: DeviceTrustEvidencePayload
}

struct EmergencySenderTokenResponse: Decodable {
    var ok: Bool
    var token: String
    var expiresAt: String
}

private func normalizedVideoData(from item: PhotosPickerItem) async -> Data? {
    try? await item.loadTransferable(type: Data.self)
}

private func normalizedImageData(from provider: NSItemProvider) async -> Data? {
    guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return nil }
    return await withCheckedContinuation { continuation in
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            continuation.resume(returning: data.flatMap(normalizedImageData(from:)))
        }
    }
}

private func normalizedVideoData(from provider: NSItemProvider) async -> Data? {
    guard provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) else { return nil }
    return await withCheckedContinuation { continuation in
        provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
            guard let url, let data = try? Data(contentsOf: url) else {
                continuation.resume(returning: nil)
                return
            }
            continuation.resume(returning: data)
        }
    }
}

private func temporaryVideoURL(for data: Data, fileName: String) -> URL? {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName).appendingPathExtension("mov")
    do {
        try data.write(to: url, options: .atomic)
        return url
    } catch {
        return nil
    }
}

enum LiveLocationShareDurationOption: String, CaseIterable, Identifiable {
    case oneHour = "For 1 Hour"
    case endOfDay = "Until End Of Day"
    case specificDateTime = "Until Specific Date And Time"
    case indefinitely = "Indefinitely"

    var id: String { rawValue }
}

final class MediaLibraryCoordinator {
    static let shared = MediaLibraryCoordinator()

    func requestAuthorizationIfNeeded() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .notDetermined else { return }
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    func saveImageData(_ data: Data) async {
        let status = await authorizedStatus()
        guard status == .authorized || status == .limited else { return }
        try? await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
        }
    }

    func saveVideoData(_ data: Data, fileName: String) async {
        let status = await authorizedStatus()
        guard status == .authorized || status == .limited else { return }
        guard let url = temporaryVideoURL(for: data, fileName: fileName) else { return }
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }

    private func authorizedStatus() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .notDetermined {
            return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return current
    }
}

final class DeviceTrustCoordinator {
    static let shared = DeviceTrustCoordinator()

    private let appAttestKeyIDDefaultsKey = "CampVibeAppAttestKeyID"
    private let appAttestKeyAttestedDefaultsKey = "CampVibeAppAttestKeyAttested"

    @MainActor
    func deviceTrustEvidence(for challenge: String) async -> DeviceTrustEvidencePayload? {
        guard let challengeData = Data(base64Encoded: challenge) else { return nil }

        if #available(iOS 14.0, *) {
            if DCAppAttestService.shared.isSupported {
                if let evidence = await appAttestEvidence(for: challenge, challengeData: challengeData) {
                    return evidence
                }
            }
        }

        if DCDevice.current.isSupported {
            return await deviceCheckEvidence(for: challenge)
        }

        return nil
    }

    @MainActor
    @available(iOS 14.0, *)
    private func appAttestEvidence(for challenge: String, challengeData: Data) async -> DeviceTrustEvidencePayload? {
        guard let keyID = await appAttestKeyID() else { return nil }

        let clientDataHash = Data(SHA256.hash(data: challengeData))
        var attestationObjectBase64: String?

        if UserDefaults.standard.bool(forKey: appAttestKeyAttestedDefaultsKey) == false {
            if let attestationObject = await appAttestAttestationObject(for: keyID, clientDataHash: clientDataHash) {
                attestationObjectBase64 = attestationObject.base64EncodedString()
                UserDefaults.standard.set(true, forKey: appAttestKeyAttestedDefaultsKey)
            }
        }

        guard let assertion = await appAttestAssertion(for: keyID, clientDataHash: clientDataHash) else {
            return nil
        }

        return DeviceTrustEvidencePayload(
            provider: "appAttest",
            challenge: challenge,
            keyID: keyID,
            attestationObject: attestationObjectBase64,
            assertion: assertion.base64EncodedString(),
            deviceCheckToken: nil
        )
    }

    @MainActor
    @available(iOS 14.0, *)
    private func appAttestKeyID() async -> String? {
        if let existingKeyID = UserDefaults.standard.string(forKey: appAttestKeyIDDefaultsKey),
           existingKeyID.isEmpty == false {
            return existingKeyID
        }

        let generatedKeyID = await withCheckedContinuation { continuation in
            DCAppAttestService.shared.generateKey { keyID, _ in
                continuation.resume(returning: keyID)
            }
        }

        if let generatedKeyID, generatedKeyID.isEmpty == false {
            UserDefaults.standard.set(generatedKeyID, forKey: appAttestKeyIDDefaultsKey)
        }
        return generatedKeyID
    }

    @MainActor
    @available(iOS 14.0, *)
    private func appAttestAttestationObject(for keyID: String, clientDataHash: Data) async -> Data? {
        await withCheckedContinuation { continuation in
            DCAppAttestService.shared.attestKey(keyID, clientDataHash: clientDataHash) { attestationObject, _ in
                continuation.resume(returning: attestationObject)
            }
        }
    }

    @MainActor
    @available(iOS 14.0, *)
    private func appAttestAssertion(for keyID: String, clientDataHash: Data) async -> Data? {
        await withCheckedContinuation { continuation in
            DCAppAttestService.shared.generateAssertion(keyID, clientDataHash: clientDataHash) { assertion, _ in
                continuation.resume(returning: assertion)
            }
        }
    }

    @MainActor
    private func deviceCheckEvidence(for challenge: String) async -> DeviceTrustEvidencePayload? {
        let token = await withCheckedContinuation { continuation in
            DCDevice.current.generateToken { data, _ in
                continuation.resume(returning: data)
            }
        }

        guard let token else { return nil }

        return DeviceTrustEvidencePayload(
            provider: "deviceCheck",
            challenge: challenge,
            keyID: nil,
            attestationObject: nil,
            assertion: nil,
            deviceCheckToken: token.base64EncodedString()
        )
    }
}

final class NotificationAuthorizationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationAuthorizationCoordinator()

    func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
    }

    @MainActor
    func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true
            if granted {
                registerForRemoteNotifications()
            }
        case .authorized, .provisional, .ephemeral:
            registerForRemoteNotifications()
        case .denied:
            break
        @unknown default:
            break
        }
    }

    func scheduleSystemNotification(for notification: NotificationItem, badgeCount: Int) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        content.badge = NSNumber(value: max(badgeCount, 1))

        let request = UNNotificationRequest(
            identifier: notification.id.uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request)
    }

    func clearAllSystemNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    @MainActor
    private func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound, .badge]
    }
}

final class CalendarEventCoordinator {
    static let shared = CalendarEventCoordinator()

    private let eventStore = EKEventStore()

    private init() {}

    func authorizationStatus() -> EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    func requestAccessIfNeeded() async -> Bool {
        switch authorizationStatus() {
        case .fullAccess, .authorized:
            return true
        case .writeOnly:
            return false
        case .notDetermined:
            if #available(iOS 17.0, *) {
                return (try? await eventStore.requestFullAccessToEvents()) == true
            } else {
                return (try? await eventStore.requestAccess(to: .event)) == true
            }
        case .restricted, .denied:
            return false
        @unknown default:
            return false
        }
    }

    func event(withIdentifier identifier: String) -> EKEvent? {
        eventStore.event(withIdentifier: identifier)
    }

    @discardableResult
    func upsertCalendarEvent(
        for campEvent: CampEvent,
        campgroundName: String,
        currentRSVP: EventRSVP?,
        existingIdentifier: String?
    ) throws -> EKEvent {
        let event = existingIdentifier.flatMap { eventStore.event(withIdentifier: $0) } ?? EKEvent(eventStore: eventStore)
        event.calendar = eventStore.defaultCalendarForNewEvents
        event.title = campEvent.title
        event.startDate = campEvent.startsAt
        event.endDate = campEvent.endsAt ?? campEvent.startsAt.addingTimeInterval(60 * 60)
        event.location = campEvent.locationLabel
        event.notes = calendarNotes(for: campEvent, campgroundName: campgroundName, currentRSVP: currentRSVP)
        event.url = URL(string: "campvibe://event/\(campEvent.id.uuidString)")
        event.availability = calendarAvailability(for: currentRSVP?.status)
        event.alarms = [EKAlarm(relativeOffset: -30 * 60)]
        try eventStore.save(event, span: .thisEvent, commit: true)
        return event
    }

    func removeCalendarEvent(identifier: String) {
        guard let event = eventStore.event(withIdentifier: identifier) else { return }
        try? eventStore.remove(event, span: .thisEvent, commit: true)
    }

    func observedRSVPStatus(from event: EKEvent) -> RSVPStatus? {
        switch event.availability {
        case .busy:
            return .going
        case .tentative:
            return .maybe
        case .free:
            return .notGoing
        default:
            return nil
        }
    }

    func availabilityRawValue(for identifier: String) -> Int? {
        eventStore.event(withIdentifier: identifier)?.availability.rawValue
    }

    func modifiedAt(for identifier: String) -> TimeInterval? {
        eventStore.event(withIdentifier: identifier)?.lastModifiedDate?.timeIntervalSince1970
    }

    private func calendarAvailability(for status: RSVPStatus?) -> EKEventAvailability {
        switch status {
        case .going:
            return .busy
        case .maybe:
            return .tentative
        case .notGoing:
            return .free
        case nil:
            return .notSupported
        }
    }

    private func calendarNotes(for campEvent: CampEvent, campgroundName: String, currentRSVP: EventRSVP?) -> String {
        var lines = [
            "CampVibe Event",
            "Campground: \(campgroundName)",
            "Host: \(campEvent.hostLabel)",
            "Location: \(campEvent.locationLabel)"
        ]

        if campEvent.descriptionText.isEmpty == false {
            lines.append("")
            lines.append(campEvent.descriptionText)
        }

        if let currentRSVP {
            lines.append("")
            lines.append("Your CampVibe RSVP: \(currentRSVP.status.rawValue)")
        }

        lines.append("")
        lines.append("Change this calendar event's availability to Going / Maybe / Not Going in Calendar to let CampVibe mirror your RSVP when possible.")
        return lines.joined(separator: "\n")
    }
}

// MARK: - App Store
final class AppStore: ObservableObject {
    @MainActor static let shared = AppStore()
    private static let typingIndicatorTimeout: TimeInterval = 3
    private static let demoModeDefaultsKey = "CampVibeDemoMode"
    private static let technicalAccessKeyDefaultsKey = "CampVibeTechnicalAccessKey"
    private static let technicalSupportLicenseKey = "CAMPVIBE-SUPPORT-2026"
    private static let appOwnerEmail = "josh@campvibe.app"
    private static let authenticatedCampgroundCodeDefaultsKey = "CampVibeAuthenticatedCampgroundCode"
    private static let authenticatedEmailDefaultsKey = "CampVibeAuthenticatedEmail"
    private static let pushDeviceTokenDefaultsKey = "CampVibePushDeviceToken"
    private static let passwordResetEndpointURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe-api/auth/forgot-password")!
    private static let guestAccountInviteEndpointURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe-api/guest-registrations/send-account-invite")!
    private static let defaultWalletPassURLTemplate = "https://6js.fa4.myftpupload.com/campvibe-api/passes/{campCode}/{memberNumber}.pkpass?name={name}&campgroundName={campgroundName}&siteNumber={siteNumber}&badge={badge}&email={email}"
    private static let guestAccountRegistrationBaseURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe/register")!
    private static let pushNotificationsEnabledDefaultsKey = "CampVibePushNotificationsEnabled"
    private static let calendarSyncModeDefaultsKey = "CampVibeCalendarSyncMode"
    private static let calendarEventLinksDefaultsKey = "CampVibeCalendarEventLinks"
    private static let globalFeatureSettingsDefaultsKey = "CampVibeGlobalFeatureSettings"
    private static let deviceRegistrationEndpointURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe-api/devices/register")!
    private static let deviceUnregistrationEndpointURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe-api/devices/unregister")!
    private static let emergencySecurityChallengeEndpointURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe-api/security/challenge")!
    private static let emergencySenderTokenEndpointURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe-api/auth/emergency-sender-token")!
    private static let emergencyPushEndpointURL = URL(string: "https://6js.fa4.myftpupload.com/campvibe-api/notifications/emergency")!
    private static let emergencyPushBootstrapSecret = "campvibe-emergency-push-v1"

    @Published var currentCampground: Campground
    @Published var campgrounds: [Campground]
    @Published var campers: [Camper]
    @Published var sites: [Site]
    @Published var events: [CampEvent]
    @Published var notifications: [NotificationItem]
    @Published var minorChatPermissionRequests: [MinorChatPermissionRequest]
    @Published var liveLocationShares: [LiveLocationShare]
    @Published var accounts: [AppAccount]
    @Published var chats: [ChatThread]
    @Published var typingActivityByThreadID: [UUID: [String: Date]]
    @Published var chatMessages: [UUID: [ChatMessage]]
    @Published var boardPosts: [BoardPost]
    @Published var forms: [CampForm]
    @Published var formSubmissions: [FormSubmission]
    @Published var selectedEvent: CampEvent?
    @Published var selectedCampgroundIndex: Int = 0
    @Published var packages: [Package]
    @Published var hideBlockedMessages: Bool = true
    @Published var showArchivedChats: Bool = false
    @Published var selectedTab: AppTab = .home
    @Published var mapFocusedSiteNumber: String?
    @Published var selectedChatThreadID: UUID?
    @Published var homeShortcutDestination: HomeShortcutDestination?
    @Published var showNotificationsSheet = false
    @Published var isDemoMode: Bool {
        didSet {
            UserDefaults.standard.set(isDemoMode, forKey: Self.demoModeDefaultsKey)
        }
    }
    @Published var technicalAccessLicenseKey: String {
        didSet {
            UserDefaults.standard.set(technicalAccessLicenseKey, forKey: Self.technicalAccessKeyDefaultsKey)
        }
    }
    @Published var authenticatedCampgroundCode: String? {
        didSet {
            UserDefaults.standard.set(authenticatedCampgroundCode, forKey: Self.authenticatedCampgroundCodeDefaultsKey)
        }
    }
    @Published var authenticatedEmail: String? {
        didSet {
            UserDefaults.standard.set(authenticatedEmail, forKey: Self.authenticatedEmailDefaultsKey)
        }
    }
    @Published var passwordChangeRequiredEmail: String?
    @Published var pushDeviceToken: String? {
        didSet {
            UserDefaults.standard.set(pushDeviceToken, forKey: Self.pushDeviceTokenDefaultsKey)
        }
    }
    @Published var pushNotificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(pushNotificationsEnabled, forKey: Self.pushNotificationsEnabledDefaultsKey)
            if pushNotificationsEnabled == false {
                NotificationAuthorizationCoordinator.shared.clearAllSystemNotifications()
            }
            Task {
                await syncPushRegistrationIfPossible()
            }
        }
    }
    @Published var calendarSyncMode: CalendarEventSyncMode {
        didSet {
            UserDefaults.standard.set(calendarSyncMode.rawValue, forKey: Self.calendarSyncModeDefaultsKey)
            Task { @MainActor in
                await handleCalendarSyncModeChanged()
            }
        }
    }
    @Published var globalFeatureSettings: CampFeatureSettings {
        didSet {
            persistGlobalFeatureSettings()
            reconcileSelectedDestinationsForFeatureAvailability()
        }
    }
    @Published private(set) var lastRefreshAtByDomain: [AppRefreshDomain: Date] = [:]

    @Published var currentUser: Camper

    @Published var selectedTheme: CampTheme = .forest

    private var campgroundContentByCode: [String: CampgroundContent]
    private var calendarEventLinksByKey: [String: CalendarEventLink] {
        didSet {
            persistCalendarEventLinks()
        }
    }
    private var cancellables = Set<AnyCancellable>()

    var isStaffOrAdmin: Bool {
        currentUser.roles.contains(.staffCamper) ||
        currentUser.roles.contains(.maintenanceCamper) ||
        currentUser.roles.contains(.campgroundManager) ||
        currentUser.roles.contains(.adminCamper)
    }

    var isSignedInAsAppOwner: Bool {
        authenticatedEmail?.caseInsensitiveCompare(Self.appOwnerEmail) == .orderedSame
    }

    var hasCampVibeTechnicalAccess: Bool {
        technicalAccessLicenseKey == Self.technicalSupportLicenseKey || isSignedInAsAppOwner
    }

    var hasCampgroundManagementAccess: Bool {
        isStaffOrAdmin || hasCampVibeTechnicalAccess
    }

    var canManageFeatureToggles: Bool {
        hasCampVibeTechnicalAccess
    }

    var canModerateCampers: Bool {
        isStaffOrAdmin || currentUser.roles.contains(.parkRanger) || hasCampVibeTechnicalAccess
    }

    var canCurrentUserManageBilling: Bool {
        hasCampgroundManagementAccess
    }

    var isSignedIn: Bool {
        authenticatedCampgroundCode?.isEmpty == false && authenticatedEmail?.isEmpty == false
    }

    var canCurrentUserSwitchCampgrounds: Bool {
        isDemoMode || hasCampVibeTechnicalAccess
    }

    var currentCampgroundHasAccess: Bool {
        isDemoMode || hasCampVibeTechnicalAccess || currentCampground.license.status.allowsAccess
    }

    func isFeatureEnabled(_ feature: CampFeature) -> Bool {
        hasCampVibeTechnicalAccess || (globalFeatureSettings.isEnabled(feature) && currentCampground.featureSettings.isEnabled(feature))
    }

    var canPersistCurrentCampgroundChanges: Bool {
        hasCampVibeTechnicalAccess || (currentCampground.license.status.allowsAccess && isDemoMode == false)
    }

    var currentCampgroundRequiresBillingAttention: Bool {
        isDemoMode == false && hasCampVibeTechnicalAccess == false && currentCampgroundHasAccess == false
    }

    private func markRefreshed(_ domains: [AppRefreshDomain]) {
        let refreshedAt = Date()
        for domain in domains {
            lastRefreshAtByDomain[domain] = refreshedAt
        }
    }

    private func applySharedRefreshMaintenance() {
        pruneExpiredLiveLocationShares()
        reconcileMinorSafetyState()
        reconcileSelectedDestinationsForFeatureAvailability()
        syncRSVPsFromLinkedCalendarEvents()
    }

    func refreshForAppLaunch() async {
        applySharedRefreshMaintenance()
        syncAutomaticCalendarEventsIfAuthorized()
        await syncPushRegistrationIfPossible()
        markRefreshed(AppRefreshDomain.allCases)
    }

    func refreshForForegroundActivation() async {
        applySharedRefreshMaintenance()
        syncAutomaticCalendarEventsIfAuthorized()
        await syncPushRegistrationIfPossible()
        markRefreshed([.communication, .safety, .notifications, .events, .licensing, .profile])
    }

    func handlePushTriggeredRefresh(userInfo: [AnyHashable: Any] = [:]) async {
        let routingHint = ((userInfo["type"] as? String) ?? (userInfo["category"] as? String) ?? (userInfo["refresh"] as? String) ?? "")
            .lowercased()

        var domains: Set<AppRefreshDomain> = [.notifications]
        if routingHint.contains("message") || routingHint.contains("chat") {
            domains.formUnion([.messages, .communication])
        }
        if routingHint.contains("emergency") || routingHint.contains("guardian") || routingHint.contains("safety") || routingHint.contains("location") {
            domains.formUnion([.safety, .communication, .map])
        }
        if routingHint.contains("event") {
            domains.insert(.events)
        }
        if routingHint.contains("board") || routingHint.contains("post") {
            domains.insert(.board)
        }
        if routingHint.contains("package") {
            domains.insert(.packages)
        }
        if routingHint.contains("form") || routingHint.contains("submission") {
            domains.insert(.forms)
        }
        if domains == [.notifications] {
            domains.formUnion([.communication, .safety, .events, .board, .packages, .forms])
        }

        applySharedRefreshMaintenance()
        markRefreshed(Array(domains))
    }

    func refreshHomeScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.home, .events, .board, .licensing])
    }

    func refreshDirectoryScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.directory, .profile])
    }

    func refreshMapScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.map, .safety, .communication])
    }

    func refreshEventsScreen() async {
        applySharedRefreshMaintenance()
        syncAutomaticCalendarEventsIfAuthorized()
        markRefreshed([.events])
    }

    func refreshMessagesScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.messages, .communication, .safety])
    }

    func refreshBoardScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.board, .communication])
    }

    func refreshPackagesScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.packages])
    }

    func refreshFormsScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.forms])
    }

    func refreshNotificationsScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.notifications, .communication, .safety])
    }

    func refreshProfileScreen() async {
        applySharedRefreshMaintenance()
        markRefreshed([.profile, .licensing])
    }

    var currentCampgroundSiteLimit: Int? {
        currentCampground.license.siteLimit
    }

    var currentCampgroundCanAddSites: Bool {
        guard let currentCampgroundSiteLimit else { return false }
        return sites.count < currentCampgroundSiteLimit
    }

    func currentCampgroundSiteLimitSubtitle() -> String {
        let limitSummary = currentCampground.license.siteLimitSummary
        if let currentCampgroundSiteLimit {
            return "\(limitSummary) Currently using \(sites.count) of \(currentCampgroundSiteLimit) sites."
        }
        return limitSummary
    }

    var demoModeSummary: String {
        "You’re exploring seeded demo campgrounds. Everything is browsable, but changes won’t save until you join a campground."
    }

    func currentCampgroundLicenseSubtitle() -> String {
        let license = currentCampground.license
        if license.status == .trial, let trialEndsAt = license.trialEndsAt {
            return "Trial ends \(trialEndsAt.formatted(date: .abbreviated, time: .omitted))"
        }
        if let renewalDate = license.renewalDate, license.status == .active {
            return "Renews \(renewalDate.formatted(date: .abbreviated, time: .omitted))"
        }
        return license.status.userFacingSummary
    }

    var canCurrentUserReviewReportedPosts: Bool {
        currentUser.roles.contains(.moderatorCamper) || hasCampgroundManagementAccess
    }

    var canCurrentUserPinBoardPosts: Bool {
        currentUser.roles.contains(.parkRanger) || hasCampgroundManagementAccess
    }

    var canCurrentUserModerateBoard: Bool {
        currentUser.roles.contains(.moderatorCamper) || currentUser.roles.contains(.parkRanger) || hasCampgroundManagementAccess
    }

    var canCurrentUserSendEmergencyNotifications: Bool {
        currentUser.roles.contains(.parkRanger) || hasCampgroundManagementAccess
    }

    var visibleNotifications: [NotificationItem] {
        if hasCampVibeTechnicalAccess {
            return notifications
        }
        return notifications.filter { item in
            let recipientMatch = item.recipientNames.isEmpty || item.recipientNames.contains(currentUser.name)
            let roleMatch = item.audienceRoles.isEmpty || item.audienceRoles.contains { role in
                currentUser.roles.contains(role)
            }
            let shouldHidePendingMinorRequest = item.targetMinorChatRequestID.flatMap { requestID in
                minorChatPermissionRequests.first(where: { $0.id == requestID && $0.status == .pending })
            } != nil
            return recipientMatch && roleMatch && shouldHidePendingMinorRequest == false
        }
    }

    var pendingMinorChatPermissionRequestsForCurrentUser: [MinorChatPermissionRequest] {
        minorChatPermissionRequests
            .filter {
                $0.status == .pending &&
                (hasCampVibeTechnicalAccess || $0.guardianNames.contains(currentUser.name))
            }
            .sorted { $0.requestedAt > $1.requestedAt }
    }

    var reportedBoardPosts: [BoardPost] {
        boardPosts.filter { $0.reportedByNames.isEmpty == false }
    }

    func openShortcutSection(_ section: CampVibeShortcutSection) {
        switch section {
        case .home:
            selectedTab = .home
            homeShortcutDestination = nil
            showNotificationsSheet = false
        case .map:
            guard isFeatureEnabled(.map) else {
                selectedTab = .home
                return
            }
            selectedTab = .map
        case .events:
            guard isFeatureEnabled(.events) else {
                selectedTab = .home
                return
            }
            selectedTab = .events
        case .messages:
            guard isFeatureEnabled(.messages) else {
                selectedTab = .home
                return
            }
            selectedTab = .messages
        case .profile:
            selectedTab = .profile
        case .directory:
            guard isFeatureEnabled(.directory) else { return }
            selectedTab = .home
            homeShortcutDestination = .directory
            showNotificationsSheet = false
        case .messageBoard:
            guard isFeatureEnabled(.messageBoards) else { return }
            selectedTab = .home
            homeShortcutDestination = .board
            showNotificationsSheet = false
        case .forms:
            guard isFeatureEnabled(.forms) else { return }
            selectedTab = .home
            homeShortcutDestination = .forms
            showNotificationsSheet = false
        case .packages:
            guard isFeatureEnabled(.packages) else { return }
            selectedTab = .home
            homeShortcutDestination = .packages
            showNotificationsSheet = false
        case .notifications:
            selectedTab = .home
            homeShortcutDestination = nil
            showNotificationsSheet = true
        }
    }

    private func reconcileSelectedDestinationsForFeatureAvailability() {
        if selectedTab == .map && isFeatureEnabled(.map) == false {
            selectedTab = .home
        }
        if selectedTab == .events && isFeatureEnabled(.events) == false {
            selectedTab = .home
        }
        if selectedTab == .messages && isFeatureEnabled(.messages) == false {
            selectedTab = .home
        }

        if let homeShortcutDestination {
            switch homeShortcutDestination {
            case .directory where isFeatureEnabled(.directory) == false:
                self.homeShortcutDestination = nil
            case .board where isFeatureEnabled(.messageBoards) == false:
                self.homeShortcutDestination = nil
            case .forms where isFeatureEnabled(.forms) == false:
                self.homeShortcutDestination = nil
            case .packages where isFeatureEnabled(.packages) == false:
                self.homeShortcutDestination = nil
            default:
                break
            }
        }
    }

    func bindingForGlobalFeature(_ feature: CampFeature) -> Binding<Bool> {
        Binding(
            get: { self.globalFeatureSettings.isEnabled(feature) },
            set: { newValue in
                self.globalFeatureSettings.set(feature, isEnabled: newValue)
            }
        )
    }

    func bindingForCurrentCampgroundFeature(_ feature: CampFeature) -> Binding<Bool> {
        Binding(
            get: { self.currentCampground.featureSettings.isEnabled(feature) },
            set: { newValue in
                guard self.isDemoMode == false else { return }
                self.currentCampground.featureSettings.set(feature, isEnabled: newValue)
                self.syncCurrentCampground()
                self.reconcileSelectedDestinationsForFeatureAvailability()
            }
        )
    }

    init() {
        let currentCalendar = Calendar.current
        let willowLocations = [
            CampLocation(name: "Pool", subtitle: "Public event area", icon: .pool, latitude: 42.43076, longitude: -84.32073),
            CampLocation(name: "Pavilion", subtitle: "Covered gathering space", icon: .pavilion, latitude: 42.43102, longitude: -84.32095),
            CampLocation(name: "Clubhouse", subtitle: "Indoor activities", icon: .clubhouse, latitude: 42.43110, longitude: -84.32071),
            CampLocation(name: "Fire Pit Area", subtitle: "Evening events", icon: .firePit, latitude: 42.43066, longitude: -84.32108)
        ]
        let willowBoundaryPoints = [
            CampgroundBoundaryPoint(latitude: 42.42945, longitude: -84.32195),
            CampgroundBoundaryPoint(latitude: 42.42935, longitude: -84.32025),
            CampgroundBoundaryPoint(latitude: 42.43205, longitude: -84.32010),
            CampgroundBoundaryPoint(latitude: 42.43215, longitude: -84.32190)
        ]
        let pineLocations = [
            CampLocation(name: "North Meadow", subtitle: "Morning meetups", icon: .landmark, latitude: 39.22610, longitude: -123.76690),
            CampLocation(name: "Lakefront Stage", subtitle: "Public performances", icon: .stage, latitude: 39.22572, longitude: -123.76615),
            CampLocation(name: "Rec Hall", subtitle: "Indoor gatherings", icon: .clubhouse, latitude: 39.22632, longitude: -123.76722),
            CampLocation(name: "Marina Dock", subtitle: "Waterfront hangout", icon: .marina, latitude: 39.22591, longitude: -123.76578)
        ]
        let pineBoundaryPoints = [
            CampgroundBoundaryPoint(latitude: 39.22490, longitude: -123.76790),
            CampgroundBoundaryPoint(latitude: 39.22485, longitude: -123.76530),
            CampgroundBoundaryPoint(latitude: 39.22695, longitude: -123.76510),
            CampgroundBoundaryPoint(latitude: 39.22705, longitude: -123.76775)
        ]

        let willow = Campground(
            name: "Willow Creek Campground",
            campCode: "WILLOW123",
            email: "office@willowcreekcamp.com",
            phoneNumber: "(555) 010-0001",
            physicalAddress: "123 Willow Creek Road, Mason, MI 48854",
            website: "www.willowcreekcamp.com",
            bookingURL: "www.willowcreekcamp.com/book",
            latitude: 42.43016622495133,
            longitude: -84.3212713432367,
            isPrivateMembersOnly: true,
            license: CampgroundLicense(
                status: .active,
                tier: .small,
                interval: .annual,
                renewalDate: currentCalendar.date(byAdding: .day, value: 248, to: Date()),
                trialEndsAt: nil,
                billingPortalURL: "https://billing.campvibe.app/portal/WILLOW123",
                licenseKey: "S-WILLOW-2026",
                customSiteLimit: nil,
                seatLimit: 400
            ),
            logoData: nil,
            walletPassURLTemplate: Self.defaultWalletPassURLTemplate,
            locations: willowLocations,
            boundaryPoints: willowBoundaryPoints
        )

        let pine = Campground(
            name: "Pine Ridge Resort",
            campCode: "PINE456",
            email: "hello@pineridge.com",
            phoneNumber: "(555) 020-0002",
            physicalAddress: "88 Pine Ridge Lane, Fort Bragg, CA 95437",
            website: "www.pineridge.com",
            bookingURL: "www.pineridge.com/stay",
            latitude: 39.22643,
            longitude: -123.76589,
            isPrivateMembersOnly: false,
            license: CampgroundLicense(
                status: .active,
                tier: .medium,
                interval: .monthly,
                renewalDate: currentCalendar.date(byAdding: .day, value: 21, to: Date()),
                trialEndsAt: nil,
                billingPortalURL: "https://billing.campvibe.app/portal/PINE456",
                licenseKey: "M-PINE-2026",
                customSiteLimit: nil,
                seatLimit: 150
            ),
            logoData: nil,
            walletPassURLTemplate: nil,
            locations: pineLocations,
            boundaryPoints: pineBoundaryPoints
        )

        self.campgrounds = [willow, pine]
        self.currentCampground = willow
        self.isDemoMode = UserDefaults.standard.bool(forKey: Self.demoModeDefaultsKey)
        self.technicalAccessLicenseKey = UserDefaults.standard.string(forKey: Self.technicalAccessKeyDefaultsKey) ?? ""
        self.authenticatedCampgroundCode = UserDefaults.standard.string(forKey: Self.authenticatedCampgroundCodeDefaultsKey)
        self.authenticatedEmail = UserDefaults.standard.string(forKey: Self.authenticatedEmailDefaultsKey)
        self.pushDeviceToken = UserDefaults.standard.string(forKey: Self.pushDeviceTokenDefaultsKey)
        if UserDefaults.standard.object(forKey: Self.pushNotificationsEnabledDefaultsKey) == nil {
            self.pushNotificationsEnabled = true
        } else {
            self.pushNotificationsEnabled = UserDefaults.standard.bool(forKey: Self.pushNotificationsEnabledDefaultsKey)
        }
        let savedCalendarSyncMode = UserDefaults.standard.string(forKey: Self.calendarSyncModeDefaultsKey)
            .flatMap(CalendarEventSyncMode.init(rawValue:))
        self.calendarSyncMode = savedCalendarSyncMode ?? .manual
        self.globalFeatureSettings = Self.loadPersistedGlobalFeatureSettings()

        self.campgroundContentByCode = [:]
        self.calendarEventLinksByKey = Self.loadPersistedCalendarEventLinks()

        // Temporary default to satisfy initialization rules; will set real user after campers are loaded
        self.currentUser = Camper(
            name: "",
            roles: [],
            siteNumber: nil,
            directoryVisible: false,
            dateOfBirth: currentCalendar.date(byAdding: .year, value: -30, to: Date()) ?? Date(),
            profilePhotoData: nil,
            profilePhotoSymbolName: "person.crop.circle.fill",
            profilePhotoVisibleInDirectory: true,
            phoneNumber: "",
            phoneVisibleInDirectory: false,
            emailAddress: "",
            emailVisibleInDirectory: false,
            facebookUsername: "",
            facebookVisibleInDirectory: false,
            instagramUsername: "",
            instagramVisibleInDirectory: false,
            snapchatUsername: "",
            snapchatVisibleInDirectory: false,
            blueskyUsername: "",
            blueskyVisibleInDirectory: false,
            xUsername: "",
            xVisibleInDirectory: false,
            blockedCamperNames: [],
            moderationRestriction: nil,
            vehicleInfo: nil,
            vehicleVisibleInDirectory: false,
            camperVehicleInfo: nil,
            camperVehicleVisibleInDirectory: false
        )
        self.campers = []
        self.sites = []
        self.events = []
        self.notifications = []
        self.minorChatPermissionRequests = []
        self.liveLocationShares = []
        self.accounts = []
        self.chats = []
        self.typingActivityByThreadID = [:]
        self.chatMessages = [:]
        self.boardPosts = []
        self.forms = []
        self.formSubmissions = []
        self.packages = []

        let willowContent = Self.makeWillowContent(currentCalendar: currentCalendar)
        let pineContent = Self.makePineContent(currentCalendar: currentCalendar)
        self.campgroundContentByCode = [
            willow.campCode: willowContent,
            pine.campCode: pineContent
        ]
        loadContent(for: willow)
        restoreAuthenticatedSessionIfPossible()

        NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.syncRSVPsFromLinkedCalendarEvents()
                }
            }
            .store(in: &cancellables)
    }

    func switchCampground(to campground: Campground) {
        guard canCurrentUserSwitchCampgrounds || campground.id == currentCampground.id else { return }
        saveCurrentCampgroundContent()
        currentCampground = campground
        loadContent(for: campground)
        syncAutomaticCalendarEventsIfAuthorized()
        Task {
            await syncPushRegistrationIfPossible()
        }
    }

    func joinCurrentCampground() {
        isDemoMode = false
    }

    var calendarAccessStatusSummary: String {
        switch CalendarEventCoordinator.shared.authorizationStatus() {
        case .fullAccess, .authorized:
            return "Calendar access is enabled."
        case .writeOnly:
            return "Calendar write-only access is enabled, but RSVP sync back into CampVibe needs full calendar access."
        case .notDetermined:
            return "CampVibe will ask for calendar access when you add or sync an event."
        case .restricted:
            return "Calendar access is restricted on this device."
        case .denied:
            return "Calendar access is turned off for CampVibe."
        @unknown default:
            return "Calendar access status is unavailable."
        }
    }

    func hasLinkedCalendarEvent(for event: CampEvent) -> Bool {
        linkedCalendarEvent(for: event) != nil
    }

    func requestCalendarAccess() async -> Bool {
        await CalendarEventCoordinator.shared.requestAccessIfNeeded()
    }

    @discardableResult
    func addEventToCalendarManually(_ event: CampEvent) async -> Bool {
        guard await requestCalendarAccess() else { return false }
        let currentEvent = self.event(withID: event.id) ?? event
        syncCalendarEvent(currentEvent)
        return hasLinkedCalendarEvent(for: currentEvent)
    }

    private static func loadPersistedCalendarEventLinks() -> [String: CalendarEventLink] {
        guard let data = UserDefaults.standard.data(forKey: Self.calendarEventLinksDefaultsKey),
              let links = try? JSONDecoder().decode([String: CalendarEventLink].self, from: data) else {
            return [:]
        }
        return links
    }

    private static func loadPersistedGlobalFeatureSettings() -> CampFeatureSettings {
        guard let data = UserDefaults.standard.data(forKey: Self.globalFeatureSettingsDefaultsKey),
              let settings = try? JSONDecoder().decode(CampFeatureSettings.self, from: data) else {
            return CampFeatureSettings()
        }
        return settings
    }

    private func persistCalendarEventLinks() {
        guard let data = try? JSONEncoder().encode(calendarEventLinksByKey) else { return }
        UserDefaults.standard.set(data, forKey: Self.calendarEventLinksDefaultsKey)
    }

    private func persistGlobalFeatureSettings() {
        guard let data = try? JSONEncoder().encode(globalFeatureSettings) else { return }
        UserDefaults.standard.set(data, forKey: Self.globalFeatureSettingsDefaultsKey)
    }

    private var currentCalendarLinkUserKey: String {
        if let trimmedAuthenticatedEmail = authenticatedEmail?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           trimmedAuthenticatedEmail.isEmpty == false {
            return trimmedAuthenticatedEmail
        }
        return currentUser.name.lowercased()
    }

    private func calendarEventKey(for event: CampEvent) -> String {
        "\(currentCampground.campCode)|\(currentCalendarLinkUserKey)|\(event.id.uuidString)"
    }

    private func linkedCalendarEvent(for event: CampEvent) -> CalendarEventLink? {
        calendarEventLinksByKey[calendarEventKey(for: event)]
    }

    private func handleCalendarSyncModeChanged() async {
        guard calendarSyncMode == .automatic else { return }
        guard await requestCalendarAccess() else { return }
        syncAutomaticCalendarEventsIfAuthorized()
    }

    private func syncAutomaticCalendarEventsIfAuthorized() {
        guard calendarSyncMode == .automatic else { return }
        switch CalendarEventCoordinator.shared.authorizationStatus() {
        case .fullAccess, .authorized:
            break
        default:
            return
        }

        let visibleEventIDs = Set(events.map(\.id))
        let currentPrefix = "\(currentCampground.campCode)|\(currentCalendarLinkUserKey)|"
        for event in events {
            syncCalendarEvent(event)
        }

        let staleKeys = calendarEventLinksByKey.keys.filter { key in
            key.hasPrefix(currentPrefix) &&
            visibleEventIDs.contains(where: { key.hasSuffix($0.uuidString) }) == false
        }
        for key in staleKeys {
            if let identifier = calendarEventLinksByKey[key]?.eventIdentifier {
                CalendarEventCoordinator.shared.removeCalendarEvent(identifier: identifier)
            }
            calendarEventLinksByKey.removeValue(forKey: key)
        }
    }

    private func syncCalendarEvent(_ event: CampEvent) {
        switch CalendarEventCoordinator.shared.authorizationStatus() {
        case .fullAccess, .authorized:
            break
        default:
            return
        }

        guard event.status == .approved else {
            removeLinkedCalendarEvent(for: event)
            return
        }

        let currentRSVP = myRSVP(for: event)
        let existingLink = linkedCalendarEvent(for: event)
        if calendarSyncMode == .manual && existingLink == nil {
            return
        }

        do {
            let calendarEvent = try CalendarEventCoordinator.shared.upsertCalendarEvent(
                for: event,
                campgroundName: currentCampground.name,
                currentRSVP: currentRSVP,
                existingIdentifier: existingLink?.eventIdentifier
            )
            guard let eventIdentifier = calendarEvent.eventIdentifier else { return }
            calendarEventLinksByKey[calendarEventKey(for: event)] = CalendarEventLink(
                eventIdentifier: eventIdentifier,
                lastKnownAvailabilityRawValue: calendarEvent.availability.rawValue,
                lastKnownModifiedAt: calendarEvent.lastModifiedDate?.timeIntervalSince1970
            )
        } catch {
            appLogger.error("Calendar sync failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func removeLinkedCalendarEvent(for event: CampEvent) {
        let key = calendarEventKey(for: event)
        guard let link = calendarEventLinksByKey[key] else { return }
        CalendarEventCoordinator.shared.removeCalendarEvent(identifier: link.eventIdentifier)
        calendarEventLinksByKey.removeValue(forKey: key)
    }

    private func syncRSVPsFromLinkedCalendarEvents() {
        let relevantEvents = events.filter { linkedCalendarEvent(for: $0) != nil }
        for event in relevantEvents {
            let key = calendarEventKey(for: event)
            guard let link = calendarEventLinksByKey[key],
                  let linkedEvent = CalendarEventCoordinator.shared.event(withIdentifier: link.eventIdentifier) else {
                if calendarSyncMode == .automatic {
                    syncCalendarEvent(event)
                } else {
                    calendarEventLinksByKey.removeValue(forKey: key)
                }
                continue
            }

            let latestAvailability = linkedEvent.availability.rawValue
            let latestModifiedAt = linkedEvent.lastModifiedDate?.timeIntervalSince1970
            let availabilityChanged = latestAvailability != link.lastKnownAvailabilityRawValue
            let modificationChanged = latestModifiedAt != link.lastKnownModifiedAt

            if availabilityChanged,
               modificationChanged,
               let mirroredStatus = CalendarEventCoordinator.shared.observedRSVPStatus(from: linkedEvent) {
                updateRSVPFromCalendar(for: event.id, status: mirroredStatus)
            }

            calendarEventLinksByKey[key] = CalendarEventLink(
                eventIdentifier: link.eventIdentifier,
                lastKnownAvailabilityRawValue: latestAvailability,
                lastKnownModifiedAt: latestModifiedAt
            )
        }
    }

    private func updateRSVPFromCalendar(for eventID: UUID, status: RSVPStatus) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        if let rsvpIndex = events[index].rsvps.firstIndex(where: { $0.camperName == currentUser.name }) {
            events[index].rsvps[rsvpIndex].status = status
            if status == .notGoing {
                events[index].rsvps[rsvpIndex].guestCount = 0
            } else if events[index].rsvps[rsvpIndex].guestCount == 0 {
                events[index].rsvps[rsvpIndex].guestCount = 1
            }
        } else {
            events[index].rsvps.append(
                EventRSVP(
                    camperName: currentUser.name,
                    status: status,
                    guestCount: status == .notGoing ? 0 : 1
                )
            )
        }
        saveCurrentCampgroundContent()
    }

    func inferredLicenseTier(for licenseKey: String) -> CampgroundLicenseTier? {
        guard let prefix = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().first else { return nil }
        switch prefix {
        case "S": return .small
        case "M": return .medium
        case "L": return .large
        case "C": return .xl
        default: return nil
        }
    }

    private func generatedCampCode(from campgroundName: String) -> String {
        let sanitized = campgroundName
            .uppercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
        let base = String((sanitized.isEmpty ? "CAMP" : sanitized).prefix(6))
        var suffix = 100
        var candidate = "\(base)\(suffix)"
        let existingCodes = Set(campgrounds.map(\.campCode))

        while existingCodes.contains(candidate) {
            suffix += 1
            candidate = "\(base)\(suffix)"
        }

        return candidate
    }

    func createCampgroundManually(name: String, licenseKey: String, isPrivateMembersOnly: Bool) -> String? {
        guard hasCampgroundManagementAccess else {
            return "Only CampVibe owners and staff can create a campground."
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLicenseKey = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard trimmedName.isEmpty == false else {
            return "Enter a campground name."
        }
        guard let tier = inferredLicenseTier(for: trimmedLicenseKey) else {
            return "Enter a valid campground license key that starts with S, M, L, or C."
        }
        guard campgrounds.contains(where: { $0.license.licenseKey?.caseInsensitiveCompare(trimmedLicenseKey) == .orderedSame }) == false else {
            return "That campground license key is already in use."
        }

        let campCode = generatedCampCode(from: trimmedName)
        let newCampground = Campground(
            name: trimmedName,
            campCode: campCode,
            email: "",
            phoneNumber: "",
            physicalAddress: "",
            website: "",
            bookingURL: "",
            latitude: nil,
            longitude: nil,
            isPrivateMembersOnly: isPrivateMembersOnly,
            license: CampgroundLicense(
                status: .active,
                tier: tier,
                interval: .annual,
                renewalDate: Calendar.current.date(byAdding: .year, value: 1, to: Date()),
                trialEndsAt: nil,
                billingPortalURL: nil,
                licenseKey: trimmedLicenseKey,
                customSiteLimit: trimmedLicenseKey.first == "C" ? 200 : nil,
                seatLimit: nil
            ),
            logoData: nil,
            walletPassURLTemplate: isPrivateMembersOnly ? Self.defaultWalletPassURLTemplate : nil,
            locations: [],
            boundaryPoints: []
        )

        campgrounds.append(newCampground)
        campgroundContentByCode[campCode] = CampgroundContent(
            campers: [],
            sites: [],
            events: [],
            notifications: [],
            minorChatPermissionRequests: [],
            liveLocationShares: [],
            accounts: [],
            chats: [],
            typingActivityByThreadID: [:],
            chatMessages: [:],
            boardPosts: [],
            packages: [],
            forms: [],
            formSubmissions: []
        )
        switchCampground(to: newCampground)
        return nil
    }

    func updateCurrentCampgroundLicenseKey(_ licenseKey: String) {
        let trimmedKey = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        currentCampground.license.licenseKey = trimmedKey.isEmpty ? nil : trimmedKey
        if let inferredTier = inferredLicenseTier(for: trimmedKey) {
            currentCampground.license.tier = inferredTier
        }
        if trimmedKey.first != "C" {
            currentCampground.license.customSiteLimit = nil
        }
        syncCurrentCampground()
    }

    func updateCurrentCampgroundCustomSiteLimit(_ limit: Int?) {
        currentCampground.license.customSiteLimit = limit
        syncCurrentCampground()
    }

    func activateCampVibeTechnicalAccess(with key: String) -> Bool {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedKey == Self.technicalSupportLicenseKey else { return false }
        technicalAccessLicenseKey = trimmedKey
        isDemoMode = false
        return true
    }

    func revokeCampVibeTechnicalAccess() {
        technicalAccessLicenseKey = ""
    }

    private func saveCurrentCampgroundContent() {
        guard canPersistCurrentCampgroundChanges else { return }
        campgroundContentByCode[currentCampground.campCode] = CampgroundContent(
            campers: campers,
            sites: sites,
            events: events,
            notifications: notifications,
            minorChatPermissionRequests: minorChatPermissionRequests,
            liveLocationShares: liveLocationShares,
            accounts: accounts,
            chats: chats,
            typingActivityByThreadID: typingActivityByThreadID,
            chatMessages: chatMessages,
            boardPosts: boardPosts,
            packages: packages,
            forms: forms,
            formSubmissions: formSubmissions
        )
        if let index = campgrounds.firstIndex(where: { $0.id == currentCampground.id }) {
            campgrounds[index] = currentCampground
        }
    }

    private func loadContent(for campground: Campground) {
        guard let content = campgroundContentByCode[campground.campCode] else { return }
        campers = content.campers
        for index in campers.indices {
            campers[index].roles = normalizedCampStatusRoles(for: campers[index])
        }
        sites = content.sites
        events = content.events
        notifications = content.notifications
        minorChatPermissionRequests = content.minorChatPermissionRequests
        liveLocationShares = content.liveLocationShares
        accounts = content.accounts
        chats = content.chats
        typingActivityByThreadID = content.typingActivityByThreadID
        chatMessages = content.chatMessages
        boardPosts = content.boardPosts
        packages = content.packages
        forms = content.forms
        formSubmissions = content.formSubmissions
        reconcileMinorSafetyState()

        if let matchingUser = campers.first(where: { $0.name == currentUser.name }) {
            currentUser = matchingUser
        } else if let firstCamper = campers.first {
            currentUser = firstCamper
        }
        syncAutomaticCalendarEventsIfAuthorized()
    }

    func loadContentForAuthentication(campground: Campground) {
        if currentCampground.id != campground.id {
            saveCurrentCampgroundContent()
        }
        currentCampground = campground
        loadContent(for: campground)
    }

    func addSite(number: String, camper: Camper?, latitude: Double, longitude: Double) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard currentCampgroundCanAddSites else { return }
        let trimmedNumber = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNumber.isEmpty else { return }
        guard sites.contains(where: { $0.number.caseInsensitiveCompare(trimmedNumber) == .orderedSame }) == false else { return }

        sites.append(
            Site(
                number: trimmedNumber,
                occupancy: "Available",
                camperName: nil,
                pendingApproval: false,
                latitude: latitude,
                longitude: longitude
            )
        )
        if let newSiteIndex = sites.indices.last, let camper {
            assignSite(sites[newSiteIndex].id, to: camper.id)
        }
        sites.sort { $0.number.localizedStandardCompare($1.number) == .orderedAscending }
    }

    func assignSite(_ siteID: UUID, to camperID: UUID?) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let siteIndex = sites.firstIndex(where: { $0.id == siteID }) else { return }

        if let previousCamperName = sites[siteIndex].camperName,
           let previousCamperIndex = campers.firstIndex(where: { $0.name == previousCamperName }) {
            campers[previousCamperIndex].siteNumber = nil
            campers[previousCamperIndex].roles = normalizedCampStatusRoles(for: campers[previousCamperIndex])
            if campers[previousCamperIndex].id == currentUser.id {
                currentUser = campers[previousCamperIndex]
            }
        }

        guard let camperID,
              let camperIndex = campers.firstIndex(where: { $0.id == camperID }) else {
            sites[siteIndex].camperName = nil
            sites[siteIndex].occupancy = "Available"
            sites[siteIndex].pendingApproval = false
            return
        }

        if let previousSiteNumber = campers[camperIndex].siteNumber,
           let previousSiteIndex = sites.firstIndex(where: { $0.number == previousSiteNumber && $0.id != siteID }) {
            sites[previousSiteIndex].camperName = nil
            sites[previousSiteIndex].occupancy = "Available"
            sites[previousSiteIndex].pendingApproval = false
        }

        campers[camperIndex].siteNumber = sites[siteIndex].number
        campers[camperIndex].roles = normalizedCampStatusRoles(for: campers[camperIndex])
        sites[siteIndex].camperName = campers[camperIndex].name
        sites[siteIndex].occupancy = "Occupied"
        sites[siteIndex].pendingApproval = false

        if campers[camperIndex].id == currentUser.id {
            currentUser = campers[camperIndex]
        }
    }

    func addPublicLocation(name: String, subtitle: String, icon: PublicLocationIcon, latitude: Double, longitude: Double) {
        guard canPersistCurrentCampgroundChanges else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSubtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        currentCampground.locations.append(
            CampLocation(
                name: trimmedName,
                subtitle: trimmedSubtitle.isEmpty ? "Public location" : trimmedSubtitle,
                icon: icon,
                latitude: latitude,
                longitude: longitude
            )
        )

        if let index = campgrounds.firstIndex(where: { $0.id == currentCampground.id }) {
            campgrounds[index] = currentCampground
        }
    }

    func updatePublicLocation(locationID: UUID, name: String, subtitle: String, icon: PublicLocationIcon, latitude: Double, longitude: Double) {
        guard canPersistCurrentCampgroundChanges else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSubtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedName.isEmpty == false else { return }
        guard let index = currentCampground.locations.firstIndex(where: { $0.id == locationID }) else { return }

        currentCampground.locations[index].name = trimmedName
        currentCampground.locations[index].subtitle = trimmedSubtitle.isEmpty ? "Public location" : trimmedSubtitle
        currentCampground.locations[index].icon = icon
        currentCampground.locations[index].latitude = latitude
        currentCampground.locations[index].longitude = longitude

        if let campgroundIndex = campgrounds.firstIndex(where: { $0.id == currentCampground.id }) {
            campgrounds[campgroundIndex] = currentCampground
        }
    }

    func openEvent(from notification: NotificationItem) {
        guard let title = notification.targetEventTitle else { return }
        selectedEvent = events.first(where: { $0.title == title })
    }

    func event(for notification: NotificationItem) -> CampEvent? {
        guard let title = notification.targetEventTitle else { return nil }
        return events.first(where: { $0.title == title })
    }

    func boardPost(for notification: NotificationItem) -> BoardPost? {
        guard let postID = notification.targetBoardPostID else { return nil }
        return boardPosts.first(where: { $0.id == postID })
    }

    func minorChatPermissionRequest(for notification: NotificationItem) -> MinorChatPermissionRequest? {
        guard let requestID = notification.targetMinorChatRequestID else { return nil }
        return minorChatPermissionRequests.first(where: { $0.id == requestID })
    }

    func chatThread(for notification: NotificationItem) -> ChatThread? {
        guard let threadID = notification.targetChatThreadID else { return nil }
        return chats.first(where: { $0.id == threadID })
    }

    func chatTranscriptPreviewForGuardianRequest(_ requestID: UUID) -> String {
        guard let request = minorChatPermissionRequests.first(where: { $0.id == requestID }) else {
            return "No chat preview available."
        }
        return threadTranscriptPreview(for: request.threadID)
    }

    func markNotificationRead(_ notificationID: UUID) {
        guard let index = notifications.firstIndex(where: { $0.id == notificationID }) else { return }
        notifications[index].unread = false
    }

    func addPackage(
        recipientName: String,
        carrier: String,
        trackingNumber: String,
        notes: String?,
        photoData: [Data] = []
    ) {
        guard canPersistCurrentCampgroundChanges else { return }
        let recipient = camper(named: recipientName)
        let newPackage = Package(
            recipientName: recipientName,
            carrier: carrier,
            trackingNumber: trackingNumber,
            siteNumber: recipient?.siteNumber,
            notes: notes,
            timestamp: Date(),
            status: .arrived,
            loggedByName: currentUser.name,
            pickedUpByName: nil,
            pickedUpAt: nil,
            photoData: photoData
        )
        packages.insert(newPackage, at: 0)
        notifyPackageArrived(newPackage)
    }

    func detectedCarrier(for trackingNumber: String) -> String? {
        let trimmed = trackingNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.isEmpty == false else { return nil }

        if trimmed.hasPrefix("1Z") {
            return "UPS"
        }

        if trimmed.hasPrefix("420") ||
            trimmed.hasPrefix("92") ||
            trimmed.hasPrefix("93") ||
            trimmed.hasPrefix("94") ||
            trimmed.hasPrefix("95") ||
            trimmed.hasPrefix("96") {
            return "USPS"
        }

        if trimmed.range(of: #"^\d{12}$|^\d{15}$|^\d{20}$|^\d{22}$"#, options: .regularExpression) != nil {
            return "FedEx"
        }

        if trimmed.range(of: #"^\d{10}$"#, options: .regularExpression) != nil {
            return "DHL"
        }

        if trimmed.hasPrefix("TBA") {
            return "Amazon"
        }

        return nil
    }

    func markPackagePickedUp(_ packageID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = packages.firstIndex(where: { $0.id == packageID }) else { return }
        packages[index].status = .pickedUp
        packages[index].pickedUpByName = currentUser.name
        packages[index].pickedUpAt = Date()
        notifyPackagePickedUp(packages[index])
    }

    func updatePackageStatus(_ packageID: UUID, status: PackageStatus) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = packages.firstIndex(where: { $0.id == packageID }) else { return }
        packages[index].status = status
        if status == .pickedUp {
            packages[index].pickedUpByName = currentUser.name
            packages[index].pickedUpAt = Date()
            notifyPackagePickedUp(packages[index])
        } else if status == .readyForPickup {
            notifyPackageReady(packages[index])
        } else {
            packages[index].pickedUpByName = nil
            if status != .pickedUp {
                packages[index].pickedUpAt = nil
            }
        }
    }

    func visiblePackages() -> [Package] {
        if hasCampgroundManagementAccess {
            return packages
        }
        return packages.filter { $0.recipientName == currentUser.name }
    }

    func packageMatchesSearch(_ package: Package, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return true }
        return package.recipientName.localizedCaseInsensitiveContains(trimmed) ||
        package.carrier.localizedCaseInsensitiveContains(trimmed) ||
        package.trackingNumber.localizedCaseInsensitiveContains(trimmed) ||
        (package.siteNumber?.localizedCaseInsensitiveContains(trimmed) == true)
    }

    private func notifyPackageArrived(_ package: Package) {
        let title = "Package arrived for \(package.recipientName)"
        let trackingSegment = package.trackingNumber.isEmpty ? "" : " • Tracking: \(package.trackingNumber)"
        let body = "Carrier: \(package.carrier)\(trackingSegment)\(package.notes?.isEmpty == false ? " — \(package.notes!)" : "")"
        deliverNotification(NotificationItem(title: title, body: body, targetEventTitle: nil, timestamp: "Just now", unread: true))
    }

    private func notifyPackageReady(_ package: Package) {
        let body = "Your \(package.carrier) package is ready for pickup\(package.siteNumber.map { " for Site \($0)" } ?? "")."
        deliverNotification(NotificationItem(title: "Package ready for pickup", body: body, targetEventTitle: nil, timestamp: "Just now", unread: true))
    }

    private func notifyPackagePickedUp(_ package: Package) {
        let picker = package.pickedUpByName ?? "a staff member"
        let body = "Your \(package.carrier) package was marked picked up by \(picker)."
        deliverNotification(NotificationItem(title: "Package picked up", body: body, targetEventTitle: nil, timestamp: "Just now", unread: true))
    }

    var visibleChats: [ChatThread] {
        chats.filter { thread in
            guard showArchivedChats || thread.isArchived == false else { return false }
            guard let requestID = thread.pendingGuardianApprovalRequestID,
                  let request = minorChatPermissionRequests.first(where: { $0.id == requestID }) else {
                return true
            }
            return hasCampVibeTechnicalAccess || request.minorName != currentUser.name
        }
    }

    func activeTypingParticipantNames(in thread: ChatThread) -> [String] {
        pruneExpiredTypingIndicators()
        let names = typingActivityByThreadID[thread.id]?
            .compactMap { name, _ in
                name == currentUser.name ? nil : name
            } ?? []
        return Array(Set(names)).sorted()
    }

    func setTyping(_ isTyping: Bool, in threadID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        pruneExpiredTypingIndicators()
        var threadActivity = typingActivityByThreadID[threadID] ?? [:]
        if isTyping {
            threadActivity[currentUser.name] = Date()
        } else {
            threadActivity.removeValue(forKey: currentUser.name)
        }
        if threadActivity.isEmpty {
            typingActivityByThreadID.removeValue(forKey: threadID)
        } else {
            typingActivityByThreadID[threadID] = threadActivity
        }
    }

    private func pruneExpiredTypingIndicators() {
        let cutoff = Date().addingTimeInterval(-Self.typingIndicatorTimeout)
        var updatedActivity: [UUID: [String: Date]] = [:]
        for (threadID, threadActivity) in typingActivityByThreadID {
            let filtered = threadActivity.filter { _, lastUpdated in
                lastUpdated >= cutoff
            }
            if filtered.isEmpty == false {
                updatedActivity[threadID] = filtered
            }
        }
        if updatedActivity != typingActivityByThreadID {
            typingActivityByThreadID = updatedActivity
        }
    }

    var visibleBoardPosts: [BoardPost] {
        boardPosts.filter { post in
            canViewerSeeContent(from: post.authorName) && post.hiddenByModeration == false
        }
    }

    func messages(for thread: ChatThread) -> [ChatMessage] {
        let allMessages = chatMessages[thread.id] ?? []
        guard hideBlockedMessages else { return allMessages }
        return allMessages.filter { message in
            canViewerSeeContent(from: message.senderName) && message.deletedForNames.contains(currentUser.name) == false
        }
    }

    func isMinor(_ camper: Camper) -> Bool {
        age(for: camper) < 18
    }

    func isProtectedSafetyContact(_ camper: Camper) -> Bool {
        camper.roles.contains(.adminCamper) ||
        camper.roles.contains(.campgroundManager) ||
        camper.roles.contains(.staffCamper) ||
        camper.roles.contains(.maintenanceCamper) ||
        camper.roles.contains(.parkRanger)
    }

    func linkedGuardians(for minor: Camper) -> [Camper] {
        campers.filter { minor.linkedGuardianNames.contains($0.name) }
    }

    func linkedMinors(for guardianName: String) -> [Camper] {
        campers.filter { isMinor($0) && $0.linkedGuardianNames.contains(guardianName) }
    }

    func canCurrentUserManageMinorSafety(for camper: Camper) -> Bool {
        isMinor(camper) && (camper.linkedGuardianNames.contains(currentUser.name) || hasCampgroundManagementAccess)
    }

    func eligibleGuardianCandidates(for minor: Camper) -> [Camper] {
        campers
            .filter { $0.id != minor.id && isMinor($0) == false }
            .sorted { $0.name < $1.name }
    }

    func eligibleCustomInteractionCandidates(for minor: Camper) -> [Camper] {
        campers
            .filter {
                $0.id != minor.id &&
                $0.directoryVisible &&
                $0.profilePhotoVisibleInDirectory &&
                $0.emailVisibleInDirectory
            }
            .sorted { $0.name < $1.name }
    }

    func linkGuardian(guardianName: String, to minorID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let minorIndex = campers.firstIndex(where: { $0.id == minorID }) else { return }
        guard isMinor(campers[minorIndex]) else { return }
        guard canCurrentUserManageMinorSafety(for: campers[minorIndex]) else { return }
        guard campers[minorIndex].linkedGuardianNames.contains(guardianName) == false else { return }
        campers[minorIndex].linkedGuardianNames.append(guardianName)
        campers[minorIndex].linkedGuardianNames.sort()
        if campers[minorIndex].id == currentUser.id {
            currentUser = campers[minorIndex]
        }
    }

    func unlinkGuardian(guardianName: String, from minorID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let minorIndex = campers.firstIndex(where: { $0.id == minorID }) else { return }
        guard isMinor(campers[minorIndex]) else { return }
        guard canCurrentUserManageMinorSafety(for: campers[minorIndex]) else { return }
        campers[minorIndex].linkedGuardianNames.removeAll { $0 == guardianName }
        if campers[minorIndex].id == currentUser.id {
            currentUser = campers[minorIndex]
        }
    }

    func updateMinorInteractionMode(_ mode: MinorInteractionMode, for minorID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let minorIndex = campers.firstIndex(where: { $0.id == minorID }) else { return }
        guard isMinor(campers[minorIndex]) else { return }
        guard canCurrentUserManageMinorSafety(for: campers[minorIndex]) else { return }
        campers[minorIndex].under18InteractionMode = mode
        if mode != .customGroup {
            campers[minorIndex].customUnder18AllowedCamperNames = []
        }
        if campers[minorIndex].id == currentUser.id {
            currentUser = campers[minorIndex]
        }
    }

    func toggleCustomAllowedCamper(name: String, for minorID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let minorIndex = campers.firstIndex(where: { $0.id == minorID }) else { return }
        guard isMinor(campers[minorIndex]) else { return }
        guard canCurrentUserManageMinorSafety(for: campers[minorIndex]) else { return }
        guard campers[minorIndex].under18InteractionMode == .customGroup else { return }
        if campers[minorIndex].customUnder18AllowedCamperNames.contains(name) {
            campers[minorIndex].customUnder18AllowedCamperNames.removeAll { $0 == name }
        } else {
            campers[minorIndex].customUnder18AllowedCamperNames.append(name)
            campers[minorIndex].customUnder18AllowedCamperNames.sort()
        }
        if campers[minorIndex].id == currentUser.id {
            currentUser = campers[minorIndex]
        }
    }

    func updateMinorDirectoryVisibility(_ isVisible: Bool, for minorID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let minorIndex = campers.firstIndex(where: { $0.id == minorID }) else { return }
        guard isMinor(campers[minorIndex]) else { return }
        guard canCurrentUserManageMinorSafety(for: campers[minorIndex]) else { return }
        campers[minorIndex].directoryVisible = isVisible
        if isVisible == false {
            campers[minorIndex].profilePhotoVisibleInDirectory = false
            campers[minorIndex].phoneVisibleInDirectory = false
            campers[minorIndex].emailVisibleInDirectory = false
            campers[minorIndex].facebookVisibleInDirectory = false
            campers[minorIndex].instagramVisibleInDirectory = false
            campers[minorIndex].snapchatVisibleInDirectory = false
            campers[minorIndex].blueskyVisibleInDirectory = false
            campers[minorIndex].xVisibleInDirectory = false
        }
        if campers[minorIndex].id == currentUser.id {
            currentUser = campers[minorIndex]
        }
    }

    func updateMinorMessageBoardAccess(_ canUseMessageBoard: Bool, for minorID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let minorIndex = campers.firstIndex(where: { $0.id == minorID }) else { return }
        guard isMinor(campers[minorIndex]) else { return }
        guard canCurrentUserManageMinorSafety(for: campers[minorIndex]) else { return }
        campers[minorIndex].canUseMessageBoard = canUseMessageBoard
        if campers[minorIndex].id == currentUser.id {
            currentUser = campers[minorIndex]
        }
    }

    private func canMinorInteract(minor: Camper, with other: Camper) -> Bool {
        if isProtectedSafetyContact(other) {
            return true
        }

        let guardianNames = Set(minor.linkedGuardianNames)
        guard guardianNames.isEmpty == false else { return false }

        switch minor.under18InteractionMode {
        case .allCampers:
            return true
        case .minorsAndGuardiansOnly:
            return isMinor(other) || guardianNames.contains(other.name)
        case .customGroup:
            return isMinor(other) ||
                guardianNames.contains(other.name) ||
                minor.customUnder18AllowedCamperNames.contains(other.name)
        }
    }

    private func minorNeedingGuardianApproval(between first: Camper, and second: Camper) -> Camper? {
        if isMinor(first) && canMinorInteract(minor: first, with: second) == false {
            return first
        }
        if isMinor(second) && canMinorInteract(minor: second, with: first) == false {
            return second
        }
        return nil
    }

    private func pendingMinorChatRequest(for threadID: UUID) -> MinorChatPermissionRequest? {
        minorChatPermissionRequests.first { $0.threadID == threadID && $0.status == .pending }
    }

    private func threadTranscriptPreview(for threadID: UUID) -> String {
        guard let messages = chatMessages[threadID], messages.isEmpty == false else {
            return "No message content was included."
        }
        let transcript = messages.map { message -> String in
            if message.text.isEmpty == false {
                return "\(message.senderName): \(message.text)"
            }
            if message.poll != nil {
                return "\(message.senderName): shared a poll"
            }
            var parts: [String] = []
            if message.photoData.isEmpty == false {
                parts.append(message.photoData.count == 1 ? "1 photo" : "\(message.photoData.count) photos")
            }
            if message.videoData.isEmpty == false {
                parts.append(message.videoData.count == 1 ? "1 video" : "\(message.videoData.count) videos")
            }
            return "\(message.senderName): shared \(parts.joined(separator: " and "))"
        }
        return transcript.joined(separator: " | ")
    }

    private func createOrRefreshMinorGuardianApprovalRequest(
        threadID: UUID,
        minor: Camper,
        initiatingCamper: Camper
    ) -> String {
        let guardianNames = linkedGuardians(for: minor).map(\.name).sorted()
        guard guardianNames.isEmpty == false else {
            return "This under 18 camper must be linked to at least one parent or guardian before messages can be reviewed."
        }

        let requestID: UUID
        if let existingIndex = minorChatPermissionRequests.firstIndex(where: { $0.threadID == threadID && $0.status == .pending }) {
            minorChatPermissionRequests[existingIndex].guardianNames = guardianNames
            minorChatPermissionRequests[existingIndex].requestedAt = Date()
            minorChatPermissionRequests[existingIndex].initiatingCamperName = initiatingCamper.name
            requestID = minorChatPermissionRequests[existingIndex].id
        } else {
            let request = MinorChatPermissionRequest(
                threadID: threadID,
                minorName: minor.name,
                initiatingCamperName: initiatingCamper.name,
                guardianNames: guardianNames,
                requestedAt: Date(),
                status: .pending
            )
            minorChatPermissionRequests.insert(request, at: 0)
            requestID = request.id
        }

        if let threadIndex = chats.firstIndex(where: { $0.id == threadID }) {
            chats[threadIndex].pendingGuardianApprovalRequestID = requestID
            chats[threadIndex].isArchived = false
        }

        let body = "\(initiatingCamper.name) wants to message \(minor.name). Review the chat request to approve, deny, or report it."
        if let existingNotificationIndex = notifications.firstIndex(where: { $0.targetMinorChatRequestID == requestID }) {
            notifications[existingNotificationIndex].title = "Guardian approval needed"
            notifications[existingNotificationIndex].body = body
            notifications[existingNotificationIndex].timestamp = "Just now"
            notifications[existingNotificationIndex].unread = true
            notifications[existingNotificationIndex].recipientNames = guardianNames
            notifications[existingNotificationIndex].audienceRoles = []
            scheduleSystemNotificationIfVisible(notifications[existingNotificationIndex])
        } else {
            deliverNotification(
                NotificationItem(
                    title: "Guardian approval needed",
                    body: body,
                    targetMinorChatRequestID: requestID,
                    timestamp: "Just now",
                    unread: true,
                    recipientNames: guardianNames
                )
            )
        }

        return "\(initiatingCamper.name)’s message was sent to a linked parent or guardian for approval."
    }

    func approveMinorChatPermissionRequest(_ requestID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let requestIndex = minorChatPermissionRequests.firstIndex(where: { $0.id == requestID }) else { return }
        guard hasCampVibeTechnicalAccess || minorChatPermissionRequests[requestIndex].guardianNames.contains(currentUser.name) else { return }

        minorChatPermissionRequests[requestIndex].status = .approved
        if let threadIndex = chats.firstIndex(where: { $0.id == minorChatPermissionRequests[requestIndex].threadID }) {
            chats[threadIndex].pendingGuardianApprovalRequestID = nil
        }
        notifications.removeAll { $0.targetMinorChatRequestID == requestID }

        let thread = chats.first(where: { $0.id == minorChatPermissionRequests[requestIndex].threadID })
        let recipients = Array(Set((thread?.participantNames ?? [minorChatPermissionRequests[requestIndex].minorName, minorChatPermissionRequests[requestIndex].initiatingCamperName]) + minorChatPermissionRequests[requestIndex].guardianNames))
            .sorted()
        deliverNotification(
            NotificationItem(
                title: "Chat approved",
                body: "\(currentUser.name) approved the conversation between \(minorChatPermissionRequests[requestIndex].initiatingCamperName) and \(minorChatPermissionRequests[requestIndex].minorName).",
                timestamp: "Just now",
                unread: true,
                recipientNames: recipients
            )
        )
    }

    func denyMinorChatPermissionRequest(_ requestID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let requestIndex = minorChatPermissionRequests.firstIndex(where: { $0.id == requestID }) else { return }
        guard hasCampVibeTechnicalAccess || minorChatPermissionRequests[requestIndex].guardianNames.contains(currentUser.name) else { return }

        let threadID = minorChatPermissionRequests[requestIndex].threadID
        let initiatingCamperName = minorChatPermissionRequests[requestIndex].initiatingCamperName
        let minorName = minorChatPermissionRequests[requestIndex].minorName
        minorChatPermissionRequests[requestIndex].status = .denied
        notifications.removeAll { $0.targetMinorChatRequestID == requestID }
        chats.removeAll { $0.id == threadID }
        chatMessages.removeValue(forKey: threadID)
        if selectedChatThreadID == threadID {
            selectedChatThreadID = nil
        }

        deliverNotification(
            NotificationItem(
                title: "Chat request denied",
                body: "\(currentUser.name) denied \(initiatingCamperName)’s request to message \(minorName).",
                timestamp: "Just now",
                unread: true,
                recipientNames: [initiatingCamperName]
            )
        )
    }

    func denyAndReportMinorChatPermissionRequest(_ requestID: UUID, followUpRequested: Bool) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let requestIndex = minorChatPermissionRequests.firstIndex(where: { $0.id == requestID }) else { return }
        guard hasCampVibeTechnicalAccess || minorChatPermissionRequests[requestIndex].guardianNames.contains(currentUser.name) else { return }

        let request = minorChatPermissionRequests[requestIndex]
        let transcriptPreview = threadTranscriptPreview(for: request.threadID)
        minorChatPermissionRequests[requestIndex].status = .deniedAndReported
        minorChatPermissionRequests[requestIndex].followUpRequested = followUpRequested
        notifications.removeAll { $0.targetMinorChatRequestID == requestID }
        chats.removeAll { $0.id == request.threadID }
        chatMessages.removeValue(forKey: request.threadID)
        if selectedChatThreadID == request.threadID {
            selectedChatThreadID = nil
        }

        deliverNotification(
            NotificationItem(
                title: "Chat request denied",
                body: "\(currentUser.name) denied and reported \(request.initiatingCamperName)’s request to message \(request.minorName).",
                timestamp: "Just now",
                unread: true,
                recipientNames: [request.initiatingCamperName]
            )
        )

        let followUpText = followUpRequested ? "Parent requested campground follow-up." : "No campground follow-up requested."
        deliverNotification(
            NotificationItem(
                title: "Minor chat safety report",
                body: "\(request.initiatingCamperName) attempted to message \(request.minorName). Transcript: \(transcriptPreview) \(followUpText)",
                timestamp: "Just now",
                unread: true,
                audienceRoles: [.parkRanger, .maintenanceCamper, .staffCamper, .campgroundManager, .adminCamper]
            )
        )
    }

    func canCampersInteract(_ first: Camper, _ second: Camper) -> Bool {
        if first.id == second.id {
            return true
        }
        if isProtectedSafetyContact(first) || isProtectedSafetyContact(second) {
            return true
        }
        if isMinor(first) && canMinorInteract(minor: first, with: second) == false {
            return false
        }
        if isMinor(second) && canMinorInteract(minor: second, with: first) == false {
            return false
        }
        return true
    }

    func canCurrentUserMessage(_ camper: Camper) -> Bool {
        canCampersInteract(currentUser, camper) &&
        isCamperBlocked(named: camper.name) == false &&
        hasBlockedCurrentUser(camper.name) == false
    }

    func canCurrentUserInitiateChat(with camper: Camper) -> Bool {
        guard isCamperBlocked(named: camper.name) == false,
              hasBlockedCurrentUser(camper.name) == false else { return false }
        return canCampersInteract(currentUser, camper) || minorNeedingGuardianApproval(between: currentUser, and: camper) != nil
    }

    var campgroundCenterCoordinate: CLLocationCoordinate2D? {
        guard let latitude = currentCampground.latitude,
              let longitude = currentCampground.longitude else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var currentCampgroundBoundaryCoordinates: [CLLocationCoordinate2D] {
        currentCampground.boundaryPoints.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
    }

    var currentCampgroundBoundaryLineCoordinates: [CLLocationCoordinate2D] {
        let coordinates = currentCampgroundBoundaryCoordinates
        guard let first = coordinates.first, coordinates.count >= 3 else { return coordinates }
        return coordinates + [first]
    }

    private func polygonContainsCoordinate(_ coordinate: CLLocationCoordinate2D, polygon: [CLLocationCoordinate2D]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var contains = false
        var previousIndex = polygon.count - 1

        for index in polygon.indices {
            let currentPoint = polygon[index]
            let previousPoint = polygon[previousIndex]

            let intersects = ((currentPoint.latitude > coordinate.latitude) != (previousPoint.latitude > coordinate.latitude)) &&
            (coordinate.longitude < (previousPoint.longitude - currentPoint.longitude) * (coordinate.latitude - currentPoint.latitude) / ((previousPoint.latitude - currentPoint.latitude) == 0 ? .leastNonzeroMagnitude : (previousPoint.latitude - currentPoint.latitude)) + currentPoint.longitude)

            if intersects {
                contains.toggle()
            }
            previousIndex = index
        }

        return contains
    }

    func isWithinCampgroundBoundary(_ coordinate: CLLocationCoordinate2D) -> Bool {
        let boundaryCoordinates = currentCampgroundBoundaryCoordinates
        if boundaryCoordinates.count >= 3 {
            return polygonContainsCoordinate(coordinate, polygon: boundaryCoordinates)
        }
        guard let campgroundCenterCoordinate else { return false }
        let userLocation = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let campgroundLocation = CLLocation(latitude: campgroundCenterCoordinate.latitude, longitude: campgroundCenterCoordinate.longitude)
        return userLocation.distance(from: campgroundLocation) <= 1500 * 0.3048
    }

    private func locationShareRecipientNames(in thread: ChatThread) -> [String] {
        thread.participantNames.filter { participantName in
            guard participantName != currentUser.name,
                  let camper = camper(named: participantName) else {
                return false
            }
            return canCurrentUserMessage(camper)
        }
    }

    func canShareLiveLocation(in thread: ChatThread) -> Bool {
        locationShareRecipientNames(in: thread).isEmpty == false
    }

    func activeLiveLocationShares(in thread: ChatThread) -> [LiveLocationShare] {
        pruneExpiredLiveLocationShares()
        let recipientNames = Set(locationShareRecipientNames(in: thread))
        guard recipientNames.isEmpty == false else { return [] }
        return liveLocationShares.filter {
            $0.isCurrentlyActive &&
            (
                ($0.sharerName == currentUser.name && recipientNames.contains($0.recipientName)) ||
                ($0.recipientName == currentUser.name && recipientNames.contains($0.sharerName))
            )
        }
    }

    var liveLocationSharesVisibleToCurrentUser: [LiveLocationShare] {
        pruneExpiredLiveLocationShares()
        return liveLocationShares.filter {
            $0.isCurrentlyActive &&
            ($0.sharerName == currentUser.name || $0.recipientName == currentUser.name)
        }
    }

    var liveLocationMarkersVisibleToCurrentUser: [LiveLocationShare] {
        var markers: [LiveLocationShare] = []
        var seenSharerNames: Set<String> = []
        for share in liveLocationSharesVisibleToCurrentUser {
            let coordinate = CLLocationCoordinate2D(latitude: share.latitude, longitude: share.longitude)
            if isWithinCampgroundBoundary(coordinate),
               seenSharerNames.insert(share.sharerName).inserted {
                markers.append(share)
            }
        }
        return markers
    }

    func liveLocationRecipientsVisibleFromCurrentUserShare(_ share: LiveLocationShare) -> [String] {
        liveLocationSharesVisibleToCurrentUser
            .filter { $0.sharerName == share.sharerName }
            .map(\.recipientName)
            .sorted()
    }

    func liveLocationMapLabel(for share: LiveLocationShare) -> String {
        if share.sharerName == currentUser.name {
            let recipients = liveLocationRecipientsVisibleFromCurrentUserShare(share)
            return recipients.count > 1 ? "Sharing with Group" : "Sharing with \(recipients.first ?? share.recipientName)"
        }
        return share.sharerName
    }

    var familyLocationVisibleCampersToCurrentUser: [Camper] {
        let familyCampers: [Camper]
        if isMinor(currentUser) {
            familyCampers = linkedGuardians(for: currentUser)
        } else {
            familyCampers = linkedMinors(for: currentUser.name)
        }
        let activeSharedNames = Set(
            liveLocationSharesVisibleToCurrentUser.flatMap { share in
                [share.sharerName, share.recipientName]
            }
        )
        return familyCampers
            .filter { activeSharedNames.contains($0.name) == false }
            .sorted { $0.name < $1.name }
    }

    func coordinateForFamilyMapCamper(_ camper: Camper) -> CLLocationCoordinate2D? {
        if let latitude = camper.lastKnownLatitude,
           let longitude = camper.lastKnownLongitude,
           isWithinCampgroundBoundary(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)) {
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        if let siteNumber = camper.siteNumber,
           let site = sites.first(where: { $0.number == siteNumber }) {
            return CLLocationCoordinate2D(latitude: site.latitude, longitude: site.longitude)
        }
        return nil
    }

    func updateCurrentUserLiveLocation(_ coordinate: CLLocationCoordinate2D) {
        pruneExpiredLiveLocationShares()
        currentUser.lastKnownLatitude = coordinate.latitude
        currentUser.lastKnownLongitude = coordinate.longitude
        syncCurrentUser()

        for index in liveLocationShares.indices where liveLocationShares[index].sharerName == currentUser.name && liveLocationShares[index].isActive {
            liveLocationShares[index].latitude = coordinate.latitude
            liveLocationShares[index].longitude = coordinate.longitude
        }
    }

    private func pruneExpiredLiveLocationShares() {
        for index in liveLocationShares.indices {
            if liveLocationShares[index].isCurrentlyActive == false {
                liveLocationShares[index].isActive = false
            }
        }
    }

    private func endOfCurrentDay() -> Date {
        Calendar.current.startOfDay(for: Date()).addingTimeInterval(24 * 60 * 60 - 1)
    }

    private func liveLocationExpiryDate(for duration: LiveLocationShareDurationOption, customDate: Date? = nil) -> Date? {
        switch duration {
        case .oneHour:
            return Date().addingTimeInterval(60 * 60)
        case .endOfDay:
            return endOfCurrentDay()
        case .specificDateTime:
            return customDate
        case .indefinitely:
            return nil
        }
    }

    private func liveLocationDurationLabel(expiresAt: Date?) -> String {
        guard let expiresAt else { return "until you stop sharing it" }
        if Calendar.current.isDate(expiresAt, inSameDayAs: Date()) {
            return "until \(expiresAt.formatted(date: .omitted, time: .shortened))"
        }
        return "until \(expiresAt.formatted(date: .abbreviated, time: .shortened))"
    }

    func startLiveLocationShare(in threadID: UUID, coordinate: CLLocationCoordinate2D, duration: LiveLocationShareDurationOption, customExpiration: Date? = nil) -> String {
        guard canPersistCurrentCampgroundChanges else {
            return "Join a campground to share live location."
        }
        guard let thread = chats.first(where: { $0.id == threadID }) else {
            return "That conversation is no longer available."
        }
        let recipientNames = locationShareRecipientNames(in: thread)
        guard recipientNames.isEmpty == false else {
            return "Live location can only be shared in conversations with campers you are allowed to message."
        }
        guard duration != .specificDateTime || customExpiration != nil else {
            return "Choose a valid end date and time for location sharing."
        }

        let expiresAt = liveLocationExpiryDate(for: duration, customDate: customExpiration)

        for recipientName in recipientNames {
            if let existingIndex = liveLocationShares.firstIndex(where: {
                $0.sharerName == currentUser.name &&
                $0.recipientName == recipientName
            }) {
                liveLocationShares[existingIndex].latitude = coordinate.latitude
                liveLocationShares[existingIndex].longitude = coordinate.longitude
                liveLocationShares[existingIndex].startedAt = Date()
                liveLocationShares[existingIndex].expiresAt = expiresAt
                liveLocationShares[existingIndex].isActive = true
            } else {
                liveLocationShares.insert(
                    LiveLocationShare(
                        sharerName: currentUser.name,
                        recipientName: recipientName,
                        latitude: coordinate.latitude,
                        longitude: coordinate.longitude,
                        startedAt: Date(),
                        expiresAt: expiresAt
                    ),
                    at: 0
                )
            }
        }

        let durationLabel = liveLocationDurationLabel(expiresAt: expiresAt)
        let recipientText: String
        let messageText: String
        let notificationBody: String
        if thread.isGroupChat {
            recipientText = "this group"
            messageText = "Shared live location in this conversation \(durationLabel). It appears on the campground map while inside the campground boundary."
            notificationBody = "\(currentUser.name) shared a live location in this conversation. Tap to respond."
        } else if let recipientName = recipientNames.first {
            recipientText = recipientName
            messageText = "Shared live location with you \(durationLabel). It appears on the campground map while inside the campground boundary."
            notificationBody = "\(currentUser.name) shared a live location with you. Tap to respond."
        } else {
            recipientText = "this conversation"
            messageText = "Shared live location \(durationLabel). It appears on the campground map while inside the campground boundary."
            notificationBody = "\(currentUser.name) shared a live location. Tap to respond."
        }
        _ = sendMessage(in: threadID, text: messageText)
        deliverNotification(
            NotificationItem(
                title: "Live location shared",
                body: notificationBody,
                targetChatThreadID: threadID,
                requestsLocationShareResponse: true,
                timestamp: "Just now",
                unread: true,
                recipientNames: recipientNames
            )
        )
        return "Your live location is now being shared with \(recipientText) \(durationLabel). It will appear on the campground map while you are inside the campground boundary."
    }

    func stopLiveLocationShare(in threadID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let thread = chats.first(where: { $0.id == threadID }) else {
            return
        }
        let recipientNames = Set(locationShareRecipientNames(in: thread))
        guard recipientNames.isEmpty == false else { return }
        var didStopShare = false
        for index in liveLocationShares.indices {
            if liveLocationShares[index].sharerName == currentUser.name &&
                recipientNames.contains(liveLocationShares[index].recipientName) &&
                liveLocationShares[index].isActive {
                liveLocationShares[index].isActive = false
                didStopShare = true
            }
        }
        guard didStopShare else { return }
        let stopMessage = thread.isGroupChat
            ? "Stopped sharing live location in this conversation."
            : "Stopped sharing live location with you."
        _ = sendMessage(in: threadID, text: stopMessage)
    }

    func canViewerSeeContent(from authorName: String) -> Bool {
        guard let author = camper(named: authorName) else {
            return isCamperBlocked(named: authorName) == false && hasBlockedCurrentUser(authorName) == false
        }
        return canCampersInteract(currentUser, author) &&
            isCamperBlocked(named: authorName) == false &&
            hasBlockedCurrentUser(authorName) == false
    }

    func isCamperBlocked(named name: String) -> Bool {
        currentUser.blockedCamperNames.contains(name)
    }

    func hasBlockedCurrentUser(_ authorName: String) -> Bool {
        camper(named: authorName)?.blockedCamperNames.contains(currentUser.name) == true
    }

    func block(camperID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = campers.firstIndex(where: { $0.id == camperID }) else { return }
        let targetName = campers[index].name
        guard targetName != currentUser.name else { return }
        if currentUser.blockedCamperNames.contains(targetName) == false {
            currentUser.blockedCamperNames.append(targetName)
            syncCurrentUser()
            eraseConversationHistoryForBlockedUser(blockedName: targetName)
        }
    }

    func unblock(camperID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = campers.firstIndex(where: { $0.id == camperID }) else { return }
        let targetName = campers[index].name
        currentUser.blockedCamperNames.removeAll { $0 == targetName }
        syncCurrentUser()
    }

    func canCurrentUserCreatePost() -> Bool {
        restrictionBlocksPosting(currentUser.moderationRestriction) == false &&
        (isMinor(currentUser) == false || currentUser.canUseMessageBoard)
    }

    func canCurrentUserComment() -> Bool {
        restrictionBlocksCommenting(currentUser.moderationRestriction) == false &&
        (isMinor(currentUser) == false || currentUser.canUseMessageBoard)
    }

    func canCurrentUserCreateEvent() -> Bool {
        restrictionBlocksEvents(currentUser.moderationRestriction) == false
    }

    func visibleForms() -> [CampForm] {
        forms.filter { !$0.isStaffOnly || hasCampgroundManagementAccess }
    }

    func myFormSubmissions() -> [FormSubmission] {
        formSubmissions.filter {
            $0.submittedByCamperID == currentUser.id || $0.submittedByName == currentUser.name
        }
    }

    func createForm(title: String, description: String, isStaffOnly: Bool, fields: [FormField]) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard hasCampgroundManagementAccess else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTitle.isEmpty == false else { return }
        forms.insert(
            CampForm(
                title: trimmedTitle,
                description: trimmedDescription,
                createdByName: currentUser.name,
                isStaffOnly: isStaffOnly,
                fields: fields
            ),
            at: 0
        )
    }

    func submitForm(_ form: CampForm, answers: [FormAnswer], photoData: [Data] = [], videoData: [Data] = []) {
        guard canPersistCurrentCampgroundChanges else { return }
        let guestRegistration = guestRegistrationRecord(for: form, answers: answers)
        formSubmissions.insert(
            FormSubmission(
                formID: form.id,
                formTitle: form.title,
                submittedByName: currentUser.name,
                submittedByCamperID: currentUser.id,
                submittedBySiteNumber: currentUser.siteNumber,
                submittedAt: Date(),
                status: .submitted,
                answers: answers,
                guestRegistration: guestRegistration,
                photoData: Array(photoData.prefix(5)),
                videoData: Array(videoData.prefix(3))
            ),
            at: 0
        )

        if let guestRegistration,
           let accountCreationLink = guestRegistration.accountCreationRegistrationLink,
           accountCreationLink.isEmpty == false {
            let payload = GuestAccountInviteEmailPayload(
                campgroundCode: currentCampground.campCode,
                campgroundName: currentCampground.name,
                guestEmail: guestRegistration.guestEmail,
                guestFirstName: firstName(from: guestRegistration.guestName),
                camperName: currentUser.name,
                camperSiteNumber: currentUser.siteNumber ?? "their site",
                accountCreationLink: accountCreationLink
            )

            Task {
                await Self.sendGuestAccountInviteEmail(payload)
            }
        }
    }

    private func guestRegistrationRecord(for form: CampForm, answers: [FormAnswer]) -> GuestRegistrationRecord? {
        let requiredGuestKeys = [
            "guest_name",
            "guest_email",
            "guest_date_of_birth",
            "arrival_date",
            "departure_date",
        ]

        let fieldKeyByID = Dictionary(uniqueKeysWithValues: form.fields.compactMap { field in
            field.fieldKey.map { (field.id, $0) }
        })
        let answerByFieldKey = Dictionary(uniqueKeysWithValues: answers.compactMap { answer in
            fieldKeyByID[answer.fieldID].map { ($0, answer.value) }
        })

        guard requiredGuestKeys.allSatisfy({ answerByFieldKey[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }),
              let guestName = answerByFieldKey["guest_name"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let guestEmail = answerByFieldKey["guest_email"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let guestDateOfBirth = ISO8601DateFormatter().date(from: answerByFieldKey["guest_date_of_birth"] ?? ""),
              let arrivalDate = ISO8601DateFormatter().date(from: answerByFieldKey["arrival_date"] ?? ""),
              let departureDate = ISO8601DateFormatter().date(from: answerByFieldKey["departure_date"] ?? "") else {
            return nil
        }

        let guestDoesNotHaveVehicle = answerByFieldKey["guest_no_vehicle"] == "true"
        let vehicleType = answerByFieldKey["vehicle_type"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let vehicleMake = answerByFieldKey["vehicle_make"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let model = answerByFieldKey["vehicle_model"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plateState = answerByFieldKey["vehicle_plate_state"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plateNumber = answerByFieldKey["vehicle_plate"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if guestDoesNotHaveVehicle == false {
            guard [vehicleType, vehicleMake, model, plateState, plateNumber].allSatisfy({ $0.isEmpty == false }) else {
                return nil
            }
        }

        let matchedGuestCamper = camperMatchForGuestEmail(guestEmail)
        let accountCreationRegistrationLink = guestAccountCreationURL(
            email: guestEmail,
            guestName: guestName,
            guestDateOfBirth: guestDateOfBirth,
            arrivalDate: arrivalDate,
            departureDate: departureDate
        )?.absoluteString

        return GuestRegistrationRecord(
            linkedCamperID: currentUser.id,
            linkedCamperName: currentUser.name,
            linkedSiteNumber: currentUser.siteNumber,
            guestName: guestName,
            guestEmail: guestEmail,
            guestDateOfBirth: guestDateOfBirth,
            guestDoesNotHaveVehicle: guestDoesNotHaveVehicle,
            matchedGuestCamperID: matchedGuestCamper?.id,
            matchedGuestCamperName: matchedGuestCamper?.name,
            accountCreationRegistrationLink: accountCreationRegistrationLink,
            arrivalDate: arrivalDate,
            departureDate: departureDate,
            vehicleType: vehicleType,
            vehicleMake: vehicleMake,
            model: model,
            modelNumber: answerByFieldKey["vehicle_model_number"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            plateState: plateState,
            plateNumber: plateNumber
        )
    }

    func updateFormSubmissionStatus(_ submissionID: UUID, status: FormSubmissionStatus) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard hasCampgroundManagementAccess else { return }
        guard let index = formSubmissions.firstIndex(where: { $0.id == submissionID }) else { return }
        if status == .closed {
            let trimmedNotes = formSubmissions[index].closeoutNotes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard trimmedNotes.isEmpty == false else { return }
        }
        formSubmissions[index].status = status
    }

    func updateFormSubmissionCloseoutNotes(_ submissionID: UUID, notes: String) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard hasCampgroundManagementAccess else { return }
        guard let index = formSubmissions.firstIndex(where: { $0.id == submissionID }) else { return }
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        formSubmissions[index].closeoutNotes = trimmedNotes.isEmpty ? nil : trimmedNotes
    }

    func appendFormSubmissionCloseoutMedia(_ submissionID: UUID, photoData: [Data] = [], videoData: [Data] = []) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard hasCampgroundManagementAccess else { return }
        guard let index = formSubmissions.firstIndex(where: { $0.id == submissionID }) else { return }
        formSubmissions[index].closeoutPhotoData = Array((formSubmissions[index].closeoutPhotoData + photoData).prefix(5))
        formSubmissions[index].closeoutVideoData = Array((formSubmissions[index].closeoutVideoData + videoData).prefix(3))
    }

    func applyModerationRestriction(to camperID: UUID, kind: ModerationRestrictionKind, durationInDays: Int?, indefinite: Bool) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canModerateCampers else { return }
        guard let index = campers.firstIndex(where: { $0.id == camperID }) else { return }
        let expiresAt = indefinite ? nil : Calendar.current.date(byAdding: .day, value: durationInDays ?? 0, to: Date())
        campers[index].moderationRestriction = ModerationRestriction(kind: kind, expiresAt: expiresAt)
        if campers[index].id == currentUser.id {
            currentUser = campers[index]
        }
    }

    func clearModerationRestriction(for camperID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canModerateCampers else { return }
        guard let index = campers.firstIndex(where: { $0.id == camperID }) else { return }
        campers[index].moderationRestriction = nil
        if campers[index].id == currentUser.id {
            currentUser = campers[index]
        }
    }

    func assignableRolesForCurrentUser() -> [CamperRole] {
        if hasCampVibeTechnicalAccess {
            return CamperRole.allCases
        }
        if currentUser.roles.contains(.adminCamper) {
            return CamperRole.allCases
        }
        if currentUser.roles.contains(.staffCamper) || currentUser.roles.contains(.maintenanceCamper) || currentUser.roles.contains(.campgroundManager) {
            return CamperRole.allCases.filter { $0 != .adminCamper }
        }
        if currentUser.roles.contains(.parkRanger) {
            return [.moderatorCamper]
        }
        return []
    }

    func canCurrentUserAssign(role: CamperRole) -> Bool {
        assignableRolesForCurrentUser().contains(role)
    }

    func canCurrentUserRemove(role: CamperRole, from camperID: UUID) -> Bool {
        if canCurrentUserAssign(role: role) {
            return true
        }
        return camperID == currentUser.id && (role == .moderatorCamper || role == .staffCamper || role == .maintenanceCamper || role == .campgroundManager)
    }

    func assignRole(_ role: CamperRole, to camperID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserAssign(role: role) else { return }
        guard let index = campers.firstIndex(where: { $0.id == camperID }) else { return }
        if campers[index].roles.contains(role) == false {
            campers[index].roles.append(role)
        }
        campers[index].roles = normalizedCampStatusRoles(for: campers[index])
        if campers[index].id == currentUser.id {
            currentUser = campers[index]
        }
    }

    func removeRole(_ role: CamperRole, from camperID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserRemove(role: role, from: camperID) else { return }
        guard let index = campers.firstIndex(where: { $0.id == camperID }) else { return }
        campers[index].roles.removeAll { $0 == role }
        campers[index].roles = normalizedCampStatusRoles(for: campers[index])
        if campers[index].id == currentUser.id {
            currentUser = campers[index]
        }
    }

    func addBoardPost(title: String, body: String, category: BoardPostCategory, photoData: [Data] = [], videoData: [Data] = []) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserCreatePost() else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !trimmedBody.isEmpty else { return }
        let normalizedPhotoData = Array(photoData.prefix(5))
        let normalizedVideoData = Array(videoData.prefix(3))
        boardPosts.insert(
            BoardPost(title: trimmedTitle, postBody: trimmedBody, category: category, photoCount: normalizedPhotoData.count, photoData: normalizedPhotoData, videoData: normalizedVideoData, important: false, authorName: currentUser.name, createdAt: Date(), comments: []),
            at: 0
        )
    }

    func canCurrentUserEdit(post: BoardPost) -> Bool {
        post.authorName == currentUser.name
    }

    func updateBoardPost(_ postID: UUID, title: String, body: String, category: BoardPostCategory, photoData: [Data], videoData: [Data]) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = boardPosts.firstIndex(where: { $0.id == postID }) else { return }
        guard canCurrentUserEdit(post: boardPosts[index]) else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTitle.isEmpty == false, trimmedBody.isEmpty == false else { return }
        let normalizedPhotoData = Array(photoData.prefix(5))
        let normalizedVideoData = Array(videoData.prefix(3))
        boardPosts[index].title = trimmedTitle
        boardPosts[index].postBody = trimmedBody
        boardPosts[index].category = category
        boardPosts[index].photoData = normalizedPhotoData
        boardPosts[index].videoData = normalizedVideoData
        boardPosts[index].photoCount = normalizedPhotoData.count
        boardPosts[index].editedAt = Date()
    }

    func deleteBoardPost(_ postID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let post = boardPosts.first(where: { $0.id == postID }) else { return }
        guard canCurrentUserEdit(post: post) || canCurrentUserModerateBoard else { return }
        boardPosts.removeAll { $0.id == postID }
    }

    func setBoardPostCommentsLocked(_ locked: Bool, postID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserModerateBoard else { return }
        guard let index = boardPosts.firstIndex(where: { $0.id == postID }) else { return }
        boardPosts[index].commentsLocked = locked
    }

    func setBoardPostHidden(_ hidden: Bool, postID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserModerateBoard else { return }
        guard let index = boardPosts.firstIndex(where: { $0.id == postID }) else { return }
        boardPosts[index].hiddenByModeration = hidden
    }

    func setBoardPostPinned(_ pinned: Bool, postID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserPinBoardPosts else { return }
        guard let index = boardPosts.firstIndex(where: { $0.id == postID }) else { return }
        boardPosts[index].important = pinned
    }

    func canCurrentUserManage(event: CampEvent) -> Bool {
        event.creatorName == currentUser.name
    }

    func event(withID eventID: UUID) -> CampEvent? {
        events.first(where: { $0.id == eventID })
    }

    func myRSVP(for event: CampEvent) -> EventRSVP? {
        event.rsvps.first(where: { $0.camperName == currentUser.name })
    }

    func attendeeCount(for event: CampEvent) -> Int {
        event.rsvps
            .filter { $0.status == .going }
            .reduce(0) { $0 + max($1.guestCount, 1) }
    }

    func eventScheduleLabel(for event: CampEvent) -> String {
        if let endsAt = event.endsAt {
            return "\(event.startsAt.formatted(date: .abbreviated, time: .shortened)) - \(endsAt.formatted(date: .omitted, time: .shortened))"
        }
        return event.startsAt.formatted(date: .abbreviated, time: .shortened)
    }

    func filteredEvents(searchText: String, category: EventCategory?, upcomingOnly: Bool) -> [CampEvent] {
        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return events.filter { event in
            guard upcomingOnly == false || event.startsAt >= Calendar.current.startOfDay(for: Date()) else { return false }
            let matchesCategory = category == nil || event.category == category
            let matchesSearch = trimmedSearch.isEmpty ||
                event.title.localizedCaseInsensitiveContains(trimmedSearch) ||
                event.locationLabel.localizedCaseInsensitiveContains(trimmedSearch) ||
                event.creatorName.localizedCaseInsensitiveContains(trimmedSearch)
            return matchesCategory && matchesSearch
        }
        .sorted { $0.startsAt < $1.startsAt }
    }

    func createEvent(
        title: String,
        description: String,
        locationLabel: String,
        maxGuests: String,
        eventType: EventType,
        category: EventCategory,
        startsAt: Date,
        endsAt: Date?,
        coverPhotoData: Data?,
        postPhotoData: [Data]
    ) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserCreateEvent() else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLocation = locationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMaxGuests = maxGuests.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTitle.isEmpty == false else { return }

        let finalLocation = trimmedLocation.isEmpty ? defaultLocationLabel(for: eventType) : trimmedLocation
        let event = CampEvent(
            title: trimmedTitle,
            type: eventType,
            category: category,
            creatorName: currentUser.name,
            hostLabel: eventType == .publicEvent ? "Created by \(currentUser.name)" : "Hosted by \(currentUser.name)",
            locationLabel: finalLocation,
            dateLabel: eventScheduleLabel(startsAt: startsAt, endsAt: endsAt),
            startsAt: startsAt,
            endsAt: endsAt,
            descriptionText: trimmedDescription,
            maxGuests: Int(trimmedMaxGuests),
            coverPhotoName: defaultCoverPhotoName(for: eventType),
            coverPhotoData: coverPhotoData,
            status: eventType == .publicEvent ? .pendingApproval : .approved,
            photoCountForPosts: max(postPhotoData.count, 1),
            postPhotoData: postPhotoData
        )
        events.insert(event, at: 0)
        syncCalendarEvent(event)
    }

    func updateEvent(
        eventID: UUID,
        title: String,
        description: String,
        locationLabel: String,
        maxGuests: String,
        category: EventCategory,
        startsAt: Date,
        endsAt: Date?,
        coverPhotoData: Data?,
        postPhotoData: [Data]
    ) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        guard canCurrentUserManage(event: events[index]) else { return }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLocation = locationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMaxGuests = maxGuests.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTitle.isEmpty == false else { return }

        events[index].title = trimmedTitle
        events[index].category = category
        events[index].locationLabel = trimmedLocation.isEmpty ? defaultLocationLabel(for: events[index].type) : trimmedLocation
        events[index].startsAt = startsAt
        events[index].endsAt = endsAt
        events[index].dateLabel = eventScheduleLabel(startsAt: startsAt, endsAt: endsAt)
        events[index].descriptionText = trimmedDescription
        events[index].maxGuests = Int(trimmedMaxGuests)
        if let coverPhotoData {
            events[index].coverPhotoData = coverPhotoData
        }
        events[index].photoCountForPosts = max(postPhotoData.count, 1)
        events[index].postPhotoData = postPhotoData
        if events[index].type == .publicEvent && events[index].status != .cancelled {
            events[index].status = .pendingApproval
        }
        syncCalendarEvent(events[index])
    }

    func cancelEvent(_ eventID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        guard canCurrentUserManage(event: events[index]) else { return }
        events[index].status = .cancelled
        removeLinkedCalendarEvent(for: events[index])
    }

    func updateRSVP(for eventID: UUID, status: RSVPStatus) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        if let rsvpIndex = events[index].rsvps.firstIndex(where: { $0.camperName == currentUser.name }) {
            events[index].rsvps[rsvpIndex].status = status
            if status == .notGoing {
                events[index].rsvps[rsvpIndex].guestCount = 0
            } else if events[index].rsvps[rsvpIndex].guestCount == 0 {
                events[index].rsvps[rsvpIndex].guestCount = 1
            }
        } else {
            events[index].rsvps.append(
                EventRSVP(
                    camperName: currentUser.name,
                    status: status,
                    guestCount: status == .notGoing ? 0 : 1
                )
            )
        }
        syncCalendarEvent(events[index])
    }

    func updateRSVPGuestCount(for eventID: UUID, guestCount: Int) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        guard let rsvpIndex = events[index].rsvps.firstIndex(where: { $0.camperName == currentUser.name }) else { return }
        events[index].rsvps[rsvpIndex].guestCount = max(1, guestCount)
        syncCalendarEvent(events[index])
    }

    func replyToBoardPost(_ postID: UUID, body: String, photoData: [Data] = [], videoData: [Data] = []) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserComment() else { return }
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty || photoData.isEmpty == false || videoData.isEmpty == false else { return }
        guard let index = boardPosts.firstIndex(where: { $0.id == postID }) else { return }
        guard boardPosts[index].commentsLocked == false else { return }
        boardPosts[index].comments.append(
            BoardComment(
                authorName: currentUser.name,
                body: trimmedBody,
                createdAt: Date(),
                photoData: Array(photoData.prefix(5)),
                videoData: Array(videoData.prefix(3))
            )
        )
    }

    func addBoardPoll(question: String, options: [String], allowsMultipleSelections: Bool, resultsVisibility: PollResultsVisibility) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserCreatePost() else { return }
        let trimmedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOptions = options
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.isEmpty == false }
        guard trimmedQuestion.isEmpty == false, trimmedOptions.count >= 2 else { return }

        boardPosts.insert(
            BoardPost(
                title: trimmedQuestion,
                postBody: "",
                category: .general,
                photoCount: 0,
                photoData: [],
                important: false,
                authorName: currentUser.name,
                createdAt: Date(),
                poll: Poll(
                    creatorName: currentUser.name,
                    question: trimmedQuestion,
                    options: trimmedOptions.map { PollOption(text: $0) },
                    allowsMultipleSelections: allowsMultipleSelections,
                    resultsVisibility: resultsVisibility
                ),
                comments: []
            ),
            at: 0
        )
    }

    func voteInBoardPoll(postID: UUID, optionID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let postIndex = boardPosts.firstIndex(where: { $0.id == postID }),
              var poll = boardPosts[postIndex].poll else { return }
        applyVote(to: &poll, optionID: optionID)
        boardPosts[postIndex].poll = poll
    }

    func filteredBoardPosts(
        searchText: String,
        category: BoardPostCategory?
    ) -> [BoardPost] {
        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = visibleBoardPosts.filter { post in
            let matchesCategory = category == nil || post.category == category
            let visibleComments = post.comments.filter { canViewerSeeContent(from: $0.authorName) }
            let matchesCommentSearch = visibleComments.contains { comment in
                comment.body.localizedCaseInsensitiveContains(trimmedSearch) ||
                comment.authorName.localizedCaseInsensitiveContains(trimmedSearch)
            }
            let matchesPollSearch = post.poll?.question.localizedCaseInsensitiveContains(trimmedSearch) == true ||
                (post.poll?.options.contains { $0.text.localizedCaseInsensitiveContains(trimmedSearch) } == true)
            let matchesSearch = trimmedSearch.isEmpty ||
                post.title.localizedCaseInsensitiveContains(trimmedSearch) ||
                post.postBody.localizedCaseInsensitiveContains(trimmedSearch) ||
                post.authorName.localizedCaseInsensitiveContains(trimmedSearch) ||
                matchesCommentSearch ||
                matchesPollSearch
            return matchesCategory && matchesSearch
        }

        return filtered.sorted {
            if $0.important == $1.important {
                return $0.createdAt > $1.createdAt
            }
            return $0.important && !$1.important
        }
    }

    func hasCurrentUserReported(_ post: BoardPost) -> Bool {
        post.reportedByNames.contains(currentUser.name)
    }

    func reportBoardPost(_ postID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = boardPosts.firstIndex(where: { $0.id == postID }) else { return }
        guard boardPosts[index].authorName != currentUser.name else { return }
        guard boardPosts[index].reportedByNames.contains(currentUser.name) == false else { return }

        boardPosts[index].reportedByNames.append(currentUser.name)

        let reporterNames = boardPosts[index].reportedByNames
        let reporterSummary: String
        if reporterNames.count == 1 {
            reporterSummary = reporterNames[0]
        } else {
            reporterSummary = "\(reporterNames.count) campers"
        }

        let title = "Reported message board post"
        let body = "\"\(boardPosts[index].title)\" was reported by \(reporterSummary). Tap to review."
        let moderationRoles: [CamperRole] = [.moderatorCamper, .maintenanceCamper, .staffCamper, .campgroundManager, .adminCamper]

        if let notificationIndex = notifications.firstIndex(where: { $0.targetBoardPostID == postID }) {
            notifications[notificationIndex].title = title
            notifications[notificationIndex].body = body
            notifications[notificationIndex].timestamp = "Just now"
            notifications[notificationIndex].unread = true
            notifications[notificationIndex].audienceRoles = moderationRoles
            scheduleSystemNotificationIfVisible(notifications[notificationIndex])
        } else {
            deliverNotification(
                NotificationItem(
                    title: title,
                    body: body,
                    targetBoardPostID: postID,
                    timestamp: "Just now",
                    unread: true,
                    audienceRoles: moderationRoles
                )
            )
        }
    }

    func notifySiteClaimApproved(siteNumber: String) {
        let trimmedSiteNumber = siteNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedSiteNumber.isEmpty == false else { return }
        deliverNotification(
            NotificationItem(
                title: "Site claim approved",
                body: "Your claim for Site \(trimmedSiteNumber) was approved.",
                timestamp: "Just now",
                unread: true
            )
        )
    }

    func notifySiteClaimRejected(siteNumber: String) {
        let trimmedSiteNumber = siteNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedSiteNumber.isEmpty == false else { return }
        deliverNotification(
            NotificationItem(
                title: "Site claim rejected",
                body: "Your claim for Site \(trimmedSiteNumber) was not approved.",
                timestamp: "Just now",
                unread: true
            )
        )
    }

    func markBoardPostAsFine(_ postID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserReviewReportedPosts else { return }
        guard let index = boardPosts.firstIndex(where: { $0.id == postID }) else { return }
        boardPosts[index].reportedByNames = []
        removeBoardPostNotifications(postID)
    }

    func removeBoardPostFromBoard(_ postID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserReviewReportedPosts else { return }
        boardPosts.removeAll { $0.id == postID }
        removeBoardPostNotifications(postID)
    }

    func sendMessage(in threadID: UUID, text: String, photoData: [Data] = [], videoData: [Data] = [], poll: Poll? = nil) -> SendMessageResult {
        guard isFeatureEnabled(.messages) else { return .failure("Messages are turned off for this campground.") }
        guard canPersistCurrentCampgroundChanges else { return .failure("Join a campground to start saving conversations.") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPhotoData = Array(photoData.prefix(5))
        let normalizedVideoData = Array(videoData.prefix(3))
        guard trimmed.isEmpty == false || normalizedPhotoData.isEmpty == false || normalizedVideoData.isEmpty == false || poll != nil else { return .failure("Type a message or add media before sending.") }
        guard let threadIndex = chats.firstIndex(where: { $0.id == threadID }) else { return .failure("That conversation is no longer available.") }

        if isMinor(currentUser) {
            let protectedParticipants = chats[threadIndex].participantNames
                .filter { $0 != currentUser.name }
                .compactMap(camper(named:))
                .filter(isProtectedSafetyContact)
            if protectedParticipants.isEmpty == false {
                let guardianNames = linkedGuardians(for: currentUser).map(\.name)
                if guardianNames.isEmpty == false {
                    chats[threadIndex].participantNames = Array(Set(chats[threadIndex].participantNames + guardianNames)).sorted()
                    chats[threadIndex].isGroupChat = chats[threadIndex].participantNames.filter { $0 != currentUser.name }.count > 1
                } else {
                    return .failure("This under 18 camper must be linked to at least one parent or guardian before messaging staff, admins, or park rangers.")
                }
            }
        }

        let pendingApprovalMinor = chats[threadIndex].participantNames
            .filter { $0 != currentUser.name }
            .compactMap(camper(named:))
            .compactMap { minorNeedingGuardianApproval(between: currentUser, and: $0) }
            .first(where: { $0.name != currentUser.name })

        if let pendingApprovalMinor, linkedGuardians(for: pendingApprovalMinor).isEmpty {
            return .failure("This under 18 camper must be linked to at least one parent or guardian before this chat can be reviewed.")
        }

        chatMessages[threadID, default: []].append(
            ChatMessage(senderName: currentUser.name, text: trimmed, photoData: normalizedPhotoData, videoData: normalizedVideoData, poll: poll, sentAt: Date(), deletedForNames: [])
        )
        setTyping(false, in: threadID)
        if trimmed.isEmpty == false {
            chats[threadIndex].lastMessage = trimmed
        } else if poll != nil {
            chats[threadIndex].lastMessage = "Created a poll"
        } else if normalizedPhotoData.isEmpty == false && normalizedVideoData.isEmpty == false {
            chats[threadIndex].lastMessage = "Sent media"
        } else if normalizedVideoData.isEmpty == false {
            chats[threadIndex].lastMessage = normalizedVideoData.count == 1 ? "Sent a video" : "Sent \(normalizedVideoData.count) videos"
        } else {
            chats[threadIndex].lastMessage = normalizedPhotoData.count == 1 ? "Sent a photo" : "Sent \(normalizedPhotoData.count) photos"
        }

        if let protectedMinor = pendingApprovalMinor {
            let message = createOrRefreshMinorGuardianApprovalRequest(
                threadID: threadID,
                minor: protectedMinor,
                initiatingCamper: currentUser
            )
            return .pendingGuardianApproval(message)
        }

        return .sent
    }

    func sendPollMessage(in threadID: UUID, question: String, options: [String], allowsMultipleSelections: Bool, resultsVisibility: PollResultsVisibility) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let thread = chats.first(where: { $0.id == threadID }), thread.isGroupChat else { return }
        let trimmedQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOptions = options
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.isEmpty == false }
        guard trimmedQuestion.isEmpty == false, trimmedOptions.count >= 2 else { return }
        let poll = Poll(
            creatorName: currentUser.name,
            question: trimmedQuestion,
            options: trimmedOptions.map { PollOption(text: $0) },
            allowsMultipleSelections: allowsMultipleSelections,
            resultsVisibility: resultsVisibility
        )
        _ = sendMessage(in: threadID, text: "", poll: poll)
    }

    func voteInChatPoll(threadID: UUID, messageID: UUID, optionID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard var messages = chatMessages[threadID],
              let messageIndex = messages.firstIndex(where: { $0.id == messageID }),
              var poll = messages[messageIndex].poll else { return }
        applyVote(to: &poll, optionID: optionID)
        messages[messageIndex].poll = poll
        chatMessages[threadID] = messages
    }

    func sendPrivatePostPreview(_ post: BoardPost, to threadID: UUID) {
        let preview = "Shared post preview:\n\(post.title)\n\(post.postBody)"
        _ = sendMessage(in: threadID, text: preview)
    }

    private func restrictionBlocksPosting(_ restriction: ModerationRestriction?) -> Bool {
        guard let restriction, restrictionIsActive(restriction) else { return false }
        return restriction.kind == .posting || restriction.kind == .both || restriction.kind == .postsCommentsAndEvents
    }

    private func restrictionBlocksCommenting(_ restriction: ModerationRestriction?) -> Bool {
        guard let restriction, restrictionIsActive(restriction) else { return false }
        return restriction.kind == .commenting || restriction.kind == .both || restriction.kind == .postsCommentsAndEvents
    }

    private func restrictionBlocksEvents(_ restriction: ModerationRestriction?) -> Bool {
        guard let restriction, restrictionIsActive(restriction) else { return false }
        return restriction.kind == .events || restriction.kind == .postsCommentsAndEvents
    }

    private func restrictionIsActive(_ restriction: ModerationRestriction) -> Bool {
        guard let expiresAt = restriction.expiresAt else { return true }
        return expiresAt > Date()
    }

    func chatDisplayTitle(for thread: ChatThread) -> String {
        let currentThread = chats.first(where: { $0.id == thread.id }) ?? thread
        if currentThread.isGroupChat {
            if let customGroupName = currentThread.customGroupName, !customGroupName.isEmpty {
                return customGroupName
            }
            return currentThread.participantNames
                .map { $0.split(separator: " ").first.map(String.init) ?? $0 }
                .joined(separator: ", ")
        }
        return currentThread.participantNames.first(where: { $0 != currentUser.name }) ?? currentThread.title
    }

    func chatDisplayCamper(for thread: ChatThread) -> Camper? {
        let currentThread = chats.first(where: { $0.id == thread.id }) ?? thread
        guard currentThread.isGroupChat == false,
              let otherName = currentThread.participantNames.first(where: { $0 != currentUser.name }) else {
            return nil
        }
        return camper(named: otherName)
    }

    private func resolvedChatParticipants(for participantNames: [String]) -> ChatParticipantResolutionResult {
        var requestedNames = Array(Set(participantNames)).filter { $0 != currentUser.name }
        guard requestedNames.isEmpty == false else {
            return .failure("Choose at least one camper.")
        }

        if isMinor(currentUser) && requestedNames.count == 1,
           let target = camper(named: requestedNames[0]),
           isProtectedSafetyContact(target) {
            let guardians = linkedGuardians(for: currentUser)
            guard guardians.isEmpty == false else {
                return .failure("This under 18 camper must be linked to at least one parent or guardian before messaging staff, admins, or park rangers.")
            }
            requestedNames.append(contentsOf: guardians.map(\.name))
        }

        for participantName in requestedNames {
            guard let participant = camper(named: participantName) else { continue }
            guard canCurrentUserInitiateChat(with: participant) else {
                return .failure("You can’t message \(participant.name) right now.")
            }
        }

        let uniqueParticipants = Array(Set(requestedNames + [currentUser.name])).sorted()
        let otherParticipants = uniqueParticipants.filter { $0 != currentUser.name }
        guard otherParticipants.isEmpty == false else {
            return .failure("Choose at least one camper.")
        }
        return .success(uniqueParticipants)
    }

    func createChat(with participantNames: [String]) -> CreateChatResult {
        guard canPersistCurrentCampgroundChanges else { return .failure("Join a campground to start saving conversations.") }
        let uniqueParticipants: [String]
        switch resolvedChatParticipants(for: participantNames) {
        case let .success(participants):
            uniqueParticipants = participants
        case let .failure(message):
            return .failure(message)
        }
        let otherParticipants = uniqueParticipants.filter { $0 != currentUser.name }

        let permittedCampers = campers.filter { $0.name != currentUser.name && canCurrentUserInitiateChat(with: $0) }
        if otherParticipants.count > 1 && otherParticipants.count == permittedCampers.count {
            return .failure("Please use the message board instead of creating a directory-wide group message.")
        }

        if let existing = chats.first(where: { Set($0.participantNames) == Set(uniqueParticipants) && $0.isGroupChat == (otherParticipants.count > 1) }) {
            return .success(existing.id)
        }

        let newThread = ChatThread(
            title: "",
            lastMessage: "New conversation",
            unreadCount: 0,
            participantNames: uniqueParticipants,
            isGroupChat: otherParticipants.count > 1,
            customGroupName: nil,
            groupPhotoData: nil,
            groupPhotoSymbolName: otherParticipants.count > 1 ? "person.3.fill" : "person.crop.circle.fill"
        )
        chats.insert(newThread, at: 0)
        chatMessages[newThread.id] = []
        return .success(newThread.id)
    }

    func openDirectMessage(with camperName: String) {
        guard isFeatureEnabled(.messages) else { return }
        switch createChat(with: [camperName]) {
        case let .success(threadID):
            selectedChatThreadID = threadID
            selectedTab = .messages
        case .failure:
            break
        }
    }

    func renameGroup(threadID: UUID, newName: String) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = chats.firstIndex(where: { $0.id == threadID && $0.isGroupChat }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        chats[index].customGroupName = trimmed.isEmpty ? nil : trimmed
    }

    func archiveChat(threadID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = chats.firstIndex(where: { $0.id == threadID }) else { return }
        chats[index].isArchived = true
        typingActivityByThreadID.removeValue(forKey: threadID)
        if selectedChatThreadID == threadID {
            selectedChatThreadID = nil
        }
    }

    func deleteChat(threadID: UUID) {
        guard canPersistCurrentCampgroundChanges else { return }
        chats.removeAll { $0.id == threadID }
        chatMessages.removeValue(forKey: threadID)
        typingActivityByThreadID.removeValue(forKey: threadID)
        if selectedChatThreadID == threadID {
            selectedChatThreadID = nil
        }
    }

    private func applyVote(to poll: inout Poll, optionID: UUID) {
        guard poll.options.contains(where: { $0.id == optionID }) else { return }
        if let voteIndex = poll.votes.firstIndex(where: { $0.voterName == currentUser.name }) {
            if poll.allowsMultipleSelections {
                if poll.votes[voteIndex].optionIDs.contains(optionID) {
                    poll.votes[voteIndex].optionIDs.removeAll { $0 == optionID }
                } else {
                    poll.votes[voteIndex].optionIDs.append(optionID)
                }
                if poll.votes[voteIndex].optionIDs.isEmpty {
                    poll.votes.remove(at: voteIndex)
                }
            } else {
                poll.votes[voteIndex].optionIDs = [optionID]
            }
        } else {
            poll.votes.append(PollVote(voterName: currentUser.name, optionIDs: [optionID]))
        }
    }

    func updateGroupPhoto(threadID: UUID, photoData: Data?) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard let index = chats.firstIndex(where: { $0.id == threadID && $0.isGroupChat }) else { return }
        chats[index].groupPhotoData = photoData
    }

    private func eraseConversationHistoryForBlockedUser(blockedName: String) {
        for thread in chats {
            guard thread.participantNames.contains(blockedName),
                  thread.participantNames.contains(currentUser.name) else { continue }
            guard var messages = chatMessages[thread.id] else { continue }
            for index in messages.indices {
                if messages[index].deletedForNames.contains(blockedName) == false {
                    messages[index].deletedForNames.append(blockedName)
                }
            }
            chatMessages[thread.id] = messages
        }
    }

    private func removeBoardPostNotifications(_ postID: UUID) {
        notifications.removeAll { $0.targetBoardPostID == postID }
    }

    private func deliverNotification(_ notification: NotificationItem) {
        notifications.insert(notification, at: 0)
        scheduleSystemNotificationIfVisible(notification)
    }

    private func scheduleSystemNotificationIfVisible(_ notification: NotificationItem) {
        guard pushNotificationsEnabled else {
            return
        }
        let recipientMatch = hasCampVibeTechnicalAccess || notification.recipientNames.isEmpty || notification.recipientNames.contains(currentUser.name)
        let roleMatch = hasCampVibeTechnicalAccess || notification.audienceRoles.isEmpty || notification.audienceRoles.contains { role in
            currentUser.roles.contains(role)
        }
        guard recipientMatch && roleMatch else {
            return
        }
        let unreadCount = notifications.filter(\.unread).count
        NotificationAuthorizationCoordinator.shared.scheduleSystemNotification(for: notification, badgeCount: unreadCount)
    }

    private func roles(for audience: EmergencyNotificationAudience) -> [CamperRole] {
        switch audience {
        case .everyone:
            return []
        case .allCampers:
            return [.dayPasser, .extendedDayPasser, .multiPasser, .nightlyCamper, .seasonalCamper]
        case .dayPassers:
            return [.dayPasser]
        case .extendedDayPassers:
            return [.extendedDayPasser]
        case .multiPassers:
            return [.multiPasser]
        case .nightlyCampers:
            return [.nightlyCamper]
        case .seasonalCampers:
            return [.seasonalCamper]
        case .moderators:
            return [.moderatorCamper]
        case .parkRangers:
            return [.parkRanger]
        case .staff:
            return [.maintenanceCamper, .staffCamper, .campgroundManager]
        case .admins:
            return [.adminCamper]
        case .campgroundManagement:
            return [.parkRanger, .maintenanceCamper, .staffCamper, .campgroundManager, .adminCamper]
        }
    }

    func sendEmergencyNotification(title: String, body: String, audience: EmergencyNotificationAudience) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard canCurrentUserSendEmergencyNotifications else { return }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTitle.isEmpty == false, trimmedBody.isEmpty == false else { return }

        deliverNotification(
            NotificationItem(
                title: trimmedTitle,
                body: trimmedBody,
                timestamp: "Just now",
                unread: true,
                recipientNames: [],
                audienceRoles: roles(for: audience)
            )
        )
        Task {
            await sendEmergencyPushNotification(title: trimmedTitle, body: trimmedBody, audience: audience)
        }
    }

    func updatePushDeviceToken(_ token: String) {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedToken.isEmpty == false else { return }
        guard pushDeviceToken != trimmedToken else { return }
        pushDeviceToken = trimmedToken
        Task {
            await syncPushRegistrationIfPossible()
        }
    }

    var pushRegistrationSignature: String {
        [
            authenticatedCampgroundCode ?? "",
            authenticatedEmail ?? "",
            currentUser.name,
            currentUser.roles.map(\.rawValue).sorted().joined(separator: "|"),
            pushDeviceToken ?? "",
            pushNotificationsEnabled ? "1" : "0"
        ].joined(separator: "::")
    }

    @MainActor
    func syncPushRegistrationIfPossible() async {
        guard let deviceToken = pushDeviceToken,
              deviceToken.isEmpty == false,
              let campgroundCode = authenticatedCampgroundCode,
              let email = authenticatedEmail,
              email.isEmpty == false else { return }

        if pushNotificationsEnabled {
            let payload = PushDeviceRegistrationPayload(
                campgroundCode: campgroundCode,
                email: email,
                camperName: currentUser.name,
                roleNames: currentUser.roles.map(\.rawValue),
                deviceToken: deviceToken,
                pushEnabled: true
            )
            await postJSON(payload, to: Self.deviceRegistrationEndpointURL)
        } else {
            await unregisterPushDeviceToken(campgroundCode: campgroundCode, email: email, deviceToken: deviceToken)
        }
    }

    @MainActor
    private func unregisterPushDeviceToken(campgroundCode: String, email: String, deviceToken: String) async {
        let payload = PushDeviceRegistrationPayload(
            campgroundCode: campgroundCode,
            email: email,
            camperName: currentUser.name,
            roleNames: currentUser.roles.map(\.rawValue),
            deviceToken: deviceToken,
            pushEnabled: false
        )
        await postJSON(payload, to: Self.deviceUnregistrationEndpointURL)
    }

    @MainActor
    private func sendEmergencyPushNotification(title: String, body: String, audience: EmergencyNotificationAudience) async {
        guard let senderToken = await fetchEmergencySenderToken() else {
            return
        }
        let payload = EmergencyPushPayload(
            campgroundCode: currentCampground.campCode,
            title: title,
            body: body,
            audience: audience.rawValue,
        )
        await postAuthorizedJSON(payload, to: Self.emergencyPushEndpointURL, bearerToken: senderToken)
    }

    @MainActor
    private func fetchEmergencySenderToken() async -> String? {
        guard let senderEmail = authenticatedEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
              senderEmail.isEmpty == false,
              let deviceToken = pushDeviceToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              deviceToken.isEmpty == false else {
            return nil
        }

        let challengePayload = EmergencySecurityChallengePayload(
            campgroundCode: currentCampground.campCode,
            senderEmail: senderEmail,
            senderName: currentUser.name,
            senderRoleNames: currentUser.roles.map(\.rawValue),
            deviceToken: deviceToken
        )

        guard let challengeResponse: EmergencySecurityChallengeResponse = await postSignedJSONDecoding(
            challengePayload,
            to: Self.emergencySecurityChallengeEndpointURL,
            secret: Self.emergencyPushBootstrapSecret
        ) else {
            return nil
        }

        guard let deviceTrust = await DeviceTrustCoordinator.shared.deviceTrustEvidence(for: challengeResponse.challenge) else {
            return nil
        }

        let tokenPayload = EmergencySenderTokenRequestPayload(
            campgroundCode: currentCampground.campCode,
            senderEmail: senderEmail,
            senderName: currentUser.name,
            senderRoleNames: currentUser.roles.map(\.rawValue),
            deviceToken: deviceToken,
            challengeID: challengeResponse.challengeID,
            deviceTrust: deviceTrust
        )

        let response: EmergencySenderTokenResponse? = await postSignedJSONDecoding(
            tokenPayload,
            to: Self.emergencySenderTokenEndpointURL,
            secret: Self.emergencyPushBootstrapSecret
        )
        return response?.token
    }

    @MainActor
    private func postJSON<T: Encodable>(_ payload: T, to url: URL) async {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(payload)
        _ = try? await URLSession.shared.data(for: request)
    }

    @MainActor
    private func postSignedJSON<T: Encodable>(_ payload: T, to url: URL, secret: String) async {
        guard let body = try? JSONEncoder().encode(payload) else { return }
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let signingData = Data("\(timestamp).".utf8) + body
        let key = SymmetricKey(data: Data(secret.utf8))
        let signature = HMAC<SHA256>.authenticationCode(for: signingData, using: key)
        let signatureHex = Data(signature).map { String(format: "%02x", $0) }.joined()

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(timestamp, forHTTPHeaderField: "X-CampVibe-Timestamp")
        request.setValue(signatureHex, forHTTPHeaderField: "X-CampVibe-Signature")
        request.httpBody = body
        _ = try? await URLSession.shared.data(for: request)
    }

    @MainActor
    private func postAuthorizedJSON<T: Encodable>(_ payload: T, to url: URL, bearerToken: String) async {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONEncoder().encode(payload)
        _ = try? await URLSession.shared.data(for: request)
    }

    @MainActor
    private func postSignedJSONDecoding<T: Encodable, Response: Decodable>(
        _ payload: T,
        to url: URL,
        secret: String
    ) async -> Response? {
        guard let body = try? JSONEncoder().encode(payload) else { return nil }
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let signingData = Data("\(timestamp).".utf8) + body
        let key = SymmetricKey(data: Data(secret.utf8))
        let signature = HMAC<SHA256>.authenticationCode(for: signingData, using: key)
        let signatureHex = Data(signature).map { String(format: "%02x", $0) }.joined()

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(timestamp, forHTTPHeaderField: "X-CampVibe-Timestamp")
        request.setValue(signatureHex, forHTTPHeaderField: "X-CampVibe-Signature")
        request.httpBody = body

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return nil
        }

        return try? JSONDecoder().decode(Response.self, from: data)
    }

    private func defaultLocationLabel(for eventType: EventType) -> String {
        switch eventType {
        case .site:
            return currentUser.siteNumber.map { "Site \($0)" } ?? "Campsite"
        case .publicEvent:
            return currentCampground.locations.first?.name ?? currentCampground.name
        }
    }

    private func defaultCoverPhotoName(for eventType: EventType) -> String {
        switch eventType {
        case .site:
            return "tent.fill"
        case .publicEvent:
            return "calendar.badge.plus"
        }
    }

    private func eventScheduleLabel(startsAt: Date, endsAt: Date?) -> String {
        if let endsAt {
            return "\(startsAt.formatted(date: .abbreviated, time: .shortened)) - \(endsAt.formatted(date: .omitted, time: .shortened))"
        }
        return startsAt.formatted(date: .abbreviated, time: .shortened)
    }

    func syncCurrentUser() {
        guard canPersistCurrentCampgroundChanges else { return }
        currentUser.roles = normalizedCampStatusRoles(for: currentUser)
        if let index = campers.firstIndex(where: { $0.id == currentUser.id }) {
            campers[index] = currentUser
        }
        reconcileMinorSafetyState()
        if let refreshedUser = campers.first(where: { $0.id == currentUser.id }) {
            currentUser = refreshedUser
        }
    }

    func syncCurrentCampground() {
        guard canPersistCurrentCampgroundChanges else { return }
        if let index = campgrounds.firstIndex(where: { $0.id == currentCampground.id }) {
            campgrounds[index] = currentCampground
        }
    }

    func camper(named name: String?) -> Camper? {
        guard let name else { return nil }
        return campers.first(where: { $0.name == name })
    }

    func campers(for site: Site) -> [Camper] {
        campers.filter { $0.siteNumber == site.number }
    }

    func age(for dateOfBirth: Date) -> Int {
        Calendar.current.dateComponents([.year], from: dateOfBirth, to: Date()).year ?? 0
    }

    func age(for camper: Camper) -> Int {
        age(for: camper.dateOfBirth)
    }

    func passwordHash(for password: String) -> String {
        hashedPassword(password)
    }

    private var stayClassificationRoles: Set<CamperRole> {
        [.member, .dayPasser, .extendedDayPasser, .multiPasser, .nightlyCamper, .seasonalCamper]
    }

    private var operationalRoles: Set<CamperRole> {
        [.moderatorCamper, .parkRanger, .maintenanceCamper, .staffCamper, .campgroundManager, .adminCamper]
    }

    private func normalizedCampStatusRoles(for camper: Camper) -> [CamperRole] {
        let currentRoles = Set(camper.roles)
        let currentOperationalRoles = currentRoles.intersection(operationalRoles)
        let currentStayRoles = currentRoles.intersection(stayClassificationRoles)

        if currentCampground.isPrivateMembersOnly {
            let hasAssignedSite = camper.siteNumber?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            if hasAssignedSite == false {
                if currentOperationalRoles.isEmpty {
                    return [.member]
                }
                return Array(currentOperationalRoles).sorted { $0.rawValue < $1.rawValue }
            }

            if currentStayRoles.isEmpty || currentStayRoles == [.member] {
                return Array(currentOperationalRoles.union([.nightlyCamper])).sorted { $0.rawValue < $1.rawValue }
            }
        }

        if camper.roles.isEmpty {
            return [.nightlyCamper]
        }

        return camper.roles
    }

    private func normalizeAdultCamperState(_ camper: inout Camper) {
        guard isMinor(camper) == false else { return }
        camper.linkedGuardianNames = []
        camper.under18InteractionMode = .allCampers
        camper.customUnder18AllowedCamperNames = []
        camper.canUseMessageBoard = true
    }

    private func reconcileMinorSafetyState() {
        let adultNames = Set(campers.filter { isMinor($0) == false }.map(\.name))

        for index in campers.indices {
            if isMinor(campers[index]) {
                campers[index].linkedGuardianNames = campers[index].linkedGuardianNames.filter(adultNames.contains)
            } else {
                normalizeAdultCamperState(&campers[index])
            }
        }

        let retiredRequestIDs = Set(
            minorChatPermissionRequests.compactMap { request -> UUID? in
                guard let camper = campers.first(where: { $0.name == request.minorName }) else { return request.id }
                return isMinor(camper) ? nil : request.id
            }
        )

        if retiredRequestIDs.isEmpty == false {
            minorChatPermissionRequests.removeAll { retiredRequestIDs.contains($0.id) }
            notifications.removeAll { notification in
                guard let requestID = notification.targetMinorChatRequestID else { return false }
                return retiredRequestIDs.contains(requestID)
            }
            for index in chats.indices where chats[index].pendingGuardianApprovalRequestID.map(retiredRequestIDs.contains) == true {
                chats[index].pendingGuardianApprovalRequestID = nil
            }
        }
    }

    func digitalMemberIDNumber(for camper: Camper) -> String {
        if camper.memberNumber.isEmpty == false {
            return camper.memberNumber
        }
        let camperIndex = (campers.firstIndex(where: { $0.id == camper.id }) ?? 0) + 1
        return "\(currentCampground.campCode)-" + String(format: "%04d", camperIndex)
    }

    func digitalMemberBadge(for camper: Camper) -> String? {
        let years = age(for: camper)
        if years < 18 { return "Under 18" }
        if years < 21 { return "Over Under" }
        return "Over 21"
    }

    func walletPassURL(for camper: Camper) -> URL? {
        let resolvedTemplate = currentCampground.walletPassURLTemplate?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? currentCampground.walletPassURLTemplate
            : (currentCampground.isPrivateMembersOnly ? Self.defaultWalletPassURLTemplate : nil)

        guard let template = resolvedTemplate?.trimmingCharacters(in: .whitespacesAndNewlines),
              template.isEmpty == false else {
            return nil
        }

        let allowedCharacterSet = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let siteNumber = camper.siteNumber ?? ""
        let badge = digitalMemberBadge(for: camper) ?? ""

        func encode(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowedCharacterSet) ?? value
        }

        let values = [
            "{campCode}": encode(currentCampground.campCode),
            "{memberNumber}": encode(digitalMemberIDNumber(for: camper)),
            "{camperID}": encode(camper.id.uuidString),
            "{name}": encode(camper.name),
            "{campgroundName}": encode(currentCampground.name),
            "{siteNumber}": encode(siteNumber),
            "{badge}": encode(badge),
            "{email}": encode(camper.emailAddress)
        ]

        let resolved = values.reduce(template) { partial, replacement in
            partial.replacingOccurrences(of: replacement.key, with: replacement.value)
        }

        return URL(string: resolved)
    }

    func fetchWalletPass(for camper: Camper) async throws -> PKPass {
        guard PKPassLibrary.isPassLibraryAvailable() else {
            throw WalletPassError.passKitUnavailable
        }

        guard let passURL = walletPassURL(for: camper) else {
            throw WalletPassError.passEndpointNotConfigured
        }

        guard passURL.scheme?.hasPrefix("http") == true else {
            throw WalletPassError.invalidPassURL
        }

        let (data, response) = try await URLSession.shared.data(from: passURL)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw WalletPassError.downloadFailed
        }

        do {
            return try PKPass(data: data)
        } catch {
            throw WalletPassError.invalidPassData
        }
    }

    func generateMemberNumber(for campground: Campground) -> String {
        var generator = SystemRandomNumberGenerator()
        let number = Int.random(in: 100000...999999, using: &generator)
        return "\(campground.campCode)-\(number)"
    }

    func guardianAccountForMinorSignup(email: String) -> Camper? {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmedEmail.isEmpty == false else { return nil }
        return campers.first {
            isMinor($0) == false &&
            $0.emailAddress.lowercased() == trimmedEmail
        }
    }

    func camperMatchForGuestEmail(_ email: String) -> Camper? {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmedEmail.isEmpty == false else { return nil }

        return campers.first { camper in
            let camperEmail = camper.emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard camperEmail.isEmpty == false else { return false }
            return camperEmail == trimmedEmail || camperEmail.contains(trimmedEmail)
        }
    }

    func availableAccounts(for campground: Campground) -> [AppAccount] {
        campgroundContentByCode[campground.campCode]?.accounts ?? []
    }

    func guestAccountCreationURL(
        email: String,
        guestName: String,
        guestDateOfBirth: Date,
        arrivalDate: Date,
        departureDate: Date
    ) -> URL? {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmedEmail.isEmpty == false else { return nil }
        guard availableAccounts(for: currentCampground).contains(where: { $0.email.lowercased() == trimmedEmail }) == false else {
            return nil
        }

        var components = URLComponents(url: Self.guestAccountRegistrationBaseURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "campCode", value: currentCampground.campCode),
            URLQueryItem(name: "email", value: trimmedEmail),
            URLQueryItem(name: "name", value: guestName),
            URLQueryItem(name: "dateOfBirth", value: ISO8601DateFormatter().string(from: guestDateOfBirth)),
            URLQueryItem(name: "arrivalDate", value: ISO8601DateFormatter().string(from: arrivalDate)),
            URLQueryItem(name: "departureDate", value: ISO8601DateFormatter().string(from: departureDate)),
            URLQueryItem(name: "hostName", value: currentUser.name),
            URLQueryItem(name: "hostSiteNumber", value: currentUser.siteNumber ?? "")
        ]
        return components?.url
    }

    private func firstName(from fullName: String) -> String {
        let trimmedName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstName = trimmedName.split(separator: " ").first, firstName.isEmpty == false else {
            return trimmedName
        }
        return String(firstName)
    }

    private static func sendGuestAccountInviteEmail(_ payload: GuestAccountInviteEmailPayload) async {
        do {
            var request = URLRequest(url: guestAccountInviteEndpointURL)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(payload)
            _ = try await URLSession.shared.data(for: request)
        } catch {
            // Keep guest registration successful even if the invite email cannot be sent immediately.
        }
    }

    func signIn(campground: Campground, email: String, password: String) -> String? {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.isEmpty == false, trimmedPassword.isEmpty == false else {
            return "Enter your campground email and password."
        }

        guard let account = availableAccounts(for: campground).first(where: {
            $0.email.lowercased() == trimmedEmail && $0.passwordHash == passwordHash(for: trimmedPassword)
        }) else {
            return "That campground sign-in was not recognized."
        }

        authenticatedCampgroundCode = campground.campCode
        authenticatedEmail = account.email
        isDemoMode = false
        loadContentForAuthentication(campground: campground)
        passwordChangeRequiredEmail = account.passwordResetRequired ? account.email : nil

        if let camperName = account.camperName,
           let matchedCamper = campers.first(where: { $0.name == camperName }) {
            currentUser = matchedCamper
        }
        syncAutomaticCalendarEventsIfAuthorized()

        selectedTab = .home
        Task {
            await syncPushRegistrationIfPossible()
        }
        return nil
    }

    func signOut() {
        let previousCampgroundCode = authenticatedCampgroundCode ?? currentCampground.campCode
        let previousEmail = authenticatedEmail ?? currentUser.emailAddress
        let previousDeviceToken = pushDeviceToken
        authenticatedCampgroundCode = nil
        authenticatedEmail = nil
        technicalAccessLicenseKey = ""
        isDemoMode = false
        selectedTab = .home
        homeShortcutDestination = nil
        selectedChatThreadID = nil
        mapFocusedSiteNumber = nil
        passwordChangeRequiredEmail = nil
        showNotificationsSheet = false
        if let previousDeviceToken, previousEmail.isEmpty == false {
            Task {
                await unregisterPushDeviceToken(
                    campgroundCode: previousCampgroundCode,
                    email: previousEmail,
                    deviceToken: previousDeviceToken
                )
            }
        }
    }

    private func restoreAuthenticatedSessionIfPossible() {
        guard let authenticatedCampgroundCode,
              let authenticatedEmail,
              let campground = campgrounds.first(where: { $0.campCode == authenticatedCampgroundCode }),
              let account = availableAccounts(for: campground).first(where: { $0.email.caseInsensitiveCompare(authenticatedEmail) == .orderedSame }) else {
            authenticatedCampgroundCode = nil
            authenticatedEmail = nil
            return
        }

        loadContentForAuthentication(campground: campground)
        passwordChangeRequiredEmail = account.passwordResetRequired ? account.email : nil
        if let camperName = account.camperName,
           let matchedCamper = campers.first(where: { $0.name == camperName }) {
            currentUser = matchedCamper
        }
        syncAutomaticCalendarEventsIfAuthorized()
        Task {
            await syncPushRegistrationIfPossible()
        }
    }

    @MainActor
    func requestPasswordReset(campground: Campground, email: String) async -> String {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmedEmail.isEmpty == false else {
            return "Enter the email address for the campground account you want to reset."
        }

        let matchingAccounts: [AppAccount]
        if trimmedEmail.hasSuffix("@campvibe.app") {
            matchingAccounts = accounts.filter { $0.email.lowercased() == trimmedEmail }
        } else {
            matchingAccounts = availableAccounts(for: campground).filter { $0.email.lowercased() == trimmedEmail }
        }

        guard let primaryAccount = matchingAccounts.first else {
            return "No campground account was found for that email address."
        }

        let newPassword = randomCampVibePassword()

        do {
            var request = URLRequest(url: Self.passwordResetEndpointURL)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(
                PasswordResetEmailPayload(
                    campgroundCode: primaryAccount.campgroundCode,
                    email: primaryAccount.email,
                    newPassword: newPassword
                )
            )

            let (_, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  200..<300 ~= httpResponse.statusCode else {
                return "The password reset email could not be sent right now. Please try again."
            }
        } catch {
            return "The password reset email could not be sent right now. Please try again."
        }

        let newHash = passwordHash(for: newPassword)
        for account in matchingAccounts {
            updatePasswordHash(
                for: account.email,
                campgroundCode: account.campgroundCode,
                newHash: newHash,
                passwordResetRequired: true
            )
        }

        if trimmedEmail.hasSuffix("@campvibe.app"), matchingAccounts.count > 1 {
            return "A new password was generated and emailed to \(primaryAccount.email). It now applies to your CampVibe employee accounts."
        }

        return "A new password was generated and emailed to \(primaryAccount.email)."
    }

    func completeRequiredPasswordChange(newPassword: String) -> String? {
        let trimmedPassword = newPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPassword.count >= 8 else {
            return "Choose a password with at least 8 characters."
        }
        guard let authenticatedCampgroundCode,
              let email = passwordChangeRequiredEmail ?? authenticatedEmail else {
            return "No password change is currently required."
        }

        updatePasswordHash(
            for: email,
            campgroundCode: authenticatedCampgroundCode,
            newHash: passwordHash(for: trimmedPassword),
            passwordResetRequired: false
        )
        passwordChangeRequiredEmail = nil
        return nil
    }

    private func updatePasswordHash(for email: String, campgroundCode: String, newHash: String, passwordResetRequired: Bool) {
        if var content = campgroundContentByCode[campgroundCode],
           let index = content.accounts.firstIndex(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            content.accounts[index].passwordHash = newHash
            content.accounts[index].passwordResetRequired = passwordResetRequired
            campgroundContentByCode[campgroundCode] = content
        }

        if currentCampground.campCode == campgroundCode,
           let index = accounts.firstIndex(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            accounts[index].passwordHash = newHash
            accounts[index].passwordResetRequired = passwordResetRequired
            saveCurrentCampgroundContent()
        }
    }

    func signUpCamperForCurrentCampground(name: String, email: String, dateOfBirth: Date, guardianEmail: String? = nil, password: String) {
        guard canPersistCurrentCampgroundChanges else { return }
        guard currentCampground.isPrivateMembersOnly else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGuardianEmail = guardianEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        guard trimmedPassword.count >= 8 else { return }
        guard accounts.contains(where: { $0.email.caseInsensitiveCompare(trimmedEmail) == .orderedSame }) == false else { return }
        let isMinorSignup = age(for: dateOfBirth) < 18
        let guardianAccount = isMinorSignup ? guardianAccountForMinorSignup(email: trimmedGuardianEmail) : nil
        if isMinorSignup && guardianAccount == nil { return }

        let newCamper = Camper(
            name: trimmedName,
            roles: currentCampground.isPrivateMembersOnly ? [.member] : [.nightlyCamper],
            siteNumber: nil,
            directoryVisible: isMinorSignup ? false : true,
            dateOfBirth: dateOfBirth,
            memberNumber: generateMemberNumber(for: currentCampground),
            profilePhotoData: nil,
            profilePhotoSymbolName: "person.crop.circle.fill",
            profilePhotoVisibleInDirectory: true,
            phoneNumber: "",
            phoneVisibleInDirectory: false,
            emailAddress: trimmedEmail,
            emailVisibleInDirectory: false,
            facebookUsername: "",
            facebookVisibleInDirectory: false,
            instagramUsername: "",
            instagramVisibleInDirectory: false,
            snapchatUsername: "",
            snapchatVisibleInDirectory: false,
            blueskyUsername: "",
            blueskyVisibleInDirectory: false,
            xUsername: "",
            xVisibleInDirectory: false,
            blockedCamperNames: [],
            moderationRestriction: nil,
            vehicleInfo: nil,
            vehicleVisibleInDirectory: false,
            camperVehicleInfo: nil,
            camperVehicleVisibleInDirectory: false,
            linkedGuardianNames: guardianAccount.map { [$0.name] } ?? [],
            canUseMessageBoard: isMinorSignup ? false : true
        )
        campers.append(newCamper)
        accounts.append(
            AppAccount(
                campgroundCode: currentCampground.campCode,
                email: trimmedEmail,
                passwordHash: passwordHash(for: trimmedPassword),
                passwordResetRequired: false,
                camperName: newCamper.name,
                displayName: newCamper.name
            )
        )
        saveCurrentCampgroundContent()
    }

    func socialUsername(for camper: Camper, platform: SocialPlatform) -> String {
        switch platform {
        case .facebook: return camper.facebookUsername
        case .instagram: return camper.instagramUsername
        case .snapchat: return camper.snapchatUsername
        case .bluesky: return camper.blueskyUsername
        case .x: return camper.xUsername
        }
    }

    func isSocialVisible(for camper: Camper, platform: SocialPlatform) -> Bool {
        switch platform {
        case .facebook: return camper.facebookVisibleInDirectory
        case .instagram: return camper.instagramVisibleInDirectory
        case .snapchat: return camper.snapchatVisibleInDirectory
        case .bluesky: return camper.blueskyVisibleInDirectory
        case .x: return camper.xVisibleInDirectory
        }
    }

    func visibleDirectoryFields(for camper: Camper) -> [DirectoryField] {
        var fields: [DirectoryField] = []
        if let siteNumber = camper.siteNumber {
            fields.append(.text(label: "Site", value: siteNumber))
        }
        if camper.phoneVisibleInDirectory, !camper.phoneNumber.isEmpty {
            fields.append(.text(label: "Phone", value: camper.phoneNumber))
        }
        if camper.emailVisibleInDirectory, !camper.emailAddress.isEmpty {
            fields.append(.text(label: "Email", value: camper.emailAddress))
        }
        for platform in SocialPlatform.allCases {
            let username = socialUsername(for: camper, platform: platform)
            if isSocialVisible(for: camper, platform: platform), !username.isEmpty,
               let webURL = socialWebURL(for: platform, username: username) {
                let appURL = socialAppURL(for: platform, username: username)
                fields.append(.social(platform: platform, username: username, appURL: appURL, webURL: webURL))
            }
        }
        return fields
    }

    func openSiteOnMap(siteNumber: String) {
        guard isFeatureEnabled(.map) else { return }
        mapFocusedSiteNumber = siteNumber
        selectedTab = .map
    }

    func socialAppURL(for platform: SocialPlatform, username: String) -> URL? {
        let normalized = normalizedUsername(username)
        switch platform {
        case .facebook:
            return URL(string: "fb://profile/\(normalized)")
        case .instagram:
            return URL(string: "instagram://user?username=\(normalized)")
        case .snapchat:
            return URL(string: "snapchat://add/\(normalized)")
        case .bluesky:
            return nil
        case .x:
            return URL(string: "twitter://user?screen_name=\(normalized)")
        }
    }

    func socialWebURL(for platform: SocialPlatform, username: String) -> URL? {
        let normalized = normalizedUsername(username)
        switch platform {
        case .facebook:
            return URL(string: "https://www.facebook.com/\(normalized)")
        case .instagram:
            return URL(string: "https://www.instagram.com/\(normalized)")
        case .snapchat:
            return URL(string: "https://www.snapchat.com/add/\(normalized)")
        case .bluesky:
            return URL(string: "https://bsky.app/profile/\(normalized)")
        case .x:
            return URL(string: "https://x.com/\(normalized)")
        }
    }

    private func normalizedUsername(_ username: String) -> String {
        username.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "@", with: "")
    }

    private func vehicleSummary(_ vehicle: VehicleInfo, includeColor: Bool) -> String {
        let description = [vehicle.make, vehicle.model]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " ")
        let colorSegment = includeColor && !vehicle.color.isEmpty ? "\(vehicle.color) " : ""
        let plateSegment = [vehicle.licensePlate, vehicle.licensePlateState]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " • ")
        return "\(colorSegment)\(description)\(plateSegment.isEmpty ? "" : " • \(plateSegment)")"
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func makeWillowContent(currentCalendar: Calendar) -> CampgroundContent {
        let appOwnerBirthdate = currentCalendar.date(from: DateComponents(year: 1987, month: 1, day: 2)) ?? Date()
        let appStoreReviewBirthdate = currentCalendar.date(from: DateComponents(year: 1987, month: 1, day: 2)) ?? Date()
        let campers = [
            Camper(name: "Josh Admin", roles: [.seasonalCamper, .adminCamper], siteNumber: "123", directoryVisible: true, dateOfBirth: appOwnerBirthdate, memberNumber: "WILLOW123-482615", profilePhotoData: nil, profilePhotoSymbolName: "person.crop.circle.fill", profilePhotoVisibleInDirectory: true, phoneNumber: "555-0100", phoneVisibleInDirectory: true, emailAddress: "josh@campvibe.app", emailVisibleInDirectory: true, facebookUsername: "josh.bounds", facebookVisibleInDirectory: false, instagramUsername: "josh.camps", instagramVisibleInDirectory: true, snapchatUsername: "campjosh", snapchatVisibleInDirectory: false, blueskyUsername: "joshbounds.bsky.social", blueskyVisibleInDirectory: true, xUsername: "joshbounds", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: VehicleInfo(make: "Ford", model: "F-150", color: "Blue", licensePlate: "ABC1234", licensePlateState: "MI"), vehicleVisibleInDirectory: false, camperVehicleInfo: VehicleInfo(make: "Jayco", model: "Eagle", color: "White", licensePlate: "CAMP420", licensePlateState: "MI"), camperVehicleVisibleInDirectory: false),
            Camper(name: "Apple Admin", roles: [.seasonalCamper, .adminCamper], siteNumber: nil, directoryVisible: true, dateOfBirth: appStoreReviewBirthdate, memberNumber: "WILLOW123-110287", profilePhotoData: nil, profilePhotoSymbolName: "apple.logo", profilePhotoVisibleInDirectory: true, phoneNumber: "", phoneVisibleInDirectory: false, emailAddress: "Apple@CampV.app", emailVisibleInDirectory: true, facebookUsername: "", facebookVisibleInDirectory: false, instagramUsername: "", instagramVisibleInDirectory: false, snapchatUsername: "", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: nil, vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false),
            Camper(name: "Jeff Ranger", roles: [.parkRanger], siteNumber: "130", directoryVisible: true, dateOfBirth: currentCalendar.date(byAdding: .year, value: -46, to: Date()) ?? Date(), memberNumber: "WILLOW123-731904", profilePhotoData: nil, profilePhotoSymbolName: "shield.lefthalf.filled", profilePhotoVisibleInDirectory: true, phoneNumber: "555-0110", phoneVisibleInDirectory: true, emailAddress: "kelly@willowcreekcamp.com", emailVisibleInDirectory: true, facebookUsername: "", facebookVisibleInDirectory: false, instagramUsername: "", instagramVisibleInDirectory: false, snapchatUsername: "", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: VehicleInfo(make: "Chevrolet", model: "Tahoe", color: "Green", licensePlate: "RANGER1", licensePlateState: "MI"), vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false),
            Camper(name: "Brandon Staff", roles: [.staffCamper], siteNumber: "131", directoryVisible: true, dateOfBirth: currentCalendar.date(byAdding: .year, value: -39, to: Date()) ?? Date(), memberNumber: "WILLOW123-156247", profilePhotoData: nil, profilePhotoSymbolName: "person.badge.key.fill", profilePhotoVisibleInDirectory: true, phoneNumber: "555-0120", phoneVisibleInDirectory: true, emailAddress: "morgan@willowcreekcamp.com", emailVisibleInDirectory: true, facebookUsername: "morgan.staff", facebookVisibleInDirectory: false, instagramUsername: "", instagramVisibleInDirectory: false, snapchatUsername: "", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "morganstaff", xVisibleInDirectory: true, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: VehicleInfo(make: "Toyota", model: "RAV4", color: "Silver", licensePlate: "STAFF12", licensePlateState: "MI"), vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false),
            Camper(name: "Matt Camper", roles: [.nightlyCamper], siteNumber: "87", directoryVisible: true, dateOfBirth: currentCalendar.date(byAdding: .year, value: -24, to: Date()) ?? Date(), memberNumber: "WILLOW123-905318", profilePhotoData: nil, profilePhotoSymbolName: "person.fill", profilePhotoVisibleInDirectory: false, phoneNumber: "", phoneVisibleInDirectory: false, emailAddress: "avery@example.com", emailVisibleInDirectory: false, facebookUsername: "", facebookVisibleInDirectory: false, instagramUsername: "avery.camps", instagramVisibleInDirectory: true, snapchatUsername: "averysnaps", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: VehicleInfo(make: "Subaru", model: "Outback", color: "Gray", licensePlate: "AVERY18", licensePlateState: "MI"), vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false),
            Camper(name: "Rob Camper", roles: [.dayPasser], siteNumber: "45", directoryVisible: false, dateOfBirth: currentCalendar.date(byAdding: .year, value: -21, to: Date()) ?? Date(), memberNumber: "WILLOW123-624193", profilePhotoData: nil, profilePhotoSymbolName: "person.fill", profilePhotoVisibleInDirectory: false, phoneNumber: "", phoneVisibleInDirectory: false, emailAddress: "", emailVisibleInDirectory: false, facebookUsername: "", facebookVisibleInDirectory: false, instagramUsername: "", instagramVisibleInDirectory: false, snapchatUsername: "", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: nil, vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false)
        ]
        let sites = [
            Site(number: "45", occupancy: "Occupied", camperName: "Rob Camper", pendingApproval: false, latitude: 42.42968, longitude: -84.32137),
            Site(number: "24", occupancy: "Available", camperName: nil, pendingApproval: false, latitude: 37.3351, longitude: -122.0083),
            Site(number: "87", occupancy: "Occupied", camperName: "Matt Camper", pendingApproval: false, latitude: 42.43089, longitude: -84.32088),
            Site(number: "123", occupancy: "Occupied", camperName: "Josh Admin", pendingApproval: false, latitude: 42.43078, longitude: -84.32071),
            Site(number: "130", occupancy: "Occupied", camperName: "Jeff Ranger", pendingApproval: false, latitude: 42.43154, longitude: -84.32064),
            Site(number: "131", occupancy: "Occupied", camperName: "Brandon Staff", pendingApproval: false, latitude: 42.43168, longitude: -84.32061),
            Site(number: "51", occupancy: "Pending", camperName: "Taylor Guest", pendingApproval: true, latitude: 37.3356, longitude: -122.0098),
            Site(number: "63", occupancy: "Available", camperName: nil, pendingApproval: false, latitude: 37.3342, longitude: -122.0087)
        ]
        let bonfireAssetNames = ["seed-willow-bonfire-1", "seed-willow-bonfire-2", "seed-willow-bonfire-3"]
        let movieNightAssetNames = ["seed-willow-movie-night-1", "seed-willow-movie-night-2", "seed-willow-movie-night-3", "seed-willow-movie-night-4", "seed-willow-movie-night-5"]
        let craftFairAssetNames = ["seed-willow-craft-fair-1", "seed-willow-craft-fair-2"]
        let quietHoursAssetNames = ["seed-willow-quiet-hours-1", "seed-willow-quiet-hours-2"]
        let poolCleanupAssetNames = ["seed-willow-pool-cleanup-1", "seed-willow-pool-cleanup-2", "seed-willow-pool-cleanup-3", "seed-willow-pool-cleanup-4", "seed-willow-pool-cleanup-5"]
        let cookoutAssetNames = ["seed-willow-cookout-1", "seed-willow-cookout-2", "seed-willow-cookout-3"]
        let events = [
            CampEvent(title: "Bonfire at Site 42", type: .site, category: .social, creatorName: "Josh Admin", hostLabel: "Hosted by Josh Admin", locationLabel: "Site 42", dateLabel: "Apr 25, 2026, 7:00 PM - 9:00 PM", startsAt: currentCalendar.date(bySettingHour: 19, minute: 0, second: 0, of: Date().addingTimeInterval(86400 * 5)) ?? Date(), endsAt: currentCalendar.date(bySettingHour: 21, minute: 0, second: 0, of: Date().addingTimeInterval(86400 * 5)) ?? Date(), descriptionText: "Bring a chair and something warm to drink.", maxGuests: 20, coverPhotoName: "flame.fill", coverPhotoData: seededAssetImageData(named: bonfireAssetNames.first ?? ""), status: .approved, photoCountForPosts: bonfireAssetNames.count, postPhotoData: seededAssetImageData(named: bonfireAssetNames), rsvps: [EventRSVP(camperName: "Josh Admin", status: .going, guestCount: 2), EventRSVP(camperName: "Matt Camper", status: .maybe, guestCount: 1)]),
            CampEvent(title: "Movie Night at the Pavilion", type: .publicEvent, category: .activity, creatorName: "Brandon Staff", hostLabel: "Created by Brandon Staff", locationLabel: "Pavilion", dateLabel: "Apr 26, 2026, 8:30 PM - 10:30 PM", startsAt: currentCalendar.date(bySettingHour: 20, minute: 30, second: 0, of: Date().addingTimeInterval(86400 * 6)) ?? Date(), endsAt: currentCalendar.date(bySettingHour: 22, minute: 30, second: 0, of: Date().addingTimeInterval(86400 * 6)) ?? Date(), descriptionText: "Family movie night with popcorn at the pavilion.", maxGuests: 60, coverPhotoName: "film.fill", coverPhotoData: seededAssetImageData(named: movieNightAssetNames.first ?? ""), status: .approved, photoCountForPosts: movieNightAssetNames.count, postPhotoData: seededAssetImageData(named: movieNightAssetNames), rsvps: [EventRSVP(camperName: "Josh Admin", status: .going, guestCount: 2), EventRSVP(camperName: "Brandon Staff", status: .going, guestCount: 1)]),
            CampEvent(title: "Craft Fair by the Pool", type: .publicEvent, category: .marketplace, creatorName: "Josh Admin", hostLabel: "Created by Josh Admin", locationLabel: "Pool", dateLabel: "Apr 27, 2026, 1:00 PM - 4:00 PM", startsAt: currentCalendar.date(bySettingHour: 13, minute: 0, second: 0, of: Date().addingTimeInterval(86400 * 7)) ?? Date(), endsAt: currentCalendar.date(bySettingHour: 16, minute: 0, second: 0, of: Date().addingTimeInterval(86400 * 7)) ?? Date(), descriptionText: "Bring handmade goods or stop by to browse local crafts.", maxGuests: 40, coverPhotoName: "paintpalette.fill", coverPhotoData: seededAssetImageData(named: craftFairAssetNames.first ?? ""), status: .pendingApproval, photoCountForPosts: craftFairAssetNames.count, postPhotoData: seededAssetImageData(named: craftFairAssetNames), rsvps: [])
        ]
        let notifications = [
            NotificationItem(title: "You were invited to Bonfire at Site 42", body: "Tap to view the event and RSVP.", targetEventTitle: "Bonfire at Site 42", timestamp: "10m ago", unread: true),
            NotificationItem(title: "Movie Night reminder", body: "Starts in 1 hour at the Pavilion.", targetEventTitle: "Movie Night at the Pavilion", timestamp: "1h ago", unread: true),
            NotificationItem(title: "Your public event is pending approval", body: "Craft Fair by the Pool is awaiting review.", targetEventTitle: "Craft Fair by the Pool", timestamp: "3h ago", unread: false),
            NotificationItem(title: "Site claim approved", body: "Your claim for Site 51 was approved.", timestamp: "25m ago", unread: true)
        ]
        let chats = [
            ChatThread(title: "Campfire Crew", lastMessage: "Bring chairs if you have them.", unreadCount: 3, participantNames: ["Josh Admin", "Matt Camper", "Brandon Staff"], isGroupChat: true, customGroupName: "Campfire Crew", groupPhotoData: nil, groupPhotoSymbolName: "person.3.fill")
        ]
        let chatMessages: [UUID: [ChatMessage]] = [
            chats[0].id: [
                ChatMessage(senderName: "Matt Camper", text: "Hey everyone — bonfire starts at 7!", sentAt: Date().addingTimeInterval(-1800), deletedForNames: []),
                ChatMessage(
                    senderName: "Josh Admin",
                    text: "",
                    poll: Poll(
                        creatorName: "Josh Admin",
                        question: "What should we bring to the bonfire?",
                        options: [PollOption(text: "Snacks"), PollOption(text: "Drinks"), PollOption(text: "Extra chairs")],
                        votes: [PollVote(voterName: "Matt Camper", optionIDs: [])],
                        allowsMultipleSelections: true,
                        resultsVisibility: .publicResults
                    ),
                    sentAt: Date().addingTimeInterval(-1500),
                    deletedForNames: []
                ),
                ChatMessage(senderName: "Josh Admin", text: "I’ll bring snacks.", sentAt: Date().addingTimeInterval(-1200), deletedForNames: []),
                ChatMessage(senderName: "Brandon Staff", text: "Bring chairs if you have them.", sentAt: Date().addingTimeInterval(-900), deletedForNames: [])
            ]
        ]
        let boardPosts = [
            BoardPost(title: "Quiet hours reminder", postBody: "Please remember quiet hours begin at 10 PM. Thanks for helping keep the campground comfortable for everyone.", category: .announcement, photoCount: quietHoursAssetNames.count, photoData: seededAssetImageData(named: quietHoursAssetNames), important: true, authorName: "Brandon Staff", createdAt: Date().addingTimeInterval(-3600), comments: [BoardComment(authorName: "Josh Admin", body: "Thanks for the reminder.", createdAt: Date().addingTimeInterval(-3200))]),
            BoardPost(
                title: "Saturday breakfast poll",
                postBody: "",
                category: .general,
                photoCount: 0,
                photoData: [],
                important: false,
                authorName: "Josh Admin",
                createdAt: Date().addingTimeInterval(-3000),
                poll: Poll(
                    creatorName: "Josh Admin",
                    question: "What should the camp breakfast special be?",
                    options: [PollOption(text: "Pancakes"), PollOption(text: "Breakfast burritos"), PollOption(text: "Biscuits and gravy")],
                    votes: [PollVote(voterName: "Brandon Staff", optionIDs: [])],
                    allowsMultipleSelections: false,
                    resultsVisibility: .publicResults
                ),
                comments: []
            ),
            BoardPost(title: "Pool cleanup volunteers", postBody: "We’ll meet by the pool at 9 AM. Gloves recommended. Staff has extra supplies.", category: .event, photoCount: poolCleanupAssetNames.count, photoData: seededAssetImageData(named: poolCleanupAssetNames), important: false, authorName: "Brandon Staff", createdAt: Date().addingTimeInterval(-2500), comments: []),
            BoardPost(title: "Site 42 cookout", postBody: "Come by around 6 PM. Family-friendly and casual.", category: .general, photoCount: cookoutAssetNames.count, photoData: seededAssetImageData(named: cookoutAssetNames), important: false, authorName: "Josh Admin", createdAt: Date().addingTimeInterval(-1500), comments: [BoardComment(authorName: "Matt Camper", body: "I can bring dessert.", createdAt: Date().addingTimeInterval(-1200))])
        ]
        let packages = [
            Package(
                recipientName: "Josh Admin",
                carrier: "FedEx",
                trackingNumber: "612999100123",
                siteNumber: "123",
                notes: "Left at the office front desk",
                timestamp: Date().addingTimeInterval(-3600),
                status: .readyForPickup,
                loggedByName: "Brandon Staff",
                pickedUpByName: nil,
                pickedUpAt: nil,
                photoData: []
            )
        ]
        let accounts = [
            AppAccount(campgroundCode: "WILLOW123", email: "josh@campvibe.app", passwordHash: hashedPassword("CampVibeTemp!1987"), passwordResetRequired: false, camperName: "Josh Admin", displayName: "Josh Admin"),
            AppAccount(campgroundCode: "WILLOW123", email: "Apple@CampV.app", passwordHash: hashedPassword("AppStoreReview!2026"), passwordResetRequired: false, camperName: "Apple Admin", displayName: "Apple Admin"),
            AppAccount(campgroundCode: "WILLOW123", email: "kelly@willowcreekcamp.com", passwordHash: hashedPassword("CampVibeDemo!"), passwordResetRequired: false, camperName: "Jeff Ranger", displayName: "Jeff Ranger"),
            AppAccount(campgroundCode: "WILLOW123", email: "morgan@willowcreekcamp.com", passwordHash: hashedPassword("CampVibeDemo!"), passwordResetRequired: false, camperName: "Brandon Staff", displayName: "Brandon Staff"),
            AppAccount(campgroundCode: "WILLOW123", email: "avery@example.com", passwordHash: hashedPassword("CampVibeDemo!"), passwordResetRequired: false, camperName: "Matt Camper", displayName: "Matt Camper")
        ]
        let maintenanceForm = CampForm(
            title: "Maintenance Request",
            description: "Report a campground issue with as much detail as possible so staff can respond quickly. You can include photos or videos for reference.",
            createdByName: "Brandon Staff",
            isStaffOnly: false,
            allowsAttachments: true,
            fields: [
                FormField(label: "Issue Title", kind: .singleLineText, isRequired: true, fieldKey: "maintenance_issue_title"),
                FormField(label: "Issue Location", kind: .singleLineText, isRequired: true, fieldKey: "maintenance_issue_location"),
                FormField(label: "Issue Type", kind: .picker, isRequired: true, options: ["Electrical", "Plumbing", "Water", "Sewer", "Trash", "Grounds", "Facility", "Road", "Safety", "Other"], fieldKey: "maintenance_issue_type"),
                FormField(label: "When Did You Notice It?", kind: .dateTime, isRequired: true, fieldKey: "maintenance_noticed_at"),
                FormField(label: "Describe The Problem", kind: .multiLineText, isRequired: true, fieldKey: "maintenance_description"),
                FormField(label: "What Have You Observed So Far?", kind: .multiLineText, isRequired: false, fieldKey: "maintenance_observations"),
                FormField(label: "Is This Causing A Safety Issue?", kind: .toggle, isRequired: false, fieldKey: "maintenance_safety_issue"),
                FormField(label: "Is This Blocking Use Of The Area?", kind: .toggle, isRequired: false, fieldKey: "maintenance_blocking_use"),
                FormField(label: "Urgent", kind: .toggle, isRequired: false, fieldKey: "maintenance_urgent")
            ]
        )
        let guestForm = CampForm(
            title: "Guest Registration",
            description: "Register a guest visit and vehicle details before arrival at the campground.",
            createdByName: "Brandon Staff",
            isStaffOnly: false,
            fields: [
                FormField(label: "Guest Name", kind: .singleLineText, isRequired: true, fieldKey: "guest_name"),
                FormField(label: "Guest Email", kind: .singleLineText, isRequired: true, fieldKey: "guest_email"),
                FormField(label: "Guest Date Of Birth", kind: .date, isRequired: true, fieldKey: "guest_date_of_birth"),
                FormField(label: "Arrival Date", kind: .date, isRequired: true, fieldKey: "arrival_date"),
                FormField(label: "Departure Date", kind: .date, isRequired: true, fieldKey: "departure_date"),
                FormField(label: "Guest does not have a vehicle.", kind: .toggle, isRequired: false, fieldKey: "guest_no_vehicle"),
                FormField(label: "Vehicle Type", kind: .picker, isRequired: true, options: GuestRegistrationOptions.vehicleTypes, fieldKey: "vehicle_type"),
                FormField(
                    label: "Vehicle Make",
                    kind: .picker,
                    isRequired: true,
                    fieldKey: "vehicle_make",
                    dependsOnFieldKey: "vehicle_type",
                    optionsByDependencyValue: GuestRegistrationOptions.vehicleMakesByType
                ),
                FormField(label: "Model", kind: .singleLineText, isRequired: true, fieldKey: "vehicle_model"),
                FormField(label: "Model Number", kind: .singleLineText, isRequired: false, fieldKey: "vehicle_model_number"),
                FormField(label: "State Plate", kind: .picker, isRequired: true, options: GuestRegistrationOptions.statePlateOptions, fieldKey: "vehicle_plate_state"),
                FormField(label: "Vehicle Plate", kind: .singleLineText, isRequired: true, fieldKey: "vehicle_plate")
            ]
        )
        let incidentForm = CampForm(
            title: "Incident Report",
            description: "Use one incident form for medical and vehicle events. Choose the incident type first, then complete only the fields that apply. Photos and videos can be attached for reference.",
            createdByName: "Brandon Staff",
            isStaffOnly: true,
            allowsAttachments: true,
            fields: [
                FormField(label: "Incident Type", kind: .picker, isRequired: true, options: ["Select One", "Medical", "Property Damage"], fieldKey: "incident_type"),
                FormField(label: "Date of Report", kind: .date, isRequired: true, fieldKey: "incident_report_date"),
                FormField(label: "Date and time of the incident", kind: .dateTime, isRequired: true, fieldKey: "incident_datetime"),
                FormField(label: "Location of the incident", kind: .singleLineText, isRequired: true, fieldKey: "incident_location"),
                FormField(label: "Describe the incident", kind: .multiLineText, isRequired: true, fieldKey: "incident_description"),

                FormField(label: "Patient Name", kind: .singleLineText, isRequired: true, fieldKey: "patient_name", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Medical"]),
                FormField(label: "Age", kind: .singleLineText, isRequired: true, fieldKey: "patient_age", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Medical"]),
                FormField(label: "Gender", kind: .picker, isRequired: true, options: ["Male", "Female", "Non-Binary", "Prefer Not To Say", "Other"], fieldKey: "patient_gender", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Medical"]),
                FormField(label: "Medical History (if known)", kind: .multiLineText, isRequired: false, fieldKey: "patient_medical_history", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Medical"]),

                FormField(label: "Damaged Property Type", kind: .picker, isRequired: true, options: ["Select One", "Vehicle", "Building", "Campsite", "Utility", "Equipment", "Personal Property", "Other"], fieldKey: "property_damage_type", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Property Damage"]),
                FormField(label: "Other Damaged Property Type", kind: .singleLineText, isRequired: true, fieldKey: "property_damage_type_other", dependsOnFieldKey: "property_damage_type", visibleWhenParentValues: ["Other"]),
                FormField(label: "Additional Damaged Property Types", kind: .multiLineText, isRequired: false, fieldKey: "property_damage_additional_types_json"),

                FormField(label: "Driver Full Name", kind: .singleLineText, isRequired: true, fieldKey: "vehicle_driver_name", dependsOnFieldKey: "property_damage_type", visibleWhenParentValues: ["Vehicle"]),
                FormField(label: "Driver Address", kind: .multiLineText, isRequired: true, fieldKey: "vehicle_driver_address", dependsOnFieldKey: "property_damage_type", visibleWhenParentValues: ["Vehicle"]),
                FormField(label: "Identification", kind: .picker, isRequired: true, options: ["Driver's License", "Passport", "Other"], fieldKey: "vehicle_driver_identification_type", dependsOnFieldKey: "property_damage_type", visibleWhenParentValues: ["Vehicle"]),
                FormField(label: "Other Identification Type", kind: .singleLineText, isRequired: true, fieldKey: "vehicle_driver_identification_other", dependsOnFieldKey: "vehicle_driver_identification_type", visibleWhenParentValues: ["Other"]),
                FormField(label: "Identification Number", kind: .singleLineText, isRequired: true, fieldKey: "vehicle_driver_identification_number", dependsOnFieldKey: "property_damage_type", visibleWhenParentValues: ["Vehicle"]),
                FormField(label: "Driver Phone", kind: .singleLineText, isRequired: true, fieldKey: "vehicle_driver_phone", dependsOnFieldKey: "property_damage_type", visibleWhenParentValues: ["Vehicle"]),
                FormField(label: "Driver E-Mail", kind: .singleLineText, isRequired: true, fieldKey: "vehicle_driver_email", dependsOnFieldKey: "property_damage_type", visibleWhenParentValues: ["Vehicle"]),
                FormField(label: "Additional Drivers", kind: .multiLineText, isRequired: false, fieldKey: "vehicle_incident_additional_drivers_json"),

                FormField(label: "Were there any witnesses", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No"], fieldKey: "incident_has_witnesses"),
                FormField(label: "Witness Name", kind: .singleLineText, isRequired: true, fieldKey: "witness_name", dependsOnFieldKey: "incident_has_witnesses", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Witness Phone #", kind: .singleLineText, isRequired: true, fieldKey: "witness_phone", dependsOnFieldKey: "incident_has_witnesses", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Witness Email", kind: .singleLineText, isRequired: true, fieldKey: "witness_email", dependsOnFieldKey: "incident_has_witnesses", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Additional Witnesses", kind: .multiLineText, isRequired: false, fieldKey: "witness_additional_json"),

                FormField(label: "Was Local Emergency Medical called", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No"], fieldKey: "incident_local_ems_called", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Medical"]),
                FormField(label: "If No, was there a medical professional on site", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No"], fieldKey: "incident_medical_professional_on_site", dependsOnFieldKey: "incident_local_ems_called", visibleWhenParentValues: ["No"]),
                FormField(label: "Name of Medical Professional", kind: .singleLineText, isRequired: true, fieldKey: "medical_professional_name", dependsOnFieldKey: "incident_medical_professional_on_site", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Medical Professional Phone #", kind: .singleLineText, isRequired: true, fieldKey: "medical_professional_phone", dependsOnFieldKey: "incident_medical_professional_on_site", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Medical Professional Email", kind: .singleLineText, isRequired: true, fieldKey: "medical_professional_email", dependsOnFieldKey: "incident_medical_professional_on_site", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Additional Medical Professionals", kind: .multiLineText, isRequired: false, fieldKey: "medical_professionals_additional_json"),
                FormField(label: "Camp Medical Equipment used", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No"], fieldKey: "incident_camp_medical_equipment_used", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Medical"]),
                FormField(label: "If yes, what equipment", kind: .multiLineText, isRequired: false, fieldKey: "incident_equipment_used", dependsOnFieldKey: "incident_camp_medical_equipment_used", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Provide a detailed description of the incident, including any relevant information about the patient's condition, treatment, and any contributing factors", kind: .multiLineText, isRequired: true, fieldKey: "incident_detailed_description", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Medical"]),

                FormField(label: "Was anyone injured?", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No"], fieldKey: "vehicle_incident_injured", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Property Damage"]),
                FormField(label: "Injured Name", kind: .singleLineText, isRequired: true, fieldKey: "injured_name", dependsOnFieldKey: "vehicle_incident_injured", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Injured Phone #", kind: .singleLineText, isRequired: true, fieldKey: "injured_phone", dependsOnFieldKey: "vehicle_incident_injured", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Injured Email", kind: .singleLineText, isRequired: true, fieldKey: "injured_email", dependsOnFieldKey: "vehicle_incident_injured", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Additional Injured People", kind: .multiLineText, isRequired: false, fieldKey: "injured_additional_json"),
                FormField(label: "If yes, describe the injuries", kind: .multiLineText, isRequired: false, fieldKey: "vehicle_incident_injuries", dependsOnFieldKey: "vehicle_incident_injured", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Police Notified?", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No"], fieldKey: "vehicle_incident_police_notified", dependsOnFieldKey: "incident_type", visibleWhenParentValues: ["Property Damage"]),
                FormField(label: "If yes, was a report filed?", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No"], fieldKey: "vehicle_incident_police_report_filed", dependsOnFieldKey: "vehicle_incident_police_notified", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Was medical treatment provided?", kind: .picker, isRequired: false, options: ["Select One", "Yes", "No", "Refused"], fieldKey: "vehicle_incident_medical_treatment", dependsOnFieldKey: "vehicle_incident_injured", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Where was medical treatment provided?", kind: .picker, isRequired: false, options: ["On site", "Hospital", "Other"], fieldKey: "vehicle_incident_medical_treatment_location", dependsOnFieldKey: "vehicle_incident_medical_treatment", visibleWhenParentValues: ["Yes"]),
                FormField(label: "Other treatment location", kind: .singleLineText, isRequired: false, fieldKey: "vehicle_incident_medical_treatment_location_other", dependsOnFieldKey: "vehicle_incident_medical_treatment_location", visibleWhenParentValues: ["Other"]),

                FormField(label: "Additional Comments", kind: .multiLineText, isRequired: false, fieldKey: "incident_additional_comments")
            ]
        )
        let submissions = [
            FormSubmission(
                formID: maintenanceForm.id,
                formTitle: maintenanceForm.title,
                submittedByName: "Josh Admin",
                submittedAt: Date().addingTimeInterval(-7200),
                status: .inProgress,
                answers: [
                    FormAnswer(fieldID: maintenanceForm.fields[0].id, value: "Pool shower"),
                    FormAnswer(fieldID: maintenanceForm.fields[1].id, value: "Pool bathhouse"),
                    FormAnswer(fieldID: maintenanceForm.fields[2].id, value: "Plumbing"),
                    FormAnswer(fieldID: maintenanceForm.fields[3].id, value: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86400))),
                    FormAnswer(fieldID: maintenanceForm.fields[4].id, value: "The hot water has been out since last night."),
                    FormAnswer(fieldID: maintenanceForm.fields[5].id, value: "Multiple campers reported that only cold water is coming from the shower area."),
                    FormAnswer(fieldID: maintenanceForm.fields[6].id, value: "false"),
                    FormAnswer(fieldID: maintenanceForm.fields[7].id, value: "false"),
                    FormAnswer(fieldID: maintenanceForm.fields[8].id, value: "false")
                ]
            )
        ]
        return CampgroundContent(campers: campers, sites: sites, events: events, notifications: notifications, minorChatPermissionRequests: [], liveLocationShares: [], accounts: accounts, chats: chats, typingActivityByThreadID: [:], chatMessages: chatMessages, boardPosts: boardPosts, packages: packages, forms: [maintenanceForm, guestForm, incidentForm], formSubmissions: submissions)
    }

    private static func makePineContent(currentCalendar: Calendar) -> CampgroundContent {
        let appOwnerBirthdate = currentCalendar.date(from: DateComponents(year: 1987, month: 1, day: 2)) ?? Date()
        let campers = [
            Camper(name: "Josh Bounds", roles: [.seasonalCamper, .moderatorCamper], siteNumber: "12A", directoryVisible: true, dateOfBirth: appOwnerBirthdate, memberNumber: "PINE456-842713", profilePhotoData: nil, profilePhotoSymbolName: "person.crop.circle.fill", profilePhotoVisibleInDirectory: true, phoneNumber: "555-0100", phoneVisibleInDirectory: true, emailAddress: "josh@campvibe.app", emailVisibleInDirectory: true, facebookUsername: "josh.bounds", facebookVisibleInDirectory: false, instagramUsername: "josh.camps", instagramVisibleInDirectory: true, snapchatUsername: "campjosh", snapchatVisibleInDirectory: false, blueskyUsername: "joshbounds.bsky.social", blueskyVisibleInDirectory: true, xUsername: "joshbounds", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: VehicleInfo(make: "Ford", model: "F-150", color: "Blue", licensePlate: "ABC1234", licensePlateState: "MI"), vehicleVisibleInDirectory: false, camperVehicleInfo: VehicleInfo(make: "Jayco", model: "Eagle", color: "White", licensePlate: "CAMP420", licensePlateState: "MI"), camperVehicleVisibleInDirectory: false),
            Camper(name: "Nina Ridge", roles: [.parkRanger], siteNumber: nil, directoryVisible: true, dateOfBirth: currentCalendar.date(byAdding: .year, value: -42, to: Date()) ?? Date(), memberNumber: "PINE456-273641", profilePhotoData: nil, profilePhotoSymbolName: "shield.lefthalf.filled", profilePhotoVisibleInDirectory: true, phoneNumber: "555-0210", phoneVisibleInDirectory: true, emailAddress: "nina@pineridge.com", emailVisibleInDirectory: true, facebookUsername: "", facebookVisibleInDirectory: false, instagramUsername: "ninaridge", instagramVisibleInDirectory: true, snapchatUsername: "", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: nil, vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false),
            Camper(name: "Owen Staff", roles: [.staffCamper], siteNumber: nil, directoryVisible: true, dateOfBirth: currentCalendar.date(byAdding: .year, value: -36, to: Date()) ?? Date(), memberNumber: "PINE456-564902", profilePhotoData: nil, profilePhotoSymbolName: "person.badge.key.fill", profilePhotoVisibleInDirectory: true, phoneNumber: "555-0220", phoneVisibleInDirectory: true, emailAddress: "owen@pineridge.com", emailVisibleInDirectory: true, facebookUsername: "", facebookVisibleInDirectory: false, instagramUsername: "", instagramVisibleInDirectory: false, snapchatUsername: "", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "owenstaff", xVisibleInDirectory: true, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: nil, vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false),
            Camper(name: "Lila Pines", roles: [.nightlyCamper], siteNumber: "88", directoryVisible: true, dateOfBirth: currentCalendar.date(byAdding: .year, value: -27, to: Date()) ?? Date(), memberNumber: "PINE456-918355", profilePhotoData: nil, profilePhotoSymbolName: "person.fill", profilePhotoVisibleInDirectory: true, phoneNumber: "", phoneVisibleInDirectory: false, emailAddress: "lila@example.com", emailVisibleInDirectory: false, facebookUsername: "", facebookVisibleInDirectory: false, instagramUsername: "lilapines", instagramVisibleInDirectory: true, snapchatUsername: "", snapchatVisibleInDirectory: false, blueskyUsername: "", blueskyVisibleInDirectory: false, xUsername: "", xVisibleInDirectory: false, blockedCamperNames: [], moderationRestriction: nil, vehicleInfo: nil, vehicleVisibleInDirectory: false, camperVehicleInfo: nil, camperVehicleVisibleInDirectory: false)
        ]
        let sites = [
            Site(number: "12A", occupancy: "Occupied", camperName: "Josh Bounds", pendingApproval: false, latitude: 39.22656, longitude: -123.76759),
            Site(number: "22", occupancy: "Available", camperName: nil, pendingApproval: false, latitude: 39.22613, longitude: -123.76760),
            Site(number: "47", occupancy: "Available", camperName: nil, pendingApproval: false, latitude: 39.22554, longitude: -123.76642),
            Site(number: "65", occupancy: "Occupied", camperName: "Lila Pines", pendingApproval: false, latitude: 39.22585, longitude: -123.76589),
            Site(number: "88", occupancy: "Occupied", camperName: "Lila Pines", pendingApproval: false, latitude: 39.22643, longitude: -123.76589)
        ]
        let sunriseYogaAssetNames = ["seed-pine-yoga-1", "seed-pine-yoga-2", "seed-pine-yoga-3", "seed-pine-yoga-4"]
        let acousticNightAssetNames = ["seed-pine-acoustic-night-1", "seed-pine-acoustic-night-2", "seed-pine-acoustic-night-3"]
        let marinaSafetyAssetNames = ["seed-pine-marina-safety-1"]
        let meadowGamesAssetNames = ["seed-pine-meadow-games-1", "seed-pine-meadow-games-2"]
        let events = [
            CampEvent(title: "Sunrise Yoga at North Meadow", type: .publicEvent, category: .activity, creatorName: "Owen Staff", hostLabel: "Created by Owen Staff", locationLabel: "North Meadow", dateLabel: "Apr 24, 2026, 7:30 AM - 8:30 AM", startsAt: currentCalendar.date(bySettingHour: 7, minute: 30, second: 0, of: Date().addingTimeInterval(86400 * 4)) ?? Date(), endsAt: currentCalendar.date(bySettingHour: 8, minute: 30, second: 0, of: Date().addingTimeInterval(86400 * 4)) ?? Date(), descriptionText: "Bring a mat and meet in the meadow just after sunrise.", maxGuests: 25, coverPhotoName: "figure.yoga", coverPhotoData: seededAssetImageData(named: sunriseYogaAssetNames.first ?? ""), status: .approved, photoCountForPosts: sunriseYogaAssetNames.count, postPhotoData: seededAssetImageData(named: sunriseYogaAssetNames), rsvps: [EventRSVP(camperName: "Lila Pines", status: .going, guestCount: 1)]),
            CampEvent(title: "Acoustic Night at the Lakefront Stage", type: .publicEvent, category: .social, creatorName: "Nina Ridge", hostLabel: "Hosted by Nina Ridge", locationLabel: "Lakefront Stage", dateLabel: "Apr 24, 2026, 8:00 PM - 10:00 PM", startsAt: currentCalendar.date(bySettingHour: 20, minute: 0, second: 0, of: Date().addingTimeInterval(86400 * 4)) ?? Date(), endsAt: currentCalendar.date(bySettingHour: 22, minute: 0, second: 0, of: Date().addingTimeInterval(86400 * 4)) ?? Date(), descriptionText: "Live acoustic set by the lakefront. Bring a blanket.", maxGuests: 80, coverPhotoName: "music.mic", coverPhotoData: seededAssetImageData(named: acousticNightAssetNames.first ?? ""), status: .approved, photoCountForPosts: acousticNightAssetNames.count, postPhotoData: seededAssetImageData(named: acousticNightAssetNames), rsvps: [EventRSVP(camperName: "Josh Bounds", status: .going, guestCount: 2)])
        ]
        let notifications = [NotificationItem(title: "Lakefront concert reminder", body: "Acoustic Night starts in 45 minutes.", targetEventTitle: "Acoustic Night at the Lakefront Stage", timestamp: "45m ago", unread: true)]
        let chats = [
            ChatThread(title: "Pine Ridge Crew", lastMessage: "Meet at the dock before sunset.", unreadCount: 2, participantNames: ["Josh Bounds", "Lila Pines", "Owen Staff"], isGroupChat: true, customGroupName: "Pine Ridge Crew", groupPhotoData: nil, groupPhotoSymbolName: "person.3.fill"),
            ChatThread(title: "Owen Staff", lastMessage: "Can you review tomorrow's activity schedule?", unreadCount: 0, participantNames: ["Josh Bounds", "Owen Staff"], isGroupChat: false, customGroupName: nil, groupPhotoData: nil, groupPhotoSymbolName: "person.fill")
        ]
        let chatMessages: [UUID: [ChatMessage]] = [
            chats[0].id: [ChatMessage(senderName: "Lila Pines", text: "Meet at the dock before sunset.", sentAt: Date().addingTimeInterval(-1800), deletedForNames: []), ChatMessage(senderName: "Josh Bounds", text: "I'll bring the cocoa supplies.", sentAt: Date().addingTimeInterval(-1500), deletedForNames: [])],
            chats[1].id: [ChatMessage(senderName: "Owen Staff", text: "Can you review tomorrow's activity schedule?", sentAt: Date().addingTimeInterval(-900), deletedForNames: [])]
        ]
        let boardPosts = [
            BoardPost(title: "Marina safety update", postBody: "Life jackets are required for all kids on the dock after 5 PM.", category: .announcement, photoCount: marinaSafetyAssetNames.count, photoData: seededAssetImageData(named: marinaSafetyAssetNames), important: true, authorName: "Owen Staff", createdAt: Date().addingTimeInterval(-2400), comments: []),
            BoardPost(
                title: "Kayak tour time poll",
                postBody: "",
                category: .event,
                photoCount: 0,
                photoData: [],
                important: false,
                authorName: "Nina Ridge",
                createdAt: Date().addingTimeInterval(-2100),
                poll: Poll(
                    creatorName: "Nina Ridge",
                    question: "Which kayak tour time works best?",
                    options: [PollOption(text: "9:00 AM"), PollOption(text: "11:00 AM"), PollOption(text: "1:00 PM")],
                    votes: [],
                    allowsMultipleSelections: false,
                    resultsVisibility: .privateResults
                ),
                comments: []
            ),
            BoardPost(title: "North Meadow games", postBody: "Kickball starts at 2 PM. Bring water and sunscreen.", category: .event, photoCount: meadowGamesAssetNames.count, photoData: seededAssetImageData(named: meadowGamesAssetNames), important: false, authorName: "Nina Ridge", createdAt: Date().addingTimeInterval(-1800), comments: [BoardComment(authorName: "Josh Bounds", body: "We'll be there.", createdAt: Date().addingTimeInterval(-1200))])
        ]
        let packages = [
            Package(
                recipientName: "Josh Bounds",
                carrier: "FedEx",
                trackingNumber: "771234560089",
                siteNumber: "12A",
                notes: "Left in the office",
                timestamp: Date().addingTimeInterval(-3600),
                status: .arrived,
                loggedByName: "Owen Staff",
                pickedUpByName: nil,
                pickedUpAt: nil,
                photoData: []
            )
        ]
        let accounts = [
            AppAccount(campgroundCode: "PINE456", email: "josh@campvibe.app", passwordHash: hashedPassword("CampVibeTemp!1987"), passwordResetRequired: false, camperName: "Josh Bounds", displayName: "Josh Bounds"),
            AppAccount(campgroundCode: "PINE456", email: "nina@pineridge.com", passwordHash: hashedPassword("CampVibeDemo!"), passwordResetRequired: false, camperName: "Nina Ridge", displayName: "Nina Ridge"),
            AppAccount(campgroundCode: "PINE456", email: "owen@pineridge.com", passwordHash: hashedPassword("CampVibeDemo!"), passwordResetRequired: false, camperName: "Owen Staff", displayName: "Owen Staff"),
            AppAccount(campgroundCode: "PINE456", email: "lila@example.com", passwordHash: hashedPassword("CampVibeDemo!"), passwordResetRequired: false, camperName: "Lila Pines", displayName: "Lila Pines")
        ]
        let activityForm = CampForm(
            title: "Camp Activity Sign-Up",
            description: "Reserve a spot in a Pine Ridge activity.",
            createdByName: "Owen Staff",
            isStaffOnly: false,
            fields: [
                FormField(label: "Activity Name", kind: .picker, isRequired: true, options: ["Sunrise Yoga", "Kayak Tour", "Campfire Social"]),
                FormField(label: "Party Size", kind: .singleLineText, isRequired: true)
            ]
        )
        let marinaForm = CampForm(
            title: "Marina Safety Report",
            description: "Report a concern around the marina or dock.",
            createdByName: "Nina Ridge",
            isStaffOnly: false,
            fields: [
                FormField(label: "Issue Area", kind: .singleLineText, isRequired: true),
                FormField(label: "Details", kind: .multiLineText, isRequired: true)
            ]
        )
        let submissions = [
            FormSubmission(
                formID: activityForm.id,
                formTitle: activityForm.title,
                submittedByName: "Lila Pines",
                submittedAt: Date().addingTimeInterval(-5400),
                status: .submitted,
                answers: [
                    FormAnswer(fieldID: activityForm.fields[0].id, value: "Sunrise Yoga"),
                    FormAnswer(fieldID: activityForm.fields[1].id, value: "2")
                ]
            )
        ]
        return CampgroundContent(campers: campers, sites: sites, events: events, notifications: notifications, minorChatPermissionRequests: [], liveLocationShares: [], accounts: accounts, chats: chats, typingActivityByThreadID: [:], chatMessages: chatMessages, boardPosts: boardPosts, packages: packages, forms: [activityForm, marinaForm], formSubmissions: submissions)
    }
}

// MARK: - Shared Components
struct RoleBadge: View {
    let role: CamperRole

    var body: some View {
        Text(role.rawValue)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(role.color.opacity(0.15))
            .foregroundStyle(role.color)
            .clipShape(Capsule())
    }
}

struct Under18InlineBadge: View {
    var body: some View {
        Text("Under 18")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.14))
            .clipShape(Capsule())
    }
}

struct CardContainer<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
    }
}

extension View {
    @ViewBuilder
    func selectableButtonStyle(isSelected: Bool) -> some View {
        if isSelected {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    func boardActionChip() -> some View {
        self
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemBackground))
            )
    }
}

struct CollapsibleCardContainer<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .padding(.top, 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
    }
}

struct MockPhotoStrip: View {
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                RoundedRectangle(cornerRadius: 12)
                    .fill(.tint.opacity(0.18))
                    .frame(height: 70)
                    .overlay(
                        VStack {
                            Image(systemName: "photo")
                                .font(.title3)
                            Text("Photo \(index + 1)")
                                .font(.caption2)
                        }
                        .foregroundStyle(.tint)
                    )
            }
        }
    }
}

// MARK: - Home
struct BillingLockedView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openURL) private var openURL
    @State private var isYourCampgroundsExpanded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                CardContainer(title: "Campground Access Required") {
                    Text(store.currentCampground.name)
                        .font(.title3.weight(.bold))

                    HStack {
                        Text(store.currentCampground.license.status.rawValue)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(store.currentCampground.license.status.color.opacity(0.16))
                            .foregroundStyle(store.currentCampground.license.status.color)
                            .clipShape(Capsule())
                        Spacer()
                        Text(store.currentCampground.license.headline)
                            .foregroundStyle(.secondary)
                    }

                    Text(store.currentCampgroundLicenseSubtitle())
                        .foregroundStyle(.secondary)

                    Text(store.currentCampground.license.status.userFacingSummary)

                    if store.canCurrentUserManageBilling {
                        if let portalURLString = store.currentCampground.license.billingPortalURL,
                           let portalURL = URL(string: portalURLString) {
                            Button {
                                openURL(portalURL)
                            } label: {
                                Label("Manage Billing", systemImage: "creditcard.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    } else {
                        Text("Ask a campground staff member or admin to renew the CampVibe license for this campground.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                CollapsibleCardContainer(title: "Your Campgrounds", isExpanded: $isYourCampgroundsExpanded) {
                    Menu {
                        ForEach(store.campgrounds) { campground in
                            Button {
                                store.switchCampground(to: campground)
                            } label: {
                                HStack {
                                    Text(campground.name)
                                    Spacer()
                                    Text(campground.license.status.rawValue)
                                        .foregroundStyle(campground.license.status.color)
                                }
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.currentCampground.name)
                                    .foregroundStyle(.primary)
                                Text("Camp Code: \(store.currentCampground.campCode)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.down.circle.fill")
                                .foregroundStyle(.tint)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.tint.opacity(0.10))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationTitle("CampVibe")
    }
}

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openURL) private var openURL
    @State private var isCurrentCampgroundExpanded = false
    @State private var isQuickActionsExpanded = true
    @State private var isStaffAdminToolsExpanded = true
    @State private var isUpcomingEventsExpanded = true
    @State private var isLatestBoardPostsExpanded = true

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                headerSection
                if store.isDemoMode {
                    demoModeCard
                }
                quickActionsCard
                if store.hasCampgroundManagementAccess && store.isFeatureEnabled(.forms) && store.visibleForms().isEmpty == false {
                    staffAdminToolsCard
                }
                if store.isFeatureEnabled(.events) {
                    upcomingEventsCard
                }
                if store.isFeatureEnabled(.messageBoards) {
                    messageBoardCard
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .refreshable {
            await store.refreshHomeScreen()
        }
        .navigationTitle("Camp Home")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.showNotificationsSheet = true
                } label: {
                    Image(systemName: "bell.fill")
                }
            }
        }
        .refreshable {
            await store.refreshProfileScreen()
        }
        .task(id: store.currentCampground.id) {
            await store.refreshProfileScreen()
        }
        .sheet(isPresented: $store.showNotificationsSheet) {
            NavigationStack {
                NotificationsView()
                    .environmentObject(store)
            }
        }
            .navigationDestination(item: $store.homeShortcutDestination) { destination in
                switch destination {
                case .directory:
                    DirectoryView()
                        .environmentObject(store)
                case .board:
                    BoardView()
                        .environmentObject(store)
                case .forms:
                    FormsView()
                        .environmentObject(store)
                case .packages:
                    PackagesView()
                        .environmentObject(store)
                }
            }
        .task(id: store.currentCampground.id) {
            await store.refreshHomeScreen()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isCurrentCampgroundExpanded.toggle()
                }
            } label: {
                HStack {
                    Text("Current Campground")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: isCurrentCampgroundExpanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            Text(store.currentCampground.name)
                .font(.title3.weight(.bold))

            if isCurrentCampgroundExpanded {
                Text("Camp Code: \(store.currentCampground.campCode)")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    campgroundLinkRow(
                        text: store.currentCampground.email,
                        systemImage: "envelope.fill",
                        url: emailURL(for: store.currentCampground.email)
                    )
                    campgroundLinkRow(
                        text: store.currentCampground.phoneNumber,
                        systemImage: "phone.fill",
                        url: phoneURL(for: store.currentCampground.phoneNumber)
                    )
                    campgroundLinkRow(
                        text: store.currentCampground.physicalAddress,
                        systemImage: "mappin.and.ellipse",
                        url: mapsURL(for: store.currentCampground.physicalAddress)
                    )
                    campgroundLinkRow(
                        text: store.currentCampground.website,
                        systemImage: "globe",
                        url: websiteURL(for: store.currentCampground.website)
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
    }

    @ViewBuilder
    private func campgroundLinkRow(text: String, systemImage: String, url: URL?) -> some View {
        Button {
            guard let url else { return }
            openURL(url)
        } label: {
            HStack {
                Label(text, systemImage: systemImage)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(url == nil)
        .foregroundStyle(url == nil ? Color.secondary : Color.primary)
    }

    private func emailURL(for email: String) -> URL? {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        return URL(string: "mailto:\(trimmed)")
    }

    private func phoneURL(for phoneNumber: String) -> URL? {
        let digits = phoneNumber.filter { $0.isNumber || $0 == "+" }
        guard digits.isEmpty == false else { return nil }
        return URL(string: "tel:\(digits)")
    }

    private func mapsURL(for address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "http://maps.apple.com/?q=\(encoded)")
    }

    private func websiteURL(for website: String) -> URL? {
        let trimmed = website.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        if let directURL = URL(string: trimmed), directURL.scheme != nil {
            return directURL
        }
        return URL(string: "https://\(trimmed)")
    }

    private var quickActionsCard: some View {
        CollapsibleCardContainer(title: "Quick Actions", isExpanded: $isQuickActionsExpanded) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                if store.isFeatureEnabled(.directory) {
                    NavigationLink(destination: DirectoryView().environmentObject(store)) {
                        QuickActionTile(title: "Directory", icon: "person.3.fill")
                    }
                }
                if store.isFeatureEnabled(.messageBoards) {
                    NavigationLink(destination: BoardView().environmentObject(store)) {
                        QuickActionTile(title: "Message Board", icon: "megaphone.fill")
                    }
                }
                if store.isFeatureEnabled(.events) {
                    NavigationLink(destination: EventsView().environmentObject(store)) {
                        QuickActionTile(title: "Events", icon: "calendar.badge.plus")
                    }
                }
                if store.isFeatureEnabled(.forms) {
                    NavigationLink(destination: FormsView().environmentObject(store)) {
                        QuickActionTile(title: "Forms", icon: "doc.text.fill")
                    }
                }
                if store.isFeatureEnabled(.packages) {
                    NavigationLink(destination: PackagesView().environmentObject(store)) {
                        QuickActionTile(title: "Packages", icon: "shippingbox.fill")
                    }
                }
            }
        }
    }

    private var staffAdminToolsCard: some View {
        CollapsibleCardContainer(title: "Staff / Admin Tools", isExpanded: $isStaffAdminToolsExpanded) {
            VStack(spacing: 0) {
                let visibleForms = store.visibleForms()
                ForEach(Array(visibleForms.enumerated()), id: \.element.id) { index, form in
                    NavigationLink {
                        FormSubmissionsManagementView(formTitleFilter: form.title)
                            .environmentObject(store)
                    } label: {
                        submissionReviewRow(for: form)
                    }
                    .buttonStyle(.plain)

                    if index < visibleForms.count - 1 {
                        Divider()
                            .padding(.leading, 52)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.tertiarySystemBackground))
            )
        }
    }

    @ViewBuilder
    private func submissionReviewRow(for form: CampForm) -> some View {
        let submissionCount = submissionsCount(for: form)
        let hasSafetyIssue = maintenanceSubmissionIndicator(for: form, fieldKey: "maintenance_safety_issue")
        let isUrgent = maintenanceSubmissionIndicator(for: form, fieldKey: "maintenance_urgent")

        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.tint.opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: "tray.full.fill")
                    .font(.headline)
                    .foregroundStyle(.tint)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(homeSubmissionTitle(for: form))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(submissionCount) submission\(submissionCount == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                if hasSafetyIssue {
                    Image(systemName: "xmark.shield.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Safety issue reported")
                }
                if isUrgent {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.red)
                        .accessibilityLabel("Urgent maintenance request")
                }
                Text("\(submissionCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(.secondarySystemBackground))
                    )
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func submissionsCount(for form: CampForm) -> Int {
        store.formSubmissions.filter { $0.formID == form.id }.count
    }

    private func maintenanceSubmissionIndicator(for form: CampForm, fieldKey: String) -> Bool {
        guard form.title == "Maintenance Request",
              let targetFieldID = form.fields.first(where: { $0.fieldKey == fieldKey })?.id else {
            return false
        }

        return store.formSubmissions
            .filter { $0.formID == form.id && $0.status != .closed }
            .contains { submission in
                submission.answers.first(where: { $0.fieldID == targetFieldID })?.value == "true"
            }
    }

    private func homeSubmissionTitle(for form: CampForm) -> String {
        switch form.title {
        case "Maintenance Request":
            return "Maintenance Requests"
        case "Guest Registration":
            return "Guest Registrations"
        case "Incident Report":
            return "Incident Reports"
        default:
            return form.title
        }
    }

    private var demoModeCard: some View {
        CardContainer(title: "Demo Campground") {
            Text(store.demoModeSummary)
                .foregroundStyle(.secondary)

            Button {
                store.joinCurrentCampground()
            } label: {
                Label("Join This Campground", systemImage: "person.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Text("Until you join, anything you create, edit, or send here stays read-only and won’t be saved.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var upcomingEventsCard: some View {
        CollapsibleCardContainer(title: "Upcoming Events", isExpanded: $isUpcomingEventsExpanded) {
            ForEach(store.events.prefix(2)) { event in
                NavigationLink(destination: EventDetailView(event: event).environmentObject(store)) {
                    EventRow(event: event)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var messageBoardCard: some View {
        CollapsibleCardContainer(title: "Latest Board Post", isExpanded: $isLatestBoardPostsExpanded) {
            if let post = store.visibleBoardPosts.first {
                Text(post.title)
                    .font(.headline)
                Text(post.postBody)
                    .foregroundStyle(.secondary)
                BoardPostPhotoStrip(post: post)
                Text("Posts can include up to 5 photos anywhere posting is allowed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No visible posts right now.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct QuickActionTile: View {
    let title: String
    let icon: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
            Text(title)
                .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.tint.opacity(0.12))
        )
        .foregroundStyle(.tint)
    }
}

struct FeatureDisabledView: View {
    let featureName: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "switch.2")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("\(featureName) is turned off")
                .font(.headline)
            Text("CampVibe staff have disabled this feature for the current campground.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

struct FeatureControlsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        List {
            Section("Global") {
                ForEach(CampFeature.allCases) { feature in
                    Toggle(feature.displayName, isOn: store.bindingForGlobalFeature(feature))
                }
            }

            Section(store.currentCampground.name) {
                ForEach(CampFeature.allCases) { feature in
                    Toggle(feature.displayName, isOn: store.bindingForCurrentCampgroundFeature(feature))
                }
            }

            Section("How It Works") {
                Text("A feature must be turned on globally and for this campground to be visible to regular campground users.")
                    .foregroundStyle(.secondary)
                Text("CampVibe employees with technical access can still reach disabled features for setup and support.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Feature Controls")
    }
}

// MARK: - Directory
struct DirectoryView: View {
    @EnvironmentObject var store: AppStore
    @State private var selectedFilter: CamperRole?

    var filteredCampers: [Camper] {
        let visible = store.campers.filter { $0.directoryVisible }
        guard let selectedFilter else { return visible }
        return visible.filter { $0.roles.contains(selectedFilter) }
    }

    var body: some View {
        if store.isFeatureEnabled(.directory) == false {
            EmptyView()
        } else {
        List {
            Section("Filter") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Button("All") { selectedFilter = nil }
                            .buttonStyle(.borderedProminent)

                        ForEach([
                            CamperRole.member,
                            CamperRole.dayPasser,
                            .extendedDayPasser,
                            .multiPasser,
                            .nightlyCamper,
                            .seasonalCamper,
                            .parkRanger
                        ]) { role in
                            Button(role.rawValue) {
                                selectedFilter = role
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
            }

            Section("Campers") {
                ForEach(filteredCampers) { camper in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 12) {
                            NavigationLink {
                                CamperDetailView(camper: camper)
                                    .environmentObject(store)
                            } label: {
                                HStack(spacing: 12) {
                                    CamperAvatarView(camper: camper, isVisibleToDirectory: camper.profilePhotoVisibleInDirectory)
                                    VStack(alignment: .leading) {
                                        Text(camper.name)
                                            .font(.headline)
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            if store.isFeatureEnabled(.messages) {
                                Button {
                                    store.openDirectMessage(with: camper.name)
                                } label: {
                                    Image(systemName: "message.fill")
                                        .foregroundStyle(.green)
                                        .padding(8)
                                }
                                .buttonStyle(.plain)
                            }

                            if store.isFeatureEnabled(.map), let siteNumber = camper.siteNumber {
                                Button {
                                    store.openSiteOnMap(siteNumber: siteNumber)
                                } label: {
                                    Text("Site \(siteNumber)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tint)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule()
                                                .fill(.tint.opacity(0.12))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(camper.roles, id: \.self) { role in
                                    RoleBadge(role: role)
                                }
                            }
                        }
                        let visibleFields = store.visibleDirectoryFields(for: camper)
                        if !visibleFields.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(visibleFields.enumerated()), id: \.offset) { _, field in
                                    DirectoryFieldRow(field: field)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("Directory")
        .refreshable {
            await store.refreshDirectoryScreen()
        }
        .task(id: store.currentCampground.id) {
            await store.refreshDirectoryScreen()
        }
        }
    }
}

struct CamperDetailView: View {
    @EnvironmentObject var store: AppStore
    let camper: Camper
    @State private var selectedRestrictionKind: ModerationRestrictionKind = .posting
    @State private var durationDays = 7
    @State private var indefiniteRestriction = false
    @State private var selectedRoleToAssign: CamperRole = .moderatorCamper

    private var currentCamper: Camper {
        store.campers.first(where: { $0.id == camper.id }) ?? camper
    }

    var body: some View {
        List {
            Section("Camper") {
                HStack(spacing: 14) {
                    CamperAvatarView(camper: currentCamper, isVisibleToDirectory: currentCamper.profilePhotoVisibleInDirectory)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(currentCamper.name)
                            .font(.headline)
            if store.isFeatureEnabled(.map), let siteNumber = currentCamper.siteNumber {
                Text("Site \(siteNumber)")
                    .foregroundStyle(.secondary)
            }
                    }
                }
            }

            Section("Roles") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(currentCamper.roles, id: \.self) { role in
                            RoleBadge(role: role)
                        }
                    }
                }
            }

            if store.assignableRolesForCurrentUser().isEmpty == false || currentCamper.id == store.currentUser.id {
                Section("Role Management") {
                    let availableRoles = store.assignableRolesForCurrentUser()

                    if availableRoles.isEmpty == false {
                        Picker("Assign Role", selection: $selectedRoleToAssign) {
                            ForEach(availableRoles, id: \.self) { role in
                                Text(role.rawValue).tag(role)
                            }
                        }
                        .pickerStyle(.menu)

                        Button("Add Role") {
                            store.assignRole(selectedRoleToAssign, to: currentCamper.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(currentCamper.roles.contains(selectedRoleToAssign))
                    }

                    let removableRoles = currentCamper.roles.filter { store.canCurrentUserRemove(role: $0, from: currentCamper.id) }
                    if removableRoles.isEmpty == false {
                        Divider()
                        ForEach(removableRoles, id: \.self) { role in
                            HStack {
                                RoleBadge(role: role)
                                Spacer()
                                Button(currentCamper.id == store.currentUser.id ? "Give Up Role" : "Remove", role: .destructive) {
                                    store.removeRole(role, from: currentCamper.id)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .onAppear {
                    if store.assignableRolesForCurrentUser().contains(selectedRoleToAssign) == false,
                       let firstAssignableRole = store.assignableRolesForCurrentUser().first {
                        selectedRoleToAssign = firstAssignableRole
                    }
                }
            }

            if store.isMinor(currentCamper) {
                Section("Under 18 Safety") {
                    if currentCamper.linkedGuardianNames.isEmpty {
                        Text("This under 18 camper must be linked to one or more parent/guardian profiles before interacting with non-staff campers.")
                            .foregroundStyle(.orange)
                    } else {
                        ForEach(currentCamper.linkedGuardianNames, id: \.self) { guardianName in
                            HStack {
                                Text(guardianName)
                                Spacer()
                                if store.canCurrentUserManageMinorSafety(for: currentCamper) {
                                    Button("Remove", role: .destructive) {
                                        store.unlinkGuardian(guardianName: guardianName, from: currentCamper.id)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }

                    if store.canCurrentUserManageMinorSafety(for: currentCamper) {
                        Menu {
                            ForEach(store.eligibleGuardianCandidates(for: currentCamper)) { guardian in
                                Button(guardian.name) {
                                    store.linkGuardian(guardianName: guardian.name, to: currentCamper.id)
                                }
                                .disabled(currentCamper.linkedGuardianNames.contains(guardian.name))
                            }
                        } label: {
                            Label("Add Parent/Guardian", systemImage: "person.badge.plus")
                        }

                        Picker("Interaction Access", selection: Binding(
                            get: { currentCamper.under18InteractionMode },
                            set: { store.updateMinorInteractionMode($0, for: currentCamper.id) }
                        )) {
                            ForEach(MinorInteractionMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)

                        Toggle(
                            "Allow message board access",
                            isOn: Binding(
                                get: { currentCamper.canUseMessageBoard },
                                set: { store.updateMinorMessageBoardAccess($0, for: currentCamper.id) }
                            )
                        )

                        Toggle(
                            "Show this camper in the directory",
                            isOn: Binding(
                                get: { currentCamper.directoryVisible },
                                set: { store.updateMinorDirectoryVisibility($0, for: currentCamper.id) }
                            )
                        )

                        Text("Under 18 campers are hidden from the directory by default until a linked parent or guardian chooses otherwise.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if currentCamper.under18InteractionMode == .customGroup {
                            Text("Custom Group")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            ForEach(store.eligibleCustomInteractionCandidates(for: currentCamper)) { allowedCamper in
                                Button {
                                    store.toggleCustomAllowedCamper(name: allowedCamper.name, for: currentCamper.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        CamperAvatarView(camper: allowedCamper, isVisibleToDirectory: true)
                                            .frame(width: 32, height: 32)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(allowedCamper.name)
                                                .foregroundStyle(.primary)
                                            Text(allowedCamper.emailAddress)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if currentCamper.customUnder18AllowedCamperNames.contains(allowedCamper.name) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.green)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Text("Under 18 campers can always message Admins, Staff, and Park Rangers. Those messages automatically include linked parents/guardians.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Visible In Directory") {
                let fields = store.visibleDirectoryFields(for: currentCamper)
                if fields.isEmpty {
                    Text("This camper is keeping their contact details private right now.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                        DirectoryFieldRow(field: field)
                    }
                }
            }

            Section("Messaging") {
                if store.isFeatureEnabled(.messages), currentCamper.name != store.currentUser.name {
                    Button("Message Camper") {
                        store.openDirectMessage(with: currentCamper.name)
                    }
                    .buttonStyle(.borderedProminent)

                    if store.isCamperBlocked(named: currentCamper.name) {
                        Button("Unblock Camper") {
                            store.unblock(camperID: currentCamper.id)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Block Camper") {
                            store.block(camperID: currentCamper.id)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            if store.canModerateCampers {
                Section("Posting And Event Restrictions") {
                    if let restriction = currentCamper.moderationRestriction {
                        Text(restriction.description)
                            .foregroundStyle(.secondary)
                        Button("Clear Restriction") {
                            store.clearModerationRestriction(for: currentCamper.id)
                        }
                        .buttonStyle(.bordered)
                    }

                    Picker("Restriction", selection: $selectedRestrictionKind) {
                        ForEach(ModerationRestrictionKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)

                    Toggle("Indefinite", isOn: $indefiniteRestriction)
                    if indefiniteRestriction == false {
                        Stepper("Days: \(durationDays)", value: $durationDays, in: 1...365)
                    }

                    Button("Apply Restriction") {
                        store.applyModerationRestriction(
                            to: currentCamper.id,
                            kind: selectedRestrictionKind,
                            durationInDays: indefiniteRestriction ? nil : durationDays,
                            indefinite: indefiniteRestriction
                        )
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle(currentCamper.name)
    }
}

struct DirectoryFieldRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openURL) private var openURL
    let field: DirectoryField

    var body: some View {
        switch field {
        case let .text(label, value):
            if label == "Site", store.isFeatureEnabled(.map) {
                HStack {
                    Text(label)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        store.openSiteOnMap(siteNumber: value)
                    } label: {
                        Text(value)
                            .underline()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
                .font(.caption)
            } else if label == "Phone", let url = phoneURL(for: value) {
                HStack {
                    Text(label)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        openURL(url)
                    } label: {
                        Text(value)
                            .underline()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
                .font(.caption)
            } else if label == "Email", let url = emailURL(for: value) {
                HStack {
                    Text(label)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        openURL(url)
                    } label: {
                        Text(value)
                            .underline()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
                .font(.caption)
            } else {
                HStack {
                    Text(label)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(value)
                }
                .font(.caption)
            }
        case let .social(platform, username, appURL, webURL):
            SocialLinkButton(platform: platform, username: username, appURL: appURL, webURL: webURL)
        }
    }

    private func emailURL(for email: String) -> URL? {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        return URL(string: "mailto:\(trimmed)")
    }

    private func phoneURL(for phoneNumber: String) -> URL? {
        let digits = phoneNumber.filter(\.isNumber)
        guard digits.isEmpty == false else { return nil }
        return URL(string: "tel:\(digits)")
    }
}

struct CamperAvatarView: View {
    let camper: Camper
    let isVisibleToDirectory: Bool

    var body: some View {
        Group {
            if let image = profileImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: isVisibleToDirectory ? camper.profilePhotoSymbolName : "person.crop.circle.badge.questionmark")
                    .resizable()
                    .scaledToFit()
                    .padding(12)
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: 54, height: 54)
        .background(.tint.opacity(0.12))
        .clipShape(Circle())
    }

    private var profileImage: UIImage? {
        guard isVisibleToDirectory, let data = camper.profilePhotoData else { return nil }
        return UIImage(data: data)
    }
}

struct SocialLinkButton: View {
    let platform: SocialPlatform
    let username: String
    let appURL: URL?
    let webURL: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let appURL {
                openURL(appURL) { accepted in
                    if !accepted {
                        openURL(webURL)
                    }
                }
            } else {
                openURL(webURL)
            }
        } label: {
            HStack {
                Label(platform.title, systemImage: platform.icon)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("@\(username.replacingOccurrences(of: "@", with: ""))")
                    .foregroundStyle(.tint)
            }
            .font(.caption)
        }
        .buttonStyle(.plain)
    }
}

struct UserLocationAnnotationView: View {
    var body: some View {
        let userLabelText = Text("You")
            .font(.caption2.weight(.bold))
        let userLabelPadding = userLabelText
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        let userLabelBackground = userLabelPadding
            .background(Capsule().fill(Color(.systemBackground)))
        let userLabel = userLabelBackground
            .overlay(Capsule().stroke(.blue.opacity(0.4), lineWidth: 1))

        VStack(spacing: 4) {
            userLabel
            Image(systemName: "location.circle.fill")
                .font(.title3)
                .foregroundStyle(.blue)
        }
    }
}

struct SiteAnnotationView: View {
    let siteNumber: String

    var body: some View {
        let siteLabelText = Text(siteNumber)
            .font(.caption2.weight(.bold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        let siteLabelPadding = siteLabelText
            .padding(6)
        let siteLabelBackground = siteLabelPadding
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(.systemBackground)))
        let siteLabel = siteLabelBackground
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.tint.opacity(0.4), lineWidth: 1))

        VStack(spacing: 4) {
            siteLabel
            Image(systemName: "mappin.circle.fill")
                .foregroundStyle(.tint)
        }
    }
}

struct PublicLocationAnnotationView: View {
    let locationName: String
    let icon: PublicLocationIcon

    var body: some View {
        let locationLabelText = Text(verbatim: locationName)
            .font(.caption2.weight(.semibold))
        let locationLabelPadding = locationLabelText
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        let locationLabelBackground = locationLabelPadding
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(.systemBackground)))
        let locationLabel = locationLabelBackground
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(icon.color.opacity(0.4), lineWidth: 1))

        VStack(spacing: 4) {
            Image(systemName: icon.resolvedSystemImage)
                .font(.title3)
                .foregroundStyle(icon.color)
            locationLabel
        }
    }
}

struct SharedLiveLocationAnnotationView: View {
    let label: String

    var body: some View {
        let sharedLabel = Text(label)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color(.systemBackground)))
            .overlay(Capsule().stroke(.green.opacity(0.45), lineWidth: 1))

        VStack(spacing: 4) {
            sharedLabel
            Image(systemName: "location.viewfinder")
                .font(.title3)
                .foregroundStyle(.green)
        }
    }
}

struct FamilyLocationAnnotationView: View {
    let label: String

    var body: some View {
        let familyLabel = Text(label)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color(.systemBackground)))
            .overlay(Capsule().stroke(.orange.opacity(0.45), lineWidth: 1))

        VStack(spacing: 4) {
            familyLabel
            Image(systemName: "person.2.circle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
        }
    }
}

struct SiteGridTileView: View {
    let site: Site

    var body: some View {
        VStack(spacing: 8) {
            Text(site.number)
                .font(.title3.weight(.bold))
            Text(site.occupancy)
                .font(.caption)
                .foregroundStyle(site.pendingApproval ? Color.orange : Color.secondary)
            if site.pendingApproval {
                Label("Pending", systemImage: "clock.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(site.pendingApproval ? Color.orange.opacity(0.12) : Color.green.opacity(0.12))
        )
    }
}

// MARK: - Map
struct MapView: View {
    @EnvironmentObject var store: AppStore
    
    @StateObject private var locationCoordinator = CurrentLocationCoordinator()
    @State private var region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090), span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02))
    @State private var mapPosition: MapCameraPosition = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090), span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
    @State private var selectedSite: Site?
    @State private var selectedLocation: CampLocation?
    @State private var showAddMapItem = false
    @State private var hasAppliedInitialLiveLocation = false

    private var computedRegion: MKCoordinateRegion {
        let boundaryLatitudes = store.currentCampground.boundaryPoints.map(\.latitude)
        let boundaryLongitudes = store.currentCampground.boundaryPoints.map(\.longitude)
        let allLatitudes = store.sites.map(\.latitude) + store.currentCampground.locations.map(\.latitude) + boundaryLatitudes
        let allLongitudes = store.sites.map(\.longitude) + store.currentCampground.locations.map(\.longitude) + boundaryLongitudes
        guard !allLatitudes.isEmpty, !allLongitudes.isEmpty else { return region }
        let avgLat = allLatitudes.reduce(0, +) / Double(allLatitudes.count)
        let avgLon = allLongitudes.reduce(0, +) / Double(allLongitudes.count)
        let span = MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: avgLat, longitude: avgLon), span: span)
    }

    private var campgroundCenterCoordinate: CLLocationCoordinate2D? {
        guard let latitude = store.currentCampground.latitude,
              let longitude = store.currentCampground.longitude else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private var seededCurrentUserCoordinate: CLLocationCoordinate2D? {
        guard store.currentUser.name == "Josh Admin",
              let siteNumber = store.currentUser.siteNumber,
              let site = store.sites.first(where: { $0.number == siteNumber }) else {
            return nil
        }

        // Small offset so the mock live location is near Josh's site without sitting exactly on the site pin.
        return CLLocationCoordinate2D(latitude: site.latitude + 0.00018, longitude: site.longitude - 0.00012)
    }

    private var effectiveUserCoordinate: CLLocationCoordinate2D? {
        locationCoordinator.latestCoordinate ?? seededCurrentUserCoordinate
    }

    private var shouldShowUserLocation: Bool {
        guard let userCoordinate = effectiveUserCoordinate else { return false }
        return store.isWithinCampgroundBoundary(userCoordinate)
    }

    private var currentUserRegion: MKCoordinateRegion? {
        guard let currentUserSiteNumber = store.currentUser.siteNumber,
              let site = store.sites.first(where: { $0.number == currentUserSiteNumber }) else {
            return nil
        }

        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: site.latitude, longitude: site.longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)
        )
    }

    private let columns = [
        GridItem(.flexible()),
        GridItem(.flexible()),
        GridItem(.flexible())
    ]

    private func focusOnUserLocationIfNeeded() {
        guard hasAppliedInitialLiveLocation == false,
              store.mapFocusedSiteNumber == nil,
              selectedSite == nil,
              shouldShowUserLocation,
              let coordinate = effectiveUserCoordinate else { return }

        region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)
        )
        mapPosition = .region(region)
        hasAppliedInitialLiveLocation = true
    }

    private func focus(on site: Site, zoomSpan: Double = 0.0008) {
        region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: site.latitude, longitude: site.longitude),
            span: MKCoordinateSpan(latitudeDelta: zoomSpan, longitudeDelta: zoomSpan)
        )
        mapPosition = .region(region)
        selectedSite = site
    }

    private func focusOnSiteIfNeeded() {
        guard let targetSiteNumber = store.mapFocusedSiteNumber,
              let site = store.sites.first(where: { $0.number == targetSiteNumber }) else { return }

        focus(on: site)
        store.mapFocusedSiteNumber = nil
    }

    var body: some View {
        if store.isFeatureEnabled(.map) == false {
            EmptyView()
        } else {
        ScrollView {
            VStack(spacing: 16) {
                CardContainer(title: "Camp Map") {
                    Map(position: $mapPosition) {
                        if store.currentCampgroundBoundaryLineCoordinates.count >= 4 {
                            MapPolyline(coordinates: store.currentCampgroundBoundaryLineCoordinates)
                                .stroke(.blue.opacity(0.95), lineWidth: 3)
                        }
                        if shouldShowUserLocation, let coordinate = effectiveUserCoordinate {
                            Annotation("", coordinate: coordinate) {
                                UserLocationAnnotationView()
                            }
                        }
                        ForEach(store.sites) { site in
                            Annotation("", coordinate: CLLocationCoordinate2D(latitude: site.latitude, longitude: site.longitude)) {
                                Button {
                                    focus(on: site)
                                } label: {
                                    SiteAnnotationView(siteNumber: site.number)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        ForEach(store.currentCampground.locations) { location in
                            let coordinate = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
                            Annotation("", coordinate: coordinate) {
                                Button {
                                    selectedLocation = location
                                } label: {
                                    PublicLocationAnnotationView(locationName: location.name, icon: location.icon)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        ForEach(store.liveLocationMarkersVisibleToCurrentUser) { share in
                            Annotation("", coordinate: CLLocationCoordinate2D(latitude: share.latitude, longitude: share.longitude)) {
                                SharedLiveLocationAnnotationView(label: store.liveLocationMapLabel(for: share))
                            }
                        }
                        ForEach(store.familyLocationVisibleCampersToCurrentUser) { camper in
                            if let coordinate = store.coordinateForFamilyMapCamper(camper) {
                                Annotation("", coordinate: coordinate) {
                                    FamilyLocationAnnotationView(label: camper.name)
                                }
                            }
                        }
                    }
                    .frame(height: 495)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 8)
                }

                CardContainer(title: "Sites") {
                    Text("Site locations are shown by site number. Campers can claim a site, and Staff/Admin approve claims.")
                        .foregroundStyle(.secondary)
                    if store.liveLocationSharesVisibleToCurrentUser.isEmpty == false {
                        Text("Shared live locations can stay active anywhere, and appear as green markers when the shared camper is inside the campground boundary.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if store.familyLocationVisibleCampersToCurrentUser.isEmpty == false {
                        Text("Linked parents and under 18 campers automatically see each other on the map while inside the campground.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(store.sites) { site in
                            NavigationLink(destination: SiteDetailView(site: site).environmentObject(store)) {
                                SiteGridTileView(site: site)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                CardContainer(title: "Site Actions") {
                    Label("Claim site by site number", systemImage: "mappin.and.ellipse")
                    Label("Seasonal campers can link nightly guests by email and date range", systemImage: "person.badge.plus")
                    Label("Staff/Admin can remove or reassign campers", systemImage: "arrow.triangle.swap")
                    Label("Staff/Admin can add sites or public map locations", systemImage: "plus.circle.fill")
                }
            }
            .padding()
        }
        .refreshable {
            await store.refreshMapScreen()
            region = currentUserRegion ?? computedRegion
            mapPosition = .region(region)
            locationCoordinator.requestCurrentLocation()
        }
        .navigationTitle("Map")
        .onAppear {
            region = currentUserRegion ?? computedRegion
            mapPosition = .region(region)
            hasAppliedInitialLiveLocation = false
            locationCoordinator.requestCurrentLocation()
            focusOnSiteIfNeeded()
            focusOnUserLocationIfNeeded()
        }
        .onChange(of: store.mapFocusedSiteNumber) { _, _ in
            focusOnSiteIfNeeded()
        }
        .onReceive(locationCoordinator.$latestCoordinate) { _ in
            if let coordinate = locationCoordinator.latestCoordinate {
                store.updateCurrentUserLiveLocation(coordinate)
            }
            focusOnUserLocationIfNeeded()
        }
        .toolbar {
            if store.hasCampgroundManagementAccess {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddMapItem = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(item: $selectedSite) { site in
            SiteQuickLookView(site: site)
                .environmentObject(store)
                .presentationDetents([.medium])
        }
        .sheet(item: $selectedLocation) { location in
            PublicLocationQuickLookView(location: location)
                .environmentObject(store)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAddMapItem) {
            AddMapItemView(defaultRegion: computedRegion)
                .environmentObject(store)
        }
        .task(id: store.currentCampground.id) {
            await store.refreshMapScreen()
        }
        }
    }
}

struct SiteDetailView: View {
    @EnvironmentObject var store: AppStore
    let site: Site
    @State private var showClaimSheet = false
    @State private var showGuestSheet = false
    @State private var showAssignSheet = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                CardContainer(title: "Site \(site.number)") {
                    Text("Status: \(site.occupancy)")
                    if let visibleCamper = store.camper(named: site.camperName), visibleCamper.directoryVisible {
                        let camperName = visibleCamper.name
                        Text("Current Camper: \(camperName)")
                    }
                    let visibleCampers = store.campers(for: site).filter(\.directoryVisible)
                    if !visibleCampers.isEmpty {
                        Divider()
                        ForEach(visibleCampers) { camper in
                            SiteCamperSummary(camper: camper)
                        }
                    }
                    if site.pendingApproval {
                        Text("This site has a pending claim awaiting Staff Approval.")
                            .foregroundStyle(.orange)
                    }
                }

                CardContainer(title: "Actions") {
                    Button("Claim This Site") { showClaimSheet = true }
                        .buttonStyle(.borderedProminent)

                    Button("Link Nightly Guest") { showGuestSheet = true }
                        .buttonStyle(.bordered)

                    if store.hasCampgroundManagementAccess {
                        Button(site.camperName == nil ? "Assign Site" : "Reassign Site") {
                            showAssignSheet = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Site Details")
        .sheet(isPresented: $showClaimSheet) {
            ClaimSiteView(site: site)
        }
        .sheet(isPresented: $showGuestSheet) {
            SeasonalGuestLinkView(site: site)
        }
        .sheet(isPresented: $showAssignSheet) {
            AssignSiteView(site: site)
                .environmentObject(store)
        }
    }
}

struct SiteQuickLookView: View {
    @EnvironmentObject var store: AppStore
    let site: Site

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    CardContainer(title: "Site \(site.number)") {
                        Text("Status: \(site.occupancy)")
                        let campers = store.campers(for: site).filter(\.directoryVisible)
                        if campers.isEmpty {
                            Text("No public camper details are being shared for this site right now.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(campers) { camper in
                                SiteCamperSummary(camper: camper)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Site Info")
        }
    }
}

struct PublicLocationQuickLookView: View {
    @EnvironmentObject var store: AppStore
    let location: CampLocation
    @State private var showEditLocation = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    CardContainer(title: location.name) {
                        Label(location.icon.rawValue, systemImage: location.icon.resolvedSystemImage)
                            .foregroundStyle(location.icon.color)
                        Text(location.subtitle)
                        Text("Latitude: \(String(format: "%.5f", location.latitude))")
                            .foregroundStyle(.secondary)
                        Text("Longitude: \(String(format: "%.5f", location.longitude))")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("Public Location")
            .toolbar {
                if store.hasCampgroundManagementAccess {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Edit") {
                            showEditLocation = true
                        }
                    }
                }
            }
            .sheet(isPresented: $showEditLocation) {
                EditPublicLocationView(location: location)
                    .environmentObject(store)
            }
        }
    }
}

struct EditPublicLocationView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let location: CampLocation

    @State private var name: String
    @State private var subtitle: String
    @State private var icon: PublicLocationIcon
    @State private var latitudeText: String
    @State private var longitudeText: String

    init(location: CampLocation) {
        self.location = location
        _name = State(initialValue: location.name)
        _subtitle = State(initialValue: location.subtitle)
        _icon = State(initialValue: location.icon)
        _latitudeText = State(initialValue: String(format: "%.5f", location.latitude))
        _longitudeText = State(initialValue: String(format: "%.5f", location.longitude))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Public Location") {
                    TextField("Location name", text: $name)
                    TextField("Subtitle / description", text: $subtitle)
                    Picker("Map Icon", selection: $icon) {
                        ForEach(PublicLocationIcon.allCases) { mapIcon in
                            HStack {
                                Image(systemName: mapIcon.resolvedSystemImage)
                                Text(mapIcon.rawValue)
                            }
                            .tag(mapIcon)
                        }
                    }
                }

                Section("Coordinates") {
                    TextField("Latitude", text: $latitudeText)
                        .keyboardType(.decimalPad)
                    TextField("Longitude", text: $longitudeText)
                        .keyboardType(.decimalPad)
                }
            }
            .navigationTitle("Edit Location")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        guard let latitude = Double(latitudeText),
                              let longitude = Double(longitudeText) else { return }
                        store.updatePublicLocation(
                            locationID: location.id,
                            name: name,
                            subtitle: subtitle,
                            icon: icon,
                            latitude: latitude,
                            longitude: longitude
                        )
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || Double(latitudeText) == nil || Double(longitudeText) == nil)
                }
            }
        }
    }
}

struct SiteCamperSummary: View {
    @EnvironmentObject var store: AppStore
    let camper: Camper

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                CamperAvatarView(camper: camper, isVisibleToDirectory: camper.profilePhotoVisibleInDirectory)
                VStack(alignment: .leading, spacing: 4) {
                    Text(camper.name)
                        .font(.headline)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(camper.roles, id: \.self) { role in
                                RoleBadge(role: role)
                            }
                        }
                    }
                }
            }
            let fields = store.visibleDirectoryFields(for: camper)
            if fields.isEmpty {
                Text("This camper is not sharing directory details publicly.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                    DirectoryFieldRow(field: field)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct ClaimSiteView: View {
    let site: Site
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Claim Site") {
                    Text("Site \(site.number)")
                    TextField("Optional note", text: $note, axis: .vertical)
                    Text("Claims requires Staff or Admin approval.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Claim Site")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Submit") { dismiss() }
                }
            }
        }
    }
}

enum AddMapItemKind: String, CaseIterable, Identifiable {
    case site = "Site"
    case publicLocation = "Public Location"

    var id: String { rawValue }
}

final class CurrentLocationCoordinator: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var latestCoordinate: CLLocationCoordinate2D?
    @Published var lastError: String?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func requestCurrentLocation() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            lastError = "Location access is disabled. Enable it in Settings to use your current GPS coordinates."
        @unknown default:
            lastError = "CampVibe could not determine location permission state."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse {
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        latestCoordinate = locations.last?.coordinate
        lastError = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        lastError = error.localizedDescription
    }
}

struct AddMapItemView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var locationCoordinator = CurrentLocationCoordinator()

    let defaultRegion: MKCoordinateRegion

    @State private var kind: AddMapItemKind = .site
    @State private var siteNumber = ""
    @State private var locationName = ""
    @State private var subtitle = ""
    @State private var selectedPublicLocationIcon: PublicLocationIcon = .landmark
    @State private var camperQuery = ""
    @State private var selectedCamperID: UUID?
    @State private var latitudeText = ""
    @State private var longitudeText = ""

    private var matchingCampers: [Camper] {
        let query = camperQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return store.campers
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name < $1.name }
    }

    private var selectedCamper: Camper? {
        store.campers.first(where: { $0.id == selectedCamperID })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Type") {
                    Picker("Map Item", selection: $kind) {
                        ForEach(AddMapItemKind.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if kind == .site {
                    Section("Site Details") {
                        TextField("Site number", text: $siteNumber)
                        TextField("Assign camper (optional)", text: $camperQuery)
                            .textInputAutocapitalization(.words)

                        if let selectedCamper {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(selectedCamper.name)
                                    Text(selectedCamper.emailAddress.isEmpty ? "No email on file" : selectedCamper.emailAddress)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Clear") {
                                    selectedCamperID = nil
                                    camperQuery = ""
                                }
                                .buttonStyle(.bordered)
                            }
                        } else if !matchingCampers.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(matchingCampers.prefix(5)) { camper in
                                    Button {
                                        selectedCamperID = camper.id
                                        camperQuery = camper.name
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(camper.name)
                                                .foregroundStyle(.primary)
                                            Text(camper.emailAddress.isEmpty ? "No email on file" : camper.emailAddress)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Text("Assigning a camper here links the site directly to that camper profile and does not require approval.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text(store.currentCampgroundSiteLimitSubtitle())
                            .font(.caption)
                            .foregroundStyle(store.currentCampgroundCanAddSites ? Color.secondary : Color.orange)
                    }
                } else {
                    Section("Public Location") {
                        TextField("Location name", text: $locationName)
                        TextField("Subtitle / description", text: $subtitle)
                        Picker("Map Icon", selection: $selectedPublicLocationIcon) {
                            ForEach(PublicLocationIcon.allCases) { icon in
                                HStack {
                                    Image(systemName: icon.resolvedSystemImage)
                                    Text(icon.rawValue)
                                }
                                .tag(icon)
                            }
                        }
                    }
                }

                Section("Coordinates") {
                    TextField("Latitude", text: $latitudeText)
                        .keyboardType(.decimalPad)
                    TextField("Longitude", text: $longitudeText)
                        .keyboardType(.decimalPad)
                    Button("Use Current Location") {
                        locationCoordinator.requestCurrentLocation()
                    }
                    .buttonStyle(.bordered)
                    Text("Staff/Admin can type coordinates manually or use the device GPS.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let error = locationCoordinator.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Add Map Item")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        guard let latitude = Double(latitudeText),
                              let longitude = Double(longitudeText) else { return }

                        if kind == .site {
                            store.addSite(
                                number: siteNumber,
                                camper: selectedCamper,
                                latitude: latitude,
                                longitude: longitude
                            )
                        } else {
                            store.addPublicLocation(
                                name: locationName,
                                subtitle: subtitle,
                                icon: selectedPublicLocationIcon,
                                latitude: latitude,
                                longitude: longitude
                            )
                        }
                        dismiss()
                    }
                    .disabled(isSaveDisabled)
                }
            }
            .onAppear {
                latitudeText = String(format: "%.5f", defaultRegion.center.latitude)
                longitudeText = String(format: "%.5f", defaultRegion.center.longitude)
            }
            .onReceive(locationCoordinator.$latestCoordinate.compactMap { $0 }) { coordinate in
                latitudeText = String(format: "%.5f", coordinate.latitude)
                longitudeText = String(format: "%.5f", coordinate.longitude)
            }
        }
    }

    private var isSaveDisabled: Bool {
        if Double(latitudeText) == nil || Double(longitudeText) == nil {
            return true
        }
        switch kind {
        case .site:
            return siteNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.currentCampgroundCanAddSites == false
        case .publicLocation:
            return locationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

struct AssignSiteView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let site: Site
    @State private var camperQuery = ""
    @State private var selectedCamperID: UUID?

    private var matchingCampers: [Camper] {
        let query = camperQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = store.campers.sorted { $0.name < $1.name }
        guard !query.isEmpty else { return base }
        return base.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var selectedCamper: Camper? {
        store.campers.first(where: { $0.id == selectedCamperID })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Site") {
                    Text("Site \(site.number)")
                    if let camperName = site.camperName {
                        Text("Currently assigned to \(camperName)")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Currently unassigned")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Assign Camper") {
                    TextField("Type camper name", text: $camperQuery)
                        .textInputAutocapitalization(.words)

                    if let selectedCamper {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(selectedCamper.name)
                                Text(selectedCamper.emailAddress.isEmpty ? "No email on file" : selectedCamper.emailAddress)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Clear") {
                                selectedCamperID = nil
                                camperQuery = ""
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        ForEach(matchingCampers.prefix(6)) { camper in
                            Button {
                                selectedCamperID = camper.id
                                camperQuery = camper.name
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(camper.name)
                                        .foregroundStyle(.primary)
                                    Text(camper.emailAddress.isEmpty ? "No email on file" : camper.emailAddress)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Staff and Admin assignments take effect immediately and do not go through approval.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Assign Site")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        store.assignSite(site.id, to: selectedCamperID)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if site.camperName != nil {
                        Button("Unassign") {
                            store.assignSite(site.id, to: nil)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}

struct SeasonalGuestLinkView: View {
    let site: Site
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var startDate = Date()
    @State private var endDate = Date().addingTimeInterval(86400 * 3)

    var body: some View {
        NavigationStack {
            Form {
                Section("Nightly Guest Link") {
                    Text("Host Site: \(site.number)")
                    TextField("Nightly camper email", text: $email)
                        .textInputAutocapitalization(.never)
                    DatePicker("Start", selection: $startDate, displayedComponents: .date)
                    DatePicker("End", selection: $endDate, displayedComponents: .date)
                }
            }
            .navigationTitle("Link Guest")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Events
struct EventsView: View {
    @EnvironmentObject var store: AppStore
    @State private var showCreateSiteEvent = false
    @State private var showCreatePublicEvent = false
    @State private var searchText = ""
    @State private var selectedCategory: EventCategory?
    @State private var showUpcomingOnly = true

    private var filteredEvents: [CampEvent] {
        store.filteredEvents(searchText: searchText, category: selectedCategory, upcomingOnly: showUpcomingOnly)
    }

    var body: some View {
        if store.isFeatureEnabled(.events) == false {
            EmptyView()
        } else {
        List {
            Section {
                TextField("Search events, hosts, or locations", text: $searchText)
                Toggle("Upcoming only", isOn: $showUpcomingOnly)
                Picker("Event Category", selection: Binding(
                    get: { selectedCategory },
                    set: { selectedCategory = $0 }
                )) {
                    Text("All").tag(EventCategory?.none)
                    ForEach(EventCategory.allCases) { category in
                        Text(category.rawValue).tag(Optional(category))
                    }
                }
                .pickerStyle(.menu)
            }

            Section("My Events") {
                let mine = filteredEvents.filter { $0.creatorName == store.currentUser.name || store.myRSVP(for: $0) != nil }
                if mine.isEmpty {
                    Text("No events found for your current filters.")
                        .foregroundStyle(.secondary)
                }
                ForEach(mine) { event in
                    NavigationLink(destination: EventDetailView(event: event).environmentObject(store)) {
                        EventRow(event: event)
                    }
                }
            }

            Section("Campground Events") {
                let campgroundEvents = filteredEvents.filter { $0.creatorName != store.currentUser.name }
                if campgroundEvents.isEmpty {
                    Text("No campground events match the current filters.")
                        .foregroundStyle(.secondary)
                }
                ForEach(campgroundEvents) { event in
                    NavigationLink(destination: EventDetailView(event: event).environmentObject(store)) {
                        EventRow(event: event)
                    }
                }
            }

            Section("Actions") {
                NavigationLink("Pending Event Approval Queue") {
                    PendingApprovalView()
                        .environmentObject(store)
                }
                if store.canCurrentUserCreateEvent() == false {
                    Text("You are currently suspended from creating new events.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("Events")
        .refreshable {
            await store.refreshEventsScreen()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Create Site Event", systemImage: "mappin.and.ellipse") {
                        showCreateSiteEvent = true
                    }
                    .disabled(store.canCurrentUserCreateEvent() == false)

                    Button("Create Public Event", systemImage: "calendar.badge.plus") {
                        showCreatePublicEvent = true
                    }
                    .disabled(store.canCurrentUserCreateEvent() == false)
                } label: {
                    Image(systemName: "plus.circle")
                }
            }
        }
        .sheet(isPresented: $showCreateSiteEvent) {
            CreateEventView(eventType: .site)
                .environmentObject(store)
        }
        .sheet(isPresented: $showCreatePublicEvent) {
            CreateEventView(eventType: .publicEvent)
                .environmentObject(store)
        }
        .onChange(of: store.selectedEvent) { _, newValue in
            // Hooks notification deep linking into event view.
        }
        .task(id: store.currentCampground.id) {
            await store.refreshEventsScreen()
        }
        }
    }
}

struct EventRow: View {
    let event: CampEvent

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let data = event.coverPhotoData {
                    SaveableImageDataPreview(data: data, width: 72, height: 72)
                } else {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(.tint.opacity(0.14))
                        .overlay(
                            Image(systemName: event.coverPhotoName)
                                .font(.title2)
                                .foregroundStyle(.tint)
                        )
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(event.title)
                    .font(.headline)
                Text(event.locationLabel)
                    .font(.subheadline)
                Text(event.dateLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(event.status.rawValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor)
            }
        }
        .padding(.vertical, 4)
    }

    private var statusColor: Color {
        switch event.status {
        case .pendingApproval:
            return .orange
        case .cancelled, .rejected:
            return .red
        case .approved:
            return .green
        }
    }
}

struct EventDetailView: View {
    @EnvironmentObject var store: AppStore
    let event: CampEvent
    @State private var showEditEvent = false
    @State private var showManualCalendarPrompt = false
    @State private var pendingCalendarPromptEvent: CampEvent?

    private var currentEvent: CampEvent {
        store.event(withID: event.id) ?? event
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                EventCoverPhotoView(event: currentEvent)
                    .padding(.horizontal)

                VStack(spacing: 16) {
                    CardContainer(title: currentEvent.title) {
                        Text(currentEvent.hostLabel)
                        Text(currentEvent.locationLabel)
                        Text(store.eventScheduleLabel(for: currentEvent))
                        if currentEvent.descriptionText.isEmpty == false {
                            Text(currentEvent.descriptionText)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Label(currentEvent.category.rawValue, systemImage: "calendar")
                            Spacer()
                            Text("\(store.attendeeCount(for: currentEvent)) attending")
                                .foregroundStyle(.secondary)
                        }
                        if let maxGuests = currentEvent.maxGuests {
                            Text("Capacity: \(store.attendeeCount(for: currentEvent)) / \(maxGuests)")
                                .foregroundStyle(.secondary)
                        }
                        Text("Status: \(currentEvent.status.rawValue)")
                            .foregroundStyle(statusColor)
                    }

                    if store.canCurrentUserManage(event: currentEvent) {
                        CardContainer(title: "Manage Event") {
                            HStack {
                                Button("Edit Event") {
                                    showEditEvent = true
                                }
                                .buttonStyle(.borderedProminent)

                                Button("Cancel Event", role: .destructive) {
                                    store.cancelEvent(currentEvent.id)
                                }
                                .buttonStyle(.bordered)
                            }
                            if currentEvent.status == .cancelled {
                                Text("This event has been cancelled.")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                    }

                    CardContainer(title: "RSVP") {
                        let myRSVP = store.myRSVP(for: currentEvent)
                        HStack {
                            Button("Going") {
                                handleRSVPSelection(.going)
                            }
                            .selectableButtonStyle(isSelected: myRSVP?.status == .going)

                            Button("Maybe") {
                                handleRSVPSelection(.maybe)
                            }
                            .selectableButtonStyle(isSelected: myRSVP?.status == .maybe)

                            Button("Not Going") {
                                handleRSVPSelection(.notGoing)
                            }
                            .selectableButtonStyle(isSelected: myRSVP?.status == .notGoing)
                        }

                        if let myRSVP, myRSVP.status != .notGoing {
                            Stepper("Guests: \(myRSVP.guestCount)", value: Binding(
                                get: { myRSVP.guestCount },
                                set: { newValue in
                                    store.updateRSVPGuestCount(for: currentEvent.id, guestCount: newValue)
                                }
                            ), in: 1...6)
                        }
                    }

                    CardContainer(title: "Event Page Media Rules") {
                        Text("Each event can have a single event cover photo on the event page.")
                        Text("Event posts or updates can include up to 5 additional photos.")
                            .foregroundStyle(.secondary)
                        EventPostPhotoStrip(event: currentEvent)
                    }
                }
                .padding(.horizontal)
            }
            .padding(.bottom)
        }
        .navigationTitle("Event Detail")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showEditEvent) {
            CreateEventView(eventType: currentEvent.type, editingEvent: currentEvent)
                .environmentObject(store)
        }
        .alert("Add this event to your calendar?", isPresented: $showManualCalendarPrompt) {
            Button("Yes") {
                guard let pendingCalendarPromptEvent else { return }
                Task {
                    _ = await store.addEventToCalendarManually(pendingCalendarPromptEvent)
                }
                self.pendingCalendarPromptEvent = nil
            }
            Button("No", role: .cancel) {
                pendingCalendarPromptEvent = nil
            }
        } message: {
            Text("CampVibe can add this event to your default calendar app.")
        }
    }

    private var statusColor: Color {
        switch currentEvent.status {
        case .pendingApproval:
            return .orange
        case .cancelled, .rejected:
            return .red
        case .approved:
            return .primary
        }
    }

    private func handleRSVPSelection(_ status: RSVPStatus) {
        store.updateRSVP(for: currentEvent.id, status: status)
        guard store.calendarSyncMode == .manual else { return }
        guard currentEvent.status == .approved else { return }
        guard status != .notGoing else { return }
        guard store.hasLinkedCalendarEvent(for: currentEvent) == false else { return }
        pendingCalendarPromptEvent = currentEvent
        showManualCalendarPrompt = true
    }
}

struct EventCoverPhotoView: View {
    let event: CampEvent

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let data = event.coverPhotoData {
                    SaveableImageDataPreview(data: data, width: geometry.size.width, height: 220, contentMode: .fill)
                } else {
                    RoundedRectangle(cornerRadius: 24)
                        .fill(.tint.opacity(0.16))
                        .overlay(
                            VStack(spacing: 10) {
                                Image(systemName: event.coverPhotoName)
                                    .font(.system(size: 46))
                                    .foregroundStyle(.tint)
                                Text("Event Cover Photo")
                                    .font(.headline)
                            }
                        )
                }
            }
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct EventCoverPhotoPreview: View {
    let coverPhotoData: Data?
    let fallbackSymbolName: String

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let coverPhotoData {
                    SaveableImageDataPreview(data: coverPhotoData, width: geometry.size.width, height: 160, contentMode: .fill)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.green.opacity(0.12))
                        .overlay(
                            Image(systemName: fallbackSymbolName)
                                .font(.system(size: 32))
                                .foregroundStyle(.tint)
                        )
                }
            }
        }
        .frame(height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct EventPostPhotoStrip: View {
    let event: CampEvent

    var body: some View {
        if event.postPhotoData.isEmpty == false {
            if event.postPhotoData.count == 1, let data = event.postPhotoData.first {
                SaveableImageDataPreview(data: data, width: 116, height: 84)
            } else {
                PhotoGalleryStrip(photos: event.postPhotoData, width: 116, height: 84)
            }
        } else {
            MockPhotoStrip(count: min(event.photoCountForPosts, 5))
        }
    }
}

struct EventPostPhotoPreview: View {
    let photoData: [Data]

    var body: some View {
        if photoData.isEmpty == false {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(photoData.enumerated()), id: \.offset) { _, data in
                        SaveableImageDataPreview(data: data, width: 100, height: 76)
                    }
                }
            }
        } else {
            MockPhotoStrip(count: 5)
        }
    }
}

struct CreateEventView: View {
    @EnvironmentObject var store: AppStore
    let eventType: EventType
    var editingEvent: CampEvent? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var description = ""
    @State private var locationLabel = ""
    @State private var selectedPublicLocationName = ""
    @State private var maxGuests = ""
    @State private var selectedCategory: EventCategory = .social
    @State private var startsAt = Date()
    @State private var endsAt = Date().addingTimeInterval(7200)
    @State private var selectedCoverPhotoData: Data?
    @State private var selectedPostPhotoData: [Data] = []
    @State private var useApprovalBanner = true
    @State private var showCoverPhotoSourceOptions = false
    @State private var showPostPhotoSourceOptions = false
    @State private var activeCoverPhotoSource: UploadSourceChoice?
    @State private var activePostPhotoSource: UploadSourceChoice?

    private var publicLocationNames: [String] {
        store.currentCampground.locations.map(\.name)
    }

    private var resolvedLocationLabel: String {
        eventType == .publicEvent ? selectedPublicLocationName : locationLabel
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Event Info") {
                    TextField("Title", text: $title)
                    TextField("Description", text: $description, axis: .vertical)
                    if eventType == .publicEvent {
                        if publicLocationNames.isEmpty {
                            Text("No public campground locations have been added yet. Staff or Admin need to add a public location on the map first.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            Picker("Public Location", selection: $selectedPublicLocationName) {
                                ForEach(publicLocationNames, id: \.self) { locationName in
                                    Text(locationName).tag(locationName)
                                }
                            }
                        }
                    } else {
                        TextField("Location", text: $locationLabel)
                    }
                    Picker("Category", selection: $selectedCategory) {
                        ForEach(EventCategory.allCases) { category in
                            Text(category.rawValue).tag(category)
                        }
                    }
                    DatePicker("Starts", selection: $startsAt)
                    DatePicker("Ends", selection: $endsAt, in: startsAt...)
                    TextField("Max guests (optional)", text: $maxGuests)
                }

                if eventType == .publicEvent && useApprovalBanner {
                    Section {
                        Text("Seasonal campers can submit public events, but they must be approved by Park Ranger, Staff, or Admin before becoming visible.")
                            .foregroundStyle(.orange)
                    }
                }

                Section("Event Photo") {
                    Button {
                        showCoverPhotoSourceOptions = true
                    } label: {
                        Label("Choose Cover Photo", systemImage: "photo")
                    }
                    .buttonStyle(.bordered)

                    EventCoverPhotoPreview(
                        coverPhotoData: selectedCoverPhotoData,
                        fallbackSymbolName: editingEvent?.coverPhotoName ?? defaultCoverSymbolName
                    )
                }

                Section("Post Photos") {
                    Text("Anywhere posting is allowed, users can attach up to 5 photos.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        showPostPhotoSourceOptions = true
                    } label: {
                        Label("Choose Event Photos", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)

                    EventPostPhotoPreview(photoData: selectedPostPhotoData)
                }
            }
            .navigationTitle(eventType == .site ? "Create Site Event" : "Create Public Event")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editingEvent == nil ? "Save" : "Update") {
                        if let editingEvent {
                            store.updateEvent(
                                eventID: editingEvent.id,
                                title: title,
                                description: description,
                                locationLabel: resolvedLocationLabel,
                                maxGuests: maxGuests,
                                category: selectedCategory,
                                startsAt: startsAt,
                                endsAt: endsAt,
                                coverPhotoData: selectedCoverPhotoData,
                                postPhotoData: selectedPostPhotoData
                            )
                        } else {
                            store.createEvent(
                                title: title,
                                description: description,
                                locationLabel: resolvedLocationLabel,
                                maxGuests: maxGuests,
                                eventType: eventType,
                                category: selectedCategory,
                                startsAt: startsAt,
                                endsAt: endsAt,
                                coverPhotoData: selectedCoverPhotoData,
                                postPhotoData: selectedPostPhotoData
                            )
                        }
                        dismiss()
                    }
                    .disabled((editingEvent == nil && store.canCurrentUserCreateEvent() == false) || (eventType == .publicEvent && publicLocationNames.isEmpty))
                }
            }
            .safeAreaInset(edge: .bottom) {
                if editingEvent == nil && store.canCurrentUserCreateEvent() == false {
                    Text("Event creation is currently suspended for your account.")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.orange.opacity(0.14))
                }
            }
            .onAppear {
                if let firstPublicLocation = publicLocationNames.first, selectedPublicLocationName.isEmpty {
                    selectedPublicLocationName = firstPublicLocation
                }
                guard let editingEvent else { return }
                title = editingEvent.title
                selectedCategory = editingEvent.category
                locationLabel = editingEvent.locationLabel
                if eventType == .publicEvent {
                    if publicLocationNames.contains(editingEvent.locationLabel) {
                        selectedPublicLocationName = editingEvent.locationLabel
                    } else if let firstPublicLocation = publicLocationNames.first {
                        selectedPublicLocationName = firstPublicLocation
                    }
                }
                startsAt = editingEvent.startsAt
                endsAt = editingEvent.endsAt ?? editingEvent.startsAt.addingTimeInterval(7200)
                selectedCoverPhotoData = editingEvent.coverPhotoData
                selectedPostPhotoData = editingEvent.postPhotoData
                description = editingEvent.descriptionText
                if let maxGuestsValue = editingEvent.maxGuests {
                    maxGuests = String(maxGuestsValue)
                }
            }
            .confirmationDialog("Add Cover Photo", isPresented: $showCoverPhotoSourceOptions, titleVisibility: .visible) {
                Button("Choose From Library") { activeCoverPhotoSource = .library }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo") { activeCoverPhotoSource = .cameraPhoto }
                }
            }
            .confirmationDialog("Add Event Photos", isPresented: $showPostPhotoSourceOptions, titleVisibility: .visible) {
                Button("Choose From Library") { activePostPhotoSource = .library }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo") { activePostPhotoSource = .cameraPhoto }
                }
            }
            .sheet(item: $activeCoverPhotoSource) { source in
                switch source {
                case .library:
                    LibraryMediaPicker(selectionLimit: 1, mode: .imagesOnly) { photos, _ in
                        selectedCoverPhotoData = photos.first
                        activeCoverPhotoSource = nil
                    }
                case .cameraPhoto:
                    CameraCapturePicker(mode: .photo) { data in
                        selectedCoverPhotoData = data
                        activeCoverPhotoSource = nil
                    } onVideo: { _ in }
                case .cameraVideo:
                    EmptyView()
                }
            }
            .sheet(item: $activePostPhotoSource) { source in
                switch source {
                case .library:
                    LibraryMediaPicker(selectionLimit: 5, mode: .imagesOnly) { photos, _ in
                        selectedPostPhotoData = Array(photos.prefix(5))
                        activePostPhotoSource = nil
                    }
                case .cameraPhoto:
                    CameraCapturePicker(mode: .photo) { data in
                        selectedPostPhotoData = Array((selectedPostPhotoData + [data]).prefix(5))
                        activePostPhotoSource = nil
                    } onVideo: { _ in }
                case .cameraVideo:
                    EmptyView()
                }
            }
        }
    }

    private var defaultCoverSymbolName: String {
        eventType == .site ? "tent.fill" : "calendar.badge.plus"
    }
}

struct PendingApprovalView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        List {
            ForEach(store.events.filter { $0.status == .pendingApproval }) { event in
                VStack(alignment: .leading, spacing: 8) {
                    Text(event.title)
                        .font(.headline)
                    Text(event.locationLabel)
                        .font(.subheadline)
                    Text("Submitted by Seasonal Camper • awaiting Staff approval")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack {
                        Button("Approve") {}
                            .buttonStyle(.borderedProminent)
                        Button("Reject") {}
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("Pending Events")
    }
}

// MARK: - Notifications
struct NotificationsView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var liveLocationCoordinator = CurrentLocationCoordinator()
    @State private var selectedEvent: CampEvent?
    @State private var selectedReportedPost: BoardPost?
    @State private var selectedThread: ChatThread?
    @State private var followUpSelections: [UUID: Bool] = [:]
    @State private var pendingLocationShareThread: ChatThread?
    @State private var showLocationSharePrompt = false
    @State private var showLocationShareDurationOptions = false
    @State private var showCustomLocationShareDatePicker = false
    @State private var pendingLocationShareDuration: LiveLocationShareDurationOption?
    @State private var customLocationShareDate = Date().addingTimeInterval(60 * 60)
    @State private var showEmergencyComposer = false

    var body: some View {
        List {
            if store.canCurrentUserSendEmergencyNotifications {
                Section("Emergency Alerts") {
                    Button {
                        showEmergencyComposer = true
                    } label: {
                        Label("Send Emergency Notification", systemImage: "exclamationmark.triangle.fill")
                    }
                    .buttonStyle(.plain)
                }
            }

            if store.pendingMinorChatPermissionRequestsForCurrentUser.isEmpty == false {
                Section("Guardian Review") {
                    ForEach(store.pendingMinorChatPermissionRequestsForCurrentUser) { request in
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(request.initiatingCamperName) wants to message \(request.minorName)")
                                .font(.headline)
                            Text(store.chatTranscriptPreviewForGuardianRequest(request.id))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Picker(
                                "Campground follow-up",
                                selection: Binding(
                                    get: { followUpSelections[request.id] ?? false },
                                    set: { followUpSelections[request.id] = $0 }
                                )
                            ) {
                                Text("No Follow-Up").tag(false)
                                Text("Yes, Follow Up").tag(true)
                            }
                            .pickerStyle(.menu)

                            HStack {
                                Button("Approve") {
                                    store.approveMinorChatPermissionRequest(request.id)
                                }
                                .buttonStyle(.borderedProminent)

                                Button("Deny") {
                                    store.denyMinorChatPermissionRequest(request.id)
                                }
                                .buttonStyle(.bordered)

                                Button("Deny and Report") {
                                    store.denyAndReportMinorChatPermissionRequest(
                                        request.id,
                                        followUpRequested: followUpSelections[request.id] ?? false
                                    )
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section {
                ForEach(store.visibleNotifications) { item in
                    Button {
                        store.markNotificationRead(item.id)
                        if item.requestsLocationShareResponse, let thread = store.chatThread(for: item) {
                            pendingLocationShareThread = thread
                            showLocationSharePrompt = true
                        } else if let reportedPost = store.boardPost(for: item) {
                            selectedReportedPost = reportedPost
                        } else if let event = store.event(for: item) {
                            selectedEvent = event
                        } else if let thread = store.chatThread(for: item) {
                            selectedThread = thread
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Circle()
                                .fill(item.unread ? Color.green : Color.gray.opacity(0.3))
                                .frame(width: 10, height: 10)
                                .padding(.top, 6)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title)
                                    .font(.headline)
                                    .multilineTextAlignment(.leading)
                                Text(item.body)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                                Text(item.timestamp)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Notifications")
        .refreshable {
            await store.refreshNotificationsScreen()
        }
        .navigationDestination(item: $selectedEvent) { event in
            EventDetailView(event: event)
                .environmentObject(store)
        }
        .navigationDestination(item: $selectedReportedPost) { post in
            ReportedBoardPostReviewView(postID: post.id)
                .environmentObject(store)
        }
        .navigationDestination(item: $selectedThread) { thread in
            ChatDetailView(thread: thread)
                .environmentObject(store)
        }
        .alert("Would you like to share your location?", isPresented: $showLocationSharePrompt) {
            Button("Yes") {
                showLocationShareDurationOptions = true
            }
            Button("Maybe Later", role: .cancel) {
                pendingLocationShareThread = nil
            }
        }
        .confirmationDialog("Share Location For", isPresented: $showLocationShareDurationOptions, titleVisibility: .visible) {
            Button("1 Hour") {
                pendingLocationShareDuration = .oneHour
                liveLocationCoordinator.requestCurrentLocation()
            }
            Button("Until End Of Day") {
                pendingLocationShareDuration = .endOfDay
                liveLocationCoordinator.requestCurrentLocation()
            }
            Button("Until Specific Date And Time") {
                pendingLocationShareDuration = .specificDateTime
                showCustomLocationShareDatePicker = true
            }
            Button("Indefinitely") {
                pendingLocationShareDuration = .indefinitely
                liveLocationCoordinator.requestCurrentLocation()
            }
        }
        .sheet(isPresented: $showCustomLocationShareDatePicker) {
            NavigationStack {
                Form {
                    DatePicker("Stop Sharing", selection: $customLocationShareDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                }
                .navigationTitle("Share Location Until")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") {
                            pendingLocationShareDuration = nil
                            pendingLocationShareThread = nil
                            showCustomLocationShareDatePicker = false
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Share") {
                            showCustomLocationShareDatePicker = false
                            liveLocationCoordinator.requestCurrentLocation()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showEmergencyComposer) {
            EmergencyNotificationComposerView()
                .environmentObject(store)
        }
        .onReceive(liveLocationCoordinator.$latestCoordinate) { coordinate in
            guard let coordinate,
                  let thread = pendingLocationShareThread,
                  let duration = pendingLocationShareDuration else { return }
            store.updateCurrentUserLiveLocation(coordinate)
            let customExpiration = duration == .specificDateTime ? customLocationShareDate : nil
            _ = store.startLiveLocationShare(
                in: thread.id,
                coordinate: coordinate,
                duration: duration,
                customExpiration: customExpiration
            )
            pendingLocationShareDuration = nil
            pendingLocationShareThread = nil
            selectedThread = thread
        }
        .task(id: store.currentCampground.id) {
            await store.refreshNotificationsScreen()
        }
    }
}

struct EmergencyNotificationComposerView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = "Emergency Alert"
    @State private var bodyText = ""
    @State private var audience: EmergencyNotificationAudience = .everyone

    var body: some View {
        NavigationStack {
            Form {
                Section("Alert") {
                    TextField("Title", text: $title)
                    TextField("Message", text: $bodyText, axis: .vertical)
                        .lineLimit(3...8)
                }

                Section("Send To") {
                    Picker("Audience", selection: $audience) {
                        ForEach(EmergencyNotificationAudience.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.menu)

                    Text("Emergency notifications can be sent to everyone or to specific role-based groups.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Emergency Notification")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Send") {
                        store.sendEmergencyNotification(title: title, body: bodyText, audience: audience)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Messages
enum ComposerActionMenuPage {
    case root
    case media
    case location
}

struct ComposerActionMenuView: View {
    private let rootMenuWidth: CGFloat = 280
    private let submenuWidth: CGFloat = 330
    let page: ComposerActionMenuPage
    let canShareLocation: Bool
    let hasOutgoingLiveLocationShare: Bool
    let onClose: () -> Void
    let onShowMediaMenu: () -> Void
    let onShowShareLocationMenu: () -> Void
    let onBack: () -> Void
    let onChooseLibrary: () -> Void
    let onTakePhoto: () -> Void
    let onRecordVideo: () -> Void
    let onStopSharingLocation: () -> Void
    let onChooseLocationDuration: (LiveLocationShareDurationOption) -> Void

    private var currentMenuWidth: CGFloat {
        switch page {
        case .root:
            return rootMenuWidth
        case .media, .location:
            return submenuWidth
        }
    }

    var body: some View {
        ZStack {
            menuCard {
                ZStack {
                    switch page {
                    case .root:
                        rootPanel
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                    case .media:
                        mediaPanel
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                    case .location:
                        locationPanel
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                    }
                }
                .frame(width: currentMenuWidth, alignment: .leading)
                .animation(.easeInOut(duration: 0.22), value: page)
            }
        }
    }

    private var rootPanel: some View {
        VStack(spacing: 0) {
            if canShareLocation {
                actionRow(
                    title: hasOutgoingLiveLocationShare ? "Stop Sharing Location" : "Share Location",
                    systemImage: hasOutgoingLiveLocationShare ? "location.slash" : "location",
                    trailingSystemImage: hasOutgoingLiveLocationShare ? nil : "chevron.right"
                ) {
                    if hasOutgoingLiveLocationShare {
                        onStopSharingLocation()
                    } else {
                        onShowShareLocationMenu()
                    }
                }
            }
            actionRow(title: "Media", systemImage: "photo.on.rectangle.angled", trailingSystemImage: "chevron.right") {
                onShowMediaMenu()
            }
        }
        .frame(width: rootMenuWidth)
    }

    private var mediaPanel: some View {
        VStack(spacing: 0) {
            submenuHeaderRow(title: "Media", systemImage: "photo.on.rectangle.angled") {
                onBack()
            }
            Divider().background(Color.white.opacity(0.1))
            actionRow(title: "Record Video", systemImage: "video") {
                onRecordVideo()
            }
            actionRow(title: "Take Photo", systemImage: "camera") {
                onTakePhoto()
            }
            actionRow(title: "Choose From Library", systemImage: "photo.on.rectangle.angled") {
                onChooseLibrary()
            }
        }
        .frame(width: submenuWidth)
    }

    private var locationPanel: some View {
        VStack(spacing: 0) {
            submenuHeaderRow(
                title: hasOutgoingLiveLocationShare ? "Stop Sharing Location" : "Share Location",
                systemImage: hasOutgoingLiveLocationShare ? "location.slash" : "location",
                showsBackChevron: true
            ) {
                if hasOutgoingLiveLocationShare {
                    onStopSharingLocation()
                } else {
                    onBack()
                }
            }
            if hasOutgoingLiveLocationShare == false {
                Divider().background(Color.white.opacity(0.1))
                actionRow(title: "1 Hour", systemImage: "clock") {
                    onChooseLocationDuration(.oneHour)
                }
                actionRow(title: "Until End Of Day", systemImage: "sun.max") {
                    onChooseLocationDuration(.endOfDay)
                }
                actionRow(title: "Until Specific Date & Time", systemImage: "calendar.badge.clock") {
                    onChooseLocationDuration(.specificDateTime)
                }
                actionRow(title: "Indefinitely", systemImage: "infinity") {
                    onChooseLocationDuration(.indefinitely)
                }
            }
        }
        .frame(width: submenuWidth)
    }

    private func menuCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .frame(width: currentMenuWidth, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 16, x: 0, y: 8)
    }

    private func actionRow(title: String, systemImage: String, trailingSystemImage: String? = nil, weight: Font.Weight = .regular, verticalPadding: CGFloat = 11, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .frame(width: 20)
                    .foregroundStyle(.green)
                Text(title)
                    .font(.system(size: 16, weight: weight))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 18)
                if let trailingSystemImage {
                    Image(systemName: trailingSystemImage)
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private func submenuHeaderRow(title: String, systemImage: String, showsBackChevron: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if showsBackChevron {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(.white.opacity(0.9))
                }
                Image(systemName: systemImage)
                    .frame(width: 20)
                    .foregroundStyle(.green)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 18)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

struct MessagesView: View {
    @EnvironmentObject var store: AppStore
    @State private var showNewMessage = false
    @State private var activeThread: ChatThread?
    @State private var pendingThreadAction: ChatThreadAction?

    private enum ChatThreadAction: Identifiable {
        case archive(ChatThread)
        case delete(ChatThread)

        var id: UUID {
            switch self {
            case let .archive(thread), let .delete(thread):
                return thread.id
            }
        }

        var title: String {
            switch self {
            case .archive:
                return "Archive Conversation?"
            case .delete:
                return "Delete Conversation?"
            }
        }

        var message: String {
            switch self {
            case .archive:
                return "This conversation will be removed from your main Messages list."
            case .delete:
                return "This will permanently delete the conversation and its messages from this device."
            }
        }
    }

    var body: some View {
        if store.isFeatureEnabled(.messages) == false {
            EmptyView()
        } else {
        List(store.visibleChats) { chat in
            NavigationLink(destination: ChatDetailView(thread: chat).environmentObject(store)) {
                HStack {
                    ChatThreadAvatarView(thread: chat)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(store.chatDisplayTitle(for: chat))
                            .font(.headline)
                        Text(chat.lastMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if chat.unreadCount > 0 {
                        Text("\(chat.unreadCount)")
                            .font(.caption.weight(.bold))
                            .padding(8)
                            .background(Circle().fill(Color.green))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.vertical, 4)
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button {
                    pendingThreadAction = .archive(chat)
                } label: {
                    Label("Archive", systemImage: "archivebox")
                }
                .tint(.blue)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) {
                    pendingThreadAction = .delete(chat)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .navigationTitle("Messages")
        .refreshable {
            await store.refreshMessagesScreen()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showNewMessage = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(store.hideBlockedMessages ? "Showing visible messages only" : "Showing all messages") { }
                        .disabled(true)
                    Button(store.showArchivedChats ? "Showing archived conversations" : "Hiding archived conversations") { }
                        .disabled(true)
                    Divider()
                    Button("Visible Messages Only") {
                        store.hideBlockedMessages = true
                    }
                    Button("Show Blocked Messages Too") {
                        store.hideBlockedMessages = false
                    }
                    Divider()
                    Button("Hide Archived Conversations") {
                        store.showArchivedChats = false
                    }
                    Button("Show Archived Conversations Too") {
                        store.showArchivedChats = true
                    }
                } label: {
                    Label("Filters", systemImage: "line.3.horizontal.decrease.circle")
                        .labelStyle(.iconOnly)
                }
            }
        }
        .sheet(isPresented: $showNewMessage) {
            NewMessageView { threadID in
                activeThread = store.chats.first(where: { $0.id == threadID })
            }
            .environmentObject(store)
        }
        .navigationDestination(item: $activeThread) { thread in
            ChatDetailView(thread: thread)
                .environmentObject(store)
        }
        .onReceive(store.$selectedChatThreadID) { threadID in
            guard let threadID else {
                activeThread = nil
                return
            }
            activeThread = store.chats.first(where: { $0.id == threadID })
            store.selectedChatThreadID = nil
        }
        .alert(item: $pendingThreadAction) { action in
            switch action {
            case let .archive(thread):
                return Alert(
                    title: Text(action.title),
                    message: Text(action.message),
                    primaryButton: .default(Text("Archive")) {
                        store.archiveChat(threadID: thread.id)
                    },
                    secondaryButton: .cancel()
                )
            case let .delete(thread):
                return Alert(
                    title: Text(action.title),
                    message: Text(action.message),
                    primaryButton: .destructive(Text("Delete")) {
                        store.deleteChat(threadID: thread.id)
                    },
                    secondaryButton: .cancel()
                )
            }
        }
        .task(id: store.currentCampground.id) {
            await store.refreshMessagesScreen()
        }
        }
    }
}

struct ChatDetailView: View {
    @EnvironmentObject var store: AppStore
    let thread: ChatThread
    @StateObject private var liveLocationCoordinator = CurrentLocationCoordinator()
    @State private var draft = ""
    @State private var selectedMessagePhotoData: [Data] = []
    @State private var selectedMessageVideoData: [Data] = []
    @State private var showGroupDetails = false
    @State private var showCreatePoll = false
    @State private var sendAlertMessage = ""
    @State private var showSendAlert = false
    @State private var activeMessageAttachmentSource: UploadSourceChoice?
    @State private var showComposerActionMenu = false
    @State private var composerActionMenuPage: ComposerActionMenuPage = .root
    @State private var showLocationShareDurationOptions = false
    @State private var showCustomLocationShareDatePicker = false
    @State private var pendingLocationShareDuration: LiveLocationShareDurationOption?
    @State private var customLocationShareDate = Date().addingTimeInterval(60 * 60)
    @State private var typingStopTask: Task<Void, Never>?

    private var currentThread: ChatThread {
        store.chats.first(where: { $0.id == thread.id }) ?? thread
    }

    private var activeLiveLocationShares: [LiveLocationShare] {
        store.activeLiveLocationShares(in: currentThread)
    }

    private var hasOutgoingLiveLocationShare: Bool {
        activeLiveLocationShares.contains { $0.sharerName == store.currentUser.name }
    }

    private var incomingLiveLocationSharerNames: [String] {
        Array(Set(activeLiveLocationShares.compactMap { share in
            share.sharerName == store.currentUser.name ? nil : share.sharerName
        })).sorted()
    }

    private var liveLocationStatusText: String? {
        if hasOutgoingLiveLocationShare {
            let recipientNames = Array(Set(activeLiveLocationShares.compactMap { share in
                share.sharerName == store.currentUser.name ? share.recipientName : nil
            })).sorted()
            guard recipientNames.isEmpty == false else { return nil }
            if currentThread.isGroupChat {
                return "Your live location is shared with this group and appears on the camp map while you are inside the campground boundary."
            }
            return "Your live location is shared with \(recipientNames.joined(separator: ", ")) and appears on the camp map while you are inside the campground boundary."
        }
        guard incomingLiveLocationSharerNames.isEmpty == false else { return nil }
        if incomingLiveLocationSharerNames.count == 1 {
            return "\(incomingLiveLocationSharerNames[0]) is sharing a live location with you on the camp map."
        }
        return "\(incomingLiveLocationSharerNames.joined(separator: ", ")) are sharing live locations with you on the camp map."
    }

    private var activeTypingNames: [String] {
        store.activeTypingParticipantNames(in: currentThread)
    }

    var body: some View {
        VStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(store.messages(for: currentThread)) { message in
                        chatBubble(message, isMe: message.senderName == store.currentUser.name)
                    }
                }
                .padding()
            }

            if activeTypingNames.isEmpty == false {
                ChatTypingIndicatorRow(
                    names: activeTypingNames,
                    isGroupChat: currentThread.isGroupChat
                )
                .padding(.horizontal)
            }

            if let liveLocationStatusText {
                Text(liveLocationStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            }

            VStack(spacing: 10) {
                if selectedMessagePhotoData.isEmpty == false || selectedMessageVideoData.isEmpty == false {
                    ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(selectedMessagePhotoData.enumerated()), id: \.offset) { _, data in
                                    SaveableImageDataPreview(data: data, width: 84, height: 84)
                                }
                                ForEach(Array(selectedMessageVideoData.enumerated()), id: \.offset) { index, data in
                                    if let url = temporaryVideoURL(for: data, fileName: "chat-composer-\(currentThread.id)-\(index)") {
                                        VideoAttachmentPreview(url: url, videoData: data, width: 84, height: 84)
                                    }
                                }
                            }
                    }
                }

                HStack {
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            if showComposerActionMenu {
                                showComposerActionMenu = false
                                composerActionMenuPage = .root
                            } else {
                                composerActionMenuPage = .root
                                showComposerActionMenu = true
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.title3)
                    }
                    .buttonStyle(.bordered)

                    TextField("Message", text: $draft)
                        .textFieldStyle(.roundedBorder)
                    Button("Send") {
                        switch store.sendMessage(in: currentThread.id, text: draft, photoData: selectedMessagePhotoData, videoData: selectedMessageVideoData) {
                        case .sent:
                            typingStopTask?.cancel()
                            store.setTyping(false, in: currentThread.id)
                            draft = ""
                            selectedMessagePhotoData = []
                            selectedMessageVideoData = []
                        case let .pendingGuardianApproval(message):
                            typingStopTask?.cancel()
                            store.setTyping(false, in: currentThread.id)
                            draft = ""
                            selectedMessagePhotoData = []
                            selectedMessageVideoData = []
                            sendAlertMessage = message
                            showSendAlert = true
                        case let .failure(message):
                            sendAlertMessage = message
                            showSendAlert = true
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedMessagePhotoData.isEmpty && selectedMessageVideoData.isEmpty)
                }
            }
            .padding()
            .overlay(alignment: .bottomLeading) {
                if showComposerActionMenu {
                    ComposerActionMenuView(
                        page: composerActionMenuPage,
                        canShareLocation: store.canShareLiveLocation(in: currentThread),
                        hasOutgoingLiveLocationShare: hasOutgoingLiveLocationShare,
                        onClose: {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                showComposerActionMenu = false
                                composerActionMenuPage = .root
                            }
                        },
                        onShowMediaMenu: {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                composerActionMenuPage = .media
                            }
                        },
                        onShowShareLocationMenu: {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                composerActionMenuPage = .location
                            }
                        },
                        onBack: {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                composerActionMenuPage = .root
                            }
                        },
                        onChooseLibrary: {
                            showComposerActionMenu = false
                            composerActionMenuPage = .root
                            activeMessageAttachmentSource = .library
                        },
                        onTakePhoto: {
                            showComposerActionMenu = false
                            composerActionMenuPage = .root
                            activeMessageAttachmentSource = .cameraPhoto
                        },
                        onRecordVideo: {
                            showComposerActionMenu = false
                            composerActionMenuPage = .root
                            activeMessageAttachmentSource = .cameraVideo
                        },
                        onStopSharingLocation: {
                            showComposerActionMenu = false
                            composerActionMenuPage = .root
                            store.stopLiveLocationShare(in: currentThread.id)
                        },
                        onChooseLocationDuration: { duration in
                            showComposerActionMenu = false
                            composerActionMenuPage = .root
                            switch duration {
                            case .oneHour, .endOfDay, .indefinitely:
                                pendingLocationShareDuration = duration
                                showLocationShareDurationOptions = false
                                liveLocationCoordinator.requestCurrentLocation()
                            case .specificDateTime:
                                pendingLocationShareDuration = duration
                                showCustomLocationShareDatePicker = true
                            }
                        }
                    )
                    .padding(.leading, 4)
                    .padding(.bottom, 56)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(1)
                }
            }
        }
        .navigationTitle(store.chatDisplayTitle(for: currentThread))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Visible Messages Only") {
                        store.hideBlockedMessages = true
                    }
                    Button("Show Blocked Messages Too") {
                        store.hideBlockedMessages = false
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
            }
            if currentThread.isGroupChat {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showGroupDetails = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreatePoll = true
                    } label: {
                        Image(systemName: "chart.bar.doc.horizontal")
                    }
                }
            }
        }
        .sheet(item: $activeMessageAttachmentSource) { source in
            switch source {
            case .library:
                LibraryMediaPicker(selectionLimit: 8, mode: .imagesAndVideos) { photos, videos in
                    selectedMessagePhotoData = Array(photos.prefix(5))
                    selectedMessageVideoData = Array(videos.prefix(3))
                    activeMessageAttachmentSource = nil
                }
            case .cameraPhoto:
                CameraCapturePicker(mode: .photo) { data in
                    selectedMessagePhotoData = Array((selectedMessagePhotoData + [data]).prefix(5))
                    activeMessageAttachmentSource = nil
                } onVideo: { _ in }
            case .cameraVideo:
                CameraCapturePicker(mode: .video) { _ in } onVideo: { data in
                    selectedMessageVideoData = Array((selectedMessageVideoData + [data]).prefix(3))
                    activeMessageAttachmentSource = nil
                }
            }
        }
        .sheet(isPresented: $showCustomLocationShareDatePicker) {
            NavigationStack {
                Form {
                    DatePicker("Stop Sharing", selection: $customLocationShareDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                }
                .navigationTitle("Share Location Until")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") {
                            pendingLocationShareDuration = nil
                            showCustomLocationShareDatePicker = false
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Share") {
                            showCustomLocationShareDatePicker = false
                            liveLocationCoordinator.requestCurrentLocation()
                        }
                    }
                }
            }
        }
        .onReceive(liveLocationCoordinator.$latestCoordinate) { coordinate in
            guard let coordinate else { return }
            store.updateCurrentUserLiveLocation(coordinate)
            if pendingLocationShareDuration != nil {
                let duration = pendingLocationShareDuration ?? .oneHour
                let customExpiration = duration == .specificDateTime ? customLocationShareDate : nil
                let statusMessage = store.startLiveLocationShare(
                    in: currentThread.id,
                    coordinate: coordinate,
                    duration: duration,
                    customExpiration: customExpiration
                )
                pendingLocationShareDuration = nil
                sendAlertMessage = statusMessage
                showSendAlert = true
            }
        }
        .sheet(isPresented: $showGroupDetails) {
            GroupConversationDetailsView(threadID: currentThread.id)
                .environmentObject(store)
        }
        .sheet(isPresented: $showCreatePoll) {
            CreateChatPollView(threadID: currentThread.id)
                .environmentObject(store)
        }
        .alert("Message Update", isPresented: $showSendAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(sendAlertMessage)
        }
        .onChange(of: draft) { _, newValue in
            handleTypingChange(for: newValue)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            _ = store.activeTypingParticipantNames(in: currentThread)
        }
        .onDisappear {
            typingStopTask?.cancel()
            store.setTyping(false, in: currentThread.id)
        }
    }

    private func handleTypingChange(for text: String) {
        typingStopTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            store.setTyping(false, in: currentThread.id)
            return
        }

        store.setTyping(true, in: currentThread.id)
        let threadID = currentThread.id
        typingStopTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard Task.isCancelled == false else { return }
            await MainActor.run {
                store.setTyping(false, in: threadID)
            }
        }
    }

    @ViewBuilder
    private func chatBubble(_ message: ChatMessage, isMe: Bool) -> some View {
        let messageTextWithoutPrimaryURL = textWithoutFirstURL(in: message.text)
        let primaryURL = firstURL(in: message.text)
        let senderCamper = store.camper(named: message.senderName)
        let shouldShowSender = currentThread.isGroupChat || (senderCamper.map(store.isMinor) == true)

        HStack {
            if isMe { Spacer() }
            VStack(alignment: .leading, spacing: 8) {
                if shouldShowSender {
                    HStack(spacing: 6) {
                        Text(message.senderName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if let senderCamper, store.isMinor(senderCamper) {
                            Under18InlineBadge()
                        }
                    }
                }
                if message.photoData.isEmpty == false {
                    let mediaItems = message.photoData.map { MediaGalleryItem(kind: .photo($0)) } + message.videoData.map { MediaGalleryItem(kind: .video($0)) }
                    if mediaItems.count > 1 {
                        MediaGalleryStrip(items: mediaItems, width: 180, height: 140)
                    } else if let data = message.photoData.first {
                        SaveableImageDataPreview(data: data, width: 180, height: 140)
                    }
                }
                if message.videoData.isEmpty == false && message.photoData.isEmpty {
                    ForEach(Array(message.videoData.enumerated()), id: \.offset) { index, data in
                        if let url = temporaryVideoURL(for: data, fileName: "chat-message-\(message.id)-\(index)") {
                            VideoAttachmentPreview(url: url, videoData: data, width: 180, height: 140)
                        }
                    }
                }
                if let poll = message.poll {
                    PollCardView(
                        poll: poll,
                        currentUserName: store.currentUser.name,
                        onVote: { optionID in
                            store.voteInChatPoll(threadID: currentThread.id, messageID: message.id, optionID: optionID)
                        }
                    )
                }
                if let primaryURL {
                    ChatLinkPreviewCard(url: primaryURL)
                }
                if messageTextWithoutPrimaryURL.isEmpty == false {
                    Text(messageTextWithoutPrimaryURL)
                } else if primaryURL == nil && message.text.isEmpty == false {
                    Text(message.text)
                }
            }
            .padding(12)
            .background(isMe ? Color.green.opacity(0.18) : Color.gray.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            if !isMe { Spacer() }
        }
    }
}

private func firstURL(in text: String) -> URL? {
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
        return nil
    }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return detector.firstMatch(in: text, options: [], range: range)?.url
}

private func textWithoutFirstURL(in text: String) -> String {
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = detector.firstMatch(in: text, options: [], range: range),
          let matchRange = Range(match.range, in: text) else {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var updated = text
    updated.removeSubrange(matchRange)
    return updated.trimmingCharacters(in: .whitespacesAndNewlines)
}

struct ChatTypingIndicatorRow: View {
    let names: [String]
    let isGroupChat: Bool

    private var namesLabel: String {
        switch names.count {
        case 0:
            return ""
        case 1:
            return names[0]
        case 2:
            return "\(names[0]) and \(names[1])"
        default:
            return "\(names.dropLast().joined(separator: ", ")), and \(names.last ?? "")"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            TypingDotsView()
            if isGroupChat {
                Text(namesLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
    }
}

struct TypingDotsView: View {
    @State private var animate = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Color.secondary.opacity(0.8))
                    .frame(width: 6, height: 6)
                    .scaleEffect(animate ? 1 : 0.65)
                    .opacity(animate ? 1 : 0.45)
                    .animation(
                        .easeInOut(duration: 0.55)
                        .repeatForever()
                        .delay(Double(index) * 0.12),
                        value: animate
                    )
            }
        }
        .onAppear {
            animate = true
        }
    }
}

struct ChatLinkPreviewCard: View {
    let url: URL
    @State private var metadata: LPLinkMetadata?

    var body: some View {
        Group {
            if let metadata {
                LinkMetadataPreview(metadata: metadata)
                    .frame(width: 210, height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Link(destination: url) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(url.host() ?? url.absoluteString, systemImage: "link")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                        Text(url.absoluteString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemBackground))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: url) {
            guard metadata == nil else { return }
            let provider = LPMetadataProvider()
            if let fetchedMetadata = try? await provider.startFetchingMetadata(for: url) {
                metadata = fetchedMetadata
            }
        }
    }
}

struct LinkMetadataPreview: UIViewRepresentable {
    let metadata: LPLinkMetadata

    func makeUIView(context: Context) -> LPLinkView {
        let view = LPLinkView(metadata: metadata)
        view.layer.cornerRadius = 12
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ uiView: LPLinkView, context: Context) {
        uiView.metadata = metadata
    }
}

struct SaveableImageDataPreview: View {
    let data: Data
    let width: CGFloat
    let height: CGFloat
    var contentMode: ContentMode = .fill
    @State private var showViewer = false

    var body: some View {
        if let image = UIImage(data: data) {
            Button {
                showViewer = true
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemBackground))

                    Group {
                        if contentMode == .fit {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .padding(8)
                        } else {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        }
                    }
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .frame(width: width, height: height)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    Task {
                        await MediaLibraryCoordinator.shared.saveImageData(data)
                    }
                } label: {
                    Label("Save to Photos", systemImage: "square.and.arrow.down")
                }
            }
            .sheet(isPresented: $showViewer) {
                InAppPhotoViewer(data: data)
            }
        }
    }
}

struct PhotoGalleryStrip: View {
    let photos: [Data]
    let width: CGFloat
    let height: CGFloat
    var contentMode: ContentMode = .fill
    var wrapsInScrollView = true
    @State private var selectedIndex = 0
    @State private var showViewer = false

    var body: some View {
        Group {
            if wrapsInScrollView {
                ScrollView(.horizontal, showsIndicators: false) {
                    content
                }
            } else {
                content
            }
        }
        .sheet(isPresented: $showViewer) {
            InAppPhotoGalleryViewer(photoData: photos, selectedIndex: selectedIndex)
        }
    }

    private var content: some View {
        HStack(spacing: 8) {
            ForEach(Array(photos.enumerated()), id: \.offset) { index, data in
                Button {
                    selectedIndex = index
                    showViewer = true
                } label: {
                    SaveableImageDataThumbnail(
                        data: data,
                        width: width,
                        height: height,
                        contentMode: contentMode
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct MediaGalleryItem: Identifiable {
    enum Kind {
        case photo(Data)
        case video(Data)
    }

    let id = UUID()
    let kind: Kind
}

struct MediaGalleryStrip: View {
    let items: [MediaGalleryItem]
    let width: CGFloat
    let height: CGFloat
    var contentMode: ContentMode = .fill
    var wrapsInScrollView = true
    @State private var selectedIndex = 0
    @State private var showViewer = false

    var body: some View {
        Group {
            if wrapsInScrollView {
                ScrollView(.horizontal, showsIndicators: false) {
                    content
                }
            } else {
                content
            }
        }
        .sheet(isPresented: $showViewer) {
            InAppMediaGalleryViewer(items: items, selectedIndex: selectedIndex)
        }
    }

    private var content: some View {
        HStack(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                Button {
                    selectedIndex = index
                    showViewer = true
                } label: {
                    switch item.kind {
                    case let .photo(data):
                        SaveableImageDataThumbnail(
                            data: data,
                            width: width,
                            height: height,
                            contentMode: contentMode
                        )
                    case let .video(data):
                        if let url = temporaryVideoURL(for: data, fileName: "media-gallery-thumb-\(index)") {
                            VideoAttachmentPreview(url: url, videoData: data, width: width, height: height)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct SaveableImageDataThumbnail: View {
    let data: Data
    let width: CGFloat
    let height: CGFloat
    var contentMode: ContentMode = .fill

    var body: some View {
        if let image = UIImage(data: data) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemBackground))

                Group {
                    if contentMode == .fit {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding(8)
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .frame(width: width, height: height)
        }
    }
}

struct InAppPhotoViewer: View {
    let data: Data
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            if let image = UIImage(data: data) {
                ZoomableImageView(image: image)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                ContentUnavailableView("Photo Unavailable", systemImage: "photo.slash", description: Text("This image could not be loaded."))
                    .foregroundStyle(.white)
            }

            HStack(spacing: 12) {
                Button {
                    Task {
                        await MediaLibraryCoordinator.shared.saveImageData(data)
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.45))
                        .clipShape(Circle())
                }

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.45))
                        .clipShape(Circle())
                }
            }
            .padding()
        }
    }
}

struct InAppPhotoGalleryViewer: View {
    let photoData: [Data]
    let selectedIndex: Int
    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex = 0

    private var currentData: Data? {
        guard photoData.indices.contains(currentIndex) else { return nil }
        return photoData[currentIndex]
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(photoData.enumerated()), id: \.offset) { index, data in
                    Group {
                        if let image = UIImage(data: data) {
                            ZoomableImageView(image: image)
                                .ignoresSafeArea(edges: .bottom)
                        } else {
                            ContentUnavailableView("Photo Unavailable", systemImage: "photo.slash", description: Text("This image could not be loaded."))
                                .foregroundStyle(.white)
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))

            VStack(alignment: .trailing, spacing: 12) {
                if photoData.count > 1 {
                    Text("\(currentIndex + 1) of \(photoData.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.45))
                        .clipShape(Capsule())
                }

                HStack(spacing: 12) {
                    if let currentData {
                        Button {
                            Task {
                                await MediaLibraryCoordinator.shared.saveImageData(currentData)
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(12)
                                .background(.black.opacity(0.45))
                                .clipShape(Circle())
                        }
                    }

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(.black.opacity(0.45))
                            .clipShape(Circle())
                    }
                }
            }
            .padding()
        }
        .onAppear {
            currentIndex = min(max(selectedIndex, 0), max(photoData.count - 1, 0))
        }
    }
}

struct InAppMediaGalleryViewer: View {
    let items: [MediaGalleryItem]
    let selectedIndex: Int
    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex = 0

    private var currentItem: MediaGalleryItem? {
        guard items.indices.contains(currentIndex) else { return nil }
        return items[currentIndex]
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    Group {
                        switch item.kind {
                        case let .photo(data):
                            if let image = UIImage(data: data) {
                                ZoomableImageView(image: image)
                                    .ignoresSafeArea(edges: .bottom)
                            } else {
                                ContentUnavailableView("Photo Unavailable", systemImage: "photo.slash", description: Text("This image could not be loaded."))
                                    .foregroundStyle(.white)
                            }
                        case let .video(data):
                            if let url = temporaryVideoURL(for: data, fileName: "media-gallery-\(index)") {
                                VideoPlayer(player: AVPlayer(url: url))
                                    .ignoresSafeArea(edges: .bottom)
                            } else {
                                ContentUnavailableView("Video Unavailable", systemImage: "video.slash", description: Text("This video could not be loaded."))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))

            VStack(alignment: .trailing, spacing: 12) {
                if items.count > 1 {
                    Text("\(currentIndex + 1) of \(items.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.45))
                        .clipShape(Capsule())
                }

                HStack(spacing: 12) {
                    if let currentItem {
                        Button {
                            Task {
                                switch currentItem.kind {
                                case let .photo(data):
                                    await MediaLibraryCoordinator.shared.saveImageData(data)
                                case let .video(data):
                                    await MediaLibraryCoordinator.shared.saveVideoData(data, fileName: UUID().uuidString)
                                }
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(12)
                                .background(.black.opacity(0.45))
                                .clipShape(Circle())
                        }
                    }

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(.black.opacity(0.45))
                            .clipShape(Circle())
                    }
                }
            }
            .padding()
        }
        .onAppear {
            currentIndex = min(max(selectedIndex, 0), max(items.count - 1, 0))
        }
    }
}

struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.backgroundColor = .clear

        let imageView = context.coordinator.imageView
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = false
        imageView.backgroundColor = .clear
        scrollView.addSubview(imageView)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        let imageView = context.coordinator.imageView
        imageView.image = image

        let bounds = scrollView.bounds.insetBy(dx: 20, dy: 20)
        guard bounds.width > 0, bounds.height > 0, image.size.width > 0, image.size.height > 0 else { return }

        let widthScale = bounds.width / image.size.width
        let heightScale = bounds.height / image.size.height
        let fitScale = min(widthScale, heightScale)
        let fittedSize = CGSize(width: image.size.width * fitScale, height: image.size.height * fitScale)

        imageView.frame = CGRect(origin: .zero, size: fittedSize)
        scrollView.contentSize = fittedSize

        if context.coordinator.lastFittedSize != fittedSize {
            scrollView.minimumZoomScale = 1
            scrollView.maximumZoomScale = 4
            scrollView.zoomScale = 1
            context.coordinator.lastFittedSize = fittedSize
        }

        context.coordinator.centerImage(in: scrollView)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        var lastFittedSize: CGSize = .zero

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerImage(in: scrollView)
        }

        func centerImage(in scrollView: UIScrollView) {
            let horizontalInset = max((scrollView.bounds.width - scrollView.contentSize.width) / 2, 0)
            let verticalInset = max((scrollView.bounds.height - scrollView.contentSize.height) / 2, 0)
            scrollView.contentInset = UIEdgeInsets(top: verticalInset, left: horizontalInset, bottom: verticalInset, right: horizontalInset)
        }
    }
}

enum UploadSourceChoice: Identifiable {
    case library
    case cameraPhoto
    case cameraVideo

    var id: String {
        switch self {
        case .library: return "library"
        case .cameraPhoto: return "cameraPhoto"
        case .cameraVideo: return "cameraVideo"
        }
    }
}

enum LibraryPickerMediaMode {
    case imagesOnly
    case imagesAndVideos
}

struct LibraryMediaPicker: UIViewControllerRepresentable {
    let selectionLimit: Int
    let mode: LibraryPickerMediaMode
    let onComplete: ([Data], [Data]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.selectionLimit = selectionLimit
        switch mode {
        case .imagesOnly:
            configuration.filter = .images
        case .imagesAndVideos:
            configuration.filter = .any(of: [.images, .videos])
        }
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) { }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onComplete: ([Data], [Data]) -> Void

        init(onComplete: @escaping ([Data], [Data]) -> Void) {
            self.onComplete = onComplete
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            Task {
                var photos: [Data] = []
                var videos: [Data] = []
                for result in results {
                    if let photo = await normalizedImageData(from: result.itemProvider) {
                        photos.append(photo)
                    } else if let video = await normalizedVideoData(from: result.itemProvider) {
                        videos.append(video)
                    }
                }
                await MainActor.run {
                    onComplete(photos, videos)
                }
            }
        }
    }
}

enum CameraCaptureMode {
    case photo
    case video
}

struct CameraCapturePicker: UIViewControllerRepresentable {
    let mode: CameraCaptureMode
    let onPhoto: (Data) -> Void
    let onVideo: (Data) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(mode: mode, onPhoto: onPhoto, onVideo: onVideo)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.delegate = context.coordinator
        controller.sourceType = .camera
        controller.videoQuality = .typeMedium
        switch mode {
        case .photo:
            controller.mediaTypes = [UTType.image.identifier]
            controller.cameraCaptureMode = .photo
        case .video:
            controller.mediaTypes = [UTType.movie.identifier]
            controller.cameraCaptureMode = .video
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) { }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let mode: CameraCaptureMode
        let onPhoto: (Data) -> Void
        let onVideo: (Data) -> Void

        init(mode: CameraCaptureMode, onPhoto: @escaping (Data) -> Void, onVideo: @escaping (Data) -> Void) {
            self.mode = mode
            self.onPhoto = onPhoto
            self.onVideo = onVideo
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            defer { picker.dismiss(animated: true) }
            switch mode {
            case .photo:
                if let image = info[.originalImage] as? UIImage,
                   let data = image.jpegData(compressionQuality: 0.88) ?? image.pngData() {
                    onPhoto(data)
                }
            case .video:
                if let url = info[.mediaURL] as? URL,
                   let data = try? Data(contentsOf: url) {
                    onVideo(data)
                }
            }
        }
    }
}

struct VideoAttachmentPreview: View {
    let url: URL
    let videoData: Data?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .center) {
            VideoPlayer(player: AVPlayer(url: url))
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Image(systemName: "play.circle.fill")
                .font(.system(size: min(width, height) * 0.28))
                .foregroundStyle(.white)
                .shadow(radius: 6)
                .allowsHitTesting(false)
        }
        .contextMenu {
            if let videoData {
                Button {
                    Task {
                        await MediaLibraryCoordinator.shared.saveVideoData(videoData, fileName: UUID().uuidString)
                    }
                } label: {
                    Label("Save to Photos", systemImage: "square.and.arrow.down")
                }
            }
        }
    }
}

struct GroupConversationDetailsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let threadID: UUID
    @State private var draftGroupName = ""
    @State private var showGroupPhotoSourceOptions = false
    @State private var activeGroupPhotoSource: UploadSourceChoice?

    private var thread: ChatThread? {
        store.chats.first(where: { $0.id == threadID })
    }

    var body: some View {
        NavigationStack {
            Group {
                if let thread {
                    Form {
                        Section {
                            VStack(spacing: 12) {
                                ChatThreadAvatarView(thread: thread)
                                    .frame(width: 72, height: 72)

                                Button {
                                    showGroupPhotoSourceOptions = true
                                } label: {
                                    Label(thread.groupPhotoData == nil ? "Choose Group Photo" : "Change Group Photo", systemImage: "photo")
                                }
                                .buttonStyle(.bordered)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }

                        Section("Group Name") {
                            TextField("Enter group name", text: $draftGroupName)
                                .textInputAutocapitalization(.words)

                            Button("Save Group Name") {
                                store.renameGroup(threadID: threadID, newName: draftGroupName)
                                dismiss()
                            }
                            .disabled(draftGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button("Use Participant Names") {
                                store.renameGroup(threadID: threadID, newName: "")
                                draftGroupName = ""
                                dismiss()
                            }
                        }

                        Section {
                            Text("If no group name is set, the conversation uses the first names of the campers in the group, like Messages.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    ContentUnavailableView("Group Not Found", systemImage: "person.3.sequence", description: Text("That group conversation is no longer available."))
                }
            }
            .navigationTitle("Group Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                draftGroupName = thread?.customGroupName ?? ""
            }
            .confirmationDialog("Add Group Photo", isPresented: $showGroupPhotoSourceOptions, titleVisibility: .visible) {
                Button("Choose From Library") { activeGroupPhotoSource = .library }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo") { activeGroupPhotoSource = .cameraPhoto }
                }
            }
            .sheet(item: $activeGroupPhotoSource) { source in
                switch source {
                case .library:
                    LibraryMediaPicker(selectionLimit: 1, mode: .imagesOnly) { photos, _ in
                        if let data = photos.first {
                            store.updateGroupPhoto(threadID: threadID, photoData: data)
                        }
                        activeGroupPhotoSource = nil
                    }
                case .cameraPhoto:
                    CameraCapturePicker(mode: .photo) { data in
                        store.updateGroupPhoto(threadID: threadID, photoData: data)
                        activeGroupPhotoSource = nil
                    } onVideo: { _ in }
                case .cameraVideo:
                    EmptyView()
                }
            }
        }
    }
}

struct CreateChatPollView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let threadID: UUID
    @State private var question = ""
    @State private var allowsMultipleSelections = false
    @State private var resultsVisibility: PollResultsVisibility = .publicResults
    @State private var options = ["", ""]

    var body: some View {
        NavigationStack {
            Form {
                Section("Poll") {
                    TextField("Question", text: $question)
                    Toggle("Allow multiple answers", isOn: $allowsMultipleSelections)
                    Picker("Results", selection: $resultsVisibility) {
                        ForEach(PollResultsVisibility.allCases) { visibility in
                            Text(visibility.rawValue).tag(visibility)
                        }
                    }
                }

                Section("Options") {
                    ForEach(options.indices, id: \.self) { index in
                        TextField("Option \(index + 1)", text: $options[index])
                    }

                    Button("Add Option") {
                        options.append("")
                    }
                }
            }
            .navigationTitle("New Group Poll")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Send") {
                        store.sendPollMessage(
                            in: threadID,
                            question: question,
                            options: options,
                            allowsMultipleSelections: allowsMultipleSelections,
                            resultsVisibility: resultsVisibility
                        )
                        dismiss()
                    }
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || options.filter { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }.count < 2)
                }
            }
        }
    }
}

struct ChatThreadAvatarView: View {
    @EnvironmentObject var store: AppStore
    let thread: ChatThread

    var body: some View {
        Group {
            if thread.isGroupChat {
                if let updatedThread = store.chats.first(where: { $0.id == thread.id }),
                   let data = updatedThread.groupPhotoData,
                   let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: thread.groupPhotoSymbolName)
                        .resizable()
                        .scaledToFit()
                        .padding(10)
                        .foregroundStyle(.tint)
                }
            } else if let camper = store.chatDisplayCamper(for: thread) {
                CamperAvatarView(camper: camper, isVisibleToDirectory: true)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(10)
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: 44, height: 44)
        .background(.tint.opacity(0.12))
        .clipShape(Circle())
    }
}

struct RecipientChipView: View {
    let name: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.subheadline)
            Button {
                onRemove()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(.tint.opacity(0.14)))
    }
}

struct NewMessageView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let onCreated: (UUID) -> Void
    @State private var nameQuery = ""
    @State private var selectedNames: [String] = []
    @State private var draftMessage = ""
    @State private var selectedPhotoData: [Data] = []
    @State private var selectedVideoData: [Data] = []
    @State private var showDirectoryWideAlert = false
    @State private var alertMessage = ""
    @State private var showAttachmentSourceOptions = false
    @State private var activeAttachmentSource: UploadSourceChoice?

    private var permittedCampers: [Camper] {
        store.campers.filter { $0.name != store.currentUser.name && store.canCurrentUserInitiateChat(with: $0) }
    }

    private var matchingCampers: [Camper] {
        let query = nameQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return permittedCampers }
        return permittedCampers.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            Text("To:")
                                .font(.headline)
                                .padding(.top, 10)

                            VStack(alignment: .leading, spacing: 10) {
                                if selectedNames.isEmpty == false {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(selectedNames, id: \.self) { name in
                                                RecipientChipView(name: name) {
                                                    selectedNames.removeAll { $0 == name }
                                                }
                                            }
                                        }
                                    }
                                }

                                TextField("Type a name", text: $nameQuery)
                                    .textInputAutocapitalization(.words)
                            }
                        }

                        if selectedNames.isEmpty && nameQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Start typing camper names to create a direct or group message.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground))

                    List {
                        ForEach(matchingCampers) { camper in
                            Button {
                                if selectedNames.contains(camper.name) == false {
                                    selectedNames.append(camper.name)
                                }
                                nameQuery = ""
                            } label: {
                                HStack(spacing: 12) {
                                    CamperAvatarView(camper: camper, isVisibleToDirectory: true)
                                        .frame(width: 36, height: 36)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(camper.name)
                                            .foregroundStyle(.primary)
                                        Text(camper.emailAddress.isEmpty ? "No email on file" : camper.emailAddress)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedNames.contains(camper.name) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        if matchingCampers.isEmpty {
                            Text("No matching campers")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                VStack(spacing: 10) {
                    if selectedPhotoData.isEmpty == false || selectedVideoData.isEmpty == false {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(selectedPhotoData.enumerated()), id: \.offset) { _, data in
                                    SaveableImageDataPreview(data: data, width: 84, height: 84)
                                }
                                ForEach(Array(selectedVideoData.enumerated()), id: \.offset) { index, data in
                                    if let url = temporaryVideoURL(for: data, fileName: "new-message-\(index)") {
                                        VideoAttachmentPreview(url: url, videoData: data, width: 84, height: 84)
                                    }
                                }
                            }
                        }
                    }

                    HStack(alignment: .bottom, spacing: 12) {
                        Button {
                            showAttachmentSourceOptions = true
                        } label: {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.title3)
                        }
                        .buttonStyle(.bordered)

                        TextField(selectedNames.count > 1 ? "Message the group" : "Message", text: $draftMessage, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)

                        Button("Send") {
                            switch store.createChat(with: selectedNames) {
                            case let .success(threadID):
                                switch store.sendMessage(in: threadID, text: draftMessage, photoData: selectedPhotoData, videoData: selectedVideoData) {
                                case .sent:
                                    onCreated(threadID)
                                    dismiss()
                                case let .pendingGuardianApproval(message):
                                    draftMessage = ""
                                    selectedPhotoData = []
                                    selectedVideoData = []
                                    alertMessage = message
                                    showDirectoryWideAlert = true
                                case let .failure(message):
                                    alertMessage = message
                                    showDirectoryWideAlert = true
                                }
                            case let .failure(message):
                                alertMessage = message
                                showDirectoryWideAlert = true
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedNames.isEmpty || (draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedPhotoData.isEmpty && selectedVideoData.isEmpty))
                    }
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle("New Conversation")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Message Update", isPresented: $showDirectoryWideAlert) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(alertMessage)
            }
            .confirmationDialog("Add Attachment", isPresented: $showAttachmentSourceOptions, titleVisibility: .visible) {
                Button("Choose From Library") { activeAttachmentSource = .library }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo") { activeAttachmentSource = .cameraPhoto }
                    Button("Record Video") { activeAttachmentSource = .cameraVideo }
                }
            }
            .sheet(item: $activeAttachmentSource) { source in
                switch source {
                case .library:
                    LibraryMediaPicker(selectionLimit: 8, mode: .imagesAndVideos) { photos, videos in
                        selectedPhotoData = Array(photos.prefix(5))
                        selectedVideoData = Array(videos.prefix(3))
                        activeAttachmentSource = nil
                    }
                case .cameraPhoto:
                    CameraCapturePicker(mode: .photo) { data in
                        selectedPhotoData = Array((selectedPhotoData + [data]).prefix(5))
                        activeAttachmentSource = nil
                    } onVideo: { _ in }
                case .cameraVideo:
                    CameraCapturePicker(mode: .video) { _ in } onVideo: { data in
                        selectedVideoData = Array((selectedVideoData + [data]).prefix(3))
                        activeAttachmentSource = nil
                    }
                }
            }
        }
    }
}

// MARK: - Board
struct BoardView: View {
    @EnvironmentObject var store: AppStore
    @State private var showCreatePost = false
    @State private var showCreatePoll = false
    @State private var searchText = ""
    @State private var selectedCategory: BoardPostCategory?

    private var filteredPosts: [BoardPost] {
        store.filteredBoardPosts(searchText: searchText, category: selectedCategory)
    }

    var body: some View {
        if store.isFeatureEnabled(.messageBoards) == false {
            EmptyView()
        } else {
        List {
            Section {
                TextField("Search posts, authors, or content", text: $searchText)
                Picker("Message Board Category", selection: Binding(
                    get: { selectedCategory },
                    set: { selectedCategory = $0 }
                )) {
                    Text("All").tag(BoardPostCategory?.none)
                    ForEach(BoardPostCategory.allCases) { category in
                        Text(category.rawValue).tag(Optional(category))
                    }
                }
                .pickerStyle(.menu)
            }

            if store.canCurrentUserReviewReportedPosts && store.reportedBoardPosts.isEmpty == false {
                Section("Moderation") {
                    NavigationLink {
                        ReportedBoardPostsView()
                            .environmentObject(store)
                    } label: {
                        HStack {
                            Label("Reported Posts Queue", systemImage: "flag.fill")
                            Spacer()
                            if store.reportedBoardPosts.isEmpty == false {
                                Text("\(store.reportedBoardPosts.count)")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.red.opacity(0.14))
                                    .foregroundStyle(.red)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }

            if let pinned = filteredPosts.first(where: \.important) {
                Section("Pinned") {
                    BoardPostCard(post: pinned)
                        .environmentObject(store)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            Section("Recent Posts") {
                let recentPosts = filteredPosts.filter { !$0.important }
                if recentPosts.isEmpty && filteredPosts.isEmpty {
                    Text("No board posts match the current search and filters.")
                        .foregroundStyle(.secondary)
                }
                ForEach(recentPosts) { post in
                    BoardPostCard(post: post)
                        .environmentObject(store)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle("Message Board")
        .refreshable {
            await store.refreshBoardScreen()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New Post", systemImage: "square.and.pencil") {
                        showCreatePost = true
                    }
                    Button("New Poll", systemImage: "chart.bar.doc.horizontal") {
                        showCreatePoll = true
                    }
                } label: {
                    Image(systemName: "plus.circle")
                }
            }
        }
        .sheet(isPresented: $showCreatePost) {
            CreateBoardPostView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showCreatePoll) {
            CreateBoardPollView()
                .environmentObject(store)
        }
        .task(id: store.currentCampground.id) {
            await store.refreshBoardScreen()
        }
        }
    }
}

struct BoardPostCard: View {
    @EnvironmentObject var store: AppStore
    let post: BoardPost
    @State private var replyText = ""
    @State private var showReplyComposer = false
    @State private var replyPhotoData: [Data] = []
    @State private var replyVideoData: [Data] = []
    @State private var activeReplyAttachmentSource: UploadSourceChoice?
    @State private var showMessageSheet = false
    @State private var showReportConfirmation = false
    @State private var showEditPost = false
    @State private var showDeleteConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(post.title)
                    .font(.headline)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Label(post.category.rawValue, systemImage: post.category.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.12))
                            .clipShape(Capsule())

                        if post.reportedByNames.isEmpty == false && store.canCurrentUserReviewReportedPosts {
                            Text("Reported")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.red.opacity(0.14))
                                .foregroundStyle(.red)
                                .clipShape(Capsule())
                        }

                        if post.important {
                            Text("Important")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.orange.opacity(0.18))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            if post.postBody.isEmpty == false {
                Text(post.postBody)
                    .foregroundStyle(.secondary)
            }
            if let poll = post.poll {
                PollCardView(
                    poll: poll,
                    currentUserName: store.currentUser.name,
                    onVote: { optionID in
                        store.voteInBoardPoll(postID: post.id, optionID: optionID)
                    }
                )
            }
            HStack(spacing: 8) {
                Text("Posted by")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(post.authorName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let author = store.camper(named: post.authorName), store.isMinor(author) {
                    Under18InlineBadge()
                }
                if post.editedAt != nil {
                    Text("Edited")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if post.commentsLocked {
                    Label("Comments Locked", systemImage: "lock.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            BoardPostPhotoStrip(post: post)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        showReplyComposer.toggle()
                    } label: {
                        Label(showReplyComposer ? "Hide Reply" : "Reply", systemImage: "arrowshape.turn.up.left")
                            .boardActionChip()
                    }
                    .buttonStyle(.plain)
                    .disabled(post.commentsLocked)

                    Button {
                        showMessageSheet = true
                    } label: {
                        Label("Private Message", systemImage: "message")
                            .boardActionChip()
                    }
                    .buttonStyle(.plain)

                    if store.canCurrentUserPinBoardPosts {
                        Button {
                            store.setBoardPostPinned(!post.important, postID: post.id)
                        } label: {
                            Label(post.important ? "Unpin" : "Pin", systemImage: post.important ? "pin.slash" : "pin")
                                .boardActionChip()
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        showReportConfirmation = true
                    } label: {
                        Label(store.hasCurrentUserReported(post) ? "Reported" : "Report", systemImage: "flag")
                            .boardActionChip()
                    }
                    .buttonStyle(.plain)
                    .disabled(store.hasCurrentUserReported(post) || post.authorName == store.currentUser.name)

                    if store.canCurrentUserEdit(post: post) || store.canCurrentUserModerateBoard {
                        Menu {
                            if store.canCurrentUserEdit(post: post) {
                                Button("Edit Post") {
                                    showEditPost = true
                                }
                                Button("Delete Post", role: .destructive) {
                                    showDeleteConfirmation = true
                                }
                            }
                            if store.canCurrentUserModerateBoard {
                                Button(post.commentsLocked ? "Unlock Comments" : "Lock Comments") {
                                    store.setBoardPostCommentsLocked(!post.commentsLocked, postID: post.id)
                                }
                                Button(post.hiddenByModeration ? "Restore Post" : "Hide Post") {
                                    store.setBoardPostHidden(!post.hiddenByModeration, postID: post.id)
                                }
                            }
                        } label: {
                            Label("More", systemImage: "ellipsis.circle")
                                .boardActionChip()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !post.comments.filter({ store.canViewerSeeContent(from: $0.authorName) }).isEmpty {
                Divider()
                ForEach(post.comments.filter { store.canViewerSeeContent(from: $0.authorName) }) { comment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(comment.authorName)
                                .font(.caption.weight(.semibold))
                            if let author = store.camper(named: comment.authorName), store.isMinor(author) {
                                Under18InlineBadge()
                            }
                        }
                        if comment.body.isEmpty == false {
                            Text(comment.body)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        BoardCommentMediaStrip(comment: comment)
                    }
                    .padding(.leading, 12)
                }
            }

            if showReplyComposer && store.canCurrentUserComment() && post.commentsLocked == false {
                VStack(alignment: .leading, spacing: 10) {
                    if replyPhotoData.isEmpty == false || replyVideoData.isEmpty == false {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(replyPhotoData.enumerated()), id: \.offset) { _, data in
                                    SaveableImageDataPreview(data: data, width: 84, height: 84)
                                }
                                ForEach(Array(replyVideoData.enumerated()), id: \.offset) { index, data in
                                    if let url = temporaryVideoURL(for: data, fileName: "board-reply-\(post.id)-\(index)") {
                                        VideoAttachmentPreview(url: url, videoData: data, width: 84, height: 84)
                                    }
                                }
                            }
                        }
                    }

                    HStack(alignment: .bottom, spacing: 8) {
                        Menu {
                            Button("Choose From Library") { activeReplyAttachmentSource = .library }
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                Button("Take Photo") { activeReplyAttachmentSource = .cameraPhoto }
                                Button("Record Video") { activeReplyAttachmentSource = .cameraVideo }
                            }
                        } label: {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.body)
                        }
                        .buttonStyle(.bordered)

                        TextField("Reply to this post", text: $replyText, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)

                        Button("Reply") {
                            store.replyToBoardPost(post.id, body: replyText, photoData: replyPhotoData, videoData: replyVideoData)
                            replyText = ""
                            replyPhotoData = []
                            replyVideoData = []
                            showReplyComposer = false
                        }
                        .buttonStyle(.bordered)
                        .disabled(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && replyPhotoData.isEmpty && replyVideoData.isEmpty)
                    }
                }
            } else if showReplyComposer {
                Text("You are currently not allowed to comment.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(.separator).opacity(0.18), lineWidth: 1)
        )
        .padding(.vertical, 6)
        .sheet(isPresented: $showMessageSheet) {
            SharePostToMessageView(post: post)
                .environmentObject(store)
        }
        .sheet(isPresented: $showEditPost) {
            CreateBoardPostView(editingPost: post)
                .environmentObject(store)
        }
        .sheet(item: $activeReplyAttachmentSource) { source in
            switch source {
            case .library:
                LibraryMediaPicker(selectionLimit: 8, mode: .imagesAndVideos) { photos, videos in
                    replyPhotoData = Array((replyPhotoData + photos).prefix(5))
                    replyVideoData = Array((replyVideoData + videos).prefix(3))
                    activeReplyAttachmentSource = nil
                }
            case .cameraPhoto:
                CameraCapturePicker(mode: .photo) { data in
                    replyPhotoData = Array((replyPhotoData + [data]).prefix(5))
                    activeReplyAttachmentSource = nil
                } onVideo: { _ in }
            case .cameraVideo:
                CameraCapturePicker(mode: .video) { _ in } onVideo: { data in
                    replyVideoData = Array((replyVideoData + [data]).prefix(3))
                    activeReplyAttachmentSource = nil
                }
            }
        }
        .alert("Report this post?", isPresented: $showReportConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Report") {
                store.reportBoardPost(post.id)
            }
        } message: {
            Text("Moderators, staff, and admins will be notified so they can review this message board post.")
        }
        .alert("Delete this post?", isPresented: $showDeleteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                store.deleteBoardPost(post.id)
            }
        } message: {
            Text("This will remove the post from the message board.")
        }
    }
}

struct ReportedBoardPostsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        List {
            if store.reportedBoardPosts.isEmpty {
                ContentUnavailableView("No Reported Posts", systemImage: "checkmark.shield", description: Text("Reported message board posts will show up here for moderators, staff, and admins to review."))
            } else {
                ForEach(store.reportedBoardPosts) { post in
                    NavigationLink {
                        ReportedBoardPostReviewView(postID: post.id)
                            .environmentObject(store)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(post.title)
                                .font(.headline)
                            Text("Reported by \(post.reportedByNames.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(post.postBody)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Reported Posts")
    }
}

struct ReportedBoardPostReviewView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let postID: UUID

    private var post: BoardPost? {
        store.boardPosts.first(where: { $0.id == postID })
    }

    var body: some View {
        Group {
            if let post {
                ScrollView {
                    VStack(spacing: 16) {
                        BoardPostCard(post: post)
                            .environmentObject(store)
                            .padding(.horizontal)

                        CardContainer(title: "Review") {
                            Text("Reported by \(post.reportedByNames.joined(separator: ", "))")
                                .foregroundStyle(.secondary)

                            HStack {
                                Button("Mark As Fine") {
                                    store.markBoardPostAsFine(post.id)
                                    dismiss()
                                }
                                .buttonStyle(.bordered)

                                Button("Remove Post", role: .destructive) {
                                    store.removeBoardPostFromBoard(post.id)
                                    dismiss()
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.vertical)
                }
            } else {
                ContentUnavailableView("Post Not Found", systemImage: "text.page.slash", description: Text("That reported post is no longer on the message board."))
                    .onAppear {
                        dismiss()
                    }
            }
        }
        .navigationTitle("Review Post")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BoardPostPhotoStrip: View {
    let post: BoardPost

    var body: some View {
        if post.photoData.isEmpty == false || post.videoData.isEmpty == false {
            let mediaItems = post.photoData.map { MediaGalleryItem(kind: .photo($0)) } + post.videoData.map { MediaGalleryItem(kind: .video($0)) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if mediaItems.count > 1 {
                        MediaGalleryStrip(items: mediaItems, width: 116, height: 84, wrapsInScrollView: false)
                    } else if let data = post.photoData.first {
                        SaveableImageDataPreview(data: data, width: 116, height: 84)
                    } else {
                        ForEach(Array(post.videoData.enumerated()), id: \.offset) { index, data in
                            if let url = temporaryVideoURL(for: data, fileName: "board-post-\(post.id)-\(index)") {
                                VideoAttachmentPreview(url: url, videoData: data, width: 116, height: 84)
                            }
                        }
                    }
                }
            }
        } else if post.photoCount > 0 {
            MockPhotoStrip(count: min(post.photoCount, 5))
        }
    }
}

struct BoardCommentMediaStrip: View {
    let comment: BoardComment

    var body: some View {
        if comment.photoData.isEmpty == false || comment.videoData.isEmpty == false {
            let mediaItems = comment.photoData.map { MediaGalleryItem(kind: .photo($0)) } + comment.videoData.map { MediaGalleryItem(kind: .video($0)) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if mediaItems.count > 1 {
                        MediaGalleryStrip(items: mediaItems, width: 96, height: 72, wrapsInScrollView: false)
                    } else if let data = comment.photoData.first {
                        SaveableImageDataPreview(data: data, width: 96, height: 72)
                    } else {
                        ForEach(Array(comment.videoData.enumerated()), id: \.offset) { index, data in
                            if let url = temporaryVideoURL(for: data, fileName: "board-comment-\(comment.id)-\(index)") {
                                VideoAttachmentPreview(url: url, videoData: data, width: 96, height: 72)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct PollCardView: View {
    let poll: Poll
    let currentUserName: String
    let onVote: (UUID) -> Void

    private var currentVote: PollVote? {
        poll.votes.first(where: { $0.voterName == currentUserName })
    }

    private var totalVotes: Int {
        poll.votes.reduce(0) { $0 + $1.optionIDs.count }
    }

    private var canSeeResults: Bool {
        poll.resultsVisibility == .publicResults || poll.creatorName == currentUserName
    }

    private func voteCount(for optionID: UUID) -> Int {
        poll.votes.reduce(0) { partial, vote in
            partial + (vote.optionIDs.contains(optionID) ? 1 : 0)
        }
    }

    private func isSelected(_ optionID: UUID) -> Bool {
        currentVote?.optionIDs.contains(optionID) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(poll.question)
                .font(.subheadline.weight(.semibold))

            ForEach(poll.options) { option in
                Button {
                    onVote(option.id)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.text)
                                .foregroundStyle(.primary)
                            if canSeeResults {
                                Text("\(voteCount(for: option.id)) vote\(voteCount(for: option.id) == 1 ? "" : "s")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if isSelected(option.id) {
                            Image(systemName: poll.allowsMultipleSelections ? "checkmark.circle.fill" : "largecircle.fill.circle")
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected(option.id) ? Color.green.opacity(0.14) : Color(.tertiarySystemBackground))
                    )
                }
                .buttonStyle(.plain)
            }

            if canSeeResults {
                Text(poll.allowsMultipleSelections ? "Multiple answers allowed • \(totalVotes) total vote\(totalVotes == 1 ? "" : "s")" : "\(totalVotes) total vote\(totalVotes == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(poll.allowsMultipleSelections ? "Multiple answers allowed • Results are private to the creator" : "Results are private to the creator")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemBackground))
        )
    }
}

struct CreateBoardPostView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var editingPost: BoardPost? = nil
    @State private var title = ""
    @State private var bodyText = ""
    @State private var selectedCategory: BoardPostCategory = .general
    @State private var selectedPhotoData: [Data] = []
    @State private var selectedVideoData: [Data] = []
    @State private var activeAttachmentSource: UploadSourceChoice?

    var body: some View {
        NavigationStack {
            Form {
                Section("Post") {
                    TextField("Title", text: $title)
                    TextField("Write your post", text: $bodyText, axis: .vertical)
                    Picker("Category", selection: $selectedCategory) {
                        ForEach(BoardPostCategory.allCases) { category in
                            Text(category.rawValue).tag(category)
                        }
                    }
                }

                Section("Media") {
                    Text("Attach up to 5 photos and 3 videos anywhere someone can make a post.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Menu {
                        Button("Choose From Library") { activeAttachmentSource = .library }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button("Take Photo") { activeAttachmentSource = .cameraPhoto }
                            Button("Record Video") { activeAttachmentSource = .cameraVideo }
                        }
                    } label: {
                        Label("Choose Photos Or Videos", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)

                    if selectedPhotoData.isEmpty == false || selectedVideoData.isEmpty == false {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(selectedPhotoData.enumerated()), id: \.offset) { _, data in
                                    SaveableImageDataPreview(data: data, width: 100, height: 76)
                                }
                                ForEach(Array(selectedVideoData.enumerated()), id: \.offset) { index, data in
                                    if let url = temporaryVideoURL(for: data, fileName: "board-post-composer-\(index)") {
                                        VideoAttachmentPreview(url: url, videoData: data, width: 100, height: 76)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(editingPost == nil ? "Create Post" : "Edit Post")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editingPost == nil ? "Post" : "Save") {
                        if let editingPost {
                            store.updateBoardPost(editingPost.id, title: title, body: bodyText, category: selectedCategory, photoData: selectedPhotoData, videoData: selectedVideoData)
                        } else {
                            store.addBoardPost(title: title, body: bodyText, category: selectedCategory, photoData: selectedPhotoData, videoData: selectedVideoData)
                        }
                        dismiss()
                    }
                    .disabled(editingPost == nil && store.canCurrentUserCreatePost() == false)
                }
            }
            .sheet(item: $activeAttachmentSource) { source in
                switch source {
                case .library:
                    LibraryMediaPicker(selectionLimit: 8, mode: .imagesAndVideos) { photos, videos in
                        selectedPhotoData = Array(photos.prefix(5))
                        selectedVideoData = Array(videos.prefix(3))
                        activeAttachmentSource = nil
                    }
                case .cameraPhoto:
                    CameraCapturePicker(mode: .photo) { data in
                        selectedPhotoData = Array((selectedPhotoData + [data]).prefix(5))
                        activeAttachmentSource = nil
                    } onVideo: { _ in }
                case .cameraVideo:
                    CameraCapturePicker(mode: .video) { _ in } onVideo: { data in
                        selectedVideoData = Array((selectedVideoData + [data]).prefix(3))
                        activeAttachmentSource = nil
                    }
                }
            }
            .onAppear {
                guard let editingPost else { return }
                title = editingPost.title
                bodyText = editingPost.postBody
                selectedCategory = editingPost.category
                selectedPhotoData = editingPost.photoData
                selectedVideoData = editingPost.videoData
            }
        }
    }
}

struct CreateBoardPollView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var allowsMultipleSelections = false
    @State private var resultsVisibility: PollResultsVisibility = .publicResults
    @State private var options = ["", ""]

    var body: some View {
        NavigationStack {
            Form {
                Section("Poll") {
                    TextField("Question", text: $question)
                    Toggle("Allow multiple answers", isOn: $allowsMultipleSelections)
                    Picker("Results", selection: $resultsVisibility) {
                        ForEach(PollResultsVisibility.allCases) { visibility in
                            Text(visibility.rawValue).tag(visibility)
                        }
                    }
                }

                Section("Options") {
                    ForEach(options.indices, id: \.self) { index in
                        TextField("Option \(index + 1)", text: $options[index])
                    }

                    Button("Add Option") {
                        options.append("")
                    }
                }
            }
            .navigationTitle("New Poll")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Post") {
                        store.addBoardPoll(
                            question: question,
                            options: options,
                            allowsMultipleSelections: allowsMultipleSelections,
                            resultsVisibility: resultsVisibility
                        )
                        dismiss()
                    }
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || options.filter { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }.count < 2)
                }
            }
        }
    }
}

struct SharePostToMessageView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let post: BoardPost
    @State private var selectedThreadID: UUID?

    private var allowedThreads: [ChatThread] {
        store.chats.filter { thread in
            thread.participantNames.allSatisfy { participant in
                participant == store.currentUser.name || store.canCurrentUserMessage(store.camper(named: participant) ?? store.currentUser)
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Post Preview") {
                    Text(post.title)
                        .font(.headline)
                    Text(post.postBody)
                        .foregroundStyle(.secondary)
                    BoardPostPhotoStrip(post: post)
                }

                Section("Send To") {
                    ForEach(allowedThreads) { thread in
                        Button {
                            selectedThreadID = thread.id
                        } label: {
                            HStack {
                                Text(thread.title)
                                Spacer()
                                if selectedThreadID == thread.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Share To Message")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Send") {
                        guard let selectedThreadID else { return }
                        store.sendPrivatePostPreview(post, to: selectedThreadID)
                        dismiss()
                    }
                    .disabled(selectedThreadID == nil)
                }
            }
        }
    }
}

// MARK: - Packages
struct PackagesView: View {
    @EnvironmentObject var store: AppStore
    @State private var showAdd = false
    @State private var searchText = ""
    @State private var statusFilter: PackageStatus?

    private var filteredPackages: [Package] {
        store.visiblePackages().filter { package in
            store.packageMatchesSearch(package, query: searchText) &&
            (statusFilter == nil || package.status == statusFilter)
        }
    }

    var body: some View {
        if store.isFeatureEnabled(.packages) == false {
            EmptyView()
        } else {
        List {
            Section {
                TextField("Search by camper, carrier, tracking, or site", text: $searchText)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Button("All") { statusFilter = nil }
                            .selectableButtonStyle(isSelected: statusFilter == nil)

                        ForEach(PackageStatus.allCases) { status in
                            Button(status.rawValue) {
                                statusFilter = status
                            }
                            .selectableButtonStyle(isSelected: statusFilter == status)
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Filters")
            }

            if filteredPackages.isEmpty {
                Section {
                    Text(store.hasCampgroundManagementAccess ? "No packages match the current filters." : "You do not have any packages matching the current filters.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section(store.hasCampgroundManagementAccess ? "Package Desk" : "My Packages") {
                    ForEach(filteredPackages) { pkg in
                        NavigationLink {
                            PackageDetailView(packageID: pkg.id)
                                .environmentObject(store)
                        } label: {
                            PackageRow(package: pkg, showRecipient: store.hasCampgroundManagementAccess)
                        }
                    }
                }
            }
        }
        .navigationTitle("Packages")
        .refreshable {
            await store.refreshPackagesScreen()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if store.hasCampgroundManagementAccess {
                    Button {
                        showAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            AddPackageView()
                .environmentObject(store)
        }
        .task(id: store.currentCampground.id) {
            await store.refreshPackagesScreen()
        }
        }
    }
}

struct PackageRow: View {
    let package: Package
    let showRecipient: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(package.carrier, systemImage: package.status.systemImage)
                    .foregroundStyle(package.status.color)
                    .font(.headline)
                Spacer()
                Text(package.timestamp, style: .time)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if showRecipient {
                Text(package.recipientName)
                    .font(.subheadline.weight(.semibold))
            }

            HStack(spacing: 8) {
                Text(package.status.rawValue)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(package.status.color.opacity(0.14))
                    .foregroundStyle(package.status.color)
                    .clipShape(Capsule())

                if let siteNumber = package.siteNumber {
                    Text("Site \(siteNumber)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if package.trackingNumber.isEmpty == false {
                Text("Tracking: \(package.trackingNumber)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let notes = package.notes, notes.isEmpty == false {
                Text(notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

struct PackageDetailView: View {
    @EnvironmentObject var store: AppStore
    let packageID: UUID

    private var package: Package? {
        store.packages.first(where: { $0.id == packageID })
    }

    var body: some View {
        Group {
            if let package {
                List {
                    Section("Package") {
                        LabeledContent("Recipient", value: package.recipientName)
                        if let siteNumber = package.siteNumber {
                            LabeledContent("Site", value: siteNumber)
                        }
                        LabeledContent("Carrier", value: package.carrier)
                        if package.trackingNumber.isEmpty == false {
                            LabeledContent("Tracking", value: package.trackingNumber)
                        }
                        LabeledContent("Status", value: package.status.rawValue)
                        LabeledContent("Logged", value: package.timestamp.formatted(date: .abbreviated, time: .shortened))
                        if let loggedByName = package.loggedByName, loggedByName.isEmpty == false {
                            LabeledContent("Logged By", value: loggedByName)
                        }
                        if let pickedUpAt = package.pickedUpAt {
                            LabeledContent("Picked Up", value: pickedUpAt.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let pickedUpByName = package.pickedUpByName, pickedUpByName.isEmpty == false {
                            LabeledContent("Picked Up By", value: pickedUpByName)
                        }
                    }

                    if let notes = package.notes, notes.isEmpty == false {
                        Section("Notes") {
                            Text(notes)
                        }
                    }

                    if package.photoData.isEmpty == false {
                        Section("Photos") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(package.photoData.enumerated()), id: \.offset) { _, data in
                                        SaveableImageDataPreview(data: data, width: 120, height: 90)
                                    }
                                }
                            }
                        }
                    }

                    if store.hasCampgroundManagementAccess || store.currentUser.name == package.recipientName {
                        Section("Actions") {
                            if store.hasCampgroundManagementAccess {
                                Picker("Status", selection: Binding(
                                    get: { package.status },
                                    set: { newStatus in
                                        store.updatePackageStatus(package.id, status: newStatus)
                                    }
                                )) {
                                    ForEach(PackageStatus.allCases) { status in
                                        Text(status.rawValue).tag(status)
                                    }
                                }
                            } else if package.status != .pickedUp {
                                Button("Mark Picked Up") {
                                    store.markPackagePickedUp(package.id)
                                }
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Package Not Found", systemImage: "shippingbox.circle", description: Text("That package record is no longer available."))
            }
        }
        .navigationTitle("Package Detail")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AddPackageView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var recipientQuery: String = ""
    @State private var selectedRecipientName: String = ""
    @State private var carrier: String = ""
    @State private var trackingNumber: String = ""
    @State private var notes: String = ""
    @State private var selectedPhotoData: [Data] = []
    @State private var showTrackingScanner = false
    @State private var scannerErrorMessage: String?
    @State private var showPhotoSourceOptions = false
    @State private var activePhotoSource: UploadSourceChoice?

    var matchingCampers: [Camper] {
        let trimmed = recipientQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return store.campers }
        return store.campers.filter { camper in
            camper.name.localizedCaseInsensitiveContains(trimmed) ||
            (camper.siteNumber?.localizedCaseInsensitiveContains(trimmed) == true)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Recipient") {
                    TextField("Search by camper name or site number", text: $recipientQuery)

                    if selectedRecipientName.isEmpty == false {
                        HStack {
                            Text("Selected")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(selectedRecipientName)
                                .fontWeight(.semibold)
                        }
                    }

                    ForEach(matchingCampers.prefix(8)) { camper in
                        Button {
                            selectedRecipientName = camper.name
                            recipientQuery = camper.name
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(camper.name)
                                        .foregroundStyle(.primary)
                                    Text(camper.siteNumber.map { "Site \($0)" } ?? "No site assigned")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selectedRecipientName == camper.name {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if matchingCampers.isEmpty {
                        Text("No matching campers")
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Details") {
                    TextField("Carrier (e.g., UPS, USPS)", text: $carrier)
                    HStack(spacing: 10) {
                        TextField("Tracking Number (optional)", text: $trackingNumber)

                        Button {
                            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                                showTrackingScanner = true
                            } else {
                                scannerErrorMessage = "Barcode scanning is not available on this device right now."
                            }
                        } label: {
                            Image(systemName: "barcode.viewfinder")
                                .font(.title3)
                        }
                        .buttonStyle(.bordered)
                    }
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                }
                Section("Photos") {
                    Button {
                        showPhotoSourceOptions = true
                    } label: {
                        Label("Add Package Photos", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)

                    if selectedPhotoData.isEmpty == false {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(selectedPhotoData.enumerated()), id: \.offset) { _, data in
                                    SaveableImageDataPreview(data: data, width: 100, height: 76)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("New Package")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add") {
                        guard !selectedRecipientName.isEmpty, !carrier.isEmpty else { return }
                        store.addPackage(
                            recipientName: selectedRecipientName,
                            carrier: carrier,
                            trackingNumber: trackingNumber,
                            notes: notes.isEmpty ? nil : notes,
                            photoData: selectedPhotoData
                        )
                        dismiss()
                    }
                    .disabled(selectedRecipientName.isEmpty || carrier.isEmpty)
                }
            }
            .confirmationDialog("Add Package Photo", isPresented: $showPhotoSourceOptions, titleVisibility: .visible) {
                Button("Choose From Library") { activePhotoSource = .library }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo") { activePhotoSource = .cameraPhoto }
                }
            }
            .sheet(item: $activePhotoSource) { source in
                switch source {
                case .library:
                    LibraryMediaPicker(selectionLimit: 3, mode: .imagesOnly) { photos, _ in
                        selectedPhotoData = Array(photos.prefix(3))
                        activePhotoSource = nil
                    }
                case .cameraPhoto:
                    CameraCapturePicker(mode: .photo) { data in
                        selectedPhotoData = Array((selectedPhotoData + [data]).prefix(3))
                        activePhotoSource = nil
                    } onVideo: { _ in }
                case .cameraVideo:
                    EmptyView()
                }
            }
            .sheet(isPresented: $showTrackingScanner) {
                NavigationStack {
                    PackageTrackingScannerView { scannedValue in
                        trackingNumber = scannedValue
                        if let detectedCarrier = store.detectedCarrier(for: scannedValue) {
                            carrier = detectedCarrier
                        }
                        showTrackingScanner = false
                    }
                    .navigationTitle("Scan Tracking Barcode")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") {
                                showTrackingScanner = false
                            }
                        }
                    }
                }
            }
            .alert(
                "Scanner Unavailable",
                isPresented: Binding(
                    get: { scannerErrorMessage != nil },
                    set: { if !$0 { scannerErrorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(scannerErrorMessage ?? "")
            }
        }
    }
}

struct PackageTrackingScannerView: UIViewControllerRepresentable {
    let onScanned: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScanned: onScanned)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr, .ean8, .ean13, .upce, .code39, .code93, .code128, .pdf417, .aztec, .dataMatrix, .itf14])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: true,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        try? controller.startScanning()
        return controller
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) { }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScanned: (String) -> Void
        private var hasScanned = false

        init(onScanned: @escaping (String) -> Void) {
            self.onScanned = onScanned
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            handle(item)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard let firstItem = addedItems.first else { return }
            handle(firstItem)
        }

        private func handle(_ item: RecognizedItem) {
            guard hasScanned == false else { return }
            guard case let .barcode(barcode) = item,
                  let payload = barcode.payloadStringValue,
                  payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                return
            }
            hasScanned = true
            onScanned(payload)
        }
    }
}

// MARK: - Forms
struct FormsView: View {
    @EnvironmentObject var store: AppStore
    @State private var showSignup = false
    @State private var showCreateForm = false

    var body: some View {
        if store.isFeatureEnabled(.forms) == false {
            EmptyView()
        } else {
        List {
            Section("Open Forms") {
                if store.visibleForms().isEmpty {
                    Text("No forms are available right now.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.visibleForms()) { form in
                    NavigationLink {
                        FormSubmissionView(form: form)
                            .environmentObject(store)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(form.title)
                                .font(.headline)
                            Text(form.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if store.currentCampground.isPrivateMembersOnly {
                Section("Membership") {
                    Button("Sign Up For Member Account") {
                        showSignup = true
                    }
                    Text("New campers in private-members-only campgrounds receive a randomly generated member number for their digital member ID.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("My Submissions") {
                if store.myFormSubmissions().isEmpty {
                    Text("You have not submitted any forms yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.myFormSubmissions()) { submission in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(submission.formTitle)
                            .font(.headline)
                        Text(submission.submittedAt, style: .date)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let siteNumber = submission.submittedBySiteNumber, siteNumber.isEmpty == false {
                            Text("Linked Site: \(siteNumber)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let guestRegistration = submission.guestRegistration {
                            Text("Guest: \(guestRegistration.guestName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let linkString = guestRegistration.accountCreationRegistrationLink,
                               let linkURL = URL(string: linkString) {
                                Link("Open guest account creation link", destination: linkURL)
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        if submission.photoData.isEmpty == false || submission.videoData.isEmpty == false {
                            Text("\(submission.photoData.count) photo\(submission.photoData.count == 1 ? "" : "s"), \(submission.videoData.count) video\(submission.videoData.count == 1 ? "" : "s") attached")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(submission.status.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(submission.status.color)
                    }
                }
            }

            if store.hasCampgroundManagementAccess {
                Section("Staff / Admin Tools") {
                    Button("Create Form") {
                        showCreateForm = true
                    }
                    ForEach(store.visibleForms()) { form in
                        NavigationLink {
                            FormSubmissionsManagementView(formTitleFilter: form.title)
                                .environmentObject(store)
                        } label: {
                            Label("Review \(form.title) Submissions", systemImage: "tray.full.fill")
                        }
                    }
                }
            }
        }
        .navigationTitle("Forms")
        .refreshable {
            await store.refreshFormsScreen()
        }
        .sheet(isPresented: $showSignup) {
            MemberSignupView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showCreateForm) {
            CreateFormView()
                .environmentObject(store)
        }
        .task(id: store.currentCampground.id) {
            await store.refreshFormsScreen()
        }
        }
    }
}

struct FormSubmissionView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedFieldID: UUID?
    let form: CampForm
    @State private var answers: [UUID: String] = [:]
    @State private var selectedPhotoData: [Data] = []
    @State private var selectedVideoData: [Data] = []
    @State private var activeAttachmentSource: UploadSourceChoice?
    @State private var additionalWitnesses: [IncidentContactEntry] = []
    @State private var additionalInjuredPeople: [IncidentContactEntry] = []
    @State private var additionalMedicalProfessionals: [IncidentContactEntry] = []
    @State private var additionalDrivers: [IncidentDriverEntry] = []
    @State private var additionalDamagedPropertyTypes: [IncidentPropertyTypeEntry] = []

    private let hiddenStorageFieldKeys: Set<String> = [
        "injured_additional_json",
        "witness_additional_json",
        "medical_professionals_additional_json",
        "vehicle_incident_additional_drivers_json",
        "property_damage_additional_types_json"
    ]

    private var guestEmailField: FormField? {
        form.fields.first(where: { $0.fieldKey == "guest_email" })
    }

    private var guestEmailValue: String {
        guard let guestEmailField else { return "" }
        return answers[guestEmailField.id] ?? ""
    }

    private var matchingGuestCamper: Camper? {
        guard guestEmailField != nil else { return nil }
        return store.camperMatchForGuestEmail(guestEmailValue)
    }

    private var guestNoVehicleField: FormField? {
        form.fields.first(where: { $0.fieldKey == "guest_no_vehicle" })
    }

    private var guestDoesNotHaveVehicle: Bool {
        guard let guestNoVehicleField else { return false }
        return answers[guestNoVehicleField.id] == "true"
    }

    private let guestVehicleFieldKeys: Set<String> = [
        "vehicle_type",
        "vehicle_make",
        "vehicle_model",
        "vehicle_model_number",
        "vehicle_plate_state",
        "vehicle_plate"
    ]

    private var incidentTypeValue: String {
        pickerValue(forFieldKey: "incident_type")
    }

    private var isMedicalIncidentForm: Bool {
        incidentTypeValue == "Medical"
    }

    private var isPropertyDamageIncidentForm: Bool {
        incidentTypeValue == "Property Damage"
    }

    private let damagedPropertyTypeOptions = [
        "Vehicle",
        "Building",
        "Campsite",
        "Utility",
        "Equipment",
        "Personal Property",
        "Other"
    ]

    private var primaryDamagedPropertyType: String {
        pickerValue(forFieldKey: "property_damage_type")
    }

    private var propertyDamagePersonRoleLabel: String {
        primaryDamagedPropertyType == "Vehicle" ? "Driver" : "Owner"
    }

    private var canSubmit: Bool {
        let baseFieldsValid = form.fields.allSatisfy { field in
            if isFieldRequiredForSubmission(field) == false { return true }
            let value = submissionValue(for: field).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty == false
        }
        guard baseFieldsValid else { return false }

        if witnessesVisible {
            let witnessFields = ["witness_name", "witness_phone", "witness_email"]
            let primaryWitnessValid = witnessFields.allSatisfy { fieldKey in
                value(forFieldKey: fieldKey).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }
            guard primaryWitnessValid else { return false }
            guard additionalWitnesses.allSatisfy(isIncidentContactEntryComplete) else { return false }
        }

        if injuredPeopleVisible {
            let injuredFields = ["injured_name", "injured_phone", "injured_email"]
            let primaryInjuredValid = injuredFields.allSatisfy { fieldKey in
                value(forFieldKey: fieldKey).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }
            guard primaryInjuredValid else { return false }
            guard additionalInjuredPeople.allSatisfy(isIncidentContactEntryComplete) else { return false }
        }

        if medicalProfessionalDetailsVisible {
            let medicalProfessionalFields = ["medical_professional_name", "medical_professional_phone", "medical_professional_email"]
            let primaryMedicalProfessionalValid = medicalProfessionalFields.allSatisfy { fieldKey in
                value(forFieldKey: fieldKey).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }
            guard primaryMedicalProfessionalValid else { return false }
            guard additionalMedicalProfessionals.allSatisfy(isIncidentContactEntryComplete) else { return false }
        }

        if isPropertyDamageIncidentForm {
            guard primaryDamagedPropertyType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
                  primaryDamagedPropertyType != "Select One" else {
                return false
            }
            if primaryDamagedPropertyType == "Other" {
                guard value(forFieldKey: "property_damage_type_other").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                    return false
                }
            }
            if primaryDamagedPropertyType == "Vehicle" {
                let primaryDriverFields = [
                    "vehicle_driver_name",
                    "vehicle_driver_address",
                    "vehicle_driver_identification_type",
                    "vehicle_driver_identification_number",
                    "vehicle_driver_phone",
                    "vehicle_driver_email"
                ]
                let primaryDriverValid = primaryDriverFields.allSatisfy { fieldKey in
                    value(forFieldKey: fieldKey).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                }
                guard primaryDriverValid else { return false }
                if pickerValue(forFieldKey: "vehicle_driver_identification_type") == "Other" {
                    guard value(forFieldKey: "vehicle_driver_identification_other").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                        return false
                    }
                }
                guard additionalDrivers.allSatisfy(isIncidentDriverEntryComplete) else { return false }
            }
            guard additionalDamagedPropertyTypes.allSatisfy(isIncidentPropertyTypeEntryComplete) else { return false }
        }

        return true
    }

    private var maintenanceLocationField: FormField? {
        form.fields.first(where: { $0.fieldKey == "maintenance_issue_location" || $0.fieldKey == "incident_location" })
    }

    private var maintenanceLocationQuery: String {
        guard let maintenanceLocationField else { return "" }
        return answers[maintenanceLocationField.id] ?? ""
    }

    private var locationSuggestion: String? {
        guard maintenanceLocationField != nil else { return nil }
        let trimmedQuery = maintenanceLocationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.isEmpty == false else { return nil }

        let matchingSite = store.sites
            .sorted { $0.number.localizedStandardCompare($1.number) == .orderedAscending }
            .map { "Site \($0.number)" }
            .first(where: { $0.localizedCaseInsensitiveContains(trimmedQuery) })
        if let matchingSite {
            guard matchingSite.caseInsensitiveCompare(trimmedQuery) != .orderedSame else { return nil }
            return matchingSite
        }

        let matchingLocation = store.currentCampground.locations
            .map(\.name)
            .first(where: { $0.localizedCaseInsensitiveContains(trimmedQuery) })
        if let matchingLocation {
            guard matchingLocation.caseInsensitiveCompare(trimmedQuery) != .orderedSame else { return nil }
            return matchingLocation
        }
        return nil
    }

    private var witnessesVisible: Bool {
        pickerValue(forFieldKey: "incident_has_witnesses") == "Yes"
    }

    private var injuredPeopleVisible: Bool {
        pickerValue(forFieldKey: "vehicle_incident_injured") == "Yes"
    }

    private var medicalProfessionalQuestionVisible: Bool {
        isMedicalIncidentForm && pickerValue(forFieldKey: "incident_local_ems_called") == "No"
    }

    private var medicalProfessionalDetailsVisible: Bool {
        medicalProfessionalQuestionVisible && pickerValue(forFieldKey: "incident_medical_professional_on_site") == "Yes"
    }

    var body: some View {
        Form {
            Section {
                Text(form.description)
                    .foregroundStyle(.secondary)
            }

            ForEach(form.fields) { field in
                if shouldDisplayField(field) {
                Section(displayLabel(for: field) + (field.isRequired ? " *" : "")) {
                    switch field.kind {
                    case .singleLineText:
                        TextField(displayLabel(for: field), text: binding(for: field))
                            .textInputAutocapitalization(shouldDisableAutocapitalization(for: field) ? .never : .words)
                            .autocorrectionDisabled(shouldDisableAutocapitalization(for: field))
                            .focused($focusedFieldID, equals: field.id)
                    case .multiLineText:
                        TextField(displayLabel(for: field), text: binding(for: field), axis: .vertical)
                            .focused($focusedFieldID, equals: field.id)
                    case .date:
                        DatePicker("Select date", selection: Binding(
                            get: { dateValue(for: field) },
                            set: { answers[field.id] = ISO8601DateFormatter().string(from: $0) }
                        ), displayedComponents: .date)
                    case .dateTime:
                        DatePicker("Select date and time", selection: Binding(
                            get: { dateValue(for: field) },
                            set: { answers[field.id] = ISO8601DateFormatter().string(from: $0) }
                        ), displayedComponents: [.date, .hourAndMinute])
                    case .toggle:
                        Toggle("Yes", isOn: Binding(
                            get: { answers[field.id] == "true" },
                            set: { answers[field.id] = $0 ? "true" : "false" }
                        ))
                    case .picker:
                        Picker(field.label, selection: binding(for: field)) {
                            ForEach(resolvedOptions(for: field), id: \.self) { option in
                                Text(option).tag(option)
                            }
                        }
                    }

                    if field.fieldKey == "guest_email", let matchingGuestCamper {
                        Button {
                            applyGuestCamperSelection(matchingGuestCamper)
                        } label: {
                            guestCamperPreview(for: matchingGuestCamper)
                        }
                        .buttonStyle(.plain)
                    }

                    if (field.fieldKey == "maintenance_issue_location" || field.fieldKey == "incident_location"), let locationSuggestion {
                        Button {
                            focusedFieldID = nil
                            applyMaintenanceLocationSuggestion(locationSuggestion, to: field)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: locationSuggestion.hasPrefix("Site ") ? "mappin.and.ellipse" : "map")
                                    .foregroundStyle(.tint)
                                Text(locationSuggestion)
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                    }
                }
                }
            }

            if witnessesVisible {
                Section("Witness Information") {
                    ForEach($additionalWitnesses) { $witness in
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Witness Name", text: $witness.name)
                            TextField("Witness Phone #", text: $witness.phone)
                                .keyboardType(.phonePad)
                            TextField("Witness Email", text: $witness.email)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                            Button(role: .destructive) {
                                additionalWitnesses.removeAll { $0.id == witness.id }
                            } label: {
                                Label("Remove Witness", systemImage: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        additionalWitnesses.append(IncidentContactEntry())
                    } label: {
                        Label("Add Witness", systemImage: "plus")
                    }
                }
            }

            if injuredPeopleVisible {
                Section("Injured Contact Information") {
                    ForEach($additionalInjuredPeople) { $injured in
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Injured Name", text: $injured.name)
                            TextField("Injured Phone #", text: $injured.phone)
                                .keyboardType(.phonePad)
                            TextField("Injured Email", text: $injured.email)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                            Button(role: .destructive) {
                                additionalInjuredPeople.removeAll { $0.id == injured.id }
                            } label: {
                                Label("Remove Injured Person", systemImage: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        additionalInjuredPeople.append(IncidentContactEntry())
                    } label: {
                        Label("Add Injured Person", systemImage: "plus")
                    }
                }
            }

            if medicalProfessionalDetailsVisible {
                Section("Additional Medical Professionals") {
                    ForEach($additionalMedicalProfessionals) { $professional in
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Name of Medical Professional", text: $professional.name)
                            TextField("Medical Professional Phone #", text: $professional.phone)
                                .keyboardType(.phonePad)
                            TextField("Medical Professional Email", text: $professional.email)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                            Button(role: .destructive) {
                                additionalMedicalProfessionals.removeAll { $0.id == professional.id }
                            } label: {
                                Label("Remove Medical Professional", systemImage: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        additionalMedicalProfessionals.append(IncidentContactEntry())
                    } label: {
                        Label("Add Medical Professional", systemImage: "plus")
                    }
                }
            }

            if isPropertyDamageIncidentForm {
                Section("Additional Damaged Property Types") {
                    ForEach($additionalDamagedPropertyTypes) { $propertyType in
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Damaged Property Type", selection: $propertyType.propertyType) {
                                ForEach(damagedPropertyTypeOptions, id: \.self) { option in
                                    Text(option).tag(option)
                                }
                            }
                            if propertyType.propertyType == "Other" {
                                TextField("Other Damaged Property Type", text: $propertyType.otherPropertyType)
                            }
                            Button(role: .destructive) {
                                additionalDamagedPropertyTypes.removeAll { $0.id == propertyType.id }
                            } label: {
                                Label("Remove Damaged Property Type", systemImage: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        additionalDamagedPropertyTypes.append(IncidentPropertyTypeEntry())
                    } label: {
                        Label("Add Damaged Property Type", systemImage: "plus")
                    }
                }
            }

            if isPropertyDamageIncidentForm && primaryDamagedPropertyType == "Vehicle" {
                Section("Additional Drivers") {
                    ForEach($additionalDrivers) { $driver in
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Full Name", text: $driver.fullName)
                            TextField("Address", text: $driver.address, axis: .vertical)
                            Picker("Identification", selection: $driver.identificationType) {
                                ForEach(["Driver's License", "Passport", "Other"], id: \.self) { option in
                                    Text(option).tag(option)
                                }
                            }
                            if driver.identificationType == "Other" {
                                TextField("Other Identification Type", text: $driver.otherIdentificationType)
                            }
                            TextField("Identification Number", text: $driver.identificationNumber)
                            TextField("Phone", text: $driver.phone)
                                .keyboardType(.phonePad)
                            TextField("E-Mail", text: $driver.email)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                            Button(role: .destructive) {
                                additionalDrivers.removeAll { $0.id == driver.id }
                            } label: {
                                Label("Remove Driver", systemImage: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        additionalDrivers.append(IncidentDriverEntry())
                    } label: {
                        Label("Add Driver", systemImage: "plus")
                    }
                }
            }

            if form.allowsAttachments {
                Section("Reference Media") {
                    Text("Add photos or videos to help staff see the issue before they arrive.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Menu {
                        Button("Choose From Library") { activeAttachmentSource = .library }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button("Take Photo") { activeAttachmentSource = .cameraPhoto }
                            Button("Record Video") { activeAttachmentSource = .cameraVideo }
                        }
                    } label: {
                        Label("Add Photos Or Videos", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)

                    if selectedPhotoData.isEmpty == false || selectedVideoData.isEmpty == false {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(selectedPhotoData.enumerated()), id: \.offset) { _, data in
                                    SaveableImageDataPreview(data: data, width: 100, height: 76)
                                }
                                ForEach(Array(selectedVideoData.enumerated()), id: \.offset) { index, data in
                                    if let url = temporaryVideoURL(for: data, fileName: "form-submission-\(form.id)-\(index)") {
                                        VideoAttachmentPreview(url: url, videoData: data, width: 100, height: 76)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(form.title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Submit") {
                    storeAdditionalIncidentContactAnswers()
                    let submissionAnswers = form.fields.map { field in
                        FormAnswer(fieldID: field.id, value: submissionValue(for: field))
                    }
                    store.submitForm(form, answers: submissionAnswers, photoData: selectedPhotoData, videoData: selectedVideoData)
                    dismiss()
                }
                .disabled(canSubmit == false)
            }
        }
        .sheet(item: $activeAttachmentSource) { source in
            switch source {
            case .library:
                LibraryMediaPicker(selectionLimit: 8, mode: .imagesAndVideos) { photos, videos in
                    selectedPhotoData = Array((selectedPhotoData + photos).prefix(5))
                    selectedVideoData = Array((selectedVideoData + videos).prefix(3))
                    activeAttachmentSource = nil
                }
            case .cameraPhoto:
                CameraCapturePicker(mode: .photo) { data in
                    selectedPhotoData = Array((selectedPhotoData + [data]).prefix(5))
                    activeAttachmentSource = nil
                } onVideo: { _ in }
            case .cameraVideo:
                CameraCapturePicker(mode: .video) { _ in } onVideo: { data in
                    selectedVideoData = Array((selectedVideoData + [data]).prefix(3))
                    activeAttachmentSource = nil
                }
            }
        }
    }

    private func binding(for field: FormField) -> Binding<String> {
        Binding(
            get: {
                let availableOptions = resolvedOptions(for: field)
                if let existing = answers[field.id], availableOptions.isEmpty || availableOptions.contains(existing) {
                    return existing
                }
                return availableOptions.first ?? ""
            },
            set: { newValue in
                answers[field.id] = newValue
                if field.fieldKey == "guest_email" {
                    autofillGuestRegistrationDetails()
                }
                if field.fieldKey == "guest_no_vehicle", newValue == "true" {
                    clearGuestVehicleAnswers()
                }
                resetDependentAnswers(afterUpdating: field)
            }
        )
    }

    private func dateValue(for field: FormField) -> Date {
        if let raw = answers[field.id], let date = ISO8601DateFormatter().date(from: raw) {
            return date
        }
        return Date()
    }

    private func submissionValue(for field: FormField) -> String {
        if shouldDisplayField(field) == false {
            return ""
        }

        if let existing = answers[field.id], existing.isEmpty == false {
            return existing
        }

        switch field.kind {
        case .date:
            return ISO8601DateFormatter().string(from: dateValue(for: field))
        case .dateTime:
            return ISO8601DateFormatter().string(from: dateValue(for: field))
        case .toggle:
            return "false"
        case .picker:
            return resolvedOptions(for: field).first ?? ""
        case .singleLineText, .multiLineText:
            return ""
        }
    }

    private func resolvedOptions(for field: FormField) -> [String] {
        guard let dependsOnFieldKey = field.dependsOnFieldKey,
              let parentField = form.fields.first(where: { $0.fieldKey == dependsOnFieldKey }) else {
            return field.options
        }

        let parentValue = answers[parentField.id] ?? parentField.options.first ?? ""
        if let dependentOptions = field.optionsByDependencyValue[parentValue], dependentOptions.isEmpty == false {
            return dependentOptions
        }

        return field.options
    }

    private func resetDependentAnswers(afterUpdating field: FormField) {
        guard let fieldKey = field.fieldKey else { return }

        for dependentField in form.fields where dependentField.dependsOnFieldKey == fieldKey {
            let availableOptions = resolvedOptions(for: dependentField)
            let currentValue = answers[dependentField.id] ?? ""
            if availableOptions.contains(currentValue) == false {
                answers[dependentField.id] = availableOptions.first ?? ""
            }
            resetDependentAnswers(afterUpdating: dependentField)
        }
    }

    @ViewBuilder
    private func guestCamperPreview(for camper: Camper) -> some View {
        HStack(spacing: 10) {
            CamperAvatarView(camper: camper, isVisibleToDirectory: true)
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(camper.name)
                    .font(.subheadline.weight(.semibold))
                Text(camper.emailAddress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let siteNumber = camper.siteNumber, siteNumber.isEmpty == false {
                Text("Site \(siteNumber)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func autofillGuestRegistrationDetails() {
        guard let camper = matchingGuestCamper else { return }
        applyGuestCamperSelection(camper)
    }

    private func applyGuestCamperSelection(_ camper: Camper) {
        if let guestEmailField {
            answers[guestEmailField.id] = camper.emailAddress
        }

        setAnswerIfEmpty(fieldKey: "guest_name", value: camper.name)
        setAnswerIfEmpty(fieldKey: "guest_date_of_birth", value: ISO8601DateFormatter().string(from: camper.dateOfBirth))

        if camper.doesNotHaveVehicle || camper.vehicleInfo == nil {
            if let guestNoVehicleField {
                answers[guestNoVehicleField.id] = "true"
            }
            clearGuestVehicleAnswers()
        } else if let vehicleInfo = camper.vehicleInfo {
            if let guestNoVehicleField {
                answers[guestNoVehicleField.id] = "false"
            }
            setAnswerIfEmpty(fieldKey: "vehicle_make", value: vehicleInfo.make)
            setAnswerIfEmpty(fieldKey: "vehicle_model", value: vehicleInfo.model)
            setAnswerIfEmpty(fieldKey: "vehicle_plate_state", value: vehicleInfo.licensePlateState)
            setAnswerIfEmpty(fieldKey: "vehicle_plate", value: vehicleInfo.licensePlate)
        }
    }

    private func setAnswerIfEmpty(fieldKey: String, value: String) {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedValue.isEmpty == false,
              let field = form.fields.first(where: { $0.fieldKey == fieldKey }) else {
            return
        }

        let existingValue = answers[field.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard existingValue.isEmpty else { return }

        let resolvedValues = resolvedOptions(for: field)
        if resolvedValues.isEmpty == false, resolvedValues.contains(trimmedValue) == false {
            return
        }

        answers[field.id] = trimmedValue
        resetDependentAnswers(afterUpdating: field)
    }

    private func applyMaintenanceLocationSuggestion(_ suggestion: String, to field: FormField) {
        answers[field.id] = suggestion
    }

    private func shouldDisplayField(_ field: FormField) -> Bool {
        guard let fieldKey = field.fieldKey else { return true }
        if hiddenStorageFieldKeys.contains(fieldKey) {
            return false
        }
        if guestVehicleFieldKeys.contains(fieldKey) {
            return guestDoesNotHaveVehicle == false
        }
        if field.visibleWhenParentValues.isEmpty == false,
           let dependsOnFieldKey = field.dependsOnFieldKey,
           let parentField = form.fields.first(where: { $0.fieldKey == dependsOnFieldKey }) {
            if parentField.id != field.id, shouldDisplayField(parentField) == false {
                return false
            }
            let parentValue = answers[parentField.id] ?? parentField.options.first ?? ""
            return field.visibleWhenParentValues.contains(parentValue)
        }
        return true
    }

    private func isFieldRequiredForSubmission(_ field: FormField) -> Bool {
        guard field.isRequired else { return false }
        guard shouldDisplayField(field) else { return false }
        guard let fieldKey = field.fieldKey else { return true }
        if guestVehicleFieldKeys.contains(fieldKey), guestDoesNotHaveVehicle {
            return false
        }
        return true
    }

    private func clearGuestVehicleAnswers() {
        for field in form.fields where guestVehicleFieldKeys.contains(field.fieldKey ?? "") {
            answers[field.id] = ""
        }
    }

    private func value(forFieldKey fieldKey: String) -> String {
        guard let field = form.fields.first(where: { $0.fieldKey == fieldKey }) else { return "" }
        return answers[field.id] ?? ""
    }

    private func pickerValue(forFieldKey fieldKey: String) -> String {
        value(forFieldKey: fieldKey)
    }

    private func shouldDisableAutocapitalization(for field: FormField) -> Bool {
        let fieldKey = field.fieldKey ?? ""
        return fieldKey.contains("email")
    }

    private func displayLabel(for field: FormField) -> String {
        switch field.fieldKey {
        case "vehicle_driver_name":
            return "\(propertyDamagePersonRoleLabel) Full Name"
        default:
            return field.label
        }
    }

    private func isIncidentContactEntryComplete(_ entry: IncidentContactEntry) -> Bool {
        entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
        entry.phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
        entry.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func storeAdditionalIncidentContactAnswers() {
        let encoder = JSONEncoder()

        if let injuredStorageField = form.fields.first(where: { $0.fieldKey == "injured_additional_json" }),
           let data = try? encoder.encode(additionalInjuredPeople),
           let json = String(data: data, encoding: .utf8) {
            answers[injuredStorageField.id] = json
        }

        if let witnessStorageField = form.fields.first(where: { $0.fieldKey == "witness_additional_json" }),
           let data = try? encoder.encode(additionalWitnesses),
           let json = String(data: data, encoding: .utf8) {
            answers[witnessStorageField.id] = json
        }

        if let medicalProfessionalStorageField = form.fields.first(where: { $0.fieldKey == "medical_professionals_additional_json" }),
           let data = try? encoder.encode(additionalMedicalProfessionals),
           let json = String(data: data, encoding: .utf8) {
            answers[medicalProfessionalStorageField.id] = json
        }

        if let additionalDriversField = form.fields.first(where: { $0.fieldKey == "vehicle_incident_additional_drivers_json" }),
           let data = try? encoder.encode(additionalDrivers),
           let json = String(data: data, encoding: .utf8) {
            answers[additionalDriversField.id] = json
        }

        if let additionalPropertyTypesField = form.fields.first(where: { $0.fieldKey == "property_damage_additional_types_json" }),
           let data = try? encoder.encode(additionalDamagedPropertyTypes),
           let json = String(data: data, encoding: .utf8) {
            answers[additionalPropertyTypesField.id] = json
        }
    }

    private func isIncidentDriverEntryComplete(_ entry: IncidentDriverEntry) -> Bool {
        guard entry.fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              entry.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              entry.identificationType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              entry.identificationNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              entry.phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              entry.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return false
        }
        if entry.identificationType == "Other" {
            return entry.otherIdentificationType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
        return true
    }

    private func isIncidentPropertyTypeEntryComplete(_ entry: IncidentPropertyTypeEntry) -> Bool {
        guard entry.propertyType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return false
        }
        if entry.propertyType == "Other" {
            return entry.otherPropertyType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
        return true
    }
}

struct CreateFormView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var isStaffOnly = false
    @State private var fields: [FormField] = [
        FormField(label: "Question", kind: .singleLineText, isRequired: true)
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Form") {
                    TextField("Title", text: $title)
                    TextField("Description", text: $description, axis: .vertical)
                    Toggle("Staff Only", isOn: $isStaffOnly)
                }

                Section("Fields") {
                    ForEach(fields.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Field label", text: $fields[index].label)
                            Picker("Type", selection: $fields[index].kind) {
                                ForEach(FormFieldKind.allCases) { kind in
                                    Text(kind.rawValue).tag(kind)
                                }
                            }
                            Toggle("Required", isOn: $fields[index].isRequired)
                        }
                    }

                    Button("Add Field") {
                        fields.append(FormField(label: "New Field", kind: .singleLineText, isRequired: false))
                    }
                }
            }
            .navigationTitle("Create Form")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        store.createForm(title: title, description: description, isStaffOnly: isStaffOnly, fields: fields)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct FormSubmissionsManagementView: View {
    @EnvironmentObject var store: AppStore
    var formTitleFilter: String? = nil
    @State private var expandedSubmissionIDs: Set<UUID> = []
    @State private var closeoutNotesDrafts: [UUID: String] = [:]
    @State private var activeCloseoutAttachmentSource: UploadSourceChoice?
    @State private var closeoutMediaSubmissionID: UUID?

    private func submissionsScreenTitle(for formTitle: String) -> String {
        switch formTitle {
        case "Maintenance Request":
            return "Maintenance Requests"
        case "Guest Registration":
            return "Guest Registrations"
        case "Incident Report":
            return "Incident Reports"
        default:
            return "\(formTitle) Submissions"
        }
    }

    private func formFieldLabel(for submission: FormSubmission, fieldID: UUID) -> String? {
        store.forms
            .first(where: { $0.id == submission.formID })?
            .fields
            .first(where: { $0.id == fieldID })?
            .label
    }

    private func formField(for submission: FormSubmission, fieldID: UUID) -> FormField? {
        store.forms
            .first(where: { $0.id == submission.formID })?
            .fields
            .first(where: { $0.id == fieldID })
    }

    private func formFieldKey(for submission: FormSubmission, fieldID: UUID) -> String? {
        store.forms
            .first(where: { $0.id == submission.formID })?
            .fields
            .first(where: { $0.id == fieldID })?
            .fieldKey
    }

    private func incidentContacts(from json: String) -> [IncidentContactEntry] {
        guard let data = json.data(using: .utf8),
              let contacts = try? JSONDecoder().decode([IncidentContactEntry].self, from: data) else {
            return []
        }
        return contacts
    }

    private func submissionAnswerValue(for submission: FormSubmission, fieldKey: String) -> String? {
        guard let fieldID = store.forms
            .first(where: { $0.id == submission.formID })?
            .fields
            .first(where: { $0.fieldKey == fieldKey })?
            .id else {
            return nil
        }
        return submission.answers.first(where: { $0.fieldID == fieldID })?.value
    }

    private func displayValue(for answer: FormAnswer, in submission: FormSubmission) -> String {
        let rawValue = answer.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rawValue.isEmpty == false else { return answer.value }
        guard let field = formField(for: submission, fieldID: answer.fieldID) else {
            return rawValue == "true" ? "Yes" : rawValue == "false" ? "No" : rawValue
        }

        switch field.kind {
        case .toggle:
            return rawValue == "true" ? "Yes" : rawValue == "false" ? "No" : rawValue
        case .date:
            if let date = ISO8601DateFormatter().date(from: rawValue) {
                return date.formatted(date: .abbreviated, time: .omitted)
            }
            return rawValue
        case .dateTime:
            if let date = ISO8601DateFormatter().date(from: rawValue) {
                return date.formatted(date: .abbreviated, time: .shortened)
            }
            return rawValue
        case .singleLineText, .multiLineText, .picker:
            return rawValue
        }
    }

    private func availableStatuses(for submission: FormSubmission) -> [FormSubmissionStatus] {
        if submission.formTitle == "Maintenance Request" {
            return [.submitted, .inProgress, .closed, .reopened]
        }
        return FormSubmissionStatus.allCases
    }

    private func closeoutNotesDraft(for submission: FormSubmission) -> String {
        closeoutNotesDrafts[submission.id] ?? submission.closeoutNotes ?? ""
    }

    private func canTransitionToStatus(_ status: FormSubmissionStatus, for submission: FormSubmission) -> Bool {
        if submission.formTitle == "Maintenance Request", status == .closed {
            return closeoutNotesDraft(for: submission).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
        return true
    }

    private var groupedSubmissions: [(formTitle: String, submissions: [FormSubmission])] {
        let filteredSubmissions = store.formSubmissions.filter { submission in
            guard let formTitleFilter else { return true }
            return submission.formTitle == formTitleFilter
        }
        let grouped = Dictionary(grouping: filteredSubmissions) { $0.formTitle }
        return grouped
            .map { (formTitle: $0.key, submissions: $0.value.sorted { $0.submittedAt > $1.submittedAt }) }
            .sorted { $0.formTitle.localizedCaseInsensitiveCompare($1.formTitle) == .orderedAscending }
    }

    @ViewBuilder
    private func submissionContent(_ submission: FormSubmission) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let siteNumber = submission.submittedBySiteNumber, siteNumber.isEmpty == false {
                Text("Linked site: \(siteNumber)")
                    .foregroundStyle(.secondary)
            }
            if let issueType = submissionAnswerValue(for: submission, fieldKey: "maintenance_issue_type"),
               issueType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Issue Type")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(issueType)
                }
            }
            let standardAnswers = submission.answers.filter { answer in
                let fieldKey = formFieldKey(for: submission, fieldID: answer.fieldID) ?? ""
                return fieldKey != "injured_additional_json" &&
                    fieldKey != "witness_additional_json" &&
                    fieldKey != "medical_professionals_additional_json" &&
                    fieldKey != "vehicle_incident_additional_drivers_json" &&
                    fieldKey != "property_damage_additional_types_json" &&
                    fieldKey != "maintenance_issue_title" &&
                    fieldKey != "maintenance_issue_type"
            }
            if standardAnswers.isEmpty == false {
                Divider()
                ForEach(standardAnswers) { answer in
                    if let label = formFieldLabel(for: submission, fieldID: answer.fieldID),
                       answer.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(displayValue(for: answer, in: submission))
                        }
                    }
                }
            }
            if let guestRegistration = submission.guestRegistration {
                Divider()
                Text("Guest: \(guestRegistration.guestName)")
                Text("Email: \(guestRegistration.guestEmail)")
                    .foregroundStyle(.secondary)
                Text("Date of birth: \(guestRegistration.guestDateOfBirth.formatted(date: .abbreviated, time: .omitted))")
                    .foregroundStyle(.secondary)
                if guestRegistration.guestDoesNotHaveVehicle {
                    Text("Guest does not have a vehicle.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Vehicle: \(guestRegistration.vehicleType) • \(guestRegistration.vehicleMake) \(guestRegistration.model)")
                        .foregroundStyle(.secondary)
                    if guestRegistration.modelNumber.isEmpty == false {
                        Text("Model number: \(guestRegistration.modelNumber)")
                            .foregroundStyle(.secondary)
                    }
                    Text("Plate: \(guestRegistration.plateState) \(guestRegistration.plateNumber)")
                        .foregroundStyle(.secondary)
                }
                Text("Stay: \(guestRegistration.arrivalDate.formatted(date: .abbreviated, time: .omitted)) - \(guestRegistration.departureDate.formatted(date: .abbreviated, time: .omitted))")
                    .foregroundStyle(.secondary)
                if let linkString = guestRegistration.accountCreationRegistrationLink,
                   let linkURL = URL(string: linkString) {
                    Link("Open guest account creation & registration link", destination: linkURL)
                }
            }
            if let witnessJSON = submission.answers.first(where: {
                formFieldKey(for: submission, fieldID: $0.fieldID) == "witness_additional_json"
            })?.value {
                let additionalWitnesses = incidentContacts(from: witnessJSON)
                if additionalWitnesses.isEmpty == false {
                    Divider()
                    Text("Additional Witnesses")
                        .font(.headline)
                    ForEach(additionalWitnesses) { witness in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(witness.name)
                            Text(witness.phone)
                                .foregroundStyle(.secondary)
                            Text(witness.email)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let injuredJSON = submission.answers.first(where: {
                formFieldKey(for: submission, fieldID: $0.fieldID) == "injured_additional_json"
            })?.value {
                let additionalInjuredPeople = incidentContacts(from: injuredJSON)
                if additionalInjuredPeople.isEmpty == false {
                    Divider()
                    Text("Additional Injured People")
                        .font(.headline)
                    ForEach(additionalInjuredPeople) { injured in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(injured.name)
                            Text(injured.phone)
                                .foregroundStyle(.secondary)
                            Text(injured.email)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let medicalProfessionalJSON = submission.answers.first(where: {
                formFieldKey(for: submission, fieldID: $0.fieldID) == "medical_professionals_additional_json"
            })?.value {
                let medicalProfessionals = incidentContacts(from: medicalProfessionalJSON)
                if medicalProfessionals.isEmpty == false {
                    Divider()
                    Text("Additional Medical Professionals")
                        .font(.headline)
                    ForEach(medicalProfessionals) { professional in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(professional.name)
                            Text(professional.phone)
                                .foregroundStyle(.secondary)
                            Text(professional.email)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let additionalDriversJSON = submission.answers.first(where: {
                formFieldKey(for: submission, fieldID: $0.fieldID) == "vehicle_incident_additional_drivers_json"
            })?.value,
               let data = additionalDriversJSON.data(using: .utf8),
               let drivers = try? JSONDecoder().decode([IncidentDriverEntry].self, from: data),
               drivers.isEmpty == false {
                Divider()
                Text("Additional Drivers")
                    .font(.headline)
                ForEach(drivers) { driver in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(driver.fullName)
                        Text(driver.address)
                            .foregroundStyle(.secondary)
                        Text("Identification: \(driver.identificationType == "Other" ? driver.otherIdentificationType : driver.identificationType)")
                            .foregroundStyle(.secondary)
                        Text("ID Number: \(driver.identificationNumber)")
                            .foregroundStyle(.secondary)
                        Text(driver.phone)
                            .foregroundStyle(.secondary)
                        Text(driver.email)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let additionalPropertyTypesJSON = submission.answers.first(where: {
                formFieldKey(for: submission, fieldID: $0.fieldID) == "property_damage_additional_types_json"
            })?.value,
               let data = additionalPropertyTypesJSON.data(using: .utf8),
               let propertyTypes = try? JSONDecoder().decode([IncidentPropertyTypeEntry].self, from: data),
               propertyTypes.isEmpty == false {
                Divider()
                Text("Additional Damaged Property Types")
                    .font(.headline)
                ForEach(propertyTypes) { propertyType in
                    Text(propertyType.propertyType == "Other" ? propertyType.otherPropertyType : propertyType.propertyType)
                }
            }
            if submission.photoData.isEmpty == false || submission.videoData.isEmpty == false {
                Divider()
                if submission.photoData.isEmpty == false {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(submission.photoData.enumerated()), id: \.offset) { _, data in
                                SaveableImageDataPreview(data: data, width: 110, height: 84)
                            }
                        }
                    }
                }
                if submission.videoData.isEmpty == false {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(submission.videoData.enumerated()), id: \.offset) { index, data in
                                if let url = temporaryVideoURL(for: data, fileName: "form-review-\(submission.id)-\(index)") {
                                    VideoAttachmentPreview(url: url, videoData: data, width: 110, height: 84)
                                }
                            }
                        }
                    }
                }
            }
            if submission.formTitle == "Maintenance Request" {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Close Request Notes")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField(
                        "Required before setting the request to Closed",
                        text: Binding(
                            get: { closeoutNotesDraft(for: submission) },
                            set: { newValue in
                                closeoutNotesDrafts[submission.id] = newValue
                                store.updateFormSubmissionCloseoutNotes(submission.id, notes: newValue)
                            }
                        ),
                        axis: .vertical
                    )
                    .lineLimit(3...6)

                    Menu {
                        Button("Choose From Library") {
                            closeoutMediaSubmissionID = submission.id
                            activeCloseoutAttachmentSource = .library
                        }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button("Take Photo") {
                                closeoutMediaSubmissionID = submission.id
                                activeCloseoutAttachmentSource = .cameraPhoto
                            }
                            Button("Record Video") {
                                closeoutMediaSubmissionID = submission.id
                                activeCloseoutAttachmentSource = .cameraVideo
                            }
                        }
                    } label: {
                        Label("Add Close Request Media", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)

                    if submission.closeoutPhotoData.isEmpty == false || submission.closeoutVideoData.isEmpty == false {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(submission.closeoutPhotoData.enumerated()), id: \.offset) { _, data in
                                    SaveableImageDataPreview(data: data, width: 100, height: 76)
                                }
                                ForEach(Array(submission.closeoutVideoData.enumerated()), id: \.offset) { index, data in
                                    if let url = temporaryVideoURL(for: data, fileName: "form-closeout-\(submission.id)-\(index)") {
                                        VideoAttachmentPreview(url: url, videoData: data, width: 100, height: 76)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("Submitted by \(submission.submittedByName)")
                Spacer()
                Text(submission.submittedAt, style: .date)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func submissionSummaryTitle(_ submission: FormSubmission) -> String {
        if let issueTitle = submissionAnswerValue(for: submission, fieldKey: "maintenance_issue_title"),
           issueTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            return issueTitle
        }
        if let guestRegistration = submission.guestRegistration {
            return guestRegistration.guestName
        }
        return submission.submittedByName
    }

    private func submissionHasMaintenanceFlag(_ submission: FormSubmission, fieldKey: String) -> Bool {
        guard submission.formTitle == "Maintenance Request" else { return false }
        return submissionAnswerValue(for: submission, fieldKey: fieldKey) == "true"
    }

    var body: some View {
        List {
            if groupedSubmissions.isEmpty {
                Text(formTitleFilter == nil ? "No submissions yet." : "No submissions yet for \(submissionsScreenTitle(for: formTitleFilter!)).")
                    .foregroundStyle(.secondary)
            }
            ForEach(groupedSubmissions, id: \.formTitle) { group in
                Section(group.formTitle) {
                    ForEach(group.submissions) { submission in
                        DisclosureGroup(
                            isExpanded: Binding(
                                get: { expandedSubmissionIDs.contains(submission.id) },
                                set: { isExpanded in
                                    if isExpanded {
                                        expandedSubmissionIDs.insert(submission.id)
                                    } else {
                                        expandedSubmissionIDs.remove(submission.id)
                                    }
                                }
                            )
                        ) {
                            submissionContent(submission)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(submissionSummaryTitle(submission))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    HStack(spacing: 8) {
                                        Menu {
                                            ForEach(availableStatuses(for: submission)) { status in
                                                Button(status.rawValue) {
                                                    store.updateFormSubmissionStatus(submission.id, status: status)
                                                }
                                                .disabled(canTransitionToStatus(status, for: submission) == false)
                                            }
                                        } label: {
                                            Text(submission.status.rawValue)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(submission.status.color)
                                        }
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(submission.status.color)
                                    }
                                }
                                Spacer()
                                HStack(spacing: 8) {
                                    if submissionHasMaintenanceFlag(submission, fieldKey: "maintenance_safety_issue") {
                                        Image(systemName: "xmark.shield.fill")
                                            .foregroundStyle(.yellow)
                                    }
                                    if submissionHasMaintenanceFlag(submission, fieldKey: "maintenance_urgent") {
                                        Image(systemName: "exclamationmark.shield.fill")
                                            .foregroundStyle(.red)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle(formTitleFilter == nil ? "Submissions" : submissionsScreenTitle(for: formTitleFilter!))
        .sheet(item: $activeCloseoutAttachmentSource) { source in
            switch source {
            case .library:
                LibraryMediaPicker(selectionLimit: 8, mode: .imagesAndVideos) { photos, videos in
                    if let submissionID = closeoutMediaSubmissionID {
                        store.appendFormSubmissionCloseoutMedia(submissionID, photoData: photos, videoData: videos)
                    }
                    activeCloseoutAttachmentSource = nil
                    closeoutMediaSubmissionID = nil
                }
            case .cameraPhoto:
                CameraCapturePicker(mode: .photo) { data in
                    if let submissionID = closeoutMediaSubmissionID {
                        store.appendFormSubmissionCloseoutMedia(submissionID, photoData: [data])
                    }
                    activeCloseoutAttachmentSource = nil
                    closeoutMediaSubmissionID = nil
                } onVideo: { _ in }
            case .cameraVideo:
                CameraCapturePicker(mode: .video) { _ in } onVideo: { data in
                    if let submissionID = closeoutMediaSubmissionID {
                        store.appendFormSubmissionCloseoutMedia(submissionID, videoData: [data])
                    }
                    activeCloseoutAttachmentSource = nil
                    closeoutMediaSubmissionID = nil
                }
            }
        }
    }
}

struct ToggleablePasswordField: View {
    let title: String
    @Binding var text: String
    @State private var isShowingPassword = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if isShowingPassword {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Button {
                isShowingPassword.toggle()
            } label: {
                Image(systemName: isShowingPassword ? "eye.slash" : "eye.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isShowingPassword ? "Hide password" : "Show password")
        }
    }
}

struct SignInView: View {
    @EnvironmentObject var store: AppStore
    @State private var selectedCampgroundCode = ""
    @State private var email = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var showMemberSignup = false
    @State private var showForgotPassword = false
    @State private var technicalAccessKey = ""
    @State private var technicalAccessStatusMessage: String?

    private var selectedCampground: Campground? {
        store.campgrounds.first(where: { $0.campCode == selectedCampgroundCode }) ?? store.campgrounds.first
    }

    var body: some View {
        Form {
            Section("Campground Sign In") {
                Picker("Campground", selection: Binding(
                    get: { selectedCampgroundCode.isEmpty ? (store.campgrounds.first?.campCode ?? "") : selectedCampgroundCode },
                    set: { selectedCampgroundCode = $0 }
                )) {
                    ForEach(store.campgrounds) { campground in
                        Text(campground.name).tag(campground.campCode)
                    }
                }
                .pickerStyle(.menu)

                TextField("Email address", text: $email)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                ToggleablePasswordField(title: "Password", text: $password)

                Button("Forgot my password?") {
                    showForgotPassword = true
                    errorMessage = nil
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)

                Button("Sign In") {
                    guard let selectedCampground else { return }
                    errorMessage = store.signIn(campground: selectedCampground, email: email, password: password)
                }
                .buttonStyle(.borderedProminent)
                .disabled(email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
            }

            if let selectedCampground, selectedCampground.isPrivateMembersOnly {
                Section("Need an account?") {
                    Button("Create Member Account") {
                        store.loadContentForAuthentication(campground: selectedCampground)
                        showMemberSignup = true
                    }
                    .buttonStyle(.bordered)
                }
            }

            Section("Explore") {
                Button("Explore Demo Campgrounds") {
                    store.isDemoMode = true
                    errorMessage = nil
                    technicalAccessStatusMessage = nil
                }
                .buttonStyle(.bordered)

                Text("Seeded demo campground accounts currently use the temporary password `CampVibeDemo!`.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("CampVibe Technical Access") {
                SecureField("Support license key", text: $technicalAccessKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button("Activate Technical Access") {
                    if store.activateCampVibeTechnicalAccess(with: technicalAccessKey) {
                        technicalAccessStatusMessage = "CampVibe technical access is now active on this device."
                        technicalAccessKey = ""
                        errorMessage = nil
                    } else {
                        technicalAccessStatusMessage = "That support license key is not valid."
                    }
                }
                .buttonStyle(.bordered)
                .disabled(technicalAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Text("CampVibe Technical Team can use a support license key to access any campground for setup and support.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let technicalAccessStatusMessage {
                    Text(technicalAccessStatusMessage)
                        .font(.caption)
                        .foregroundStyle(store.hasCampVibeTechnicalAccess ? Color.green : Color.secondary)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Campground Sign In")
        .sheet(isPresented: $showMemberSignup) {
            MemberSignupView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showForgotPassword) {
            if let selectedCampground {
                ForgotPasswordView(campground: selectedCampground, initialEmail: email)
                    .environmentObject(store)
            }
        }
        .onAppear {
            if selectedCampgroundCode.isEmpty {
                selectedCampgroundCode = store.currentCampground.campCode
            }
        }
    }
}

struct ForgotPasswordView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let campground: Campground
    let initialEmail: String

    @State private var email: String
    @State private var statusMessage: String?
    @State private var isSending = false

    init(campground: Campground, initialEmail: String) {
        self.campground = campground
        self.initialEmail = initialEmail
        _email = State(initialValue: initialEmail)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Reset Password") {
                    Text(campground.name)
                        .foregroundStyle(.secondary)

                    TextField("Email address", text: $email)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Text("If a valid campground account is found, a new random password will be generated and emailed to that address.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Forgot Password")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSending ? "Sending..." : "Send") {
                        isSending = true
                        Task {
                            let result = await store.requestPasswordReset(campground: campground, email: email)
                            await MainActor.run {
                                statusMessage = result
                                isSending = false
                            }
                        }
                    }
                    .disabled(isSending || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct PasswordChangeRequiredView: View {
    @EnvironmentObject var store: AppStore
    let email: String

    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Choose A New Password") {
                    Text(email)
                        .foregroundStyle(.secondary)

                    ToggleablePasswordField(title: "New password", text: $newPassword)
                    ToggleablePasswordField(title: "Confirm new password", text: $confirmPassword)

                    Text("Your temporary reset password was only for getting back in. Choose a new permanent password now.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Change Password")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        guard newPassword == confirmPassword else {
                            errorMessage = "The new passwords do not match."
                            return
                        }
                        errorMessage = store.completeRequiredPasswordChange(newPassword: newPassword)
                    }
                    .disabled(
                        newPassword.trimmingCharacters(in: .whitespacesAndNewlines).count < 8 ||
                        confirmPassword.trimmingCharacters(in: .whitespacesAndNewlines).count < 8
                    )
                }
            }
        }
    }
}

struct CreateCampgroundView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var campgroundName = ""
    @State private var licenseKey = ""
    @State private var isPrivateMembersOnly = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("New Campground") {
                    TextField("Campground name", text: $campgroundName)
                    TextField("License key", text: $licenseKey)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Toggle("Private Members Only Campground", isOn: $isPrivateMembersOnly)

                    Text("Enter a valid campground license key to create a new campground manually. License keys must start with S, M, L, or C.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Create Campground")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Create") {
                        errorMessage = store.createCampgroundManually(
                            name: campgroundName,
                            licenseKey: licenseKey,
                            isPrivateMembersOnly: isPrivateMembersOnly
                        )
                        if errorMessage == nil {
                            dismiss()
                        }
                    }
                    .disabled(
                        campgroundName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}

struct MemberSignupView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var email = ""
    @State private var dateOfBirth = Calendar.current.date(byAdding: .year, value: -21, to: Date()) ?? Date()
    @State private var guardianEmail = ""
    @State private var password = ""

    private var isUnder18Signup: Bool {
        store.age(for: dateOfBirth) < 18
    }

    private var matchingGuardianAccount: Camper? {
        store.guardianAccountForMinorSignup(email: guardianEmail)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("New Camper Account") {
                    TextField("Full name", text: $name)
                    TextField("Email", text: $email)
                        .textInputAutocapitalization(.never)
                    ToggleablePasswordField(title: "Password", text: $password)
                    DatePicker("Date of birth", selection: $dateOfBirth, in: ...Date(), displayedComponents: .date)
                }

                if isUnder18Signup {
                    Section("Parent/Guardian Account") {
                        TextField("Parent/guardian email", text: $guardianEmail)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        HStack(spacing: 10) {
                            if let matchingGuardianAccount {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Valid account found")
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(matchingGuardianAccount.name) • \(matchingGuardianAccount.emailAddress)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.red)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("No valid parent/guardian account found")
                                        .font(.subheadline.weight(.semibold))
                                    Text("Use the email from an adult campground account for this campground. The email can be public or hidden in the directory.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Member Sign Up")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Create") {
                        store.signUpCamperForCurrentCampground(
                            name: name,
                            email: email,
                            dateOfBirth: dateOfBirth,
                            guardianEmail: guardianEmail,
                            password: password
                        )
                        dismiss()
                    }
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        password.trimmingCharacters(in: .whitespacesAndNewlines).count < 8 ||
                        (isUnder18Signup && matchingGuardianAccount == nil)
                    )
                }
            }
        }
    }
}

// MARK: - Profile
struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openURL) private var openURL
    @State private var walletPass: PKPass?
    @State private var walletPassErrorMessage: String?
    @State private var isLoadingWalletPass = false
    @State private var isYourCampgroundsExpanded = false
    @State private var isDemoCampgroundExpanded = false
    @State private var isCampgroundLicenseExpanded = false
    @State private var isTechnicalAccessExpanded = false
    @State private var isProfileExpanded = false
    @State private var isRequiredProfileItemsExpanded = false
    @State private var isDigitalMemberIDExpanded = false
    @State private var isDirectoryVisibilityExpanded = false
    @State private var isContactDetailsExpanded = false
    @State private var isSocialProfilesExpanded = false
    @State private var isVehicleInfoExpanded = false
    @State private var isManagementToolsExpanded = false
    @State private var isFeatureControlsExpanded = false
    @State private var isCampgroundThemeExpanded = false
    @State private var isCampgroundBrandingExpanded = false
    @State private var isWalletPassSetupExpanded = false
    @State private var isCampgroundContactInfoExpanded = false
    @State private var isCampgroundBoundaryExpanded = false
    @State private var isCalendarAccessExpanded = false
    @State private var isNotificationSettingsExpanded = false
    @State private var isAppFeedbackExpanded = false
    @State private var isAccountExpanded = false
    @State private var technicalAccessInput = ""
    @State private var technicalAccessStatusMessage: String?
    @State private var showCreateCampgroundSheet = false
    @State private var activeDirectoryPhotoSource: UploadSourceChoice?
    @State private var activeCampgroundLogoSource: UploadSourceChoice?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                CollapsibleCardContainer(title: "Your Campgrounds", isExpanded: $isYourCampgroundsExpanded) {
                    if store.canCurrentUserSwitchCampgrounds {
                        Menu {
                            ForEach(store.campgrounds) { campground in
                                Button {
                                    store.switchCampground(to: campground)
                                } label: {
                                    if campground.id == store.currentCampground.id {
                                        Label(campground.name, systemImage: "checkmark")
                                    } else {
                                        Text(campground.name)
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(store.currentCampground.name)
                                        .foregroundStyle(.primary)
                                    Text("Camp Code: \(store.currentCampground.campCode)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.down.circle.fill")
                                    .foregroundStyle(.tint)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(.tint.opacity(0.10))
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.currentCampground.name)
                                    .foregroundStyle(.primary)
                                Text("Signed in to this campground")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.tint.opacity(0.10))
                        )
                    }
                }

                if store.isDemoMode {
                    CollapsibleCardContainer(title: "Demo Campground", isExpanded: $isDemoCampgroundExpanded) {
                        Text(store.demoModeSummary)
                            .foregroundStyle(.secondary)

                        Button {
                            store.joinCurrentCampground()
                        } label: {
                            Label("Join This Campground", systemImage: "person.badge.plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                CollapsibleCardContainer(title: "Campground License", isExpanded: $isCampgroundLicenseExpanded) {
                    HStack {
                        Text(store.currentCampground.license.status.rawValue)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(store.currentCampground.license.status.color.opacity(0.16))
                            .foregroundStyle(store.currentCampground.license.status.color)
                            .clipShape(Capsule())
                        Spacer()
                        Text(store.currentCampground.license.headline)
                            .foregroundStyle(.secondary)
                    }

                    Text(store.currentCampgroundLicenseSubtitle())
                        .foregroundStyle(.secondary)

                    if let seatLimit = store.currentCampground.license.seatLimit {
                        Text("License capacity: up to \(seatLimit) campground members.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let licenseKey = store.currentCampground.license.licenseKey, licenseKey.isEmpty == false {
                        Text("License key: \(licenseKey)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Text(store.currentCampgroundSiteLimitSubtitle())
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(store.currentCampground.license.status.userFacingSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if store.hasCampVibeTechnicalAccess {
                        LabeledProfileField(
                            label: "Campground License Key",
                            text: Binding(
                                get: { store.currentCampground.license.licenseKey ?? "" },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    store.updateCurrentCampgroundLicenseKey(newValue)
                                }
                            ),
                            placeholder: "S-..., M-..., L-..., or C-..."
                        )

                        if store.currentCampground.license.licenseKey?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().first == "C" {
                            LabeledProfileField(
                                label: "XL Campsite Limit",
                                text: Binding(
                                    get: {
                                        if let customSiteLimit = store.currentCampground.license.customSiteLimit {
                                            return String(customSiteLimit)
                                        }
                                        return ""
                                    },
                                    set: { newValue in
                                        guard store.isDemoMode == false else { return }
                                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                        store.updateCurrentCampgroundCustomSiteLimit(trimmed.isEmpty ? nil : Int(trimmed))
                                    }
                                ),
                                placeholder: "Custom number of campsites"
                            )

                            Text("XL campground licenses use a `C` key prefix and require CampVibe Technical Team to manually set the campsite limit.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if store.canCurrentUserManageBilling,
                       let portalURLString = store.currentCampground.license.billingPortalURL,
                       let portalURL = URL(string: portalURLString) {
                        Button {
                            openURL(portalURL)
                        } label: {
                            Label("Manage Billing", systemImage: "creditcard.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if store.hasCampVibeTechnicalAccess {
                    CollapsibleCardContainer(title: "CampVibe Technical Access", isExpanded: $isTechnicalAccessExpanded) {
                        HStack {
                            Text("Active")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.green.opacity(0.16))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                            Spacer()
                            Text("Setup & support unlocked")
                                .foregroundStyle(.secondary)
                        }

                        Text("CampVibe Technical Team access is active on this device. It can access any campground for setup and support, and it never creates a campground directory listing.")
                            .foregroundStyle(.secondary)

                        Button("Remove Technical Access", role: .destructive) {
                            store.revokeCampVibeTechnicalAccess()
                            technicalAccessInput = ""
                            technicalAccessStatusMessage = nil
                        }
                        .buttonStyle(.bordered)

                        if let technicalAccessStatusMessage {
                            Text(technicalAccessStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                }

                CollapsibleCardContainer(title: "Profile", isExpanded: $isProfileExpanded) {
                    HStack(spacing: 14) {
                        CamperAvatarView(camper: store.currentUser, isVisibleToDirectory: true)
                            .frame(width: 68, height: 68)
                        VStack(alignment: .leading) {
                            Text(store.currentUser.name)
                                .font(.title3.weight(.bold))
                            Text(store.currentUser.siteNumber.map { "Site \($0)" } ?? "No site assigned")
                                .foregroundStyle(.secondary)
                            Text("Date of birth stays private.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(store.currentUser.roles, id: \.self) { role in
                                RoleBadge(role: role)
                            }
                        }
                    }
                }

                CollapsibleCardContainer(title: "Required Profile Items", isExpanded: $isRequiredProfileItemsExpanded) {
                    Menu {
                        Button("Choose From Library") { activeDirectoryPhotoSource = .library }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button("Take Photo") { activeDirectoryPhotoSource = .cameraPhoto }
                        }
                    } label: {
                        Label("Choose Directory Photo", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.bordered)

                    DatePicker("Date of birth", selection: binding(\.dateOfBirth), in: ...Date(), displayedComponents: .date)

                    Text("Date of birth is required for every camper profile and is never visible in the directory.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if store.currentCampground.isPrivateMembersOnly && store.isFeatureEnabled(.digitalMemberIDCards) {
                    CollapsibleCardContainer(title: "Digital Member ID", isExpanded: $isDigitalMemberIDExpanded) {
                        DigitalMemberIDCard(
                            camper: store.currentUser,
                            memberNumber: store.digitalMemberIDNumber(for: store.currentUser),
                            badge: store.digitalMemberBadge(for: store.currentUser),
                            campgroundName: store.currentCampground.name,
                            campgroundLogoData: store.currentCampground.logoData
                        )

                        Button {
                            Task {
                                await addCurrentMemberCardToWallet()
                            }
                        } label: {
                            Label(isLoadingWalletPass ? "Preparing Wallet Pass..." : "Add to Apple Wallet", systemImage: "wallet.pass")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isLoadingWalletPass)

                        Text("Digital member ID cards are available only for Private Members Only campgrounds. To add one to Apple Wallet, this campground needs a signed Wallet pass endpoint configured.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if store.isFeatureEnabled(.directory) {
                    CollapsibleCardContainer(title: "Directory Visibility", isExpanded: $isDirectoryVisibilityExpanded) {
                        Toggle("Show my name in directory", isOn: binding(\.directoryVisible))
                            .disabled(store.isMinor(store.currentUser))
                        Toggle("Show my profile photo in directory", isOn: binding(\.profilePhotoVisibleInDirectory))
                            .disabled(store.isMinor(store.currentUser))
                        Text("Member ID photos are required on the profile, but you can hide the photo from other campers.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if store.isMinor(store.currentUser) {
                            Text("Directory visibility for under 18 campers is managed by a linked parent/guardian.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                CollapsibleCardContainer(title: "Contact Details", isExpanded: $isContactDetailsExpanded) {
                    ProfileFieldRow(title: "Phone Number", value: binding(\.phoneNumber), visibility: binding(\.phoneVisibleInDirectory), placeholder: "555-0100")
                    ProfileFieldRow(title: "Email Address", value: binding(\.emailAddress), visibility: binding(\.emailVisibleInDirectory), placeholder: "you@example.com")
                }

                CollapsibleCardContainer(title: "Social Profiles", isExpanded: $isSocialProfilesExpanded) {
                    ProfileFieldRow(title: "Facebook Username", value: binding(\.facebookUsername), visibility: binding(\.facebookVisibleInDirectory), placeholder: "facebookname")
                    ProfileFieldRow(title: "Instagram Username", value: binding(\.instagramUsername), visibility: binding(\.instagramVisibleInDirectory), placeholder: "instagramname")
                    ProfileFieldRow(title: "Snapchat Username", value: binding(\.snapchatUsername), visibility: binding(\.snapchatVisibleInDirectory), placeholder: "snapname")
                    ProfileFieldRow(title: "Bluesky Username", value: binding(\.blueskyUsername), visibility: binding(\.blueskyVisibleInDirectory), placeholder: "handle.bsky.social")
                    ProfileFieldRow(title: "X Username", value: binding(\.xUsername), visibility: binding(\.xVisibleInDirectory), placeholder: "xhandle")

                    Text("Each profile item can be shown or hidden separately in the directory.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                CollapsibleCardContainer(title: "Vehicle Info", isExpanded: $isVehicleInfoExpanded) {
                    VehicleEditor(
                        title: "Primary Vehicle",
                        vehicle: optionalVehicleBinding(\.vehicleInfo),
                        doesNotHaveVehicle: binding(\.doesNotHaveVehicle),
                        noVehicleLabel: "I do not have a vehicle",
                        showsColor: true
                    )
                    VehicleEditor(
                        title: "Camper Vehicle",
                        vehicle: optionalVehicleBinding(\.camperVehicleInfo),
                        doesNotHaveVehicle: binding(\.doesNotHaveCamperVehicle),
                        noVehicleLabel: "I do not have a camper vehicle",
                        showsColor: false
                    )
                }

                CollapsibleCardContainer(title: "Management Tools", isExpanded: $isManagementToolsExpanded) {
                    Label("Staff/Admin can remove campers from sites", systemImage: "person.crop.circle.badge.xmark")
                    Label("Park Ranger, Staff, and Admin can assign Moderator permissions", systemImage: "shield.fill")
                    Label("Admins can create and delete campgrounds", systemImage: "building.2.fill")

                    if store.hasCampgroundManagementAccess {
                        Button {
                            showCreateCampgroundSheet = true
                        } label: {
                            Label("Create Campground", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if store.canManageFeatureToggles {
                    CollapsibleCardContainer(title: "Feature Controls", isExpanded: $isFeatureControlsExpanded) {
                        NavigationLink {
                            FeatureControlsView()
                                .environmentObject(store)
                        } label: {
                            Label("Manage Global And Campground Features", systemImage: "switch.2")
                        }

                        Text("CampVibe employees can turn key app sections on or off globally and for the current campground.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                
                if store.hasCampgroundManagementAccess && store.isFeatureEnabled(.campgroundTheme) {
                    CollapsibleCardContainer(title: "Campground Theme", isExpanded: $isCampgroundThemeExpanded) {
                        Picker("Theme", selection: $store.selectedTheme) {
                            ForEach(CampTheme.allCases) { theme in
                                Text(theme.name).tag(theme)
                            }
                        }
                        .pickerStyle(.menu)
                        Text("Applies tint and accents across the app. Works in light and dark mode.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if store.currentCampground.isPrivateMembersOnly && store.hasCampgroundManagementAccess {
                    CollapsibleCardContainer(title: "Campground Member ID Branding", isExpanded: $isCampgroundBrandingExpanded) {
                        HStack(spacing: 14) {
                            CampgroundLogoPreview(data: store.currentCampground.logoData)
                                .frame(width: 72, height: 72)

                            VStack(alignment: .leading, spacing: 8) {
                                Menu {
                                    Button("Choose From Library") { activeCampgroundLogoSource = .library }
                                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                        Button("Take Photo") { activeCampgroundLogoSource = .cameraPhoto }
                                    }
                                } label: {
                                    Label("Choose Campground Logo", systemImage: "photo.on.rectangle")
                                }
                                .buttonStyle(.bordered)

                                if store.currentCampground.logoData != nil {
                                    Button("Remove Logo", role: .destructive) {
                                        guard store.isDemoMode == false else { return }
                                        store.currentCampground.logoData = nil
                                        store.syncCurrentCampground()
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }

                        Text("This logo appears on digital member ID cards for this private campground.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                }

                if store.currentCampground.isPrivateMembersOnly && store.hasCampVibeTechnicalAccess {
                    CollapsibleCardContainer(title: "Wallet Pass Setup", isExpanded: $isWalletPassSetupExpanded) {
                        LabeledProfileField(
                            label: "Wallet Pass URL Template",
                            text: Binding(
                                get: { store.currentCampground.walletPassURLTemplate ?? "" },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.currentCampground.walletPassURLTemplate = trimmed.isEmpty ? nil : trimmed
                                    store.syncCurrentCampground()
                                }
                            ),
                            placeholder: "https://example.com/passes/{campCode}/{memberNumber}.pkpass?name={name}"
                        )

                        Text("Use `{memberNumber}`, `{campCode}`, `{camperID}`, `{name}`, `{campgroundName}`, `{siteNumber}`, `{badge}`, or `{email}` in the URL template. The endpoint must return a signed `.pkpass` file.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if store.hasCampgroundManagementAccess {
                    CollapsibleCardContainer(title: "Campground Contact Info", isExpanded: $isCampgroundContactInfoExpanded) {
                        LabeledProfileField(
                            label: "Email Address",
                            text: Binding(
                                get: { store.currentCampground.email },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    store.currentCampground.email = newValue
                                    store.syncCurrentCampground()
                                }
                            ),
                            placeholder: "campground@example.com"
                        )

                        LabeledProfileField(
                            label: "Phone Number",
                            text: Binding(
                                get: { store.currentCampground.phoneNumber },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    store.currentCampground.phoneNumber = newValue
                                    store.syncCurrentCampground()
                                }
                            ),
                            placeholder: "(555) 010-0001"
                        )

                        LabeledProfileField(
                            label: "Physical Address",
                            text: Binding(
                                get: { store.currentCampground.physicalAddress },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    store.currentCampground.physicalAddress = newValue
                                    store.syncCurrentCampground()
                                }
                            ),
                            placeholder: "123 Camp Road, Town, ST ZIP"
                        )

                        LabeledProfileField(
                            label: "Website URL",
                            text: Binding(
                                get: { store.currentCampground.website },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    store.currentCampground.website = newValue
                                    store.syncCurrentCampground()
                                }
                            ),
                            placeholder: "www.example.com"
                        )

                        LabeledProfileField(
                            label: "Campground Latitude",
                            text: Binding(
                                get: {
                                    if let latitude = store.currentCampground.latitude {
                                        return String(format: "%.5f", latitude)
                                    }
                                    return ""
                                },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.currentCampground.latitude = trimmed.isEmpty ? nil : Double(trimmed)
                                    store.syncCurrentCampground()
                                }
                            ),
                            placeholder: "42.43078"
                        )

                        LabeledProfileField(
                            label: "Campground Longitude",
                            text: Binding(
                                get: {
                                    if let longitude = store.currentCampground.longitude {
                                        return String(format: "%.5f", longitude)
                                    }
                                    return ""
                                },
                                set: { newValue in
                                    guard store.isDemoMode == false else { return }
                                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.currentCampground.longitude = trimmed.isEmpty ? nil : Double(trimmed)
                                    store.syncCurrentCampground()
                                }
                            ),
                            placeholder: "-84.32071"
                        )

                        Text("These coordinates are used as the fallback center point when a full campground boundary polygon has not been set.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    CollapsibleCardContainer(title: "Campground Boundary", isExpanded: $isCampgroundBoundaryExpanded) {
                        CampgroundBoundaryEditorView()
                            .environmentObject(store)
                    }
                }

                CollapsibleCardContainer(title: "Calendar Access", isExpanded: $isCalendarAccessExpanded) {
                    Picker("Add Campground Events", selection: $store.calendarSyncMode) {
                        ForEach(CalendarEventSyncMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)

                    Text(store.calendarSyncMode.description)
                        .foregroundStyle(.secondary)

                    Text(store.calendarAccessStatusSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("When a campground event is linked to your calendar, changing that calendar event's availability can let CampVibe mirror your RSVP when iOS exposes that update.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                CollapsibleCardContainer(title: "Notification Settings", isExpanded: $isNotificationSettingsExpanded) {
                    Toggle("Push Notifications", isOn: $store.pushNotificationsEnabled)

                    Text("Turn push notifications on or off for lock screen, Notification Center, and banner delivery. In-app notifications will still appear in the Notifications section.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                CollapsibleCardContainer(title: "App Feedback", isExpanded: $isAppFeedbackExpanded) {
                    Text("Have an idea on how to make the app better? Let us know.")
                        .foregroundStyle(.secondary)

                    Button {
                        if let feedbackEmailURL {
                            openURL(feedbackEmailURL)
                        }
                    } label: {
                        HStack {
                            Label("appfeedback@campvibe.app", systemImage: "envelope.fill")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }

                CollapsibleCardContainer(title: "Account", isExpanded: $isAccountExpanded) {
                    if store.isDemoMode {
                        Text("You’re currently browsing demo campgrounds.")
                            .foregroundStyle(.secondary)
                    } else if store.hasCampVibeTechnicalAccess && store.isSignedIn == false {
                        Text("CampVibe technical access is active on this device.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Signed in as \(store.authenticatedEmail ?? store.currentUser.emailAddress)")
                            .foregroundStyle(.secondary)
                    }

                    Button(store.isDemoMode ? "Exit Demo Mode" : (store.hasCampVibeTechnicalAccess && store.isSignedIn == false ? "Remove Technical Access" : "Sign Out")) {
                        store.signOut()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding()
        }
        .navigationTitle("Profile")
        .sheet(isPresented: Binding(
            get: { walletPass != nil },
            set: { isPresented in
                if isPresented == false {
                    walletPass = nil
                }
            }
        )) {
            if let walletPass {
                WalletPassAddSheet(pass: walletPass)
            }
        }
        .alert("Apple Wallet", isPresented: Binding(
            get: { walletPassErrorMessage != nil },
            set: { isPresented in
                if isPresented == false {
                    walletPassErrorMessage = nil
                }
            }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(walletPassErrorMessage ?? "")
        }
        .sheet(isPresented: $showCreateCampgroundSheet) {
            CreateCampgroundView()
                .environmentObject(store)
        }
        .sheet(item: $activeDirectoryPhotoSource) { source in
            switch source {
            case .library:
                LibraryMediaPicker(selectionLimit: 1, mode: .imagesOnly) { photos, _ in
                    if let data = photos.first, store.isDemoMode == false {
                        store.currentUser.profilePhotoData = data
                        store.syncCurrentUser()
                    }
                    activeDirectoryPhotoSource = nil
                }
            case .cameraPhoto:
                CameraCapturePicker(mode: .photo) { data in
                    if store.isDemoMode == false {
                        store.currentUser.profilePhotoData = data
                        store.syncCurrentUser()
                    }
                    activeDirectoryPhotoSource = nil
                } onVideo: { _ in }
            case .cameraVideo:
                EmptyView()
            }
        }
        .sheet(item: $activeCampgroundLogoSource) { source in
            switch source {
            case .library:
                LibraryMediaPicker(selectionLimit: 1, mode: .imagesOnly) { photos, _ in
                    if let data = photos.first, store.isDemoMode == false {
                        store.currentCampground.logoData = data
                        store.syncCurrentCampground()
                    }
                    activeCampgroundLogoSource = nil
                }
            case .cameraPhoto:
                CameraCapturePicker(mode: .photo) { data in
                    if store.isDemoMode == false {
                        store.currentCampground.logoData = data
                        store.syncCurrentCampground()
                    }
                    activeCampgroundLogoSource = nil
                } onVideo: { _ in }
            case .cameraVideo:
                EmptyView()
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<Camper, Value>) -> Binding<Value> {
        Binding(
            get: { store.currentUser[keyPath: keyPath] },
            set: { newValue in
                guard store.isDemoMode == false else { return }
                store.currentUser[keyPath: keyPath] = newValue
                store.syncCurrentUser()
            }
        )
    }

    private func optionalVehicleBinding(_ keyPath: WritableKeyPath<Camper, VehicleInfo?>) -> Binding<VehicleInfo?> {
        Binding(
            get: { store.currentUser[keyPath: keyPath] },
            set: { newValue in
                guard store.isDemoMode == false else { return }
                store.currentUser[keyPath: keyPath] = newValue?.isEmpty == true ? nil : newValue
                store.syncCurrentUser()
            }
        )
    }

    private var feedbackEmailURL: URL? {
        let subject = "CampVibe App Feedback"
        guard let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return URL(string: "mailto:appfeedback@campvibe.app")
        }
        return URL(string: "mailto:appfeedback@campvibe.app?subject=\(encodedSubject)")
    }

    @MainActor
    private func addCurrentMemberCardToWallet() async {
        isLoadingWalletPass = true
        defer { isLoadingWalletPass = false }

        do {
            walletPass = try await store.fetchWalletPass(for: store.currentUser)
        } catch {
            walletPassErrorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct ProfileFieldRow: View {
    let title: String
    @Binding var value: String
    @Binding var visibility: Bool
    let placeholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(placeholder, text: $value)
                .textInputAutocapitalization(.never)
            Toggle("Visible in directory", isOn: $visibility)
                .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .overlay(alignment: .topLeading) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .offset(y: -18)
        }
        .padding(.top, 18)
    }
}

struct VehicleEditor: View {
    let title: String
    @Binding var vehicle: VehicleInfo?
    @Binding var doesNotHaveVehicle: Bool
    let noVehicleLabel: String
    let showsColor: Bool

    private var vehicleBinding: Binding<VehicleInfo> {
        Binding(
            get: { vehicle ?? VehicleInfo(make: "", model: "", color: "", licensePlate: "", licensePlateState: "") },
            set: { newValue in
                vehicle = newValue.isEmpty ? nil : newValue
            }
        )
    }

    private func fieldBinding(_ keyPath: WritableKeyPath<VehicleInfo, String>) -> Binding<String> {
        Binding(
            get: { vehicleBinding.wrappedValue[keyPath: keyPath] },
            set: { newValue in
                var updatedVehicle = vehicleBinding.wrappedValue
                updatedVehicle[keyPath: keyPath] = newValue
                vehicleBinding.wrappedValue = updatedVehicle
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Toggle(noVehicleLabel, isOn: $doesNotHaveVehicle)
                .onChange(of: doesNotHaveVehicle) { _, newValue in
                    if newValue {
                        vehicle = nil
                    }
                }

            if doesNotHaveVehicle == false {
                LabeledProfileField(label: "Make", text: fieldBinding(\.make), placeholder: "Vehicle make")
                LabeledProfileField(label: "Model", text: fieldBinding(\.model), placeholder: "Vehicle model")
                if showsColor {
                    LabeledProfileField(label: "Color", text: fieldBinding(\.color), placeholder: "Vehicle color")
                }
                LabeledProfileField(label: "License Plate", text: fieldBinding(\.licensePlate), placeholder: "Plate number")
                LabeledProfileField(label: "License Plate State", text: fieldBinding(\.licensePlateState), placeholder: "State / province")
            }
        }
    }
}

struct LabeledProfileField: View {
    let label: String
    @Binding var text: String
    let placeholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
        }
    }
}

struct CampgroundBoundaryEditorView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var locationCoordinator = CurrentLocationCoordinator()
    @State private var latitudeText = ""
    @State private var longitudeText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledProfileField(label: "Boundary Point Latitude", text: $latitudeText, placeholder: "42.43078")
            LabeledProfileField(label: "Boundary Point Longitude", text: $longitudeText, placeholder: "-84.32071")

            HStack {
                Button("Use Current Location") {
                    locationCoordinator.requestCurrentLocation()
                }
                .buttonStyle(.bordered)

                Button {
                    guard store.isDemoMode == false,
                          let latitude = Double(latitudeText.trimmingCharacters(in: .whitespacesAndNewlines)),
                          let longitude = Double(longitudeText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
                    store.currentCampground.boundaryPoints.append(
                        CampgroundBoundaryPoint(latitude: latitude, longitude: longitude)
                    )
                    store.syncCurrentCampground()
                    latitudeText = ""
                    longitudeText = ""
                } label: {
                    Label("Add Boundary Point", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
            }

            if let error = locationCoordinator.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if store.currentCampground.boundaryPoints.isEmpty {
                Text("No boundary points yet. Add at least 3 points to draw a real campground boundary polygon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(store.currentCampground.boundaryPoints.enumerated()), id: \.element.id) { index, point in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Point \(index + 1)")
                                .font(.subheadline.weight(.semibold))
                            Text(String(format: "%.6f, %.6f", point.latitude, point.longitude))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove", role: .destructive) {
                            guard store.isDemoMode == false else { return }
                            store.currentCampground.boundaryPoints.removeAll { $0.id == point.id }
                            store.syncCurrentCampground()
                        }
                        .buttonStyle(.borderless)
                    }
                    if index < store.currentCampground.boundaryPoints.count - 1 {
                        Divider()
                    }
                }

                Button("Clear Boundary", role: .destructive) {
                    guard store.isDemoMode == false else { return }
                    store.currentCampground.boundaryPoints = []
                    store.syncCurrentCampground()
                }
                .buttonStyle(.bordered)
            }

            Text(store.currentCampground.boundaryPoints.count >= 3
                 ? "This campground is using a polygon boundary for in-campground checks and map overlays."
                 : "Until 3 or more boundary points are added, CampVibe falls back to the campground center and radius.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onReceive(locationCoordinator.$latestCoordinate.compactMap { $0 }) { coordinate in
            latitudeText = String(format: "%.6f", coordinate.latitude)
            longitudeText = String(format: "%.6f", coordinate.longitude)
        }
    }
}

struct DigitalMemberIDCard: View {
    let camper: Camper
    let memberNumber: String
    let badge: String?
    let campgroundName: String
    let campgroundLogoData: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                HStack(spacing: 8) {
                    CampgroundLogoPreview(data: campgroundLogoData)
                        .frame(width: 30, height: 30)
                    Text(campgroundName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label(camper.siteNumber.map { "Site \($0)" } ?? "No site assigned", systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 12) {
                CamperAvatarView(camper: camper, isVisibleToDirectory: true)
                    .frame(width: 72, height: 72)

                VStack(alignment: .leading, spacing: 6) {
                    Text(camper.name)
                        .font(.headline)
                    Text(memberNumber)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                    if let badge {
                        Image(badgeAssetName(for: badge))
                            .resizable()
                            .scaledToFit()
                            .frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                Spacer()
            }

        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.18), Color(.tertiarySystemBackground)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
    }

    private func badgeAssetName(for badge: String) -> String {
        switch badge {
        case "Under 18":
            return "Under 18 Badge"
        case "Over Under":
            return "Over Under Badge"
        default:
            return "Over 21 Badge"
        }
    }
}

struct CampgroundLogoPreview: View {
    let data: Data?

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.tint.opacity(0.14))
                    Image(systemName: "building.2.crop.circle")
                        .font(.title3)
                        .foregroundStyle(.tint)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct WalletPassAddSheet: UIViewControllerRepresentable {
    let pass: PKPass

    func makeUIViewController(context: Context) -> UIViewController {
        guard let controller = PKAddPassesViewController(pass: pass) else {
            return UIViewController()
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) { }
}

struct OpenCampVibeSectionIntent: AppIntent {
    static var title: LocalizedStringResource = "Open CampVibe Section"
    static var description = IntentDescription("Open a CampVibe tab or major app section with Siri or Shortcuts.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Section")
    var section: CampVibeShortcutSection

    func perform() async throws -> some IntentResult & ProvidesDialog {
        Task { @MainActor in
            AppStore.shared.openShortcutSection(section)
        }
        return .result(dialog: IntentDialog("Opening \(section.rawValue)."))
    }
}

struct CampVibeAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        return [
            AppShortcut(
                intent: OpenCampVibeSectionIntent(),
                phrases: [
                    "Open \(\.$section) in \(.applicationName)",
                    "Show \(\.$section) in \(.applicationName)",
                    "Go to \(\.$section) in \(.applicationName)"
                ],
                shortTitle: "Open Section",
                systemImageName: "sparkles"
            )
        ]
    }
}
