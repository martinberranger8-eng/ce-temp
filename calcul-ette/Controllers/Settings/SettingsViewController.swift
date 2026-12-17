//
//  SettingsViewController_V43.swift
//  calcul'ette
//
//  V43 (bêta) : « Inclure la vidéo regardée » (caméra), « Téléchargements intelligents »
//  (comportement pendant la lecture, reprise automatique, état réseau en direct),
//  mise en page lisible sur iPad.
//
//  V42 (bêta) : section « Caméra pendant la lecture » (caméra par défaut, « Afficher
//  l'aperçu », micro, miroir, qualité, arrêt à la fin, bouton, Mes enregistrements).
//
//  V41 (bêta) : sections « Vidéos hors ligne » et « VPN externe » (état en direct,
//  vérification à l'ouverture, alerte si coupure), reprise de lecture, version bêta.
//
//  V36: Native Apple HIG Settings tab (`Paramètres`) — `.insetGrouped` form
//  with colored SF Symbol badges, Keychain app passcode + Apple Calculator
//  decoy controls, video playback & quality preferences, appearance & 16:9
//  thumbnail options, account status, and live cache/storage management.
//

import UIKit
import LocalAuthentication

final class SettingsViewController_V37: UIViewController {

    private enum SectionID: Int {
        case security
        case playback
        case offline
        case camera
        case vpn
        case update
        case appearance
        case account
        case storage
        case about
    }

    private enum RowKind {
        case toggle(isOn: Bool, onChange: (Bool) -> Void)
        case valueNavigation(detail: String, onTap: () -> Void)
        case action(destructive: Bool, tint: UIColor?, onTap: () -> Void)
        case info(detail: String)
    }

    private struct RowItem {
        let id: String
        let title: String
        let subtitle: String?
        let symbol: String
        let badgeColor: UIColor
        let kind: RowKind
    }

