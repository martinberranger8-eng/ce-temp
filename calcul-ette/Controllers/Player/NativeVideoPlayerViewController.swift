//
//  NativeVideoPlayerViewController_V43.swift
//
//  V43 (bêta) : le bouton 🎥 est posé dans un calque AU-DESSUS du lecteur (hors de la
//  hiérarchie d'AVPlayerViewController) → toujours visible et utilisable pendant la
//  lecture, plus seulement avec les commandes/pause. Bord droit, à mi-hauteur (façon
//  TikTok), suit la rotation. Signale la lecture au moteur de téléchargement intelligent.
//
//  V42 (bêta) : bouton 🎥 « Filmer pendant la lecture » (caméra avant / arrière / les deux)
//  avec petit aperçu optionnel. La caméra ne s'allume QUE sur appui explicite (ou si
//  l'utilisateur a choisi « Lire et filmer » sur la fiche) ; arrêt auto à la fermeture.
//
//  V41 (bêta) : lecture hors ligne (fichier local), « Reprendre à 3:24 » façon Netflix
//  (+ bouton Recommencer), double-tap gauche/droite = ∓10 s façon YouTube (cumulable),
//  double-tap au centre = remplir l'écran, gestes de vitesse identiques aux Shorties :
//  maintenir = 2×, glisser ↓ = bloqué, re-maintenir = rien, re-glisser ↓ = 1×.
//
//  V40: + pré-téléchargement disque (HLSCacheProxy) en 1er essai, mode connexion faible,
//  appui long côté gauche/droit = 2× (glisser ↓ pour verrouiller), appui long centre =
//  menu vitesse personnalisée, vitesses 0,5×→3× dans le menu natif (iOS 16+).
//  calcul'ette
//
//  V36: Full-screen 100% native AVPlayerViewController — preserves V33 multi-candidate
//  MP4/HLS + NativeMediaResourceLoader fallback and integrates `AppSettings` playback
//  preferences (`startVideosMuted`, `allowPictureInPicture`, `autoPlayOnOpen`),
//  plus automatic pause when `AppLockManager` locks the app.
//

import AVFoundation
import AVKit
import UIKit

extension Notification.Name {
    static let didEngageAppLock = Notification.Name("didEngageAppLock")
}

final class NativeVideoPlayerViewController: AVPlayerViewController, UIGestureRecognizerDelegate {
    private struct Attempt {
        let url: URL
        let detail: String
        let referer: String
        let useResourceLoader: Bool
        var isLocal: Bool = false
    }

    private let attempts: [Attempt]
    private var currentAttemptIndex = 0
    private var activeLoader: NativeMediaResourceLoader?
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var stallWorkItem: DispatchWorkItem?
    private var didReportTerminalFailure = false
    private var didStartPlaying = false
    private var collectedErrors: [String] = []

    var onFailure: ((String?) -> Void)?

    // V41 : reprise de lecture & hors ligne
    /// Identifiant de la vidéo (pour « Reprendre » et les barres de progression).
    var videoID: String?
    /// Si `false`, démarre au début même si une position est mémorisée.
    var allowResume = true
    // V42 : filmer pendant la lecture
    /// Titre de la vidéo (métadonnées de l'enregistrement caméra).
    var videoTitle: String?
    var sourceVideo: Video?
    /// Choisi explicitement par l'utilisateur (« Lire et filmer ») : démarre la caméra à l'ouverture.
    var autoRecordMode: CameraCaptureMode?
    private var didAutoRecord = false
    private let cameraHUD = CameraRecordingHUD(style: .floating)
    private let cameraOverlay = CameraOverlayContainerView()
    private let stallDetector = PlaybackStallDetector()
    private var didHandleResume = false
    private var periodicObserver: Any?
    private let resumePill = UIButton(type: .system)
    private var resumePillHide: DispatchWorkItem?
    private var holdingLocked = false
    private var unlockedThisGesture = false
    private var isFastLocked: Bool { baseRate >= 1.999 }
    // Double-tap ∓10 s
    private let seekBubbleLeft = UILabel()
    private let seekBubbleRight = UILabel()
    private var seekAccum: Double = 0
    private var seekAccumSide: Int = 0
    private var seekAccumReset: DispatchWorkItem?

