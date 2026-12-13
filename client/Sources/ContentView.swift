import SwiftUI
import HealthKit

/// Model describing the dashboard banner shown when the app is paired with a backend
/// but cannot currently connect.
struct BackendConnectionBannerModel: Equatable, Sendable {
    enum Severity: Equatable, Sendable {
        case error
        case warning
    }

    let severity: Severity
    let title: String
    let detail: String
    let canRetry: Bool
}

/// Verified server connection status displayed on the front page.
///
/// Never reports `.connected` solely from a cached URL in `UserDefaults`: requires a non-empty
/// API key and a live `200 OK` from `/api/v1/ping`.
enum ServerConnectionStatus: Equatable, Sendable {
    case invalidURL
    case discovering
    case missingApiKey(URL)
    case checking(URL)
    case connected(URL)
    case unauthorized(URL)
    case unreachable(URL, String)

    /// Resolves states that can be determined synchronously before making a network call.
    static func preliminary(
        overrideRaw: String,
        discovered: URL?,
        apiKey: String
    ) -> (status: ServerConnectionStatus?, urlToProbe: URL?) {
        guard let resolved = ServerResolver.resolve(override: overrideRaw, discovered: discovered) else {
            let status: ServerConnectionStatus = ServerResolver.overrideIsInvalid(overrideRaw)
                ? .invalidURL
                : .discovering
            return (status, nil)
        }
        if apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (.missingApiKey(resolved), nil)
        }
        return (nil, resolved)
    }

    static func from(pingResult: SyncEngine.PingResult, url: URL) -> ServerConnectionStatus {
        switch pingResult {
        case .ok:
            return .connected(url)
        case .unauthorized:
            return .unauthorized(url)
        case .serverError(let code):
            return .unreachable(url, "Server returned HTTP \(code).")
        case .unreachable(let reason):
            return .unreachable(url, reason)
        }
    }

    var canInitiateSync: Bool {
        switch self {
        case .connected, .checking, .unreachable:
            return true
        case .invalidURL, .discovering, .missingApiKey, .unauthorized:
            return false
        }
    }

    /// Returns a dashboard error/warning banner model when the app is paired with a backend
    /// but has no live connection. Returns `nil` for unpaired local-only users and while
    /// connected or actively probing.
    func connectionErrorBanner(
        isPairedWithBackend: Bool,
        discoveryTimedOut: Bool = true
    ) -> BackendConnectionBannerModel? {
        guard isPairedWithBackend else { return nil }
        switch self {
        case .connected, .checking:
            return nil
        case .unreachable(let url, let reason):
            let host = Self.displayHost(for: url)
            let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail: String
            if !host.isEmpty && !trimmedReason.isEmpty {
                detail = "Could not reach \(host). \(trimmedReason)"
            } else if !trimmedReason.isEmpty {
                detail = trimmedReason
            } else if !host.isEmpty {
                detail = "Could not reach \(host). Check your network or server status."
            } else {
                detail = "Check your network connection or server status."
            }
            return BackendConnectionBannerModel(
                severity: .error,
                title: "No server connection",
                detail: detail,
                canRetry: true
            )
        case .discovering:
            guard discoveryTimedOut else { return nil }
            return BackendConnectionBannerModel(
                severity: .error,
                title: "No server connection",
                detail: "Your paired server isn't reachable on this network.",
                canRetry: true
            )
        case .unauthorized(let url):
            let host = Self.displayHost(for: url)
            return BackendConnectionBannerModel(
                severity: .warning,
                title: "Server authentication failed",
                detail: "Your API key was rejected by \(host.isEmpty ? "the server" : host). Update it in Settings.",
                canRetry: false
            )
        case .missingApiKey(let url):
            let host = Self.displayHost(for: url)
            return BackendConnectionBannerModel(
                severity: .warning,
                title: "Server pairing incomplete",
                detail: host.isEmpty
                    ? "Add your server API key in Settings to connect."
                    : "Add the API key for \(host) in Settings to connect.",
                canRetry: false
            )
        case .invalidURL:
            return BackendConnectionBannerModel(
                severity: .error,
                title: "Invalid server URL",
                detail: "Check your server address in Settings to reconnect.",
                canRetry: false
            )
        }
    }

    private static func displayHost(for url: URL) -> String {
        guard let host = url.host, !host.isEmpty else { return "" }
        if let port = url.port {
            return "\(host):\(port)"
        }
        return host
    }
}

private enum ContentRoute: Hashable {
    case settings
}