    private struct SectionModel {
        let id: SectionID
        let header: String?
        let footer: String?
        let rows: [RowItem]
    }

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var sections: [SectionModel] = []
    private var videoCacheBytes: Int = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Paramètres"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .always

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.cellLayoutMarginsFollowReadableWidth = true  // V43 : iPad
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 54
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(reloadRows), name: .didUpdateAppSettings, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRows), name: .didUpdateDownloadedIPA, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRows), name: .didUpdateAccountSession, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRows), name: .didUpdateVPNStatus, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onOfflineChanged(_:)), name: .didUpdateOfflineDownloads, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRows), name: .didUpdateCameraRecordings, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRows), name: .downloadNetworkChanged, object: nil)

        rebuildSections()
        tableView.tableFooterView = SupportFooterView_V44(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 200))
    }

    // V4.4.4 : le pied de tableau (Ko-fi + GitHub) suit la largeur réelle de l'écran.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let footer = tableView.tableFooterView else { return }
        let width = tableView.bounds.width
        guard width > 0 else { return }
        let size = footer.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        if abs(footer.frame.height - size.height) > 0.5 || abs(footer.frame.width - width) > 0.5 {
            footer.frame = CGRect(x: 0, y: 0, width: width, height: size.height)
            tableView.tableFooterView = footer
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        rebuildSections()
        tableView.reloadData()
        refreshVideoCacheSize()
        VPNGuard.shared.evaluate(reason: .manual)
    }

    @objc private func onOfflineChanged(_ note: Notification) {
        if let id = note.object as? String, let e = OfflineDownloadManager.shared.entry(for: id), e.isActive { return }
        reloadRows()
    }

    // MARK: - Mise à jour de l'app (4.6.0)

    private func runUpdateCheck() {
        ThemeManager.shared.haptic()
        TopBannerCenter.shared.show(id: "update-checking", style: .info,
                                    title: "Vérification des mises à jour…",
                                    message: nil, actions: [], autoHide: 3)
        UpdateService.shared.checkForUpdates { [weak self] result in
            guard let self = self else { return }
            self.reloadRows()
            switch result {
            case .updateAvailable(let info):
                ThemeManager.shared.notificationHaptic(.success)
                self.showBanner("Nouvelle version disponible : \(info.version) (\(info.buildVersion))")
                UpdateService.shared.presentUpdatePrompt(info: info)
            case .upToDate(let info):
                self.showBanner("Vous êtes à jour ✓ (dernière version : \(info.version))")
            case .failure(let msg):
                self.showBanner("Vérification impossible : \(msg)")
            }
        }
    }

    /// 4.6.2 : saisie/modification de l'URL de la source de mises à jour.
    private func presentSourceURLField() {
        ThemeManager.shared.haptic()
        let alert = UIAlertController(
            title: "Adresse de la source",
            message: "URL du fichier apps.json de la source calcul'ette (sur le serveur de l'éditeur). Les mises à jour et le téléchargement de l'IPA seront vérifiés sur cette adresse.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.text = UpdateService.sourceURL
            tf.keyboardType = .URL
            tf.autocorrectionType = .no
            tf.autocapitalizationType = .none
            tf.placeholder = "https://…/apps.json"
        }
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Réinitialiser", style: .destructive) { [weak self] _ in
            UpdateService.sourceURL = ""
            self?.reloadRows()
            self?.showBanner("Adresse de la source réinitialisée")
        })
        alert.addAction(UIAlertAction(title: "Enregistrer", style: .default) { [weak self] _ in
            var url = alert.textFields?.first?.text ?? ""
            url = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let comps = URLComponents(string: url), comps.scheme == "https", comps.host != nil else {
                self?.showBanner("URL invalide (doit commencer par https://)")
                return
            }
            UpdateService.sourceURL = url
            self?.reloadRows()
            self?.showBanner("Source enregistrée ✓ — vérification dans 1 s…")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.runUpdateCheck()
            }
        })
        anchorSheet(alert)
        present(alert, animated: true)
    }

    private func startIPADownload() {
        ThemeManager.shared.haptic()
        UpdateService.shared.downloadLatestIPA()
    }

    private func shareDownloadedIPA() {
        ThemeManager.shared.haptic()
        UpdateService.shared.presentShareSheet()
    }

    private func confirmKillForSourcesUpdate() {
        let host = UpdateService.hostKind.label
        let alert = UIAlertController(
            title: "Tuer l'app ?",
            message: "calcul'ette va se fermer complètement. Rouvrez-la ensuite depuis \(host) et installez la nouvelle IPA téléchargée depuis la page de Sources de \(host).",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Tuer l'app", style: .destructive) { _ in
            UpdateService.shared.killAppForSourcesUpdate()
        })
        anchorSheet(alert)
        present(alert, animated: true)
    }

    private func presentOfflineQualityPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Qualité des téléchargements",
                                      message: "720p : bon compromis entre qualité et place (≈ 150–300 Mo pour 10 min).",
                                      preferredStyle: .actionSheet)
        for q in AppSettings.offlineQualityOptions {
            let mark = q == AppSettings.shared.offlineQuality ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(q)p\(mark)", style: .default) { _ in
                AppSettings.shared.offlineQuality = q
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func presentCameraModePicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Caméra par défaut",
                                      message: "Proposée en premier dans le menu 🎥. La caméra ne s'allume que lorsque vous touchez « Filmer ».",
                                      preferredStyle: .actionSheet)
        for m in CameraCaptureMode.allCases {
            let unsupported = m == .both && !CameraCaptureMode.isMultiCamSupported
            let mark = m == AppSettings.shared.cameraDefaultMode ? " ✓" : ""
            let action = UIAlertAction(title: m.title + mark + (unsupported ? " (non pris en charge)" : ""), style: .default) { _ in
                AppSettings.shared.cameraDefaultMode = m
            }
            action.isEnabled = !unsupported
            sheet.addAction(action)
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func presentCameraCompositePicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Inclure la vidéo regardée",
                                      message: "La vidéo en cours de lecture est ajoutée en direct à votre enregistrement (tout reste dans l'app). S'applique au prochain enregistrement.",
                                      preferredStyle: .actionSheet)
        for m in CameraCompositeMode.allCases {
            let mark = m == AppSettings.shared.cameraCompositeMode ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: m.title + mark, style: .default) { _ in
                AppSettings.shared.cameraCompositeMode = m
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func presentDownloadPolicyPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Téléchargements pendant une lecture",
                                      message: "Quand vous lancez une vidéo, les téléchargements hors ligne laissent la priorité à la lecture puis reprennent seuls.",
                                      preferredStyle: .actionSheet)
        for p in DownloadPlaybackPolicy.allCases {
            let mark = p == AppSettings.shared.downloadPlaybackPolicy ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: p.title + mark, style: .default) { _ in
                AppSettings.shared.downloadPlaybackPolicy = p
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func presentDownloadConnectionsPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Connexions par vidéo",
                                      message: "Chaque vidéo MP4 est découpée en morceaux téléchargés en parallèle. Si le serveur refuse, l'app repasse seule à une connexion et réduit le nombre si le serveur sature. S'applique aux prochains téléchargements.",
                                      preferredStyle: .actionSheet)
        for n in AppSettings.downloadConnectionOptions {
            let mark = n == AppSettings.shared.downloadConnections ? " ✓" : ""
            let rec = n == 8 ? " (recommandé)" : ""
            sheet.addAction(UIAlertAction(title: AppSettings.downloadConnectionsLabel(n) + rec + mark, style: .default) { _ in
                AppSettings.shared.downloadConnections = n
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    // MARK: V4.4 — langue de l'interface

    private func presentLanguagePicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Langue de l'interface", message: nil, preferredStyle: .actionSheet)
        let current = AppLanguage.stored
        for l in AppLanguage.allCases {
            var label = l == .system ? "Système (\(l.resolved.nativeName))" : l.nativeName
            if l == current { label += " ✓" }
            sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                guard l != current else { return }
                self?.applyLanguage(l)
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    /// Applique la langue tout de suite : l'interface est reconstruite (aucun redémarrage).
    private func applyLanguage(_ l: AppLanguage) {
        AppLanguage.stored = l
        LocalizationSwizzler.installIfNeeded()
        guard let scene = view.window?.windowScene,
              let win = (scene.delegate as? SceneDelegate)?.window else { return }
        let rebuild = {
            UIView.transition(with: win, duration: 0.3, options: .transitionCrossDissolve, animations: {
                win.rootViewController = TabBarController()
            })
        }
        if let presented = win.rootViewController?.presentedViewController {
            presented.dismiss(animated: false, completion: rebuild)
        } else {
            rebuild()
        }
    }

    private func presentCameraQualityPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Qualité d'enregistrement",
                                      message: "S'applique à une seule caméra. Avec les deux caméras : 720p maximum.",
                                      preferredStyle: .actionSheet)
        for q in AppSettings.cameraQualityOptions {
            let mark = q == AppSettings.shared.cameraQuality ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: "\(q)p\(mark)", style: .default) { _ in
                AppSettings.shared.cameraQuality = q
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func confirmDeleteAllRecordings() {
        let store = CameraRecordingStore.shared
        guard !store.recordings.isEmpty else {
            showBanner("Aucun enregistrement.")
            return
        }
        let alert = UIAlertController(title: "Supprimer tous les enregistrements ?",
                                      message: "\(OfflineFormat.bytes(store.totalBytes)) seront libérés. Action définitive.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Tout supprimer", style: .destructive) { [weak self] _ in
            store.deleteAll()
            ThemeManager.shared.notificationHaptic(.success)
            self?.showBanner("Enregistrements supprimés.")
        })
        present(alert, animated: true)
    }

    private func confirmDeleteAllOffline() {
        let mgr = OfflineDownloadManager.shared
        guard !mgr.entries.isEmpty else {
            showBanner("Aucune vidéo hors ligne.")
            return
        }
        let alert = UIAlertController(title: "Supprimer toutes les vidéos hors ligne ?",
                                      message: "\(OfflineFormat.bytes(mgr.totalBytes)) seront libérés.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Tout supprimer", style: .destructive) { [weak self] _ in
            OfflineDownloadManager.shared.deleteAll()
            ThemeManager.shared.notificationHaptic(.success)
            self?.reloadRows()
            self?.showBanner("Vidéos hors ligne supprimées.")
        })
        present(alert, animated: true)
    }

    @objc private func reloadRows() {
        rebuildSections()
        tableView.reloadData()
    }

    // MARK: - Section Builder

    private func rebuildSections() {
        let s = AppSettings.shared
        let accent = ThemeManager.shared.accentColor
        var built: [SectionModel] = []

        // 1. Security & Calculator Decoy
        var securityRows: [RowItem] = [
            RowItem(
                id: "lock_enabled",
                title: "Verrouillage par code",
                subtitle: s.isAppLockEnabled ? "Code actif · \(PasscodeLengthChoice.settingsDescription)" : "Protéger l'ouverture de l'application",
                symbol: "lock.fill",
                badgeColor: .systemBlue,
                kind: .toggle(isOn: s.isAppLockEnabled) { [weak self] wantOn in
                    self?.handleLockToggle(wantOn: wantOn)
                }
            )
        ]

        if s.isAppLockEnabled {
            securityRows.append(RowItem(
                id: "change_code",
                title: "Modifier le code d'accès",
                subtitle: nil,
                symbol: "key.fill",
                badgeColor: .systemIndigo,
                kind: .valueNavigation(detail: PasscodeLengthChoice.settingsDescription) { [weak self] in
                    self?.presentPasscodeSheet(mode: .changeExisting)
                }
            ))

            securityRows.append(RowItem(
                id: "lock_delay",
                title: "Exiger le code",
                subtitle: nil,
                symbol: "clock.badge.checkmark.fill",
                badgeColor: .systemTeal,
                kind: .valueNavigation(detail: s.lockDelay.label) { [weak self] in
                    self?.presentLockDelayPicker()
                }
            ))

            securityRows.append(RowItem(
                id: "direct_calc",
                title: "Ouvrir directement sur la Calculatrice",
                subtitle: "Masque même l'écran de saisie du code au lancement",
                symbol: "plus.forwardslash.minus",
                badgeColor: .systemOrange,
                kind: .toggle(isOn: s.directCalculatorStealthMode) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.directCalculatorStealthMode = isOn
                }
            ))

            if deviceSupportsBiometrics() {
                securityRows.append(RowItem(
                    id: "biometrics",
                    title: "Autoriser Face ID / Touch ID",
                    subtitle: "Proposé sur l'écran de code uniquement",
                    symbol: "faceid",
                    badgeColor: .systemGreen,
                    kind: .toggle(isOn: s.biometricsEnabled) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.biometricsEnabled = isOn
                    }
                ))
            }

            securityRows.append(RowItem(
                id: "preview_calc",
                title: "Tester la Calculatrice leurre",
                subtitle: "Tapez votre code puis « = » pour revenir ici",
                symbol: "function",
                badgeColor: .darkGray,
                kind: .action(destructive: false, tint: accent) { [weak self] in
                    self?.presentCalculatorPreview()
                }
            ))

            securityRows.append(RowItem(
                id: "lock_now",
                title: "Verrouiller maintenant",
                subtitle: nil,
                symbol: "lock.rotation",
                badgeColor: .systemPurple,
                kind: .action(destructive: false, tint: accent) {
                    ThemeManager.shared.haptic(.medium)
                    AppLockManager.shared.lockImmediately(startInCalculator: AppSettings.shared.directCalculatorStealthMode)
                }
            ))
        }

        securityRows.append(RowItem(
            id: "switcher_blur",
            title: "Masquer dans le multitâche iOS",
            subtitle: "Floute l'écran lorsque vous quittez l'application",
            symbol: "eye.slash.fill",
            badgeColor: .systemGray,
            kind: .toggle(isOn: s.privacyBlurInSwitcher) { isOn in
                ThemeManager.shared.selectionHaptic()
                AppSettings.shared.privacyBlurInSwitcher = isOn
            }
        ))

        built.append(SectionModel(
            id: .security,
            header: "Sécurité & Calculatrice leurre",
            footer: "Lorsque le verrouillage est actif, le code est demandé à chaque ouverture. Si un code erroné est saisi, une Calculatrice de style Apple s'ouvre : tapez votre vrai code suivi de « = » pour ouvrir l'application.",
            rows: securityRows
        ))

        // 2. Video Playback & Quality
        let playbackRows: [RowItem] = [
            RowItem(
                id: "prebuffer_limit",
                title: "Pré-téléchargement (tampon)",
                subtitle: "Télécharge la suite de la vidéo à l'avance — idéal pour les connexions faibles",
                symbol: "arrow.down.circle.fill",
                badgeColor: .systemTeal,
                kind: .valueNavigation(detail: s.prebufferLimit.shortLabel) { [weak self] in
                    self?.presentPrebufferPicker()
                }
            ),
            RowItem(
                id: "low_bandwidth",
                title: "Mode connexion faible",
                subtitle: "Démarre en 480p pour éviter les coupures",
                symbol: "antenna.radiowaves.left.and.right",
                badgeColor: .systemIndigo,
                kind: .toggle(isOn: s.lowBandwidthMode) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.lowBandwidthMode = isOn
                }
            ),
            RowItem(
                id: "video_quality",
                title: "Qualité vidéo préférée",
                subtitle: nil,
                symbol: "sparkles.tv.fill",
                badgeColor: .systemRed,
                kind: .valueNavigation(detail: s.preferredVideoQuality.label) { [weak self] in
                    self?.presentVideoQualityPicker()
                }
            ),
            RowItem(
                id: "start_muted",
                title: "Lancer les vidéos en sourdine",
                subtitle: "Coupe le son par défaut à l'ouverture du lecteur",
                symbol: "speaker.slash.fill",
                badgeColor: .systemPink,
                kind: .toggle(isOn: s.startVideosMuted) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.startVideosMuted = isOn
                }
            ),
            RowItem(
                id: "pip",
                title: "Image dans l'image (PiP)",
                subtitle: nil,
                symbol: "pip.enter",
                badgeColor: .systemIndigo,
                kind: .toggle(isOn: s.allowPictureInPicture) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.allowPictureInPicture = isOn
                }
            ),
            RowItem(
                id: "auto_resume",
                title: "Reprendre là où je me suis arrêté",
                subtitle: "Reprend chaque vidéo à la dernière position (bouton Recommencer)",
                symbol: "clock.arrow.circlepath",
                badgeColor: .systemPurple,
                kind: .toggle(isOn: s.autoResumePlayback) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.autoResumePlayback = isOn
                }
            ),
            RowItem(
                id: "autoplay",
                title: "Lecture automatique",
                subtitle: "Démarre la vidéo dès l'ouverture du lecteur",
                symbol: "play.circle.fill",
                badgeColor: .systemGreen,
                kind: .toggle(isOn: s.autoPlayOnOpen) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.autoPlayOnOpen = isOn
                }
            )
        ]
        built.append(SectionModel(
            id: .playback,
            header: "Lecture vidéo",
            footer: "Gestes (lecteur et Shorties) : maintenez un côté de la vidéo → 2×. Sans lâcher, glissez vers le bas → 2× bloqué. Une fois bloqué, re-maintenir ne change rien ; re-maintenir puis glisser vers le bas → retour à 1×. Maintenez le centre → menu vitesse. Lecteur : double-tap à gauche/droite → −10 s / +10 s (cumulable), double-tap au centre → remplir l'écran. Shorties : glissez vers la gauche → profil du créateur.",
            rows: playbackRows
        ))

        // 2b. Vidéos hors ligne
        let mgr = OfflineDownloadManager.shared
        built.append(SectionModel(
            id: .offline,
            header: "Vidéos hors ligne",
            footer: "Les vidéos téléchargées se lisent sans connexion depuis Compte › Vidéos hors ligne. Elles restent dans l'app (invisibles dans Photos), chiffrées (AES-256) sous des noms neutres, et protégées par le verrouillage. Téléchargements intelligents : ils continuent en arrière-plan, reprennent seuls après une coupure ou si l'app est fermée, et laissent la priorité à la vidéo que vous regardez (un seul à la fois en priorité basse, ou en pause si la connexion est faible). Multi-connexions : chaque vidéo est téléchargée en plusieurs morceaux à la fois pour aller plus vite.",
            rows: [
                RowItem(
                    id: "offline_library",
                    title: "Mes vidéos hors ligne",
                    subtitle: mgr.summaryText,
                    symbol: "arrow.down.circle.fill",
                    badgeColor: .systemGreen,
                    kind: .valueNavigation(detail: "") { [weak self] in
                        self?.navigationController?.pushViewController(OfflineVideosViewController(), animated: true)
                    }
                ),
                RowItem(
                    id: "offline_quality",
                    title: "Qualité des téléchargements",
                    subtitle: nil,
                    symbol: "sparkles.tv.fill",
                    badgeColor: .systemBlue,
                    kind: .valueNavigation(detail: "\(s.offlineQuality)p") { [weak self] in
                        self?.presentOfflineQualityPicker()
                    }
                ),
                RowItem(
                    id: "offline_cellular",
                    title: "Prévenir en données mobiles",
                    subtitle: "Demande confirmation avant de télécharger hors Wi-Fi",
                    symbol: "antenna.radiowaves.left.and.right",
                    badgeColor: .systemOrange,
                    kind: .toggle(isOn: s.warnCellularDownloads) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.warnCellularDownloads = isOn
                    }
                ),
                RowItem(
                    id: "offline_banner",
                    title: "Bandeau « Vous êtes hors ligne »",
                    subtitle: "Propose vos vidéos téléchargées quand la connexion est perdue",
                    symbol: "wifi.slash",
                    badgeColor: .systemGray,
                    kind: .toggle(isOn: s.offlineBanner) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.offlineBanner = isOn
                    }
                ),
                RowItem(
                    id: "offline_smart_policy",
                    title: "Pendant une lecture",
                    subtitle: s.downloadPlaybackPolicy.detail,
                    symbol: "speedometer",
                    badgeColor: .systemTeal,
                    kind: .valueNavigation(detail: s.downloadPlaybackPolicy.shortTitle) { [weak self] in
                        self?.presentDownloadPolicyPicker()
                    }
                ),
                RowItem(
                    id: "offline_vault",
                    title: "Chiffrement des fichiers",
                    subtitle: "Vidéos hors ligne, enregistrements, miniatures et cache chiffrés (AES-256) avec une clé gardée dans le trousseau de cet iPhone. Noms de fichiers neutres : rien n'est lisible en fouillant les fichiers de l'app.",
                    symbol: "lock.doc.fill",
                    badgeColor: .systemIndigo,
                    kind: .info(detail: MediaVault.isAvailable ? "AES-256 ✓" : "En attente")
                ),
                RowItem(
                    id: "offline_connections",
                    title: "Connexions par vidéo",
                    subtitle: "Le fichier est découpé en morceaux téléchargés en même temps (comme Prism / IDM). Plus rapide quand le serveur limite chaque connexion.",
                    symbol: "bolt.horizontal.fill",
                    badgeColor: .systemOrange,
                    kind: .valueNavigation(detail: s.downloadConnections <= 1 ? "Désactivé" : "\(s.downloadConnections)") { [weak self] in
                        self?.presentDownloadConnectionsPicker()
                    }
                ),
                RowItem(
                    id: "offline_smart_retry",
                    title: "Reprise automatique",
                    subtitle: "Après une coupure, une erreur ou la fermeture de l'app, le téléchargement reprend là où il s'est arrêté.",
                    symbol: "arrow.triangle.2.circlepath",
                    badgeColor: .systemGreen,
                    kind: .toggle(isOn: s.downloadAutoRetry) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.downloadAutoRetry = isOn
                    }
                ),
                RowItem(
                    id: "offline_smart_status",
                    title: "État",
                    subtitle: nil,
                    symbol: "antenna.radiowaves.left.and.right",
                    badgeColor: .systemGray,
                    kind: .info(detail: mgr.smartStatusText)
                ),
                RowItem(
                    id: "offline_delete_all",
                    title: "Supprimer toutes les vidéos hors ligne",
                    subtitle: mgr.totalBytes > 0 ? "Libère \(OfflineFormat.bytes(mgr.totalBytes))" : nil,
                    symbol: "trash.fill",
                    badgeColor: .systemRed,
                    kind: .action(destructive: true, tint: nil) { [weak self] in
                        self?.confirmDeleteAllOffline()
                    }
                )
            ]
        ))

        // 2b'. V42 Caméra pendant la lecture
        let recStore = CameraRecordingStore.shared
        built.append(SectionModel(
            id: .camera,
            header: "Caméra pendant la lecture",
            footer: "🔒 La caméra et le micro ne s'allument JAMAIS tout seuls : uniquement quand vous touchez 🎥 « Filmer » (avant ou pendant une vidéo). Une pastille rouge REC reste visible tant qu'ils sont actifs, et l'enregistrement s'arrête automatiquement si vous quittez la vidéo, si l'app passe en arrière-plan ou se verrouille. Les vidéos restent dans l'app, chiffrées, hors iCloud, jamais envoyées sur Internet ni ajoutées à Photos sans votre accord.",
            rows: [
                RowItem(
                    id: "camera_library",
                    title: "Mes enregistrements",
                    subtitle: recStore.summaryText,
                    symbol: "film.stack",
                    badgeColor: .systemRed,
                    kind: .valueNavigation(detail: "") { [weak self] in
                        self?.navigationController?.pushViewController(CameraRecordingsViewController(), animated: true)
                    }
                ),
                RowItem(
                    id: "camera_default",
                    title: "Caméra par défaut",
                    subtitle: CameraCaptureMode.isMultiCamSupported ? nil : "Les deux caméras : non pris en charge sur cet iPhone",
                    symbol: s.cameraDefaultMode.symbol,
                    badgeColor: .systemPink,
                    kind: .valueNavigation(detail: s.cameraDefaultMode.shortTitle) { [weak self] in
                        self?.presentCameraModePicker()
                    }
                ),
                RowItem(
                    id: "camera_preview",
                    title: "Afficher l'aperçu",
                    subtitle: "Petite fenêtre déplaçable pendant l'enregistrement",
                    symbol: "pip.fill",
                    badgeColor: .systemTeal,
                    kind: .toggle(isOn: s.cameraShowPreview) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.cameraShowPreview = isOn
                    }
                ),
                RowItem(
                    id: "camera_composite",
                    title: "Inclure la vidéo regardée",
                    subtitle: "Dans le rendu final : \(s.cameraCompositeMode.title.lowercased())",
                    symbol: "rectangle.on.rectangle",
                    badgeColor: .systemPurple,
                    kind: .valueNavigation(detail: s.cameraCompositeMode.shortTitle) { [weak self] in
                        self?.presentCameraCompositePicker()
                    }
                ),
                RowItem(
                    id: "camera_audio",
                    title: "Enregistrer le son (micro)",
                    subtitle: nil,
                    symbol: "mic.fill",
                    badgeColor: .systemOrange,
                    kind: .toggle(isOn: s.cameraRecordAudio) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.cameraRecordAudio = isOn
                    }
                ),
                RowItem(
                    id: "camera_mirror",
                    title: "Effet miroir (caméra avant)",
                    subtitle: "Comme un selfie",
                    symbol: "arrow.left.and.right",
                    badgeColor: .systemIndigo,
                    kind: .toggle(isOn: s.cameraMirrorFront) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.cameraMirrorFront = isOn
                    }
                ),
                RowItem(
                    id: "camera_quality",
                    title: "Qualité d'enregistrement",
                    subtitle: nil,
                    symbol: "sparkles",
                    badgeColor: .systemBlue,
                    kind: .valueNavigation(detail: "\(s.cameraQuality)p") { [weak self] in
                        self?.presentCameraQualityPicker()
                    }
                ),
                RowItem(
                    id: "camera_stop_end",
                    title: "Arrêter à la fin de la vidéo",
                    subtitle: nil,
                    symbol: "stop.circle.fill",
                    badgeColor: .systemGray,
                    kind: .toggle(isOn: s.cameraStopAtVideoEnd) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.cameraStopAtVideoEnd = isOn
                    }
                ),
                RowItem(
                    id: "camera_button",
                    title: "Bouton 🎥 dans le lecteur",
                    subtitle: "Désactivé : « Filmer » reste dans le menu (maintenir le centre)",
                    symbol: "video.fill",
                    badgeColor: .systemGreen,
                    kind: .toggle(isOn: s.cameraShowButton) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.cameraShowButton = isOn
                    }
                ),
                RowItem(
                    id: "camera_delete_all",
                    title: "Supprimer tous les enregistrements",
                    subtitle: recStore.totalBytes > 0 ? "Libère \(OfflineFormat.bytes(recStore.totalBytes))" : nil,
                    symbol: "trash.fill",
                    badgeColor: .systemRed,
                    kind: .action(destructive: true, tint: nil) { [weak self] in
                        self?.confirmDeleteAllRecordings()
                    }
                )
            ]
        ))

        // 2c. VPN externe
        let vpn = VPNGuard.shared.lastStatus
        let vpnDetail: String = {
            guard let v = vpn else { return "Vérification…" }
            return v.isActive ? "Connecté" : "Déconnecté"
        }()
        let vpnSubtitle: String? = {
            guard let v = vpn else { return nil }
            if v.isActive {
                return [v.interface, v.address].compactMap { $0 }.joined(separator: " · ")
            }
            return "Aucun tunnel VPN détecté · touchez pour revérifier"
        }()
        built.append(SectionModel(
            id: .vpn,
            header: "VPN externe",
            footer: "calcul'ette vérifie qu'un VPN externe est actif (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). La vérification se fait en arrière-plan dès l'ouverture, avant même le déverrouillage ; l'alerte s'affiche juste après le déverrouillage. Aucun message si le VPN est connecté.",
            rows: [
                RowItem(
                    id: "vpn_status",
                    title: "État du VPN",
                    subtitle: vpnSubtitle,
                    symbol: (vpn?.isActive ?? false) ? "lock.shield.fill" : "shield.slash.fill",
                    badgeColor: (vpn?.isActive ?? false) ? .systemGreen : .systemRed,
                    kind: .valueNavigation(detail: vpnDetail) { [weak self] in
                        ThemeManager.shared.haptic()
                        VPNGuard.shared.evaluate(reason: .manual) { st in
                            self?.reloadRows()
                            self?.showBanner(st.isActive ? "VPN connecté ✓" : "Aucun VPN actif")
                        }
                    }
                ),
                RowItem(
                    id: "vpn_launch",
                    title: "Vérifier à l'ouverture",
                    subtitle: "Alerte après le déverrouillage si le VPN est déconnecté",
                    symbol: "checkmark.shield.fill",
                    badgeColor: .systemIndigo,
                    kind: .toggle(isOn: s.vpnCheckOnLaunch) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.vpnCheckOnLaunch = isOn
                    }
                ),
                RowItem(
                    id: "vpn_drop",
                    title: "Alerter si le VPN se coupe",
                    subtitle: "Pendant l'utilisation de l'app",
                    symbol: "exclamationmark.shield.fill",
                    badgeColor: .systemOrange,
                    kind: .toggle(isOn: s.vpnAlertOnDrop) { isOn in
                        ThemeManager.shared.selectionHaptic()
                        AppSettings.shared.vpnAlertOnDrop = isOn
                    }
                ),
                RowItem(
                    id: "vpn_settings",
                    title: "Ouvrir les réglages VPN d'iOS",
                    subtitle: nil,
                    symbol: "gearshape.fill",
                    badgeColor: .systemGray,
                    kind: .action(destructive: false, tint: accent) {
                        VPNGuard.openVPNSettings()
                    }
                ),
            ]
        ))

        // 2d. Mise à jour de l'app (4.6.0)
        let upd = UpdateService.shared
        let hostKind = UpdateService.hostKind
        var updateRows: [RowItem] = [
            RowItem(
                id: "update_version",
                title: "Version installée",
                subtitle: "calcul'ette \(UpdateService.currentVersion) (\(UpdateService.currentBuild))" + (hostKind == .standalone ? "" : " · via \(hostKind.label)"),
                symbol: "app.badge.fill",
                badgeColor: .systemGray,
                kind: .info(detail: UpdateService.currentVersion)
            ),
            RowItem(
                id: "update_check",
                title: "Vérifier les mises à jour",
                subtitle: upd.checkStatusText,
                symbol: "arrow.triangle.2.circlepath",
                badgeColor: upd.isUpdateAvailable ? .systemGreen : .systemBlue,
                kind: .action(destructive: false, tint: accent) { [weak self] in
                    self?.runUpdateCheck()
                }
            ),
            RowItem(
                id: "update_source_url",
                title: "Adresse de la source",
                subtitle: upd.isSourceCustom ? UpdateService.sourceURL : "Par défaut (modifiable) — \(UpdateService.sourceURL)",
                symbol: "link",
                badgeColor: .systemIndigo,
                kind: .valueNavigation(detail: "Modifier") { [weak self] in
                    self?.presentSourceURLField()
                }
            ),
            RowItem(
                id: "update_download",
                title: "Télécharger la dernière version",
                subtitle: upd.downloadRowText,
                symbol: "square.and.arrow.down.fill",
                badgeColor: upd.isUpdateAvailable ? .systemGreen : .systemIndigo,
                kind: .action(destructive: false, tint: upd.isUpdateAvailable ? .systemGreen : accent) { [weak self] in
                    self?.startIPADownload()
                }
            )
        ]
        if let ipa = upd.ipaFileURL {
            updateRows.append(RowItem(
                id: "update_share",
                title: "Partager l'IPA",
                subtitle: "Téléchargée : \(ipa.lastPathComponent) (\(OfflineFormat.bytes(upd.ipaFileSize))) · non chiffrée",
                symbol: "square.and.arrow.up.fill",
                badgeColor: .systemGreen,
                kind: .action(destructive: false, tint: accent) { [weak self] in
                    self?.shareDownloadedIPA()
                }
            ))
        }
        if hostKind != .standalone {
            updateRows.append(RowItem(
                id: "update_kill",
                title: "Tuer l'app pour mettre à jour depuis la page de Sources",
                subtitle: "Dans \(hostKind.label), l'IPA téléchargée ici ne s'installe pas toute seule : fermez l'app, puis installez la nouvelle version depuis les Sources de \(hostKind.label).",
                symbol: "xmark.circle.fill",
                badgeColor: .systemRed,
                kind: .action(destructive: true, tint: nil) { [weak self] in
                    self?.confirmKillForSourcesUpdate()
                }
            ))
        }
        built.append(SectionModel(
            id: .update,
            header: "Mise à jour de l'app",
            footer: "La vérification interroge la source officielle (anonymousdev-1.pages.dev/apps.json). « Télécharger la dernière version » enregistre l'IPA (non chiffrée) dans Fichiers › calcul'ette › Mises à jour — remplacée à chaque nouveau téléchargement : pratique pour l'envoyer à SideStore, LiveContainer, TrollStore ou à un autre appareil. Vérification automatique à chaque démarrage.",
            rows: updateRows
        ))

        // 3. Appearance, Content & Thumbnails
        let lang = AppLanguage.stored
        let appearanceRows: [RowItem] = [
            RowItem(
                id: "interface_language",
                title: "Langue de l'interface",
                subtitle: "L'interface est traduite localement (aucune connexion nécessaire). Seuls les titres des vidéos peuvent être traduits via Internet si l'option est activée.",
                symbol: "globe",
                badgeColor: .systemBlue,
                kind: .valueNavigation(detail: lang == .system ? "Système (\(lang.resolved.nativeName))" : lang.nativeName) { [weak self] in
                    self?.presentLanguagePicker()
                }
            ),
            RowItem(
                id: "translate_titles",
                title: "Traduire les titres des vidéos",
                subtitle: "Les titres des vidéos sont traduits via Internet (Google Traduction). Le reste de l'interface est traduit localement, sans connexion.",
                symbol: "character.bubble",
                badgeColor: .systemTeal,
                kind: .toggle(isOn: TitleTranslator.isEnabled) { isOn in
                    TitleTranslator.isEnabled = isOn
                }
            ),
            RowItem(
                id: "theme_mode",
                title: "Apparence",
                subtitle: nil,
                symbol: "circle.lefthalf.filled",
                badgeColor: .systemBlue,
                kind: .valueNavigation(detail: ThemeManager.shared.mode.label) { [weak self] in
                    self?.presentThemePicker()
                }
            ),
            RowItem(
                id: "accent_color",
                title: "Couleur d'accentuation",
                subtitle: nil,
                symbol: "paintpalette.fill",
                badgeColor: accent,
                kind: .valueNavigation(detail: s.accentChoice.label) { [weak self] in
                    self?.presentAccentPicker()
                }
            ),
            RowItem(
                id: "trim_bars",
                title: "Recadrage 16:9 des bandes noires",
                subtitle: "Retire les barres noires sur les miniatures 4:3",
                symbol: "crop",
                badgeColor: .systemOrange,
                kind: .toggle(isOn: s.trimThumbnailBlackBars) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.trimThumbnailBlackBars = isOn
                }
            ),
            RowItem(
                id: "prefetch_thumbs",
                title: "Préchargement des miniatures",
                subtitle: "Fluidifie le défilement des grilles",
                symbol: "bolt.horizontal.fill",
                badgeColor: .systemYellow,
                kind: .toggle(isOn: s.prefetchThumbnails) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.prefetchThumbnails = isOn
                }
            ),
            RowItem(
                id: "hd_only",
                title: "Uniquement les vidéos HD par défaut",
                subtitle: nil,
                symbol: "4k.tv.fill",
                badgeColor: .systemCyan,
                kind: .toggle(isOn: s.onlyHDByDefault) { isOn in
                    ThemeManager.shared.selectionHaptic()
                    AppSettings.shared.onlyHDByDefault = isOn
                }
            ),
            RowItem(
                id: "haptics",
                title: "Retours haptiques",
                subtitle: nil,
                symbol: "iphone.radiowaves.left.and.right",
                badgeColor: .systemPurple,
                kind: .toggle(isOn: s.hapticsEnabled) { isOn in
                    AppSettings.shared.hapticsEnabled = isOn
                    if isOn { ThemeManager.shared.haptic() }
                }
            )
        ]
        built.append(SectionModel(
            id: .appearance,
            header: "Affichage & Miniatures",
            footer: nil,
            rows: appearanceRows
        ))

        // 4. Account
        let loggedIn = AccountSession.shared.isLoggedIn
        let username = AccountSession.shared.accountUsername
        var accountRows: [RowItem] = [
            RowItem(
                id: "account_status",
                title: "État du compte",
                subtitle: nil,
                symbol: loggedIn ? "person.crop.circle.badge.checkmark" : "person.crop.circle",
                badgeColor: loggedIn ? .systemGreen : .systemGray,
                kind: .info(detail: loggedIn ? (username.isEmpty ? "Connecté" : username) : "Non connecté")
            )
        ]
        if loggedIn {
            accountRows.append(RowItem(
                id: "refresh_session",
                title: "Rafraîchir la session",
                subtitle: nil,
                symbol: "arrow.clockwise",
                badgeColor: .systemBlue,
                kind: .action(destructive: false, tint: accent) { [weak self] in
                    self?.refreshAccountSession()
                }
            ))
            accountRows.append(RowItem(
                id: "logout_account",
                title: "Se déconnecter du compte",
                subtitle: nil,
                symbol: "rectangle.portrait.and.arrow.right",
                badgeColor: .systemRed,
                kind: .action(destructive: true, tint: nil) { [weak self] in
                    self?.confirmLogout()
                }
            ))
        } else {
            accountRows.append(RowItem(
                id: "login_account",
                title: "Se connecter à un compte",
                subtitle: nil,
                symbol: "person.badge.key.fill",
                badgeColor: accent,
                kind: .action(destructive: false, tint: accent) { [weak self] in
                    self?.presentLoginSheet()
                }
            ))
        }
        built.append(SectionModel(
            id: .account,
            header: "Compte",
            footer: nil,
            rows: accountRows
        ))

        // 5. Storage & Local Data
        let cacheMB = Double(NativeImageLoader.shared.currentDiskCacheBytes) / (1024.0 * 1024.0)
        let cacheText = String(format: "%.1f Mo", max(0.0, cacheMB))
        let savedCount = UserBookmarks.shared.getSavedVideos().count

        let videoCacheMB = Double(videoCacheBytes) / (1024.0 * 1024.0)
        let videoCacheText = videoCacheMB >= 1024
            ? String(format: "%.2f Go", videoCacheMB / 1024.0)
            : String(format: "%.0f Mo", max(0.0, videoCacheMB))
        let storageRows: [RowItem] = [
            RowItem(
                id: "clear_video_cache",
                title: "Vider le tampon vidéo",
                subtitle: "Segments pré-téléchargés (max \(s.prebufferLimit.shortLabel))",
                symbol: "film.stack.fill",
                badgeColor: .systemTeal,
                kind: .valueNavigation(detail: videoCacheText) { [weak self] in
                    self?.clearVideoCache()
                }
            ),
            RowItem(
                id: "clear_cache",
                title: "Vider le cache d'images",
                subtitle: "Libère la mémoire RAM et le cache disque",
                symbol: "trash.circle.fill",
                badgeColor: .systemOrange,
                kind: .valueNavigation(detail: cacheText) { [weak self] in
                    self?.clearImageCache()
                }
            ),
            RowItem(
                id: "clear_bookmarks",
                title: "Vider la liste « Enregistrées »",
                subtitle: "\(savedCount) vidéo\(savedCount > 1 ? "s" : "") dans la liste · ne touche pas aux vidéos hors ligne",
                symbol: "bookmark.slash.fill",
                badgeColor: .systemRed,
                kind: .action(destructive: true, tint: nil) { [weak self] in
                    self?.confirmClearSavedVideos()
                }
            ),
            RowItem(
                id: "clear_positions",
                title: "Effacer la progression de lecture",
                subtitle: "Barres rouges, « Reprendre » et « Continuer à regarder »",
                symbol: "clock.badge.xmark",
                badgeColor: .systemPurple,
                kind: .action(destructive: true, tint: nil) { [weak self] in
                    PlaybackPositionStore.shared.clearAll()
                    ThemeManager.shared.notificationHaptic(.success)
                    self?.showBanner("Progression de lecture effacée.")
                }
            ),
            RowItem(
                id: "reset_prefs",
                title: "Réinitialiser les préférences",
                subtitle: "Conserve votre code d'accès et votre compte",
                symbol: "arrow.counterclockwise",
                badgeColor: .systemGray,
                kind: .action(destructive: true, tint: nil) { [weak self] in
                    self?.confirmResetPreferences()
                }
            )
        ]
        built.append(SectionModel(
            id: .storage,
            header: "Stockage & Données",
            footer: nil,
            rows: storageRows
        ))

        // 6. About
        let versionString = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "4.1"
        let buildString = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "41"
        built.append(SectionModel(
            id: .about,
            header: "À propos",
            footer: nil,
            rows: [
                RowItem(
                    id: "version",
                    title: "Version",
                    subtitle: nil,
                    symbol: "info.circle.fill",
                    badgeColor: .systemGray,
                    kind: .info(detail: "\(versionString) (\(buildString))")
                ),
                RowItem(
                    id: "engine",
                    title: "Interface",
                    subtitle: nil,
                    symbol: "swift",
                    badgeColor: .systemOrange,
                    kind: .info(detail: "100 % native iOS · 0 WebView")
                )
            ]
        ))

        sections = built
    }

    // MARK: - Actions & Pickers

    private func handleLockToggle(wantOn: Bool) {
        if wantOn {
            presentPasscodeSheet(mode: .createNew)
        } else {
            presentPasscodeSheet(mode: .verifyToDisable)
        }
    }

    private func presentPasscodeSheet(mode: PasscodeEntryViewController_V37.FlowMode) {
        ThemeManager.shared.haptic()
        let vc = PasscodeEntryViewController_V37(mode: mode)
        vc.onSetupCompleted = { [weak self] savedCode in
            self?.reloadRows()
            if let code = savedCode {
                self?.showBanner("Code de \(code.count) chiffres enregistré\(PasscodeLengthChoice.storedNeedsValidation ? " (validation par ✓)" : ""). En cas d'erreur à l'ouverture, tapez-le suivi de « = » dans la Calculatrice.")
            } else {
                self?.showBanner("Verrouillage par code désactivé.")
            }
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            nav.sheetPresentationController?.detents = [.large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            nav.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(nav, animated: true)
        // Keep switch visually consistent if user swipes sheet away without finishing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.reloadRows()
        }
    }

    private func presentCalculatorPreview() {
        ThemeManager.shared.haptic()
        let calc = AppleCalculatorViewController_V37()
        calc.isPreviewMode = true
        calc.modalPresentationStyle = .fullScreen
        calc.onSecretUnlock = { [weak calc, weak self] in
            calc?.dismiss(animated: true) {
                self?.showBanner("Déverrouillage par « code + = » vérifié avec succès !")
            }
        }
        present(calc, animated: true)
    }

    private func presentLockDelayPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Exiger le code", message: nil, preferredStyle: .actionSheet)
        for option in AppSettings.LockDelay.allCases {
            let mark = (option == AppSettings.shared.lockDelay) ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: option.label + mark, style: .default) { [weak self] _ in
                AppSettings.shared.lockDelay = option
                self?.reloadRows()
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func presentVideoQualityPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Qualité vidéo préférée", message: nil, preferredStyle: .actionSheet)
        for q in AppSettings.VideoQuality.allCases {
            let mark = (q == AppSettings.shared.preferredVideoQuality) ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: q.label + mark, style: .default) { [weak self] _ in
                AppSettings.shared.preferredVideoQuality = q
                self?.reloadRows()
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func presentThemePicker() {
        ThemeManager.shared.haptic()
        let sheet = ThemeSelectionViewController_V29()
        sheet.onSelect = { [weak self] _ in
            self?.reloadRows()
        }
        present(sheet, animated: true)
    }

    private func presentAccentPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(title: "Couleur d'accentuation", message: nil, preferredStyle: .actionSheet)
        for choice in AppSettings.AccentChoice.allCases {
            let mark = (choice == AppSettings.shared.accentChoice) ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: choice.label + mark, style: .default) { [weak self] _ in
                AppSettings.shared.accentChoice = choice
                self?.reloadRows()
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func refreshAccountSession() {
        ThemeManager.shared.haptic()
        Task { [weak self] in
            AccountSession.shared.ensureFreshCookies()
            _ = await ModernAPIService.shared.ensureUsername()
            await MainActor.run {
                self?.reloadRows()
                self?.showBanner("Session et cookies synchronisés.")
            }
        }
    }

    private func presentLoginSheet() {
        ThemeManager.shared.haptic()
        let login = LoginViewController()
        login.delegate = self
        login.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            login.sheetPresentationController?.detents = [.large()]
            login.sheetPresentationController?.prefersGrabberVisible = true
            login.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(login, animated: true)
    }

    private func confirmLogout() {
        ThemeManager.shared.haptic()
        let alert = UIAlertController(
            title: "Se déconnecter ?",
            message: "Vos vidéos enregistrées localement et votre code d'accès seront conservés.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Se déconnecter", style: .destructive) { [weak self] _ in
            AccountSession.shared.logout {
                self?.reloadRows()
                self?.showBanner("Compte déconnecté.")
            }
        })
        present(alert, animated: true)
    }

    private func presentPrebufferPicker() {
        ThemeManager.shared.haptic()
        let sheet = UIAlertController(
            title: "Pré-téléchargement",
            message: "Quantité maximale de vidéo téléchargée à l'avance et gardée sur l'appareil. Plus c'est grand, moins il y a de coupures sur une connexion lente.",
            preferredStyle: .actionSheet
        )
        for opt in AppSettings.PrebufferLimit.allCases {
            let mark = (opt == AppSettings.shared.prebufferLimit) ? " ✓" : ""
            sheet.addAction(UIAlertAction(title: opt.label + mark, style: .default) { [weak self] _ in
                AppSettings.shared.prebufferLimit = opt
                self?.refreshVideoCacheSize()
            })
        }
        sheet.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        anchorSheet(sheet)
        present(sheet, animated: true)
    }

    private func refreshVideoCacheSize() {
        HLSCacheProxy.shared.currentCacheBytes { [weak self] bytes in
            guard let self = self else { return }
            self.videoCacheBytes = bytes
            self.rebuildSections()
            self.tableView.reloadData()
        }
    }

    private func clearVideoCache() {
        ThemeManager.shared.notificationHaptic(.success)
        HLSCacheProxy.shared.clearCache { [weak self] in
            self?.videoCacheBytes = 0
            self?.reloadRows()
            self?.showBanner("Tampon vidéo vidé.")
        }
    }

    private func clearImageCache() {
        ThemeManager.shared.notificationHaptic(.success)
        NativeImageLoader.shared.clearAllCaches()
        reloadRows()
        showBanner("Cache d'images vidé.")
    }

    private func confirmClearSavedVideos() {
        let saved = UserBookmarks.shared.getSavedVideos()
        guard !saved.isEmpty else {
            showBanner("La liste « Enregistrées » est déjà vide.")
            return
        }
        let alert = UIAlertController(
            title: "Supprimer les vidéos enregistrées ?",
            message: "Les \(saved.count) vidéo\(saved.count > 1 ? "s" : "") enregistrée\(saved.count > 1 ? "s" : "") localement sur cet appareil seront retirées (vos favoris en ligne ne sont pas touchés).",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Supprimer", style: .destructive) { [weak self] _ in
            for v in saved {
                UserBookmarks.shared.removeVideoBookmark(video: v)
            }
            ThemeManager.shared.notificationHaptic(.success)
            self?.reloadRows()
            self?.showBanner("Vidéos locales supprimées.")
        })
        present(alert, animated: true)
    }

    private func confirmResetPreferences() {
        let alert = UIAlertController(
            title: "Réinitialiser les préférences ?",
            message: "Les options de lecture et d'affichage reviendront à leurs valeurs par défaut. Votre code d'accès et votre compte resteront intacts.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        alert.addAction(UIAlertAction(title: "Réinitialiser", style: .destructive) { [weak self] _ in
            AppSettings.shared.resetPreferencesKeepingPasscode()
            ThemeManager.shared.notificationHaptic(.success)
            self?.reloadRows()
            self?.showBanner("Préférences réinitialisées.")
        })
        present(alert, animated: true)
    }

    private func anchorSheet(_ alert: UIAlertController) {
        if let pop = alert.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
    }

    private func deviceSupportsBiometrics() -> Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    // MARK: - Badge Icon Renderer (Apple Settings Rounded Square)

    private func makeSettingsBadge(symbol: String, color: UIColor) -> UIImage? {
        let size = CGSize(width: 30, height: 30)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 7)
            color.setFill()
            path.fill()

            let cfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            if let sym = UIImage(systemName: symbol, withConfiguration: cfg)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                let origin = CGPoint(
                    x: (size.width - sym.size.width) * 0.5,
                    y: (size.height - sym.size.height) * 0.5
                )
                sym.draw(at: origin)
            }
        }
    }

    private func showBanner(_ text: String) {
        let pill = UIView()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.backgroundColor = UIColor.black.withAlphaComponent(0.86)
        pill.layer.cornerRadius = 14
        pill.layer.cornerCurve = .continuous
        pill.alpha = 0

        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.text = text
        lbl.textColor = .white
        lbl.font = .preferredFont(forTextStyle: .footnote)
        lbl.adjustsFontForContentSizeCategory = true
        lbl.textAlignment = .center
        lbl.numberOfLines = 0
        pill.addSubview(lbl)

        view.addSubview(pill)
        NSLayoutConstraint.activate([
            lbl.topAnchor.constraint(equalTo: pill.topAnchor, constant: 10),
            lbl.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -10),
            lbl.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 16),
            lbl.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -16),

            pill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pill.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            pill.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20)
        ])

        UIView.animate(withDuration: 0.2) { pill.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            UIView.animate(withDuration: 0.2, animations: { pill.alpha = 0 }) { _ in
                pill.removeFromSuperview()
            }
        }
    }
}