    // V40 : vitesse
    private let speedPill = SpeedBoostPillView()
    private var baseRate: Float = 1.0
    private var boostActive = false
    private var boostRate: Float = 2.0
    private var boostStartY: CGFloat = 0
    private var boostLockedThisGesture = false
    private var effectiveRate: Float { boostActive ? boostRate : baseRate }

    init(candidates: [ModernAPIService.StreamCandidate]) {
        var list: [Attempt] = []
        let ordered: [ModernAPIService.StreamCandidate] = {
            var base: [ModernAPIService.StreamCandidate] = candidates
            // V4.5.2 : qualité choisie par appui long sur « Lire » — les flux les plus proches
            // de la cible (sans la dépasser) sont essayés en premier.
            let target = AppSettings.shared.playbackQuality
            if target > 0, base.count > 1 {
                base = base.enumerated().sorted { a, b in
                    let ha = StreamQualityHint.height(fromDetail: a.element.detail)
                    let hb = StreamQualityHint.height(fromDetail: b.element.detail)
                    let okA = (ha > 0 && ha <= target) ? 1 : 0
                    let okB = (hb > 0 && hb <= target) ? 1 : 0
                    if okA != okB { return okA > okB }
                    if okA == 1 && ha != hb { return ha > hb }
                    let da = abs(ha - target), db = abs(hb - target)
                    if da != db { return da < db }
                    return a.offset < b.offset
                }.map { $0.element }
                return base
            }
            guard AppSettings.shared.lowBandwidthMode else { return candidates }
            return base.enumerated().sorted { a, b in
                let ha = StreamQualityHint.height(fromDetail: a.element.detail)
                let hb = StreamQualityHint.height(fromDetail: b.element.detail)
                let okA = (ha > 0 && ha <= 480) ? 1 : 0
                let okB = (hb > 0 && hb <= 480) ? 1 : 0
                if okA != okB { return okA > okB }
                if okA == 1 && ha != hb { return ha > hb }
                return a.offset < b.offset
            }.map { $0.element }
        }()
        for c in ordered {
            if c.source == "hls", let proxied = HLSCacheProxy.shared.proxiedURL(for: c.url) {
                list.append(Attempt(url: proxied, detail: "\(c.detail) (tampon)", referer: c.referer, useResourceLoader: false))
            }
            list.append(Attempt(url: c.url, detail: c.detail, referer: c.referer, useResourceLoader: false))
            if c.source == "mp4" {
                list.append(Attempt(url: c.url, detail: "\(c.detail) (loader)", referer: c.referer, useResourceLoader: true))
            }
        }
        self.attempts = list
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    /// V41 : lecture d'une vidéo téléchargée (aucun réseau nécessaire).
    init(offlineURL: URL) {
        self.attempts = [Attempt(url: offlineURL, detail: "Hors ligne", referer: "", useResourceLoader: false, isLocal: true)]
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    convenience init(streamURL: URL, sourceDetail: String = "") {
        let single = ModernAPIService.StreamCandidate(
            url: streamURL,
            source: streamURL.path.lowercased().hasSuffix(".m3u8") ? "hls" : "mp4",
            detail: sourceDetail,
            referer: "https://www.pornhub.com/"
        )
        self.init(candidates: [single])
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        showsPlaybackControls = true
        allowsPictureInPicturePlayback = AppSettings.shared.allowPictureInPicture
        if #available(iOS 16.0, *) {
            let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]
            speeds = rates.map { r in
                AVPlaybackSpeed(rate: r, localizedName: PlaybackSpeedSheetViewController.format(r))
            }
        }
        setupSpeedGestures()
        setupResumePill()
        setupDoubleTapSeek()
        setupCameraHUD()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onItemDidEnd(_:)),
            name: .AVPlayerItemDidPlayToEndTime,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAppLocked),
            name: .didEngageAppLock,
            object: nil
        )

        if !CameraRecorder.shared.overridesAudioSession {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }

        startAttempt(at: 0)
    }

    @objc private func onAppLocked() {
        // Immediately silence & pause playback if the app locks or enters Calculator decoy mode!
        player?.pause()
        savePosition(final: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        PlaybackActivity.shared.begin(self)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIView.animate(withDuration: 0.15) { self.cameraOverlay.alpha = 0 }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        attachCameraOverlay()
        cameraHUD.didAppear()
        if let m = autoRecordMode, !didAutoRecord {
            didAutoRecord = true
            cameraHUD.start(mode: m)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if viewIfLoaded?.window != nil, cameraOverlay.superview != nil { attachCameraOverlay() }
        cameraHUD.hostDidLayout()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        PlaybackActivity.shared.end(self)
        cameraHUD.didDisappear()
        if isBeingDismissed || parent == nil || presentingViewController == nil {
            cameraOverlay.removeFromSuperview()
        }
        if isBeingDismissed || parent == nil {
            cleanup()
        }
    }

    private func startAttempt(at index: Int) {
        guard index < attempts.count else {
            finishWithFailure()
            return
        }
        currentAttemptIndex = index
        let attempt = attempts[index]

        statusObservation?.invalidate()
        statusObservation = nil
        stallWorkItem?.cancel()
        stallWorkItem = nil
        activeLoader?.invalidate()
        activeLoader = nil

        let item: AVPlayerItem
        if attempt.isLocal {
            // V43.3 : fichier chiffré → déchiffré à la volée, jamais écrit en clair.
            item = AVPlayerItem(asset: VaultPlayback.asset(for: attempt.url))
        } else if attempt.useResourceLoader {
            let pair = NativeMediaResourceLoader.playerItem(for: attempt.url, referer: attempt.referer)
            item = pair.0
            activeLoader = pair.1
        } else {
            item = NativeMediaResourceLoader.directPlayerItem(for: attempt.url, referer: attempt.referer)
        }
        item.audioTimePitchAlgorithm = .spectral
        if attempt.url.host == "127.0.0.1" {
            item.preferredForwardBufferDuration = 0
        } else if HLSCacheProxy.shared.isEnabled {
            item.preferredForwardBufferDuration = 120
        }

        if let existingPlayer = player {
            existingPlayer.replaceCurrentItem(with: item)
        } else {
            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.automaticallyWaitsToMinimizeStalling = true
            avPlayer.isMuted = AppSettings.shared.startVideosMuted
            self.player = avPlayer
            observeTimeControl(on: avPlayer)
            installPositionObserver(on: avPlayer)
            cameraHUD.sourceDidChange()
        }

        let shouldAutoPlay = AppSettings.shared.autoPlayOnOpen

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.stallWorkItem?.cancel()
                    self.applyResumeIfNeeded(item: observedItem)
                    if shouldAutoPlay {
                        self.player?.play()
                        if abs(self.effectiveRate - 1.0) > 0.001 { self.player?.rate = self.effectiveRate }
                    }
                case .failed:
                    let base = observedItem.error?.localizedDescription ?? "Échec flux"
                    let loaderDetail = self.activeLoader?.lastFailure ?? ""
                    let combined = [attempt.detail, base, loaderDetail.isEmpty ? nil : loaderDetail]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    self.collectedErrors.append(combined)
                    self.advanceToNextAttempt()
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        // V43.1 : vérification plus courte — 6 s par source (local : 4 s), 15 s pour la dernière.
        let isLastAttempt = index + 1 >= attempts.count
        let checkDelay: TimeInterval = attempt.isLocal ? 4 : (isLastAttempt ? 15 : 6)
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self = self, !self.didStartPlaying, self.currentAttemptIndex == index else { return }
            guard self.player?.currentItem?.status == .unknown else { return }
            self.collectedErrors.append("\(attempt.detail) · délai dépassé")
            if self.currentAttemptIndex + 1 < self.attempts.count {
                self.advanceToNextAttempt()
            } else {
                self.finishWithFailure()
            }
        }
        stallWorkItem = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + checkDelay, execute: watchdog)

        if shouldAutoPlay {
            player?.play()
        }
    }

    private func observeTimeControl(on avPlayer: AVPlayer) {
        timeControlObservation?.invalidate()
        timeControlObservation = avPlayer.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            let status = observedPlayer.timeControlStatus
            DispatchQueue.main.async { [weak self] in
                self?.stallDetector.update(status)
                guard status == .playing else { return }
                self?.didStartPlaying = true
                self?.stallWorkItem?.cancel()
            }
        }
    }

    private func advanceToNextAttempt() {
        guard !didReportTerminalFailure else { return }
        let next = currentAttemptIndex + 1
        if next < attempts.count {
            startAttempt(at: next)
        } else {
            finishWithFailure()
        }
    }

    private func finishWithFailure() {
        guard !didReportTerminalFailure else { return }
        didReportTerminalFailure = true
        let summary = collectedErrors.first ?? "Flux vidéo indisponible."
        let callback = onFailure
        cleanup()

        if presentingViewController != nil {
            dismiss(animated: true) {
                callback?(summary)
            }
        } else {
            callback?(summary)
        }
    }

    private func cleanup() {
        savePosition(final: true)
        if let obs = periodicObserver {
            player?.removeTimeObserver(obs)
            periodicObserver = nil
        }
        NotificationCenter.default.removeObserver(self, name: .didEngageAppLock, object: nil)
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: nil)
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        stallWorkItem?.cancel()
        stallWorkItem = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        activeLoader?.invalidate()
        activeLoader = nil
    }


    // MARK: - V40 Vitesse (appui long)

    private func setupSpeedGestures() {
        view.addSubview(speedPill)
        NSLayoutConstraint.activate([
            speedPill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 54),
            speedPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            speedPill.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32)
        ])
        speedPill.onTapWhenLocked = { [weak self] in
            ThemeManager.shared.haptic(.light)
            self?.setBaseRate(1.0)
        }

        let lp = UILongPressGestureRecognizer(target: self, action: #selector(onSpeedLongPress(_:)))
        lp.minimumPressDuration = 0.35
        lp.allowableMovement = 10
        lp.cancelsTouchesInView = false
        lp.delegate = self
        view.addGestureRecognizer(lp)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v: UIView? = touch.view
        while let current = v, current !== view {
            if current is UIControl || current === speedPill || current is CameraHUDTouchBlocking { return false }
            v = current.superview
        }
        return true
    }

    @objc private func onSpeedLongPress(_ g: UILongPressGestureRecognizer) {
        let loc = g.location(in: view)
        switch g.state {
        case .began:
            if #available(iOS 16.0, *), let p = player, p.defaultRate > 0, !boostActive {
                baseRate = p.defaultRate
            }
            let fraction = loc.x / max(1, view.bounds.width)
            if fraction < 0.33 || fraction > 0.67 {
                view.bringSubviewToFront(speedPill)
                boostStartY = loc.y
                if isFastLocked {
                    // Déjà en 2× bloqué : maintenir ne change rien
                    holdingLocked = true
                    unlockedThisGesture = false
                    ThemeManager.shared.haptic(.light)
                    speedPill.showText("\(PlaybackSpeedSheetViewController.badge(baseRate)) bloqué · glisse ↓ pour revenir à 1×", symbol: "chevron.down", locked: true)
                } else {
                    boostActive = true
                    boostLockedThisGesture = false
                    boostRate = 2.0
                    ThemeManager.shared.haptic(.medium)
                    applyRate(forcePlay: true)
                    speedPill.showText("2× · glisse ↓ pour bloquer", symbol: "forward.fill", locked: false)
                }
            } else {
                ThemeManager.shared.haptic(.medium)
                presentSpeedSheet()
            }
        case .changed:
            let dy = loc.y - boostStartY
            if boostActive, !boostLockedThisGesture, dy > 70 {
                boostLockedThisGesture = true
                baseRate = boostRate
                ThemeManager.shared.notificationHaptic(.success)
                speedPill.showText("2× bloqué · rappuie + glisse ↓ pour 1×", symbol: nil, locked: true)
            } else if holdingLocked, !unlockedThisGesture, dy > 70 {
                unlockedThisGesture = true
                baseRate = 1.0
                applyRate(forcePlay: false)
                ThemeManager.shared.notificationHaptic(.success)
                speedPill.showText("1× · vitesse normale", symbol: "play.fill", locked: false)
            }
        case .ended, .cancelled, .failed:
            if holdingLocked {
                holdingLocked = false
                if unlockedThisGesture {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                        guard let self = self, !self.boostActive, !self.holdingLocked, abs(self.baseRate - 1.0) < 0.001 else { return }
                        self.speedPill.hide()
                    }
                } else {
                    speedPill.show(rate: baseRate, locked: true, hintSwipe: false)
                    scheduleCompactPill()
                }
                unlockedThisGesture = false
                return
            }
            guard boostActive else { return }
            boostActive = false
            applyRate(forcePlay: false)
            if boostLockedThisGesture || abs(baseRate - 1.0) > 0.001 {
                speedPill.show(rate: baseRate, locked: true, hintSwipe: false)
                scheduleCompactPill()
            } else {
                speedPill.hide()
            }
            boostLockedThisGesture = false
        default:
            break
        }
    }

    private func applyRate(forcePlay: Bool) {
        guard let p = player else { return }
        if #available(iOS 16.0, *) {
            p.defaultRate = effectiveRate
        }
        if forcePlay || p.timeControlStatus != .paused {
            p.rate = effectiveRate
        }
    }

    private func setBaseRate(_ r: Float) {
        baseRate = r
        applyRate(forcePlay: false)
        if abs(r - 1.0) > 0.001 {
            view.bringSubviewToFront(speedPill)
            speedPill.show(rate: r, locked: true, hintSwipe: false)
            scheduleCompactPill()
        } else {
            speedPill.hide()
        }
    }

    private func scheduleCompactPill() {
        let r = baseRate
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, !self.boostActive, abs(self.baseRate - r) < 0.001 else { return }
            self.speedPill.compact(rate: r)
        }
    }

    private func presentSpeedSheet() {
        guard presentedViewController == nil else { return }
        let sheet = PlaybackSpeedSheetViewController()
        sheet.currentRate = baseRate
        sheet.onRateChange = { [weak self] r in
            self?.setBaseRate(r)
        }
        let muted = player?.isMuted ?? false
        sheet.options = [
            .init(title: "Son coupé", symbol: "speaker.slash.fill", toggleState: muted) { [weak self] on in
                self?.player?.isMuted = on
            },
            .init(title: "Reculer de 10 s", symbol: "gobackward.10") { [weak self] _ in
                self?.seek(by: -10)
            },
            .init(title: "Avancer de 10 s", symbol: "goforward.10") { [weak self] _ in
                self?.seek(by: 10)
            },
            .init(title: "Avancer de 1 min", symbol: "goforward.60") { [weak self] _ in
                self?.seek(by: 60)
            },
            cameraSheetOption()
        ]
        present(sheet, animated: true)
    }

    private func seek(by seconds: Double) {
        guard let p = player else { return }
        let now = p.currentTime().seconds
        guard now.isFinite else { return }
        var target = max(0, now + seconds)
        if let d = p.currentItem?.duration.seconds, d.isFinite, d > 0 { target = min(target, d - 0.5) }
        p.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - V41 Reprendre la lecture

    private func installPositionObserver(on avPlayer: AVPlayer) {
        guard periodicObserver == nil else { return }
        periodicObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            self?.savePosition(final: false)
        }
    }

    private func savePosition(final: Bool) {
        guard let id = videoID, didHandleResume, let p = player, let item = p.currentItem else { return }
        let pos = p.currentTime().seconds
        let dur = item.duration.seconds
        guard pos.isFinite, dur.isFinite, dur > 0 else { return }
        PlaybackPositionStore.shared.save(videoID: id, position: pos, duration: dur)
        if final { PlaybackPositionStore.shared.notify() }
    }

    private func applyResumeIfNeeded(item: AVPlayerItem) {
        guard !didHandleResume else { return }
        didHandleResume = true
        guard allowResume, AppSettings.shared.autoResumePlayback,
              let id = videoID,
              let pos = PlaybackPositionStore.shared.resumePosition(for: id) else { return }
        let target = max(0, pos - 2)
        item.seek(to: CMTime(seconds: target, preferredTimescale: 600), completionHandler: nil)
        showResumePill(at: target)
    }

    private func setupResumePill() {
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.buttonSize = .medium
        cfg.baseBackgroundColor = UIColor.black.withAlphaComponent(0.72)
        cfg.baseForegroundColor = .white
        cfg.image = UIImage(systemName: "arrow.counterclockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))
        cfg.imagePadding = 8
        resumePill.configuration = cfg
        resumePill.translatesAutoresizingMaskIntoConstraints = false
        resumePill.alpha = 0
        resumePill.isHidden = true
        resumePill.addTarget(self, action: #selector(onRestartTap), for: .touchUpInside)
        view.addSubview(resumePill)
        NSLayoutConstraint.activate([
            resumePill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            resumePill.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -96)
        ])
    }

    private func showResumePill(at seconds: Double) {
        var cfg = resumePill.configuration
        cfg?.title = "Reprise à \(OfflineFormat.time(seconds)) · Recommencer"
        resumePill.configuration = cfg
        resumePill.isHidden = false
        view.bringSubviewToFront(resumePill)
        UIView.animate(withDuration: 0.25) { self.resumePill.alpha = 1 }
        resumePillHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hideResumePill() }
        resumePillHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func hideResumePill() {
        UIView.animate(withDuration: 0.25, animations: { self.resumePill.alpha = 0 }) { _ in
            self.resumePill.isHidden = true
        }
    }

    @objc private func onRestartTap() {
        ThemeManager.shared.haptic(.light)
        player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player?.play()
        if abs(effectiveRate - 1.0) > 0.001 { player?.rate = effectiveRate }
        hideResumePill()
    }

    // MARK: - V41 Double-tap ∓10 s (YouTube)

    private func setupDoubleTapSeek() {
        for (lbl, left) in [(seekBubbleLeft, true), (seekBubbleRight, false)] {
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.font = .systemFont(ofSize: 15, weight: .bold)
            lbl.textColor = .white
            lbl.textAlignment = .center
            lbl.backgroundColor = UIColor.white.withAlphaComponent(0.18)
            lbl.layer.cornerRadius = 48
            lbl.layer.masksToBounds = true
            lbl.alpha = 0
            lbl.isUserInteractionEnabled = false
            view.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.widthAnchor.constraint(equalToConstant: 96),
                lbl.heightAnchor.constraint(equalToConstant: 96),
                lbl.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                left
                    ? lbl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 36)
                    : lbl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -36)
            ])
        }

        let dt = UITapGestureRecognizer(target: self, action: #selector(onDoubleTapSeek(_:)))
        dt.numberOfTapsRequired = 2
        dt.cancelsTouchesInView = false
        dt.delegate = self
        view.addGestureRecognizer(dt)
    }

    @objc private func onDoubleTapSeek(_ g: UITapGestureRecognizer) {
        let loc = g.location(in: view)
        let fraction = loc.x / max(1, view.bounds.width)
        if fraction < 0.35 {
            accumulateSeek(side: -1)
        } else if fraction > 0.65 {
            accumulateSeek(side: 1)
        } else {
            ThemeManager.shared.haptic(.light)
            videoGravity = (videoGravity == .resizeAspectFill) ? .resizeAspect : .resizeAspectFill
        }
    }

    private func accumulateSeek(side: Int) {
        ThemeManager.shared.haptic(.light)
        if seekAccumSide != side { seekAccum = 0 }
        seekAccumSide = side
        seekAccum += 10
        seek(by: Double(side) * 10)

        let lbl = side < 0 ? seekBubbleLeft : seekBubbleRight
        lbl.text = side < 0 ? "◀◀\n\(Int(seekAccum)) s" : "▶▶\n\(Int(seekAccum)) s"
        lbl.numberOfLines = 2
        view.bringSubviewToFront(lbl)
        lbl.layer.removeAllAnimations()
        lbl.alpha = 1
        lbl.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        UIView.animate(withDuration: 0.18) { lbl.transform = .identity }

        seekAccumReset?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            UIView.animate(withDuration: 0.3) { lbl.alpha = 0 }
            self.seekAccum = 0
            self.seekAccumSide = 0
        }
        seekAccumReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    // MARK: - V42 Filmer pendant la lecture

    private func setupCameraHUD() {
        // Calque indépendant d'AVKit : AVPlayerViewController masque/recouvre ce qu'on
        // ajoute dans sa propre vue quand ses commandes disparaissent.
        cameraOverlay.frame = view.bounds
        cameraOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cameraOverlay.onLayout = { [weak self] in self?.cameraHUD.hostDidLayout() }

        let btn = cameraHUD.recordButton
        cameraHUD.usesActionSheet = true
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.layer.shadowColor = UIColor.black.cgColor
        btn.layer.shadowOpacity = 0.35
        btn.layer.shadowRadius = 6
        btn.layer.shadowOffset = CGSize(width: 0, height: 2)
        cameraOverlay.addSubview(btn)
        let guide = cameraOverlay.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            // V43.1 : en haut à droite, sous la barre du lecteur, toujours visible.
            btn.topAnchor.constraint(equalTo: guide.topAnchor, constant: 54),
            btn.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -14),
            btn.widthAnchor.constraint(equalToConstant: 46),
            btn.heightAnchor.constraint(equalToConstant: 46)
        ])
        cameraHUD.install(in: cameraOverlay, presenter: self,
                          indicatorTop: guide.topAnchor, constant: 60,
                          previewTopInset: 104, previewBottomInset: 110)
        cameraHUD.sourceProvider = { [weak self] in
            guard let self = self else { return (id: nil, title: nil, video: nil) }
            return (id: self.videoID, title: self.resolvedVideoTitle(), video: self.sourceVideo)
        }
        cameraHUD.playerProvider = { [weak self] in self?.player }
    }

    /// Place le calque caméra juste au-dessus de la vue du lecteur, dans le conteneur de
    /// présentation (il tourne avec le lecteur ; une feuille ouverte par-dessus le recouvre).
    private func attachCameraOverlay() {
        let container: UIView = view.superview ?? view
        if cameraOverlay.superview !== container {
            cameraOverlay.removeFromSuperview()
            if container === view {
                cameraOverlay.frame = view.bounds
                cameraOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            } else {
                cameraOverlay.frame = view.frame
                cameraOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            }
            container.addSubview(cameraOverlay)
        } else if container !== view, cameraOverlay.frame != view.frame {
            cameraOverlay.frame = view.frame
        }
        if container.subviews.last !== cameraOverlay {
            container.bringSubviewToFront(cameraOverlay)
        }
        if cameraOverlay.alpha < 1 {
            UIView.animate(withDuration: 0.2) { self.cameraOverlay.alpha = 1 }
        }
    }

    private func cameraSheetOption() -> PlaybackSpeedSheetViewController.Option {
        if CameraRecorder.shared.isActive {
            return PlaybackSpeedSheetViewController.Option(title: "Arrêter l'enregistrement caméra", symbol: "stop.circle.fill", destructive: true) { [weak self] _ in
                self?.cameraHUD.stop()
            }
        }
        let m = AppSettings.shared.cameraDefaultMode
        return PlaybackSpeedSheetViewController.Option(title: "Filmer : \(m.title.lowercased())", symbol: "video.fill") { [weak self] _ in
            self?.cameraHUD.start(mode: m)
        }
    }

    private func resolvedVideoTitle() -> String? {
        if let t = videoTitle { return t }
        if let v = sourceVideo, let t = v.title { return t }
        guard let id = videoID else { return nil }
        return OfflineDownloadManager.shared.entry(for: id)?.video.title
    }

    @objc private func onItemDidEnd(_ note: Notification) {
        guard let item = note.object as? AVPlayerItem, item === player?.currentItem else { return }
        guard AppSettings.shared.cameraStopAtVideoEnd, CameraRecorder.shared.isRecording,
              CameraRecorder.shared.isTopHost(cameraHUD) else { return }
        cameraHUD.stop()
    }

    deinit {
        cleanup()
    }
}
