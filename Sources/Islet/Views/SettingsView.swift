import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general, appearance, activities, notifications, privacy
        var id: Self { self }
        var title: String {
            switch self {
            case .general: "Général"
            case .appearance: "Apparence"
            case .activities: "Activités"
            case .notifications: "Notifications"
            case .privacy: "Confidentialité"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "paintpalette"
            case .activities: "waveform"
            case .notifications: "bell.badge"
            case .privacy: "hand.raised"
            }
        }
    }

    @State private var pane: Pane = .appearance

    var body: some View {
        TabView(selection: $pane) {
            ForEach(Pane.allCases) { pane in
                Group {
                    switch pane {
                    case .general: GeneralPane()
                    case .appearance: AppearancePane()
                    case .activities: ActivitiesPane()
                    case .notifications: NotificationsPane()
                    case .privacy: PrivacyPane()
                    }
                }
                .formStyle(.grouped)
                .tabItem { Label(pane.title, systemImage: pane.symbol) }
                .tag(pane)
            }
        }
        .frame(width: 540, height: 640)
    }
}

private func openPrivacyPane(_ anchor: String) {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
    NSWorkspace.shared.open(url)
}

// MARK: - General

private struct GeneralPane: View {
    @AppStorage(Preferences.Key.openOnHover) private var openOnHover = false
    @AppStorage(Preferences.Key.hapticFeedback) private var haptics = true
    @AppStorage(Preferences.Key.swipeGestures) private var swipeGestures = true
    @AppStorage(Preferences.Key.showOnScreensWithoutNotch) private var showWithoutNotch = true
    @AppStorage(Preferences.Key.showOnLockScreen) private var showOnLockScreen = true
    @AppStorage(Preferences.Key.quickNoteShortcut) private var quickNoteShortcut = QuickNoteShortcut.controlOptionN

    @AppStorage(Preferences.Key.autoCheckUpdates) private var autoCheckUpdates = true
    @EnvironmentObject private var updater: UpdateService

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Islet")
                            .font(.title2.weight(.semibold))
                        Text("Version \(version) · Libre et open source")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Démarrage") {
                Toggle("Lancer Islet à l'ouverture de session", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in updateLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                Toggle("Rechercher automatiquement les mises à jour", isOn: $autoCheckUpdates)
                LabeledContent("Version installée", value: updater.currentVersion)
                HStack {
                    Text(updateStatus)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let release = updater.availableRelease {
                        Button("Installer \(release.version)") { Task { await updater.install() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(updater.state != .available(release))
                    } else {
                        Button("Rechercher maintenant") { Task { await updater.check(userInitiated: true) } }
                            .disabled(updater.state == .checking)
                    }
                }
            } header: {
                Text("Mises à jour")
            } footer: {
                Text("Islet interroge GitHub au lancement puis toutes les 6 heures. Une mise à jour n'est installée que si son empreinte et sa signature correspondent à celles du projet ; l'app se relance ensuite toute seule.")
            }

            Section {
                Toggle("Ouvrir au survol (sans cliquer)", isOn: $openOnHover)
                Toggle("Retour haptique au survol", isOn: $haptics)
                Toggle("Gestes de balayage", isOn: $swipeGestures)
            } header: {
                Text("Interactions")
            } footer: {
                Text("Balayez vers le bas sur l'encoche pour l'ouvrir, vers le haut pour la fermer, à gauche ou à droite pour changer de morceau. Un clic en dehors de l'île la referme.")
            }

            Section {
                Picker("Raccourci « Nouvelle note »", selection: $quickNoteShortcut) {
                    ForEach(QuickNoteShortcut.allCases) { Text($0.title).tag($0) }
                }
                Button("Afficher les notes dans le Finder") { revealNotes() }
            } header: {
                Text("Notes")
            } footer: {
                Text("Le raccourci ouvre l'île sur une note vierge depuis n'importe quelle app, prête à écrire ; Échap la referme. Il ne demande aucune autorisation : Islet ne voit aucune autre frappe. Les notes et croquis sont enregistrés sur ce Mac uniquement, dans un fichier lisible par vous seul.")
            }

            Section {
                Toggle("Afficher sur les Mac sans encoche", isOn: $showWithoutNotch)
                Toggle("Afficher sur l'écran verrouillé", isOn: $showOnLockScreen)
            } header: {
                Text("Écrans")
            } footer: {
                Text("L'affichage sur l'écran verrouillé utilise une interface système privée (SkyLight) et prend effet au prochain lancement.")
            }
        }
    }