// MARK: - UITableViewDataSource & UITableViewDelegate

extension SettingsViewController_V37: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].header
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].footer
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = sections[indexPath.section].rows[indexPath.row]
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        var content = UIListContentConfiguration.valueCell()
        content.text = item.title
        content.secondaryText = nil
        content.image = makeSettingsBadge(symbol: item.symbol, color: item.badgeColor)
        content.textProperties.adjustsFontForContentSizeCategory = true

        if let sub = item.subtitle, !sub.isEmpty {
            content = UIListContentConfiguration.subtitleCell()
            content.text = item.title
            content.secondaryText = sub
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
            content.image = makeSettingsBadge(symbol: item.symbol, color: item.badgeColor)
        }

        switch item.kind {
        case .toggle(let isOn, let handler):
            let sw = SwitchWithClosure(isOn: isOn, handler: handler)
            sw.onTintColor = ThemeManager.shared.accentColor
            cell.accessoryView = sw
            cell.selectionStyle = .none

        case .valueNavigation(let detail, _):
            if item.subtitle == nil {
                content.secondaryText = detail
            }
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default

        case .action(let destructive, let tint, _):
            if destructive {
                content.textProperties.color = .systemRed
            } else if let tint = tint {
                content.textProperties.color = tint
            }
            cell.accessoryType = .none
            cell.selectionStyle = .default

        case .info(let detail):
            content.secondaryText = detail
            cell.accessoryType = .none
            cell.selectionStyle = .none
        }

        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = sections[indexPath.section].rows[indexPath.row]
        switch item.kind {
        case .valueNavigation(_, let onTap):
            onTap()
        case .action(_, _, let onTap):
            onTap()
        case .toggle, .info:
            break
        }
    }
}