private struct AutoSyncRequest: Equatable {
    let id: UUID
    let serverURL: URL
    let apiKey: String
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var healthStoreManager: HealthStoreManager
    @EnvironmentObject var serverDiscoveryManager: ServerDiscoveryManager
    @EnvironmentObject var syncEngine: SyncEngine
    @EnvironmentObject var extensionStore: ExtensionStore
    @EnvironmentObject var designSystem: DesignSystemStore
    @AppStorage("customServerURL") private var customServerURL = ""
    @AppStorage("cardCollapsed_server") private var isServerCardCollapsed = false
    @AppStorage(DashboardCardPreferences.modeStorageKey) private var deckModeRaw = DashboardDeckMode.all.rawValue
    @AppStorage(DashboardCardPreferences.selectedStorageKey) private var selectedCardsRaw = DashboardCardPreferences.defaultSelectedRaw
    @AppStorage(DashboardCardPreferences.orderStorageKey) private var cardOrderRaw = DashboardCardPreferences.defaultOrderRaw

    @StateObject private var vitalsStore = HealthVitalsStore()
    @State private var showSplash = true
    @State private var isShowingCardPicker = false
    private static let discoveryBannerGraceNanoseconds: UInt64 = 3_000_000_000

    @State private var connectionStatus: ServerConnectionStatus = .discovering
    @State private var connectionCheckTask: Task<Void, Never>?
    @State private var connectionCheckGuard = FetchGenerationGuard()
    @State private var hasApprovedServer = !ServerResolver.approvedServers().isEmpty
    @State private var discoveryTimedOut = false
    @State private var discoveryGraceTask: Task<Void, Never>?
    @State private var pendingAutoSync: AutoSyncRequest?
    @State private var lastConnectionRefreshAt: Date?
    @State private var lastConnectionRefreshOrigin: String?

    private var cardPreferencesBinding: Binding<DashboardCardPreferences> {
        Binding(
            get: {
                DashboardCardPreferences(
                    modeRaw: deckModeRaw,
                    selectedRaw: selectedCardsRaw,
                    orderRaw: cardOrderRaw
                )
            },
            set: { updated in
                deckModeRaw = updated.modeRawValue
                selectedCardsRaw = updated.selectedRawValue
                cardOrderRaw = updated.orderRawValue
            }
        )
    }

    private var hasCustomServerInput: Bool {
        !customServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isPairedWithBackend: Bool {
        hasCustomServerInput || hasApprovedServer
    }

    private var activeConnectionErrorBanner: BackendConnectionBannerModel? {
        connectionStatus.connectionErrorBanner(
            isPairedWithBackend: isPairedWithBackend,
            discoveryTimedOut: discoveryTimedOut
        )
    }

    var body: some View {
        let cardPrefs = cardPreferencesBinding.wrappedValue
        let visibleCards = cardPrefs.visibleCards

        ZStack {
            NavigationStack {
                ZStack {
                    AppTheme.Colors.groupedBackground
                        .ignoresSafeArea()

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: AppTheme.Layout.cardStackSpacing) {
                            DashboardDeckControlBar(
                                preferences: cardPreferencesBinding,
                                onOpenPicker: { isShowingCardPicker = true }
                            )
                            .padding(.horizontal, AppTheme.Layout.screenHorizontalPadding)

                            if visibleCards.isEmpty && extensionStore.renderableExtensions.isEmpty {
                                emptyCustomDeckCard
                                    .padding(.horizontal, AppTheme.Layout.screenHorizontalPadding)
                            } else {
                                ForEach(visibleCards) { cardKind in
                                    dashboardCardView(for: cardKind)
                                        .padding(.horizontal, AppTheme.Layout.screenHorizontalPadding)
                                }
                                ForEach(extensionStore.renderableExtensions) { ext in
                                    extensionCardView(for: ext)
                                        .padding(.horizontal, AppTheme.Layout.screenHorizontalPadding)
                                }
                            }

                            if !healthStoreManager.isAuthorized {
                                primaryActionButton(
                                    title: "Grant Health Access",
                                    systemImage: "heart.fill",
                                    tint: AppTheme.Colors.teal
                                ) {
                                    healthStoreManager.requestAuthorization()
                                }
                                .padding(.horizontal, AppTheme.Layout.screenHorizontalPadding)
                            }
                        }
                        .padding(.top, 12)
                        .padding(.bottom, 28)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        pinnedHeaderBar(isCustomDeck: cardPrefs.mode == .custom)
                    }
                }
                .navigationTitle("")
                .navigationBarHidden(true)
                .navigationDestination(for: ContentRoute.self) { route in
                    switch route {
                    case .settings:
                        SettingsView()
                    }
                }
                .sheet(isPresented: $isShowingCardPicker) {
                    DashboardCardPickerSheet(
                        preferences: cardPreferencesBinding,
                        extensionStore: extensionStore
                    )
                    .presentationDetents([.medium, .large])
                }
                .task {
                    healthStoreManager.refreshAuthorizationIfNeeded()
                    vitalsStore.refreshIfNeeded(
                        healthStore: healthStoreManager.healthStore,
                        isAuthorized: healthStoreManager.isAuthorized
                    )
                }
                .onAppear {
                    syncDiscoveryWithOverride()
                    refreshConnectionStatus()
                    syncPairingAndDiscoveryGraceState()
                }
                .onChange(of: connectionStatus) { _, _ in
                    syncPairingAndDiscoveryGraceState()
                }
                .onChange(of: customServerURL) {
                    syncDiscoveryWithOverride()
                    refreshConnectionStatus(force: true)
                    syncPairingAndDiscoveryGraceState()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        syncDiscoveryWithOverride()
                        healthStoreManager.refreshAuthorizationIfNeeded()
                        vitalsStore.refreshIfNeeded(
                            healthStore: healthStoreManager.healthStore,
                            isAuthorized: healthStoreManager.isAuthorized
                        )
                        refreshConnectionStatus()
                        syncPairingAndDiscoveryGraceState()
                    case .background:
                        serverDiscoveryManager.stopDiscovery()
                        vitalsStore.cancel()
                        extensionStore.cancel()
                        cancelConnectionCheck()
                        cancelDiscoveryGraceTimer()
                        BackgroundSyncManager.shared.scheduleAppRefresh()
                        BackgroundSyncManager.shared.scheduleProcessing()
                    default:
                        break
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .ownSomaCredentialsDidChange)) { _ in
                    refreshConnectionStatus(force: true)
                    syncPairingAndDiscoveryGraceState()
                }
                .onReceive(NotificationCenter.default.publisher(for: .ownSomaServerTrustDidChange)) { _ in
                    refreshConnectionStatus(force: true)
                    syncPairingAndDiscoveryGraceState()
                }
                .onChange(of: healthStoreManager.isAuthorized) { _, authorized in
                    if authorized {
                        vitalsStore.refresh(
                            healthStore: healthStoreManager.healthStore,
                            isAuthorized: true
                        )
                    }
                }
                .onChange(of: serverDiscoveryManager.activeServerURL) { _, newURL in
                    refreshConnectionStatus(autoSyncIfConnected: newURL != nil, force: true)
                    syncPairingAndDiscoveryGraceState()
                }
                .alert("New Server Discovered", isPresented: Binding(
                    get: { serverDiscoveryManager.pendingApprovalURL != nil },
                    set: { if !$0 { serverDiscoveryManager.pendingApprovalURL = nil } }
                )) {
                    Button("Approve") {
                        serverDiscoveryManager.approvePendingServer()
                        syncPairingAndDiscoveryGraceState()
                    }
                    Button("Decline", role: .cancel) {
                        serverDiscoveryManager.pendingApprovalURL = nil
                    }
                } message: {
                    if let url = serverDiscoveryManager.pendingApprovalURL {
                        Text("Would you like to connect and sync with \(url.absoluteString)?")
                    } else {
                        Text("Would you like to connect to this new server?")
                    }
                }
            }