    private var updateStatus: String {
        switch updater.state {
        case .idle: "Aucune vérification récente."
        case .checking: "Recherche en cours…"
        case .upToDate: "Islet est à jour."
        case .available(let release): "Islet \(release.version) est disponible."
        case .downloading(_, let progress): "Téléchargement… \(Int(progress * 100)) %"
        case .installing: "Installation…"
        case .failed(let message): message
        }
    }

    private func revealNotes() {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = support.appendingPathComponent("Islet", isDirectory: true)
        let file = folder.appendingPathComponent("Notes.json")
        if FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = "Impossible de modifier l'ouverture automatique : \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Appearance

private struct AppearancePane: View {
    @AppStorage(Preferences.Key.appearance) private var appearance = ThemeAppearance.dark
    @AppStorage(Preferences.Key.material) private var material = IslandMaterial.solid
    @AppStorage(Preferences.Key.islandSize) private var size = IslandSize.standard
    @AppStorage(Preferences.Key.animationSpeed) private var speed = AnimationSpeed.standard
    @AppStorage(Preferences.Key.accent) private var accent = AccentChoice.artwork
    @AppStorage(Preferences.Key.islandShadow) private var shadow = true
    @AppStorage(Preferences.Key.glowBorder) private var glowBorder = false
    @AppStorage(Preferences.Key.showNotificationsTab) private var showNotificationsTab = true
    @AppStorage(Preferences.Key.showTimerTab) private var showTimerTab = true
    @AppStorage(Preferences.Key.showShelfTab) private var showShelfTab = true
    @AppStorage(Preferences.Key.showCaptureTab) private var showCaptureTab = true
    @AppStorage(Preferences.Key.showNotesTab) private var showNotesTab = true
    @Environment(\.colorScheme) private var systemScheme

    private var glassAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    /// The theme as currently configured here (the preview doesn't wait for the store).
    private var previewTheme: IslandTheme {
        var theme = IslandTheme()
        theme.appearance = appearance
        theme.material = glassAvailable ? material : .solid
        theme.size = size
        theme.accent = accent
        theme.shadow = shadow
        theme.glowBorder = glowBorder
        theme.systemIsDark = systemScheme == .dark
        return theme
    }

    var body: some View {
        Form {
            Section {
                ThemePreview(theme: previewTheme)
                    .frame(height: 190)
                    .listRowInsets(EdgeInsets())
            }

            Section("Île ouverte") {
                Picker("Thème", selection: $appearance) {
                    ForEach(ThemeAppearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Picker("Matière", selection: $material) {
                    ForEach(IslandMaterial.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!glassAvailable)
                if !glassAvailable {
                    Text("Liquid Glass nécessite macOS 26 Tahoe.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Taille", selection: $size) {
                    ForEach(IslandSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section {
                AccentPicker(selection: $accent)
            } header: {
                Text("Couleur d'accent")
            } footer: {
                Text("« Pochette » reprend la couleur dominante du morceau en cours. L'accent colore la progression, l'égaliseur et les boutons.")
            }

            Section {
                Picker("Animations", selection: $speed) {
                    ForEach(AnimationSpeed.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Ombre portée", isOn: $shadow)
                Toggle("Liseré lumineux", isOn: $glowBorder)
            } header: {
                Text("Effets")
            } footer: {
                Text("Si « Réduire les animations » est activé dans les réglages d'accessibilité de macOS, Islet remplace les ressorts par de simples fondus.")
            }

            Section {
                Toggle("Notifications", isOn: $showNotificationsTab)
                Toggle("Minuteur", isOn: $showTimerTab)
                Toggle("Notes", isOn: $showNotesTab)
                Toggle("Étagère", isOn: $showShelfTab)
                Toggle("Capture d'écran", isOn: $showCaptureTab)
            } header: {
                Text("Onglets")
            } footer: {
                Text("Le minuteur, l'étagère et la capture restent visibles tant qu'ils sont en cours d'utilisation.")
            }

            Section {
                Button("Rétablir l'apparence par défaut") { resetAppearance() }
            }
        }
    }

    private func resetAppearance() {
        withAnimation(.smooth) {
            appearance = .dark
            material = .solid
            size = .standard
            speed = .standard
            accent = .artwork
            shadow = true
            glowBorder = false
            showNotificationsTab = true
            showTimerTab = true
            showShelfTab = true
            showCaptureTab = true
            showNotesTab = true
        }
    }
}

/// Swatches for the accent colour, with a spring on the selected one.
private struct AccentPicker: View {
    @Binding var selection: AccentChoice

    var body: some View {
        HStack(spacing: 9) {
            ForEach(AccentChoice.allCases) { choice in
                let selected = choice == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) { selection = choice }
                } label: {
                    ZStack {
                        swatch(choice)
                            .frame(width: 24, height: 24)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.3), radius: 1)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(3)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.5 : 0), lineWidth: 1.5))
                    .scaleEffect(selected ? 1.08 : 1)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(choice.title)
                .accessibilityLabel(choice.title)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func swatch(_ choice: AccentChoice) -> some View {
        if let color = choice.nsColor {
            Circle().fill(Color(nsColor: color))
        } else {
            // "Follow the artwork": a colour wheel.
            Circle().fill(AngularGradient(colors: [.pink, .orange, .yellow, .green, .teal, .blue, .purple, .pink],
                                          center: .center))
        }
    }
}

/// Live miniature of the open island with the chosen theme, over a desktop backdrop.
struct ThemePreview: View {
    var theme: IslandTheme

    private let demoArtworkAccent = NSColor(srgbRed: 0.98, green: 0.45, blue: 0.62, alpha: 1)

    var body: some View {
        let accent = theme.accent(artwork: demoArtworkAccent)
        let width: CGFloat = theme.size == .compact ? 300 : (theme.size == .standard ? 330 : 370)
        let shape = NotchShape(topRadius: 8, bottomRadius: 18)

        ZStack(alignment: .top) {
            // Desktop backdrop with a menu bar.
            LinearGradient(colors: [Color(red: 0.3, green: 0.42, blue: 0.72), Color(red: 0.78, green: 0.5, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Rectangle().fill(.ultraThinMaterial).frame(height: 14)

            ZStack(alignment: .top) {
                Group {
                    if theme.usesGlass {
                        shape.fill(theme.scheme == .dark ? Color.black.opacity(0.45) : Color.white.opacity(0.55))
                            .background(shape.fill(.ultraThinMaterial))
                    } else {
                        shape.fill(theme.openSurface)
                    }
                }
                .shadow(color: .black.opacity(theme.shadow ? 0.45 : 0), radius: 12, y: 4)

                if theme.glowBorder {
                    NotchShape(topRadius: 8, bottomRadius: 18, closesTop: false)
                        .stroke(LinearGradient(colors: [accent.opacity(0), accent.opacity(0.9)], startPoint: .top, endPoint: .bottom),
                                lineWidth: 1)
                }

                previewContent(accent: accent)
                    .padding(.horizontal, 22)
                    .padding(.top, 26)
                    .environment(\.colorScheme, theme.scheme)
            }
            .frame(width: width, height: 120)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: theme)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .top) {
            // Camera housing.
            Capsule().fill(.black).frame(width: 64, height: 14).offset(y: -4)
        }
    }

    private func previewContent(accent: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [.pink, .purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 30, height: 30)
                        .shadow(color: accent.opacity(0.3), radius: 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Midnight City").font(.system(size: 9, weight: .semibold))
                        Text("M83").font(.system(size: 8)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: 1.5) {
                        ForEach([0.5, 0.9, 0.65, 0.8], id: \.self) { h in
                            Capsule().fill(accent).frame(width: 2, height: 10 * h)
                        }
                    }
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.15))
                    Capsule().fill(accent).frame(width: 60)
                }
                .frame(height: 3)
                HStack(spacing: 14) {
                    Image(systemName: "backward.fill")
                    Image(systemName: "pause.fill").font(.system(size: 11))
                    Image(systemName: "forward.fill")
                }
                .font(.system(size: 8))
            }
            .frame(maxWidth: .infinity)

            Rectangle().fill(.primary.opacity(0.1)).frame(width: 0.5)

            VStack(alignment: .leading, spacing: 5) {
                Text("Jeudi 10").font(.system(size: 9, weight: .semibold))
                HStack(spacing: 5) {
                    ForEach(7..<12) { day in
                        Text("\(day)")
                            .font(.system(size: 7.5, weight: day == 10 ? .bold : .regular))
                            .foregroundStyle(day == 10 ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(width: 12, height: 12)
                            .background(Circle().fill(day == 10 ? Color.red : .clear))
                    }
                }
                RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.08)).frame(height: 14)
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.primary)
    }
}

// MARK: - Activities

private struct ActivitiesPane: View {
    @AppStorage(Preferences.Key.showMedia) private var showMedia = true
    @AppStorage(Preferences.Key.showTrackPeek) private var showTrackPeek = true
    @AppStorage(Preferences.Key.showVolumeHUD) private var showVolume = true
    @AppStorage(Preferences.Key.showBattery) private var showBattery = true
    @AppStorage(Preferences.Key.showAudioDevice) private var showAudioDevice = true
    @AppStorage(Preferences.Key.showCalendarAlerts) private var showCalendarAlerts = true

    var body: some View {
        Form {
            Section {
                Toggle("Lecture en cours", isOn: $showMedia)
                Toggle("Aperçu du titre au changement de morceau", isOn: $showTrackPeek)
                    .disabled(!showMedia)
            } header: {
                Text("Musique")
            } footer: {
                Text("Musique et Spotify. La pochette et les commandes demandent l'autorisation « Automatisation » au premier usage.")
            }

            Section("Système") {
                Toggle("Volume", isOn: $showVolume)
                Toggle("Recharge et batterie faible", isOn: $showBattery)
                Toggle("Connexion d'un appareil audio", isOn: $showAudioDevice)
            }

            Section("Calendrier") {
                Toggle("Rappel 5 min avant un événement", isOn: $showCalendarAlerts)
            }
        }
    }
}

// MARK: - Notifications

private struct NotificationsPane: View {
    @AppStorage(Preferences.Key.notifications) private var notifications = true
    @AppStorage(Preferences.Key.showNotificationPeek) private var showNotificationPeek = true
    @State private var accessibilityGranted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section {
                Toggle("Afficher les notifications", isOn: $notifications)
                Toggle("Aperçu dans l'encoche à l'arrivée", isOn: $showNotificationPeek)
                    .disabled(!notifications)
                LabeledContent("Accessibilité") {
                    if accessibilityGranted {
                        Label("Autorisée", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Autoriser…") { openPrivacyPane("Privacy_Accessibility") }
                    }
                }
            } footer: {
                Text("Islet lit les bannières de notification via l'Accessibilité pour les afficher et y répondre. Elles restent en mémoire (40 au plus) et disparaissent à la fermeture d'Islet. Pour répondre longtemps après l'arrivée, réglez l'app sur le style « Alertes » dans Réglages Système › Notifications.")
            }
        }
        .onAppear { accessibilityGranted = AXIsProcessTrusted() }
    }
}

// MARK: - Privacy

private struct PrivacyPane: View {
    var body: some View {
        Form {
            Section {
                Label("Aucune donnée collectée, aucune télémétrie.", systemImage: "hand.raised.fill")
                Label("Seule connexion réseau : les pochettes Spotify (i.scdn.co).", systemImage: "network")
                Label("Notifications traitées en mémoire, jamais enregistrées.", systemImage: "memorychip")
                Label("Notes et croquis enregistrés sur ce Mac uniquement.", systemImage: "note.text")
                Label("Code signé, Hardened Runtime, open source.", systemImage: "lock.shield.fill")
            }
            Section("Autorisations macOS") {
                Button("Automatisation (Musique, Spotify, Messages)…") { openPrivacyPane("Privacy_Automation") }
                Button("Calendriers…") { openPrivacyPane("Privacy_Calendars") }
                Button("Accessibilité…") { openPrivacyPane("Privacy_Accessibility") }
            }
        }
    }
}