extension SettingsViewController_V37: LoginViewControllerDelegate {
    func loginDidSucceed() {
        dismiss(animated: true) { [weak self] in
            self?.reloadRows()
            self?.showBanner("Connecté avec succès.")
        }
    }

    func loginDidCancel() {
        dismiss(animated: true)
    }
}

// MARK: - Closure-Backed UISwitch

private final class SwitchWithClosure: UISwitch {
    private let handler: (Bool) -> Void

    init(isOn: Bool, handler: @escaping (Bool) -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.isOn = isOn
        addTarget(self, action: #selector(changed), for: .valueChanged)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func changed() {
        handler(isOn)
    }
}


// MARK: - Liens de soutien (Ko-fi + GitHub)
//
// Reproduction native du widget Ko-fi officiel (« Support me on Ko-fi », #72a4f2, T6S12AUCBR) :
// le script JavaScript du widget ne peut pas tourner dans une interface native, on dessine donc
// le même bouton (tasse Ko-fi + cœur) et on ouvre la page Ko-fi dans Safari.

enum SupportLinks {
    static let kofiURL = URL(string: "https://ko-fi.com/T6S12AUCBR")!
    static let githubURL = URL(string: "https://github.com/anonymousdev-1")!
    static let githubDisplay = "github.com/anonymousdev-1"