            if showSplash {
                SplashScreenView(isReady: !vitalsStore.isLoading) {
                    showSplash = false
                }
                .zIndex(1)
            }
        }
    }

    // MARK: - Pairing & Discovery Grace

    private func syncDiscoveryWithOverride() {
        if hasCustomServerInput {
            serverDiscoveryManager.stopDiscovery()
            if serverDiscoveryManager.activeServerURL != nil {
                serverDiscoveryManager.activeServerURL = nil
            }
        } else {
            serverDiscoveryManager.startDiscovery()
        }
    }

    private func cancelDiscoveryGraceTimer() {
        discoveryGraceTask?.cancel()
        discoveryGraceTask = nil
        discoveryTimedOut = false
    }

    private func syncPairingAndDiscoveryGraceState() {
        hasApprovedServer = !ServerResolver.approvedServers().isEmpty
        if connectionStatus == .discovering && isPairedWithBackend {
            guard !discoveryTimedOut, discoveryGraceTask == nil else { return }
            discoveryGraceTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.discoveryBannerGraceNanoseconds)
                guard !Task.isCancelled else { return }
                discoveryGraceTask = nil
                if connectionStatus == .discovering && isPairedWithBackend {
                    withAnimation(AppTheme.Animations.collapse) {
                        discoveryTimedOut = true
                    }
                }
            }
        } else {
            cancelDiscoveryGraceTimer()
        }
    }

    private func retryBackendConnection() {
        if connectionStatus == .discovering {
            cancelDiscoveryGraceTimer()
            serverDiscoveryManager.stopDiscovery()
            syncDiscoveryWithOverride()
            syncPairingAndDiscoveryGraceState()
        } else {
            syncDiscoveryWithOverride()
            refreshConnectionStatus(force: true)
        }
    }

    private func backendConnectionErrorBanner(_ model: BackendConnectionBannerModel) -> some View {
        let activeDesign = designSystem.activeDesign
        let isTerminal = activeDesign == .archivalTerminal
        let fontDesign = AppTheme.Typography.fontDesign(for: activeDesign)
        let accent = model.severity == .error ? AppTheme.Colors.coral : AppTheme.Colors.ochre
        let accentText = model.severity == .error ? AppTheme.Colors.coralText : AppTheme.Colors.ochreText
        let iconName = model.severity == .error ? "wifi.exclamationmark" : "exclamationmark.triangle.fill"
        let actionCornerRadius: CGFloat = isTerminal ? 3 : 7

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: iconName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(accentText)
                        .accessibilityHidden(true)

                    Text(isTerminal ? model.title.uppercased() : model.title)
                        .font(.system(size: isTerminal ? 11.5 : 13, weight: .semibold, design: fontDesign))
                        .tracking(isTerminal ? 0.7 : 0)
                        .foregroundColor(accentText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        if model.canRetry {
                            Button {
                                retryBackendConnection()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(isTerminal ? "RETRY" : "Retry")
                                        .font(.system(size: isTerminal ? 10.5 : 12, weight: .semibold, design: isTerminal ? .monospaced : .default))
                                }
                                .foregroundColor(AppTheme.Colors.boneOnAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(accent)
                                .clipShape(RoundedRectangle(cornerRadius: actionCornerRadius, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .accessibilityLabel("Retry server connection")
                        }

                        NavigationLink(value: ContentRoute.settings) {
                            HStack(spacing: 4) {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(isTerminal ? "SETTINGS" : "Settings")
                                    .font(.system(size: isTerminal ? 10.5 : 12, weight: .semibold, design: isTerminal ? .monospaced : .default))
                            }
                            .foregroundColor(accentText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(AppTheme.Colors.cardSurface.opacity(0.9))
                            .clipShape(RoundedRectangle(cornerRadius: actionCornerRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: actionCornerRadius, style: .continuous)
                                    .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .fixedSize()
                        .accessibilityLabel("Open Server Settings")
                    }
                }

                Text(model.detail)
                    .font(.system(size: isTerminal ? 11 : 12.5, weight: .regular, design: isTerminal ? .monospaced : .default))
                    .foregroundColor(AppTheme.Colors.inkPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, AppTheme.Layout.screenHorizontalPadding)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(accent.opacity(isTerminal ? 0.14 : 0.11))

            Rectangle()
                .fill(accent.opacity(0.45))
                .frame(height: 1)
        }
        .background(AppTheme.Colors.groupedBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("backendConnectionErrorBanner")
    }

    // MARK: - Subviews

    private func refreshExtensionsIfPossible() {
        let apiKey = ServerResolver.loadApiKey()
        guard let url = ServerResolver.resolve(override: customServerURL, discovered: serverDiscoveryManager.activeServerURL),
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        extensionStore.triggerRefresh(serverURL: url, apiKey: apiKey, syncEngine: syncEngine)
    }

    @ViewBuilder
    private func extensionCardView(for ext: ExtensionDescriptor) -> some View {
        switch ext.id {
        case "dexa":
            if let summary = extensionStore.dexaSummary {
                DexaBodyCompositionCardView(
                    summary: summary,
                    detectedBodyProfile: vitalsStore.gait?.detectedBodyProfile ?? .empty
                )
            }
        case "blood-tests":
            if let summary = extensionStore.bloodTestsSummary {
                BiomarkerTrackerCardView(
                    summary: summary,
                    extensionStore: extensionStore,
                    onRefreshRequested: { refreshExtensionsIfPossible() }
                )
            }
        case "nutrition":
            if let summary = extensionStore.nutritionSummary {
                NutritionCardView(summary: summary) { payload in
                    let apiKey = ServerResolver.loadApiKey()
                    guard let url = ServerResolver.resolve(override: customServerURL, discovered: serverDiscoveryManager.activeServerURL) else {
                        return false
                    }
                    return await extensionStore.quickLogMeal(
                        serverURL: url,
                        apiKey: apiKey,
                        syncEngine: syncEngine,
                        request: payload
                    )
                }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func dashboardCardView(for kind: DashboardCardKind) -> some View {
        switch kind {
        case .serverConnection:
            serverConnectionCard
        case .syncHistory:
            DashboardView()
        case .heartRate, .sleep, .overnightVitals, .readiness, .energy, .cardioFitness, .gaitBiomechanics:
            IsolatedVitalCardView(
                kind: kind,
                vitalsStore: vitalsStore,
                healthStore: healthStoreManager.healthStore,
                isAuthorized: healthStoreManager.isAuthorized,
                dexaBodyFatPercent: extensionStore.dexaSummary?.biaCalibration?.calibratedFatPct
                    ?? extensionStore.dexaSummary?.latest?.fatPct
            )
        }
    }

    private var headerProvenanceLine: String {
        var sources: [String] = []
        if healthStoreManager.isAuthorized {
            sources.append("Health")
        }
        for ext in extensionStore.renderableExtensions {
            let label = ext.displayName
            if !sources.contains(label) {
                sources.append(label)
            }
        }

        switch connectionStatus {
        case .connected:
            if sources.isEmpty {
                return "Synced · Local"
            }
            return (["Synced"] + sources).joined(separator: " · ")
        case .checking:
            return "Connecting…"
        case .discovering:
            return (discoveryTimedOut && isPairedWithBackend)
                ? "Server offline"
                : "Searching local network…"
        case .missingApiKey:
            return "API key required"
        case .unauthorized:
            return "Auth required"
        case .unreachable:
            return "Server offline"
        case .invalidURL:
            return "Invalid server URL"
        }
    }

    private var dayOfYearNumber: Int {
        Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
    }

    private var emptyCustomDeckCard: some View {
        let fontDesign = AppTheme.Typography.fontDesign(for: designSystem.activeDesign)

        return VStack(spacing: 12) {
            Image(systemName: "rectangle.stack.badge.plus")
                .font(.system(size: 28, weight: .semibold))
                .foregroundColor(AppTheme.Colors.tealText)

            Text("No Cards Selected")
                .font(.system(.headline, design: fontDesign))
                .foregroundColor(AppTheme.Colors.inkPrimary)

            Text("Choose which health and sync cards appear in My Cards, or switch back to All Cards.")
                .font(.subheadline)
                .foregroundColor(AppTheme.Colors.inkSecondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                DesignActionButton(title: "Choose Cards", isPrimary: true) {
                    isShowingCardPicker = true
                }

                DesignActionButton(title: "Show All Cards", isPrimary: false) {
                    withAnimation(AppTheme.Animations.collapse) {
                        deckModeRaw = DashboardDeckMode.all.rawValue
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(AppTheme.Colors.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Layout.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Layout.cardCornerRadius, style: .continuous)
                .strokeBorder(AppTheme.Colors.cardBorder, lineWidth: 1)
        )
        .shadow(
            color: AppTheme.Colors.cardShadow,
            radius: designSystem.activeDesign == .archivalTerminal ? 0 : 8,
            x: 0,
            y: designSystem.activeDesign == .archivalTerminal ? 0 : 3
        )
    }

    private func pinnedHeaderBar(isCustomDeck: Bool) -> some View {
        let activeDesign = designSystem.activeDesign
        let isTerminal = activeDesign == .archivalTerminal
        let buttonSize: CGFloat = 34
        let buttonRadius: CGFloat = isTerminal ? 3 : buttonSize * 0.5

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: isTerminal ? 2 : 1) {
                    switch activeDesign {
                    case .warmArchival:
                        Text("OwnSoma")
                            .font(.system(size: 26, weight: .bold, design: .default))
                            .foregroundColor(AppTheme.Colors.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(headerProvenanceLine)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                    case .botanicalJournal:
                        Text("OwnSoma")
                            .font(.system(size: 28, weight: .semibold, design: .serif))
                            .foregroundColor(AppTheme.Colors.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(headerProvenanceLine)
                            .font(.system(size: 12, weight: .regular, design: .serif).italic())
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                    case .archivalTerminal:
                        Text(String(format: "OWNSOMA // DAY %03d", dayOfYearNumber))
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .tracking(1.3)
                            .foregroundColor(AppTheme.Colors.inkPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                        Text(headerProvenanceLine.uppercased())
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .tracking(0.8)
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    HeaderSyncButton(
                        serverURL: ServerResolver.resolve(
                            override: customServerURL,
                            discovered: serverDiscoveryManager.activeServerURL
                        ),
                        connectionStatus: connectionStatus,
                        pendingAutoSync: $pendingAutoSync,
                        onMissingApiKey: { refreshConnectionStatus(force: true) },
                        onSyncFailed: { refreshConnectionStatus(force: true) },
                        onSyncFinished: {
                            vitalsStore.refresh(
                                healthStore: healthStoreManager.healthStore,
                                isAuthorized: healthStoreManager.isAuthorized
                            )
                            if case .connected = connectionStatus {
                                // Sync already verified connectivity; skip redundant /ping probe.
                            } else {
                                refreshConnectionStatus(force: true)
                            }
                        }
                    )

                    Button {
                        isShowingCardPicker = true
                    } label: {
                        Image(systemName: isCustomDeck ? "rectangle.stack.fill" : "rectangle.stack")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(isCustomDeck ? AppTheme.Colors.tealText : AppTheme.Colors.inkSecondary)
                            .frame(width: buttonSize, height: buttonSize)
                            .background(AppTheme.Colors.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: buttonRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: buttonRadius, style: .continuous)
                                    .strokeBorder(
                                        isCustomDeck ? AppTheme.Colors.teal.opacity(0.55) : AppTheme.Colors.cardBorder,
                                        lineWidth: 1
                                    )
                            )
                            .shadow(color: AppTheme.Colors.cardShadow, radius: isTerminal ? 0 : 4, x: 0, y: isTerminal ? 0 : 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Customize Dashboard Cards")

                    NavigationLink(value: ContentRoute.settings) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(AppTheme.Colors.inkSecondary)
                            .frame(width: buttonSize, height: buttonSize)
                            .background(AppTheme.Colors.cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: buttonRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: buttonRadius, style: .continuous)
                                    .strokeBorder(AppTheme.Colors.cardBorder, lineWidth: 1)
                            )
                            .shadow(color: AppTheme.Colors.cardShadow, radius: isTerminal ? 0 : 4, x: 0, y: isTerminal ? 0 : 2)
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .padding(.horizontal, AppTheme.Layout.screenHorizontalPadding)
            .padding(.vertical, 10)

            Rectangle()
                .fill(isTerminal ? AppTheme.Colors.cardBorder : AppTheme.Colors.subtleBorder)
                .frame(height: 1)

            if let banner = activeConnectionErrorBanner {
                backendConnectionErrorBanner(banner)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(AppTheme.Colors.groupedBackground.opacity(0.96))
        .animation(AppTheme.Animations.collapse, value: activeConnectionErrorBanner)
    }

    @ViewBuilder
    private var serverConnectionCard: some View {
        let fontDesign = AppTheme.Typography.fontDesign(for: designSystem.activeDesign)
        CollapsibleCard(
            isCollapsed: $isServerCardCollapsed,
            accessibilityTitle: "Server Connection",
            contentSpacing: 10
        ) {
            switch connectionStatus {
            case .connected:
                Text("Connected to Server")
                    .font(.system(.headline, design: fontDesign))
                    .foregroundColor(AppTheme.Colors.inkPrimary)
            case .checking:
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(AppTheme.Colors.inkSecondary)
                    Text("Connecting to Server...")
                        .font(.system(.headline, design: fontDesign))
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                }
            case .missingApiKey:
                Text("API Key Required")
                    .font(.system(.headline, design: fontDesign))
                    .foregroundColor(AppTheme.Colors.inkPrimary)
            case .unauthorized:
                Text("Authentication Failed")
                    .font(.system(.headline, design: fontDesign))
                    .foregroundColor(AppTheme.Colors.inkPrimary)
            case .unreachable:
                Text("Server Unreachable")
                    .font(.system(.headline, design: fontDesign))
                    .foregroundColor(AppTheme.Colors.inkPrimary)
            case .invalidURL:
                Text("Invalid Server URL")
                    .font(.system(.headline, design: fontDesign))
                    .foregroundColor(AppTheme.Colors.inkPrimary)
            case .discovering:
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(AppTheme.Colors.inkSecondary)
                    Text("Discovering Server...")
                        .font(.system(.headline, design: fontDesign))
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                }
            }
        } headerTrailing: {
            switch connectionStatus {
            case .connected:
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundColor(AppTheme.Colors.tealText)
                    .padding(.top, 2)
            case .missingApiKey:
                Image(systemName: "key.fill")
                    .font(.title3)
                    .foregroundColor(AppTheme.Colors.warning)
                    .padding(.top, 2)
            case .unauthorized:
                Image(systemName: "xmark.octagon.fill")
                    .font(.title3)
                    .foregroundColor(AppTheme.Colors.destructive)
                    .padding(.top, 2)
            case .unreachable:
                Image(systemName: "wifi.exclamationmark")
                    .font(.title3)
                    .foregroundColor(AppTheme.Colors.warning)
                    .padding(.top, 2)
            case .invalidURL:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundColor(AppTheme.Colors.warning)
                    .padding(.top, 2)
            case .checking, .discovering:
                EmptyView()
            }
        } content: {
            switch connectionStatus {
            case .connected(let url), .checking(let url):
                Text(Self.formatServerAddress(url))
                    .font(.subheadline)
                    .foregroundColor(AppTheme.Colors.inkSecondary)
            case .missingApiKey(let url):
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(Self.formatServerAddress(url)) · Set or scan your API key in Settings to connect and sync.")
                        .font(.subheadline)
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                    serverCardSettingsLink
                }
            case .unauthorized(let url):
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(Self.formatServerAddress(url)) · Server rejected the API key. Update it in Settings.")
                        .font(.subheadline)
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                    HStack(spacing: 10) {
                        serverCardSettingsLink
                        serverCardRetryButton
                    }
                }
            case .unreachable(let url, let reason):
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(Self.formatServerAddress(url)) · \(reason)")
                        .font(.subheadline)
                        .foregroundColor(AppTheme.Colors.inkSecondary)
                        .lineLimit(3)
                    serverCardRetryButton
                }
            case .invalidURL:
                Text("Use an https:// URL, e.g. https://192.168.1.5:8443")
                    .font(.subheadline)
                    .foregroundColor(AppTheme.Colors.inkSecondary)
            case .discovering:
                Text("Searching local network for _datadonor._tcp")
                    .font(.subheadline)
                    .foregroundColor(AppTheme.Colors.inkSecondary)
            }
        }
    }

    private var serverCardSettingsLink: some View {
        NavigationLink(value: ContentRoute.settings) {
            Label("Open Settings", systemImage: "gearshape.fill")
                .font(.caption.weight(.semibold))
                .foregroundColor(AppTheme.Colors.tealText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.Layout.pillCornerRadius, style: .continuous)
                        .fill(AppTheme.Colors.teal.opacity(0.12))
                )
        }
        .buttonStyle(.plain)
    }

    private var serverCardRetryButton: some View {
        Button {
            refreshConnectionStatus(force: true)
        } label: {
            Label("Retry", systemImage: "arrow.clockwise")
                .font(.caption.weight(.semibold))
                .foregroundColor(AppTheme.Colors.inkSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.Layout.pillCornerRadius, style: .continuous)
                        .fill(AppTheme.Colors.insetSurface)
                )
        }
        .buttonStyle(.plain)
    }

    private static func formatServerAddress(_ url: URL) -> String {
        if let host = url.host, let port = url.port {
            return "\(host):\(String(port))"
        }
        return url.absoluteString
    }

    private func cancelConnectionCheck() {
        _ = connectionCheckGuard.beginNext()
        connectionCheckTask?.cancel()
        connectionCheckTask = nil
        lastConnectionRefreshAt = nil
        lastConnectionRefreshOrigin = nil
    }

    private func refreshConnectionStatus(autoSyncIfConnected: Bool = false, force: Bool = false) {
        let apiKey = ServerResolver.loadApiKey()
        let preliminary = ServerConnectionStatus.preliminary(
            overrideRaw: customServerURL,
            discovered: serverDiscoveryManager.activeServerURL,
            apiKey: apiKey
        )

        if let immediate = preliminary.status {
            connectionCheckTask?.cancel()
            _ = connectionCheckGuard.beginNext()
            connectionStatus = immediate
            if case .missingApiKey = immediate {
                extensionStore.clearCachedState()
            }
            return
        }
        guard let urlToProbe = preliminary.urlToProbe else { return }

        let canonicalOrigin = ServerResolver.canonical(urlToProbe)
        let now = Date()
        if !force,
           !autoSyncIfConnected,
           lastConnectionRefreshOrigin == canonicalOrigin,
           let lastAt = lastConnectionRefreshAt,
           now.timeIntervalSince(lastAt) < 1.0 {
            return
        }
        lastConnectionRefreshOrigin = canonicalOrigin
        lastConnectionRefreshAt = now

        connectionCheckTask?.cancel()
        let generation = connectionCheckGuard.beginNext()
        extensionStore.syncServerScope(serverURL: urlToProbe)

        // Keep showing `.connected` while silently re-verifying the same URL so foreground
        // returns don't flicker a spinner.
        if connectionStatus != .connected(urlToProbe) {
            connectionStatus = .checking(urlToProbe)
        }

        let engine = syncEngine
        let extStore = extensionStore
        connectionCheckTask = Task { @MainActor in
            let result = await engine.checkConnection(url: urlToProbe, apiKey: apiKey)
            guard !Task.isCancelled, connectionCheckGuard.isCurrent(generation) else { return }
            let nextStatus = ServerConnectionStatus.from(pingResult: result, url: urlToProbe)
            connectionStatus = nextStatus

            if nextStatus == .connected(urlToProbe) {
                extStore.triggerRefresh(serverURL: urlToProbe, apiKey: apiKey, syncEngine: engine)
            }

            if autoSyncIfConnected,
               nextStatus == .connected(urlToProbe) {
                pendingAutoSync = AutoSyncRequest(id: UUID(), serverURL: urlToProbe, apiKey: apiKey)
            }
        }
    }

    private func primaryActionButton(
        title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: systemImage)
                Text(title)
                    .fontWeight(.semibold)
            }
            .font(.system(.headline, design: AppTheme.Typography.fontDesign))
            .foregroundColor(AppTheme.Colors.boneOnAccent)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(tint)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Layout.buttonCornerRadius, style: .continuous))
            .shadow(color: tint.opacity(0.24), radius: 8, x: 0, y: 4)
        }
    }
}

/// Dedicated child view observing `HealthQueryManager` so rapid sync progress ticks
/// never re-evaluate `ContentView.body`.
private struct HeaderSyncButton: View {
    @EnvironmentObject var healthStoreManager: HealthStoreManager
    @EnvironmentObject var healthQueryManager: HealthQueryManager
    @EnvironmentObject var syncEngine: SyncEngine
    @ObservedObject private var designSystem = DesignSystemStore.shared

    let serverURL: URL?
    let connectionStatus: ServerConnectionStatus
    @Binding var pendingAutoSync: AutoSyncRequest?
    let onMissingApiKey: () -> Void
    let onSyncFailed: () -> Void
    let onSyncFinished: () -> Void

    var body: some View {
        let isTerminal = designSystem.activeDesign == .archivalTerminal
        let buttonSize: CGFloat = 34
        let buttonRadius: CGFloat = isTerminal ? 3 : 17
        let isAuthorized = healthStoreManager.isAuthorized
        let isSyncing = healthQueryManager.isSyncing
        let isDisabled = isAuthorized && !isSyncing && (serverURL == nil || !connectionStatus.canInitiateSync)

        let iconName: String
        let fillColor: Color
        let label: String
        if !isAuthorized {
            iconName = "heart.fill"
            fillColor = AppTheme.Colors.teal
            label = "Grant Health Access"
        } else if isSyncing {
            iconName = "stop.fill"
            fillColor = AppTheme.Colors.destructive
            label = "Stop Sync"
        } else {
            iconName = "arrow.triangle.2.circlepath"
            fillColor = AppTheme.Colors.teal
            switch connectionStatus {
            case .missingApiKey:
                label = "Sync unavailable (API key required)"
            case .unauthorized:
                label = "Sync unavailable (invalid API key)"
            default:
                label = isDisabled ? "Sync unavailable (no server connected)" : "Sync Now"
            }
        }

        return Button {
            if !isAuthorized {
                healthStoreManager.requestAuthorization()
            } else if isSyncing {
                healthQueryManager.cancelSync()
            } else if let serverURL {
                let currentKey = ServerResolver.loadApiKey()
                guard !currentKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    onMissingApiKey()
                    return
                }
                Task {
                    let outcome = await healthQueryManager.performSync(
                        syncEngine: syncEngine,
                        serverURL: serverURL,
                        apiKey: currentKey
                    )
                    if outcome == .failed {
                        onSyncFailed()
                    }
                }
            }
        } label: {
            Image(systemName: iconName)
                .font(.system(size: isSyncing ? 13 : 15, weight: .semibold))
                .foregroundColor(AppTheme.Colors.boneOnAccent)
                .frame(width: buttonSize, height: buttonSize)
                .background(fillColor)
                .clipShape(RoundedRectangle(cornerRadius: buttonRadius, style: .continuous))
                .shadow(
                    color: isTerminal ? .clear : fillColor.opacity(isDisabled ? 0.10 : 0.24),
                    radius: isTerminal ? 0 : 4,
                    x: 0,
                    y: isTerminal ? 0 : 2
                )
                .opacity(isDisabled ? 0.45 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .animation(AppTheme.Animations.readoutUpdate, value: isSyncing)
        .accessibilityLabel(label)
        .onChange(of: healthQueryManager.isSyncing) { _, syncing in
            if !syncing {
                onSyncFinished()
            }
            // Defer out of SwiftUI's CoreAnimation commit handler phase so UIKit's
            // idle-timer transaction doesn't trigger CA::Transaction::add_commit_handler errors.
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled =
                    syncing && UIApplication.shared.applicationState == .active
            }
        }
        .onChange(of: pendingAutoSync) { _, request in
            guard let request else { return }
            pendingAutoSync = nil
            guard !healthQueryManager.isSyncing, healthStoreManager.isAuthorized else { return }
            Task {
                let outcome = await healthQueryManager.performSync(
                    syncEngine: syncEngine,
                    serverURL: request.serverURL,
                    apiKey: request.apiKey
                )
                if outcome == .failed {
                    onSyncFailed()
                }
            }
        }
    }
}

/// Isolates individual vitals cards from `HealthQueryManager` observation so rapid
/// `totalRecordsSynced` updates during a sync never trigger unnecessary chart re-renders.
private struct IsolatedVitalCardView: View {
    let kind: DashboardCardKind
    @ObservedObject var vitalsStore: HealthVitalsStore
    let healthStore: HKHealthStore
    let isAuthorized: Bool
    var dexaBodyFatPercent: Double? = nil

    var body: some View {
        switch kind {
        case .heartRate:
            HeartRateCardView(
                summary: vitalsStore.heartRate,
                isAuthorized: isAuthorized,
                isLoading: vitalsStore.isLoading,
                vitalsStore: vitalsStore,
                healthStore: healthStore
            )
        case .sleep:
            SleepCardView(
                summary: vitalsStore.sleep,
                isAuthorized: isAuthorized,
                isLoading: vitalsStore.isLoading,
                vitalsStore: vitalsStore,
                healthStore: healthStore
            )
        case .overnightVitals:
            OvernightVitalsCardView(
                summary: vitalsStore.overnightVitals,
                isAuthorized: isAuthorized,
                isLoading: vitalsStore.isLoading,
                vitalsStore: vitalsStore,
                healthStore: healthStore
            )
        case .readiness:
            ReadinessCardView(
                summary: vitalsStore.readiness,
                isAuthorized: isAuthorized,
                isLoading: vitalsStore.isLoading
            )
        case .energy:
            EnergyCardView(
                summary: vitalsStore.energy,
                isAuthorized: isAuthorized,
                isLoading: vitalsStore.isLoading,
                vitalsStore: vitalsStore,
                healthStore: healthStore
            )
        case .cardioFitness:
            CardioFitnessCardView(
                summary: vitalsStore.cardioFitness,
                isAuthorized: isAuthorized,
                isLoading: vitalsStore.isLoading,
                vitalsStore: vitalsStore,
                healthStore: healthStore
            )
        case .gaitBiomechanics:
            GaitBiomechanicsCardView(
                summary: vitalsStore.gait,
                isAuthorized: isAuthorized,
                isLoading: vitalsStore.isLoading,
                vitalsStore: vitalsStore,
                healthStore: healthStore,
                dexaBodyFatPercent: dexaBodyFatPercent
            )
        case .serverConnection, .syncHistory:
            EmptyView()
        }
    }
}