    static let kofiBlue = UIColor(red: 0x72 / 255.0, green: 0xA4 / 255.0, blue: 0xF2 / 255.0, alpha: 1)
    static let kofiRed = UIColor(red: 1.0, green: 0x5E / 255.0, blue: 0x5B / 255.0, alpha: 1)

    static let kofiCupImage: UIImage = kofiCup(side: 28)
    static let githubMarkImage: UIImage = githubMark(side: 24)

    static func open(_ url: URL) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    /// Logo GitHub (Octicon « mark-github »), grille 16 × 16.
    static func githubMarkPath() -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 8, y: 0))
        p.addCurve(to: CGPoint(x: 16, y: 8), controlPoint1: CGPoint(x: 12.42, y: 0), controlPoint2: CGPoint(x: 16, y: 3.58))
        p.addCurve(to: CGPoint(x: 10.55, y: 15.59), controlPoint1: CGPoint(x: 15.9991, y: 11.437), controlPoint2: CGPoint(x: 13.8064, y: 14.4907))
        p.addCurve(to: CGPoint(x: 10, y: 15.21), controlPoint1: CGPoint(x: 10.15, y: 15.67), controlPoint2: CGPoint(x: 10, y: 15.42))
        p.addCurve(to: CGPoint(x: 10.01, y: 13.01), controlPoint1: CGPoint(x: 10, y: 14.94), controlPoint2: CGPoint(x: 10.01, y: 14.08))
        p.addCurve(to: CGPoint(x: 9.47, y: 11.53), controlPoint1: CGPoint(x: 10.01, y: 12.26), controlPoint2: CGPoint(x: 9.76, y: 11.78))
        p.addCurve(to: CGPoint(x: 13.12, y: 7.58), controlPoint1: CGPoint(x: 11.25, y: 11.33), controlPoint2: CGPoint(x: 13.12, y: 10.65))
        p.addCurve(to: CGPoint(x: 12.3, y: 5.43), controlPoint1: CGPoint(x: 13.12, y: 6.7), controlPoint2: CGPoint(x: 12.81, y: 5.99))
        p.addCurve(to: CGPoint(x: 12.22, y: 3.31), controlPoint1: CGPoint(x: 12.38, y: 5.23), controlPoint2: CGPoint(x: 12.66, y: 4.41))
        p.addCurve(to: CGPoint(x: 10.02, y: 4.13), controlPoint1: CGPoint(x: 12.22, y: 3.31), controlPoint2: CGPoint(x: 11.55, y: 3.09))
        p.addCurve(to: CGPoint(x: 8.02, y: 3.86), controlPoint1: CGPoint(x: 9.38, y: 3.95), controlPoint2: CGPoint(x: 8.7, y: 3.86))
        p.addCurve(to: CGPoint(x: 6.02, y: 4.13), controlPoint1: CGPoint(x: 7.34, y: 3.86), controlPoint2: CGPoint(x: 6.66, y: 3.95))
        p.addCurve(to: CGPoint(x: 3.82, y: 3.31), controlPoint1: CGPoint(x: 4.49, y: 3.1), controlPoint2: CGPoint(x: 3.82, y: 3.31))
        p.addCurve(to: CGPoint(x: 3.74, y: 5.43), controlPoint1: CGPoint(x: 3.38, y: 4.41), controlPoint2: CGPoint(x: 3.66, y: 5.23))
        p.addCurve(to: CGPoint(x: 2.92, y: 7.58), controlPoint1: CGPoint(x: 3.23, y: 5.99), controlPoint2: CGPoint(x: 2.92, y: 6.7))
        p.addCurve(to: CGPoint(x: 6.56, y: 11.53), controlPoint1: CGPoint(x: 2.92, y: 10.64), controlPoint2: CGPoint(x: 4.78, y: 11.33))
        p.addCurve(to: CGPoint(x: 6.05, y: 12.6), controlPoint1: CGPoint(x: 6.33, y: 11.73), controlPoint2: CGPoint(x: 6.12, y: 12.08))
        p.addCurve(to: CGPoint(x: 3.72, y: 11.94), controlPoint1: CGPoint(x: 5.59, y: 12.81), controlPoint2: CGPoint(x: 4.44, y: 13.15))
        p.addCurve(to: CGPoint(x: 2.49, y: 11.12), controlPoint1: CGPoint(x: 3.57, y: 11.7), controlPoint2: CGPoint(x: 3.12, y: 11.11))
        p.addCurve(to: CGPoint(x: 2.5, y: 11.65), controlPoint1: CGPoint(x: 1.82, y: 11.13), controlPoint2: CGPoint(x: 2.22, y: 11.5))
        p.addCurve(to: CGPoint(x: 3.32, y: 12.78), controlPoint1: CGPoint(x: 2.84, y: 11.84), controlPoint2: CGPoint(x: 3.23, y: 12.55))
        p.addCurve(to: CGPoint(x: 6.01, y: 13.72), controlPoint1: CGPoint(x: 3.48, y: 13.23), controlPoint2: CGPoint(x: 4, y: 14.09))
        p.addCurve(to: CGPoint(x: 6.02, y: 15.21), controlPoint1: CGPoint(x: 6.01, y: 14.39), controlPoint2: CGPoint(x: 6.02, y: 15.02))
        p.addCurve(to: CGPoint(x: 5.47, y: 15.59), controlPoint1: CGPoint(x: 6.02, y: 15.42), controlPoint2: CGPoint(x: 5.87, y: 15.66))
        p.addCurve(to: CGPoint(x: -0, y: 8), controlPoint1: CGPoint(x: 2.2022, y: 14.5023), controlPoint2: CGPoint(x: -0.0018, y: 11.4441))
        p.addCurve(to: CGPoint(x: 8, y: 0), controlPoint1: CGPoint(x: 0, y: 3.58), controlPoint2: CGPoint(x: 3.58, y: 0))
        p.close()
        return p
    }

    static func githubMark(side: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let image = renderer.image { _ in
            let p = githubMarkPath()
            p.apply(CGAffineTransform(scaleX: side / 16, y: side / 16))
            UIColor.black.setFill()
            p.fill()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    /// Tasse Ko-fi blanche avec cœur rouge, grille 24 × 24.
    static func kofiCup(side: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let image = renderer.image { ctx in
            ctx.cgContext.scaleBy(x: side / 24, y: side / 24)
            let handle = UIBezierPath(roundedRect: CGRect(x: 13.6, y: 8.4, width: 7.4, height: 7.0), cornerRadius: 3.5)
            handle.lineWidth = 2.3
            UIColor.white.setStroke()
            handle.stroke()
            let body = UIBezierPath(roundedRect: CGRect(x: 2.4, y: 5.6, width: 14.2, height: 13.6),
                                    byRoundingCorners: [.bottomLeft, .bottomRight, .topLeft, .topRight],
                                    cornerRadii: CGSize(width: 1.6, height: 1.6))
            let bottom = UIBezierPath(roundedRect: CGRect(x: 2.4, y: 8.0, width: 14.2, height: 11.2),
                                      byRoundingCorners: [.bottomLeft, .bottomRight],
                                      cornerRadii: CGSize(width: 5, height: 5))
            UIColor.white.setFill()
            body.addClip()
            bottom.fill()
            UIBezierPath(rect: CGRect(x: 2.4, y: 5.6, width: 14.2, height: 6)).fill()
            ctx.cgContext.resetClip()
            kofiRed.setFill()
            heartPath(in: CGRect(x: 6.2, y: 9.4, width: 6.6, height: 6.0)).fill()
        }
        return image.withRenderingMode(.alwaysOriginal)
    }

    private static func heartPath(in r: CGRect) -> UIBezierPath {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        let p = UIBezierPath()
        p.move(to: pt(0.5, 0.95))
        p.addCurve(to: pt(0, 0.3), controlPoint1: pt(0.15, 0.68), controlPoint2: pt(0, 0.5))
        p.addCurve(to: pt(0.27, 0), controlPoint1: pt(0, 0.12), controlPoint2: pt(0.12, 0))
        p.addCurve(to: pt(0.5, 0.16), controlPoint1: pt(0.38, 0), controlPoint2: pt(0.46, 0.06))
        p.addCurve(to: pt(0.73, 0), controlPoint1: pt(0.54, 0.06), controlPoint2: pt(0.62, 0))
        p.addCurve(to: pt(1, 0.3), controlPoint1: pt(0.88, 0), controlPoint2: pt(1, 0.12))
        p.addCurve(to: pt(0.5, 0.95), controlPoint1: pt(1, 0.5), controlPoint2: pt(0.85, 0.68))
        p.close()
        return p
    }
}

/// Bas des Paramètres : bouton Ko-fi (widget officiel reproduit nativement) + lien GitHub.
final class SupportFooterView_V44: UIView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        build()
    }

    private func build() {
        backgroundColor = .clear

        let header = UILabel()
        header.text = "Soutenir le projet"
        header.font = .preferredFont(forTextStyle: .footnote)
        header.adjustsFontForContentSizeCategory = true
        header.textColor = .secondaryLabel

        var kofi = UIButton.Configuration.filled()
        kofi.title = Localizer.shared.translate("Me soutenir sur Ko-fi") as String
        kofi.image = SupportLinks.kofiCupImage
        kofi.imagePadding = 10
        kofi.baseBackgroundColor = SupportLinks.kofiBlue
        kofi.baseForegroundColor = .white
        kofi.cornerStyle = .large
        kofi.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        kofi.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = SupportFooterView_V44.rounded(size: 16, weight: .bold)
            return out
        }
        let kofiButton = UIButton(configuration: kofi)
        kofiButton.titleLabel?.adjustsFontSizeToFitWidth = true
        kofiButton.layer.shadowColor = SupportLinks.kofiBlue.cgColor
        kofiButton.layer.shadowOpacity = 0.35
        kofiButton.layer.shadowRadius = 8
        kofiButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        kofiButton.addAction(UIAction { _ in SupportLinks.open(SupportLinks.kofiURL) }, for: .touchUpInside)

        var gh = UIButton.Configuration.filled()
        gh.title = Localizer.shared.translate("Mon GitHub") as String
        gh.subtitle = SupportLinks.githubDisplay
        gh.image = SupportLinks.githubMarkImage
        gh.imagePadding = 12
        gh.titleAlignment = .leading
        gh.baseBackgroundColor = .label
        gh.baseForegroundColor = .systemBackground
        gh.cornerStyle = .large
        gh.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        gh.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = SupportFooterView_V44.rounded(size: 16, weight: .bold)
            return out
        }
        gh.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .medium)
            return out
        }
        let ghButton = UIButton(configuration: gh)
        ghButton.addAction(UIAction { _ in SupportLinks.open(SupportLinks.githubURL) }, for: .touchUpInside)

        let thanks = UILabel()
        thanks.text = "Merci pour votre soutien ❤️"
        thanks.font = .preferredFont(forTextStyle: .footnote)
        thanks.adjustsFontForContentSizeCategory = true
        thanks.textColor = .secondaryLabel
        thanks.textAlignment = .center
        thanks.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [header, kofiButton, ghButton, thanks])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(8, after: header)
        stack.setCustomSpacing(14, after: ghButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let fullWidth = stack.widthAnchor.constraint(equalTo: widthAnchor, constant: -40)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -32),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            fullWidth,
            kofiButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50),
            ghButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 54)
        ])
    }

    fileprivate static func rounded(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: d, size: size)
        }
        return base
    }
}
