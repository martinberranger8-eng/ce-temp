//
//  VideoDetailViewController_V43.swift
//
//  V43 (bêta) : iPad / grands écrans — image limitée en hauteur, texte centré en largeur
//  lisible (760 pt max) ; iPhone 4" à 6,9" inchangé.
//  calcul'ette
//
//  V42 (bêta) : petit bouton « ↺ Début » (reprendre du début) à côté de « Reprendre à … »
//  sur les vidéos déjà commencées ; appui long sur Lire → « Lire et filmer » (caméra avant,
//  arrière ou les deux — la caméra ne s'allume que sur ce choix explicite).
//
//  V41 (bêta) : bouton « Télécharger hors ligne » (720p par défaut, appui long = choix de
//  la qualité, progression %, pause, suppression), lecture hors ligne automatique quand la
//  vidéo est téléchargée, « Reprendre à 3:24 » + barre de progression façon Netflix/YouTube,
//  appui long sur Lire = « Lire depuis le début ».
//
//  V36: Native video detail — adds a native Creator/Uploader card with avatar,
//  subscriber/video stats, tap-to-open profile, and direct "S'abonner" / "Abonné ✓"
//  toggle right from the video sheet (working for Channels, Models, Studios, Users,
//  and Pornstars via `watchViewKey`). Also uses verified watch-page star profile
//  links, dynamic accent colors, and optional auto-play.
//

import UIKit
import AVKit
import AVFoundation

final class VideoDetailViewController: UIViewController {
    var video: Video!

    private var detailedVideo: Video?
    private var serverFavouriteState: Bool?
    private var watchPagePosterURL: String?
    private var uploaderProfile: ProfileResult?
    private var uploaderSubscribed: Bool?
    private var watchPageStars: [ProfileResult] = []

    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let thumbnailView = UIImageView()
    private let heroScrimView = UIView()
    private let heroScrimGradient = CAGradientLayer()
    private let heroPlayBadge = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let heroPlayIcon = UIImageView()
    private let heroDurationBadge = UILabel()

    private let bodyStack = UIStackView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()

    // V36: Native Creator / Uploader card with direct Subscribe button
    private let uploaderCard = UIView()
    private let uploaderTapArea = UIControl()
    private let uploaderAvatarView = UIImageView()
    private let uploaderNameLabel = UILabel()
    private let uploaderSubtitleLabel = UILabel()
    private let uploaderSubscribeButton = UIButton(type: .system)

    private let playButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let bookmarkButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let downloadButton = UIButton(type: .system)
    /// V41 : petit bouton « Reprendre du début » affiché à côté de « Reprendre à … »
    private let restartButton = UIButton(type: .system)
    private let playRow = UIStackView()
    private let heroProgress = ThumbProgressBar()
    private let closeButton = UIButton(type: .system)
    private let actionsStack = UIStackView()
    private let starsScrollView = UIScrollView()
    private let starsStack = UIStackView()
    // V40 : liste complète des comptes présents dans la vidéo (avatars + type)
    private let castHeaderLabel = UILabel()
    private let castStack = UIStackView()
    private let detailLabel = UILabel()

    private var currentVideo: Video { detailedVideo ?? video }
    private var pendingFromBeginning = false
    /// V42 : « Lire et filmer » choisi explicitement par l'utilisateur.
    private var pendingRecordMode: CameraCaptureMode?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }
        setupViews()
        fill(with: currentVideo)
        loadDetailAndWatchState()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onSubscriptionsUpdated),
            name: .didUpdateAccountSubscriptions,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAccentChanged),
            name: .didChangeAccentColor,
            object: nil
        )
        NotificationCenter.default.addObserver(self, selector: #selector(onOfflineChanged(_:)),
                                               name: .didUpdateOfflineDownloads, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onPositionsChanged),
                                               name: .didUpdatePlaybackPositions, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        heroScrimGradient.frame = heroScrimView.bounds
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            updateButtonColors()
            updateUploaderCard()
        }
    }

    // MARK: - Layout

    private func setupViews() {
        let accent = ThemeManager.shared.accentColor

        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(thumbnailView)
        contentView.addSubview(heroScrimView)
        contentView.addSubview(heroPlayBadge)
        contentView.addSubview(heroDurationBadge)
        contentView.addSubview(heroProgress)
        contentView.addSubview(bodyStack)

        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.contentMode = .scaleAspectFill
        thumbnailView.clipsToBounds = true
        thumbnailView.backgroundColor = .tertiarySystemGroupedBackground
        thumbnailView.layer.minificationFilter = .trilinear
        thumbnailView.layer.magnificationFilter = .linear
        thumbnailView.isUserInteractionEnabled = true
        let tapPlay = UITapGestureRecognizer(target: self, action: #selector(onPlayTap))
        thumbnailView.addGestureRecognizer(tapPlay)

        heroScrimView.translatesAutoresizingMaskIntoConstraints = false
        heroScrimView.isUserInteractionEnabled = false
        heroScrimGradient.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.45).cgColor
        ]
        heroScrimGradient.locations = [0.0, 1.0]
        heroScrimView.layer.addSublayer(heroScrimGradient)

        heroPlayBadge.translatesAutoresizingMaskIntoConstraints = false
        heroPlayBadge.isUserInteractionEnabled = false
        heroPlayBadge.layer.cornerRadius = 30
        heroPlayBadge.clipsToBounds = true
        heroPlayBadge.layer.borderWidth = 1
        heroPlayBadge.layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor

        let playSymCfg = UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)
        heroPlayIcon.image = UIImage(systemName: "play.fill", withConfiguration: playSymCfg)
        heroPlayIcon.tintColor = .white
        heroPlayIcon.translatesAutoresizingMaskIntoConstraints = false
        heroPlayBadge.contentView.addSubview(heroPlayIcon)

        heroDurationBadge.translatesAutoresizingMaskIntoConstraints = false
        heroDurationBadge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        heroDurationBadge.textColor = .white
        heroDurationBadge.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        heroDurationBadge.layer.cornerRadius = 6
        heroDurationBadge.layer.cornerCurve = .continuous
        heroDurationBadge.clipsToBounds = true
        heroDurationBadge.isHidden = true

        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.axis = .vertical
        bodyStack.spacing = 14
        bodyStack.alignment = .fill

        titleLabel.font = .systemFont(ofSize: 21, weight: .bold)
        titleLabel.numberOfLines = 0
        titleLabel.textColor = .label
        titleLabel.adjustsFontForContentSizeCategory = true

        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.numberOfLines = 2
        metaLabel.textColor = .secondaryLabel

        setupUploaderCard(accent: accent)

        var cfg = UIButton.Configuration.filled()
        cfg.title = "Lire la vidéo"
        cfg.image = UIImage(systemName: "play.fill")
        cfg.imagePadding = 10
        cfg.buttonSize = .large
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = accent
        cfg.baseForegroundColor = .white
        playButton.configuration = cfg
        playButton.translatesAutoresizingMaskIntoConstraints = false
        playButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true

        configureActionButton(saveButton, title: "Enregistrer", image: "bookmark")
        configureActionButton(bookmarkButton, title: "Favori", image: "heart")
        configureActionButton(shareButton, title: "Partager", image: "square.and.arrow.up")

        actionsStack.axis = .horizontal
        actionsStack.spacing = 10
        actionsStack.distribution = .fillEqually
        actionsStack.addArrangedSubview(saveButton)
        actionsStack.addArrangedSubview(bookmarkButton)
        actionsStack.addArrangedSubview(shareButton)
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.heightAnchor.constraint(equalToConstant: 46).isActive = true

        starsScrollView.translatesAutoresizingMaskIntoConstraints = false
        starsScrollView.showsHorizontalScrollIndicator = false
        starsScrollView.isHidden = true
        starsScrollView.heightAnchor.constraint(equalToConstant: 36).isActive = true

        starsStack.translatesAutoresizingMaskIntoConstraints = false
        starsStack.axis = .horizontal
        starsStack.spacing = 8
        starsScrollView.addSubview(starsStack)

        castHeaderLabel.font = .systemFont(ofSize: 15, weight: .bold)
        castHeaderLabel.textColor = .label
        castHeaderLabel.isHidden = true

        castStack.axis = .vertical
        castStack.spacing = 0
        castStack.backgroundColor = .secondarySystemGroupedBackground
        castStack.layer.cornerRadius = 14
        castStack.layer.cornerCurve = .continuous
        castStack.clipsToBounds = true
        castStack.isHidden = true

        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.numberOfLines = 0
        detailLabel.textColor = .secondaryLabel

        bodyStack.addArrangedSubview(titleLabel)
        bodyStack.setCustomSpacing(6, after: titleLabel)
        bodyStack.addArrangedSubview(metaLabel)
        bodyStack.addArrangedSubview(uploaderCard)
        // V41 : ligne [ Reprendre à 3:24 ][ ↺ Début ]
        restartButton.translatesAutoresizingMaskIntoConstraints = false
        restartButton.widthAnchor.constraint(equalToConstant: 66).isActive = true
        restartButton.isHidden = true
        restartButton.accessibilityLabel = "Reprendre du début"
        applyRestartStyle()
        playRow.axis = .horizontal
        playRow.spacing = 8
        playRow.alignment = .fill
        playRow.addArrangedSubview(playButton)
        playRow.addArrangedSubview(restartButton)
        bodyStack.addArrangedSubview(playRow)
        bodyStack.setCustomSpacing(10, after: playRow)
        bodyStack.addArrangedSubview(downloadButton)
        bodyStack.setCustomSpacing(10, after: downloadButton)
        bodyStack.addArrangedSubview(actionsStack)
        bodyStack.setCustomSpacing(20, after: actionsStack)
        bodyStack.addArrangedSubview(castHeaderLabel)
        bodyStack.setCustomSpacing(8, after: castHeaderLabel)
        bodyStack.addArrangedSubview(castStack)
        bodyStack.addArrangedSubview(detailLabel)

        var closeCfg = UIButton.Configuration.filled()
        closeCfg.image = UIImage(systemName: "xmark")
        closeCfg.baseBackgroundColor = UIColor.secondarySystemBackground
        closeCfg.baseForegroundColor = .label
        closeCfg.cornerStyle = .capsule
        closeCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        closeButton.configuration = closeCfg
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.accessibilityLabel = "Fermer"
        view.addSubview(closeButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            thumbnailView.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnailView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbnailView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            { () -> NSLayoutConstraint in
                let c = thumbnailView.heightAnchor.constraint(equalTo: thumbnailView.widthAnchor, multiplier: 9.0 / 16.0)
                c.priority = UILayoutPriority(999)
                return c
            }(),
            thumbnailView.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.6),

            heroScrimView.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            heroScrimView.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor),
            heroScrimView.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor),
            heroScrimView.heightAnchor.constraint(equalTo: thumbnailView.heightAnchor, multiplier: 0.45),

            heroPlayBadge.centerXAnchor.constraint(equalTo: thumbnailView.centerXAnchor),
            heroPlayBadge.centerYAnchor.constraint(equalTo: thumbnailView.centerYAnchor),
            heroPlayBadge.widthAnchor.constraint(equalToConstant: 60),
            heroPlayBadge.heightAnchor.constraint(equalToConstant: 60),

            heroPlayIcon.centerXAnchor.constraint(equalTo: heroPlayBadge.contentView.centerXAnchor, constant: 2),
            heroPlayIcon.centerYAnchor.constraint(equalTo: heroPlayBadge.contentView.centerYAnchor),

            heroDurationBadge.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor, constant: -12),
            heroDurationBadge.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: -10),
            heroDurationBadge.heightAnchor.constraint(equalToConstant: 22),

            heroProgress.leadingAnchor.constraint(equalTo: thumbnailView.leadingAnchor),
            heroProgress.trailingAnchor.constraint(equalTo: thumbnailView.trailingAnchor),
            heroProgress.bottomAnchor.constraint(equalTo: thumbnailView.bottomAnchor),
            heroProgress.heightAnchor.constraint(equalToConstant: 4),

            bodyStack.topAnchor.constraint(equalTo: thumbnailView.bottomAnchor, constant: 18),
            bodyStack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 20),
            bodyStack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -20),
            bodyStack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            bodyStack.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            { () -> NSLayoutConstraint in
                let c = bodyStack.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -40)
                c.priority = UILayoutPriority(999)
                return c
            }(),
            bodyStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -32),

            starsStack.topAnchor.constraint(equalTo: starsScrollView.topAnchor),
            starsStack.leadingAnchor.constraint(equalTo: starsScrollView.leadingAnchor),
            starsStack.trailingAnchor.constraint(equalTo: starsScrollView.trailingAnchor),
            starsStack.bottomAnchor.constraint(equalTo: starsScrollView.bottomAnchor),
            starsStack.heightAnchor.constraint(equalTo: starsScrollView.heightAnchor),

            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44)
        ])

        closeButton.addTarget(self, action: #selector(onCloseTap), for: .touchUpInside)
        playButton.addTarget(self, action: #selector(onPlayTap), for: .touchUpInside)
        restartButton.addTarget(self, action: #selector(onRestartTap), for: .touchUpInside)
        downloadButton.addTarget(self, action: #selector(onDownloadTap), for: .touchUpInside)
        setupDownloadButton()
        saveButton.addTarget(self, action: #selector(onSaveTap), for: .touchUpInside)
        bookmarkButton.addTarget(self, action: #selector(onBookmarkTap), for: .touchUpInside)
        shareButton.addTarget(self, action: #selector(onShareTap), for: .touchUpInside)
    }

    private func setupUploaderCard(accent: UIColor) {
        uploaderCard.translatesAutoresizingMaskIntoConstraints = false
        uploaderCard.backgroundColor = .secondarySystemGroupedBackground
        uploaderCard.layer.cornerRadius = 14
        uploaderCard.layer.cornerCurve = .continuous
        uploaderCard.isHidden = true

        uploaderTapArea.translatesAutoresizingMaskIntoConstraints = false
        uploaderTapArea.addTarget(self, action: #selector(onUploaderProfileTap), for: .touchUpInside)
        uploaderTapArea.accessibilityTraits = .button

        uploaderAvatarView.translatesAutoresizingMaskIntoConstraints = false
        uploaderAvatarView.contentMode = .scaleAspectFill
        uploaderAvatarView.clipsToBounds = true
        uploaderAvatarView.backgroundColor = .tertiarySystemGroupedBackground
        uploaderAvatarView.layer.cornerRadius = 22
        uploaderAvatarView.layer.borderWidth = 1.5
        uploaderAvatarView.layer.borderColor = accent.withAlphaComponent(0.5).cgColor
        uploaderAvatarView.isUserInteractionEnabled = false

        uploaderNameLabel.translatesAutoresizingMaskIntoConstraints = false
        uploaderNameLabel.font = .preferredFont(forTextStyle: .subheadline)
        uploaderNameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        uploaderNameLabel.textColor = .label
        uploaderNameLabel.numberOfLines = 1
        uploaderNameLabel.isUserInteractionEnabled = false

        uploaderSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        uploaderSubtitleLabel.font = .preferredFont(forTextStyle: .caption1)
        uploaderSubtitleLabel.adjustsFontForContentSizeCategory = true
        uploaderSubtitleLabel.textColor = .secondaryLabel
        uploaderSubtitleLabel.numberOfLines = 1
        uploaderSubtitleLabel.isUserInteractionEnabled = false

        let textStack = UIStackView(arrangedSubviews: [uploaderNameLabel, uploaderSubtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.isUserInteractionEnabled = false

        var subCfg = UIButton.Configuration.filled()
        subCfg.title = "S'abonner"
        subCfg.image = UIImage(systemName: "bell.badge")
        subCfg.imagePadding = 5
        subCfg.buttonSize = .small
        subCfg.cornerStyle = .capsule
        subCfg.baseBackgroundColor = accent
        subCfg.baseForegroundColor = .white
        uploaderSubscribeButton.configuration = subCfg
        uploaderSubscribeButton.translatesAutoresizingMaskIntoConstraints = false
        uploaderSubscribeButton.setContentHuggingPriority(.required, for: .horizontal)
        uploaderSubscribeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        uploaderSubscribeButton.addTarget(self, action: #selector(onUploaderSubscribeTap), for: .touchUpInside)

        uploaderTapArea.addSubview(uploaderAvatarView)
        uploaderTapArea.addSubview(textStack)
        uploaderCard.addSubview(uploaderTapArea)
        uploaderCard.addSubview(uploaderSubscribeButton)

        NSLayoutConstraint.activate([
            uploaderCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 64),

            uploaderTapArea.leadingAnchor.constraint(equalTo: uploaderCard.leadingAnchor),
            uploaderTapArea.topAnchor.constraint(equalTo: uploaderCard.topAnchor),
            uploaderTapArea.bottomAnchor.constraint(equalTo: uploaderCard.bottomAnchor),
            uploaderTapArea.trailingAnchor.constraint(equalTo: uploaderSubscribeButton.leadingAnchor, constant: -8),

            uploaderAvatarView.leadingAnchor.constraint(equalTo: uploaderTapArea.leadingAnchor, constant: 12),
            uploaderAvatarView.centerYAnchor.constraint(equalTo: uploaderTapArea.centerYAnchor),
            uploaderAvatarView.widthAnchor.constraint(equalToConstant: 44),
            uploaderAvatarView.heightAnchor.constraint(equalToConstant: 44),

            textStack.leadingAnchor.constraint(equalTo: uploaderAvatarView.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(equalTo: uploaderTapArea.trailingAnchor, constant: -4),
            textStack.centerYAnchor.constraint(equalTo: uploaderTapArea.centerYAnchor),

            uploaderSubscribeButton.trailingAnchor.constraint(equalTo: uploaderCard.trailingAnchor, constant: -12),
            uploaderSubscribeButton.centerYAnchor.constraint(equalTo: uploaderCard.centerYAnchor),
            uploaderSubscribeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])
    }

    private func configureActionButton(_ button: UIButton, title: String, image: String) {
        var cfg = UIButton.Configuration.bordered()
        cfg.title = title
        cfg.image = UIImage(systemName: image)
        cfg.imagePadding = 6
        cfg.buttonSize = .medium
        cfg.cornerStyle = .medium
        cfg.baseForegroundColor = ThemeManager.shared.accentColor
        button.configuration = cfg
        button.translatesAutoresizingMaskIntoConstraints = false
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.8
    }

    // MARK: - Content

    private func fill(with v: Video) {
        TitleTranslator.shared.apply((v.title?.isEmpty == false ? v.title : video.title) ?? "Vidéo", to: titleLabel)

        let effectiveDuration = (v.duration?.isEmpty == false ? v.duration : video.duration)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let d = effectiveDuration, !d.isEmpty {
            heroDurationBadge.text = "  \(d)  "
            heroDurationBadge.isHidden = false
        } else {
            heroDurationBadge.isHidden = true
        }

        var meta: [String] = []
        if let d = effectiveDuration, !d.isEmpty { meta.append(d) }
        if let views = v.views ?? video.views, views > 0 {
            meta.append(views >= 1_000_000 ? String(format: "%.1f M vues", Double(views) / 1_000_000) : "\(views) vues")
        }
        if let r = v.rating ?? video.rating, r > 0 {
            if let count = v.ratings, count > 0 {
                meta.append(String(format: "%.0f%% (%d votes)", r, count))
            } else {
                meta.append(String(format: "%.0f%%", r))
            }
        }
        metaLabel.text = meta.joined(separator: " · ")

        rebuildStarChips(with: v)

        var details: [String] = []
        if let date = v.publish_date, !date.isEmpty { details.append("Publiée le \(date)") }
        let cats = (v.categories ?? []).compactMap { $0.category }.prefix(10)
        if !cats.isEmpty { details.append("Catégories : \(cats.joined(separator: ", "))") }
        let tags = (v.tags ?? []).compactMap { $0.tag_name }.prefix(12)
        if !tags.isEmpty { details.append("Tags : \(tags.joined(separator: ", "))") }
        detailLabel.text = details.isEmpty ? nil : details.joined(separator: "\n\n")
        detailLabel.isHidden = details.isEmpty

        updateHeroThumbnail()
        updateUploaderCard()
        refreshButtons()
        refreshPlayAndDownloadState()
    }

    private func rebuildStarChips(with v: Video) {
        let accent = ThemeManager.shared.accentColor
        starsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        var resolvedProfiles: [ProfileResult] = []
        var seenSlugs = Set<String>()
        var seenNames = Set<String>()

        func normName(_ s: String) -> String {
            s.lowercased()
                .folding(options: .diacriticInsensitive, locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let up = uploaderProfile {
            let upSlug = AccountSession.profileSlug(for: up)
            if !upSlug.isEmpty { seenSlugs.insert(upSlug) }
            let upName = normName(up.name)
            if !upName.isEmpty { seenNames.insert(upName) }
        }

        for star in watchPageStars {
            let sl = AccountSession.profileSlug(for: star)
            let nm = normName(star.name)
            let slugOK = sl.isEmpty || seenSlugs.insert(sl).inserted
            let nameOK = nm.isEmpty || seenNames.insert(nm).inserted
            if slugOK && nameOK {
                resolvedProfiles.append(star)
            }
        }

        // Note: `video.pornstars` on HTML-parsed cards holds the card's uploader label until `detailedVideo` or `watchPageStars` arrives.
        let apiStarNames: [String] = {
            let s1 = (detailedVideo?.pornstars ?? []).compactMap { $0.pornstar_name }.filter { !$0.isEmpty }
            if !s1.isEmpty { return s1 }
            if !watchPageStars.isEmpty || uploaderProfile != nil {
                return []
            }
            return (v.pornstars ?? []).compactMap { $0.pornstar_name }.filter { !$0.isEmpty }
        }()
        for starName in apiStarNames {
            let nm = normName(starName)
            guard !nm.isEmpty, seenNames.insert(nm).inserted else { continue }
            let path = ModernAPIService.sanitizeStarURL("", fallbackName: starName)
            let p = AccountSession.normalizedSubscription(ProfileResult(
                id: path, name: starName, kind: .pornstars, avatarURL: nil, videoCountText: nil, viewsText: nil, path: path
            ))
            let sl = AccountSession.profileSlug(for: p)
            if !sl.isEmpty, seenSlugs.insert(sl).inserted {
                resolvedProfiles.append(p)
            }
        }

        starsScrollView.isHidden = true
        castStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        castStack.isHidden = resolvedProfiles.isEmpty
        castHeaderLabel.isHidden = resolvedProfiles.isEmpty
        let total = resolvedProfiles.count
        castHeaderLabel.text = uploaderProfile == nil
            ? "Dans cette vidéo · \(total) compte\(total > 1 ? "s" : "")"
            : "Aussi dans cette vidéo · \(total) compte\(total > 1 ? "s" : "")"

        for (i, starProfile) in resolvedProfiles.enumerated() {
            castStack.addArrangedSubview(makeCastRow(for: starProfile, accent: accent))
            if i < resolvedProfiles.count - 1 {
                let sep = UIView()
                sep.backgroundColor = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                sep.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true
                castStack.addArrangedSubview(sep)
            }
        }
    }

    private func makeCastRow(for profile: ProfileResult, accent: UIColor) -> UIView {
        let row = UIControl()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.accessibilityLabel = "Ouvrir le profil de \(profile.name)"
        row.accessibilityTraits = .button

        let avatar = UIImageView()
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.layer.cornerRadius = 20
        avatar.backgroundColor = .tertiarySystemGroupedBackground
        avatar.isUserInteractionEnabled = false
        let placeholder = UIImage(systemName: profile.kind == .channels ? "tv.circle.fill" : "person.crop.circle.fill")?
            .withTintColor(accent.withAlphaComponent(0.8), renderingMode: .alwaysOriginal)
        if let raw = profile.avatarURL, !raw.isEmpty, let url = URL(string: raw) {
            avatar.setImage(with: url, placeholder: placeholder)
        } else {
            avatar.contentMode = .center
            avatar.image = placeholder
        }

        let name = UILabel()
        name.text = profile.name
        name.font = .systemFont(ofSize: 15, weight: .semibold)
        name.textColor = .label
        name.isUserInteractionEnabled = false

        let kind = UILabel()
        kind.text = profile.kind == .pornstars ? "★ Pornstar" : profile.kind.label
        kind.font = .preferredFont(forTextStyle: .caption1)
        kind.textColor = profile.kind == .pornstars ? accent : .secondaryLabel
        kind.isUserInteractionEnabled = false

        let texts = UIStackView(arrangedSubviews: [name, kind])
        texts.axis = .vertical
        texts.spacing = 1
        texts.translatesAutoresizingMaskIntoConstraints = false
        texts.isUserInteractionEnabled = false

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = .tertiaryLabel
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        row.addSubview(avatar)
        row.addSubview(texts)
        row.addSubview(chevron)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 58),
            avatar.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            avatar.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 40),
            avatar.heightAnchor.constraint(equalToConstant: 40),
            texts.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 12),
            texts.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -8),
            chevron.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        row.addAction(UIAction { [weak self] _ in
            self?.openProfile(profile)
        }, for: .touchUpInside)
        row.addAction(UIAction { [weak row] _ in
            row?.backgroundColor = UIColor.label.withAlphaComponent(0.06)
        }, for: .touchDown)
        row.addAction(UIAction { [weak row] _ in
            UIView.animate(withDuration: 0.2) { row?.backgroundColor = .clear }
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return row
    }

    private func updateUploaderCard() {
        let accent = ThemeManager.shared.accentColor
        guard let up = uploaderProfile else {
            uploaderCard.isHidden = true
            return
        }
        uploaderCard.isHidden = false
        uploaderNameLabel.text = up.name
        uploaderTapArea.accessibilityLabel = "Ouvrir le profil de \(up.name)"

        var subtitleBits: [String] = []
        if let subs = up.viewsText, !subs.isEmpty { subtitleBits.append(subs) }
        if let vids = up.videoCountText, !vids.isEmpty { subtitleBits.append(vids) }
        if subtitleBits.isEmpty { subtitleBits.append(up.kind.label) }
        uploaderSubtitleLabel.text = subtitleBits.joined(separator: " · ")

        uploaderAvatarView.layer.borderColor = accent.withAlphaComponent(0.5).cgColor
        let placeholder = UIImage(systemName: up.kind == .channels ? "tv.circle.fill" : "person.crop.circle.fill")?
            .withTintColor(accent.withAlphaComponent(0.8), renderingMode: .alwaysOriginal)
        if let raw = up.avatarURL, !raw.isEmpty, let url = URL(string: raw) {
            uploaderAvatarView.contentMode = .scaleAspectFill
            uploaderAvatarView.setImage(with: url, placeholder: placeholder)
        } else {
            uploaderAvatarView.contentMode = .center
            uploaderAvatarView.image = placeholder
        }

        var subCfg = uploaderSubscribeButton.configuration ?? .filled()
        if uploaderSubscribed == true {
            subCfg.title = "Abonné ✓"
            subCfg.image = UIImage(systemName: "bell.fill")
            subCfg.baseBackgroundColor = .tertiarySystemFill
            subCfg.baseForegroundColor = accent
        } else {
            subCfg.title = "S'abonner"
            subCfg.image = UIImage(systemName: "bell.badge")
            subCfg.baseBackgroundColor = accent
            subCfg.baseForegroundColor = .white
        }
        uploaderSubscribeButton.configuration = subCfg
    }

    private func updateHeroThumbnail() {
        var rawStrings: [String] = []
        if let hdPoster = watchPagePosterURL, !hdPoster.isEmpty {
            rawStrings.append(hdPoster)
        }
        for s in [video.thumb, video.default_thumb, detailedVideo?.thumb, detailedVideo?.default_thumb].compactMap({ $0 }) where !s.isEmpty {
            if !rawStrings.contains(s) { rawStrings.append(s) }
        }
        for t in (video.thumbs ?? []) + (detailedVideo?.thumbs ?? []) {
            if let s = t.src, !s.isEmpty, !rawStrings.contains(s) {
                rawStrings.append(s)
            }
        }
        let ranked = rawStrings
            .sorted { HtmlParserService.scoreThumbnailURL($0) > HtmlParserService.scoreThumbnailURL($1) }
            .compactMap { URL(string: $0) }
        if !ranked.isEmpty {
            thumbnailView.setImage(with: ranked, placeholder: thumbnailView.image)
        }
    }

    private func openProfile(_ profile: ProfileResult, explicitSubState: Bool? = nil) {
        ThemeManager.shared.haptic()
        let vc = ProfileDetailViewController()
        vc.profile = profile
        vc.kind = profile.kind
        vc.initialSubscribedState = explicitSubState ?? AccountSession.shared.knownSubscriptionState(for: profile)
        vc.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            vc.sheetPresentationController?.detents = [.large()]
            vc.sheetPresentationController?.prefersGrabberVisible = true
            vc.sheetPresentationController?.preferredCornerRadius = 24
        }
        present(vc, animated: true)
    }

    @objc private func onUploaderProfileTap() {
        guard let up = uploaderProfile else { return }
        openProfile(up, explicitSubState: uploaderSubscribed)
    }

    @objc private func onUploaderSubscribeTap() {
        ThemeManager.shared.haptic()
        guard let up = uploaderProfile else { return }

        guard AccountSession.shared.isLoggedIn else {
            let alert = UIAlertController(
                title: "Connexion requise",
                message: "Connectez-vous à votre compte pour vous abonner à \(up.name).",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
            alert.addAction(UIAlertAction(title: "Se connecter", style: .default) { [weak self] _ in
                guard let self = self else { return }
                let login = LoginViewController()
                login.delegate = self
                self.present(login, animated: true)
            })
            present(alert, animated: true)
            return
        }

        var loadingCfg = uploaderSubscribeButton.configuration
        loadingCfg?.showsActivityIndicator = true
        uploaderSubscribeButton.configuration = loadingCfg
        uploaderSubscribeButton.isEnabled = false

        let currentSub = uploaderSubscribed

        Task { [weak self] in
            let res = await ModernAPIService.shared.toggleSubscription(
                profile: up,
                kind: up.kind,
                currentlySubscribed: currentSub,
                watchViewKey: nil
            )
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.uploaderSubscribeButton.isEnabled = true
                var cfg = self.uploaderSubscribeButton.configuration
                cfg?.showsActivityIndicator = false
                self.uploaderSubscribeButton.configuration = cfg

                if res.ok {
                    ThemeManager.shared.haptic(.medium)
                    self.uploaderSubscribed = res.isSubscribed
                    self.updateUploaderCard()
                }
                self.showToast(res.message)
            }
        }
    }

    @objc private func onSubscriptionsUpdated() {
        guard let up = uploaderProfile,
              let known = AccountSession.shared.knownSubscriptionState(for: up) else { return }
        if uploaderSubscribed != known {
            uploaderSubscribed = known
            updateUploaderCard()
        }
    }

    @objc private func onAccentChanged() {
        let accent = ThemeManager.shared.accentColor
        var pCfg = playButton.configuration
        pCfg?.baseBackgroundColor = accent
        playButton.configuration = pCfg
        applyRestartStyle()
        rebuildStarChips(with: currentVideo)
        updateUploaderCard()
        refreshButtons()
    }

    private func loadDetailAndWatchState() {
        let id = currentVideo.videoID
        guard !id.isEmpty else { return }

        Task { [weak self] in
            async let detailTask = try? ModernAPIService.shared.videoDetail(id: id)
            async let stateTask = ModernAPIService.shared.videoWatchState(viewKey: id)
            let (detail, watchState) = await (detailTask, stateTask)

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if let poster = watchState?.posterURL, !poster.isEmpty {
                    self.watchPagePosterURL = poster
                }
                if let ws = watchState {
                    if let up = ws.uploader {
                        self.uploaderProfile = up
                        if AccountSession.shared.isLoggedIn {
                            if ws.isUploaderSubscribed == true {
                                self.uploaderSubscribed = true
                                AccountSession.shared.recordSubscriptionChange(up, isSubscribed: true)
                            } else if let known = AccountSession.shared.knownSubscriptionState(for: up) {
                                self.uploaderSubscribed = known
                            } else {
                                self.uploaderSubscribed = ws.isUploaderSubscribed
                            }
                        }
                    }
                    self.watchPageStars = ws.stars
                    if AccountSession.shared.isLoggedIn, ws.isLoggedInOnServer {
                        self.serverFavouriteState = ws.isFavourite
                    }
                }
                if let detail = detail {
                    self.detailedVideo = detail
                }
                self.fill(with: self.currentVideo)
            }
        }
    }

    private func refreshButtons() {
        let accent = ThemeManager.shared.accentColor
        let v = currentVideo
        let isFav: Bool
        if AccountSession.shared.isLoggedIn, let srv = serverFavouriteState {
            isFav = srv
        } else {
            isFav = UserBookmarks.shared.checkVideoBookmarksContain(v)
        }
        var bm = bookmarkButton.configuration
        bm?.image = UIImage(systemName: isFav ? "heart.fill" : "heart")
        bm?.title = isFav ? "Favori ✓" : "Favori"
        bm?.baseForegroundColor = isFav ? accent : .label
        bookmarkButton.configuration = bm
        updateButtonColors()
    }

    private func updateButtonColors() {
        let accent = ThemeManager.shared.accentColor
        let loggedIn = AccountSession.shared.isLoggedIn
        var sCfg = saveButton.configuration
        sCfg?.title = loggedIn ? "Playlist" : "Enregistrer"
        sCfg?.image = UIImage(systemName: loggedIn ? "list.bullet.rectangle" : "bookmark")
        sCfg?.baseForegroundColor = accent
        saveButton.configuration = sCfg

        var shCfg = shareButton.configuration
        shCfg?.baseForegroundColor = accent
        shareButton.configuration = shCfg
    }

    // MARK: - Actions

    @objc private func onCloseTap() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    @objc private func onPlayTap() {
        startPlayback(fromBeginning: false)
    }

    @objc private func onRestartTap() {
        startPlayback(fromBeginning: true)
    }

    private func applyRestartStyle() {
        let accent = ThemeManager.shared.accentColor
        var cfg = UIButton.Configuration.tinted()
        cfg.cornerStyle = .large
        cfg.image = UIImage(systemName: "arrow.counterclockwise",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
        cfg.imagePlacement = .top
        cfg.imagePadding = 3
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
        var t = AttributedString("Début")
        t.font = .systemFont(ofSize: 11, weight: .semibold)
        cfg.attributedTitle = t
        cfg.titleLineBreakMode = .byClipping
        cfg.baseBackgroundColor = accent
        cfg.baseForegroundColor = accent
        restartButton.configuration = cfg
    }

    private func makePlayMenu() -> UIMenu {
        let filmActions = CameraRecordingHUD.modeActions { [weak self] mode in
            self?.pendingRecordMode = mode
            self?.startPlayback(fromBeginning: false)
        }
        // V4.5.2 : la qualité se choisit ici — le menu est réévalué à CHAQUE appui long
        // (UIDeferredMenuElement.uncached) pour que la coche soit toujours à jour.
        let qualityMenu = UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.makeQualityActions() ?? [])
        }
        return UIMenu(children: [
            UIAction(title: "Lire depuis le début", image: UIImage(systemName: "backward.end.fill")) { [weak self] _ in
                self?.startPlayback(fromBeginning: true)
            },
            UIMenu(title: "Lire et filmer", image: UIImage(systemName: "video.fill"), children: filmActions),
            UIMenu(title: "Qualité de lecture", image: UIImage(systemName: "banner.2.horizontal"), children: [qualityMenu])
        ])
    }

    private func makeQualityActions() -> [UIAction] {
        let current = AppSettings.shared.playbackQuality
        let options: [(Int, String, String)] = [
            (0, "Auto (ordre du site)", "wand.and.stars"),
            (1080, "1080p Full HD", "4k.tv"),
            (720, "720p HD", "tv"),
            (480, "480p (économique)", "tv.fill")
        ]
        return options.map { (value, title, symbol) in
            UIAction(title: title,
                     image: UIImage(systemName: symbol),
                     state: current == value ? .on : .off) { _ in
                AppSettings.shared.playbackQuality = value
            }
        }
    }

    /// Transmet les infos vidéo au lecteur + le mode caméra UNIQUEMENT s'il a été choisi.
    private func configureCamera(on controller: NativeVideoPlayerViewController) {
        controller.videoTitle = currentVideo.title
        controller.sourceVideo = currentVideo
        controller.autoRecordMode = pendingRecordMode
        pendingRecordMode = nil
    }

    private func startPlayback(fromBeginning: Bool) {
        ThemeManager.shared.haptic(.medium)
        let v = currentVideo

        // V41 : vidéo téléchargée → lecture hors ligne immédiate (aucun réseau)
        if let local = OfflineDownloadManager.shared.localPlaybackURL(for: v.videoID) {
            UserBookmarks.shared.recordWatchedVideo(v)
            let controller = NativeVideoPlayerViewController(offlineURL: local)
            controller.videoID = v.videoID
            controller.allowResume = !fromBeginning
            configureCamera(on: controller)
            controller.onFailure = { [weak self] message in
                self?.showPlaybackError("Lecture hors ligne impossible. \(message ?? "")")
            }
            present(controller, animated: true)
            return
        }
        pendingFromBeginning = fromBeginning

        var loadingCfg = playButton.configuration
        loadingCfg?.showsActivityIndicator = true
        playButton.configuration = loadingCfg
        playButton.isEnabled = false
        restartButton.isEnabled = false

        Task { [weak self] in
            guard let self = self else { return }
            let resolution = await ModernAPIService.shared.resolveStream(id: v.videoID)
            await MainActor.run {
                var cfg = self.playButton.configuration
                cfg?.showsActivityIndicator = false
                self.playButton.configuration = cfg
                self.playButton.isEnabled = true
                self.restartButton.isEnabled = true

                if !resolution.candidates.isEmpty {
                    // V39: ONLY record Watch History when the user actually launches playback!
                    UserBookmarks.shared.recordWatchedVideo(v)
                    self.presentNativePlayer(candidates: resolution.candidates)
                } else {
                    self.pendingRecordMode = nil
                    self.showPlaybackError("Impossible de récupérer le flux vidéo. \(resolution.detail)")
                }
            }
        }
    }

    private func presentNativePlayer(candidates: [ModernAPIService.StreamCandidate]) {
        let controller = NativeVideoPlayerViewController(candidates: candidates)
        controller.videoID = currentVideo.videoID
        controller.allowResume = !pendingFromBeginning
        configureCamera(on: controller)
        pendingFromBeginning = false
        controller.onFailure = { [weak self] message in
            self?.showPlaybackError(message)
        }
        present(controller, animated: true)
    }

    private func showPlaybackError(_ message: String?) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Lecture impossible",
                                      message: message ?? "Flux vidéo indisponible.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Réessayer", style: .default) { [weak self] _ in
            self?.onPlayTap()
        })
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }

    @objc private func onSaveTap() {
        ThemeManager.shared.haptic()
        let v = currentVideo

        if AccountSession.shared.isLoggedIn {
            let picker = PlaylistPickerViewController_V34()
            picker.video = v
            picker.onCompleted = { [weak self] msg in
                self?.showToast(msg)
            }
            picker.modalPresentationStyle = .pageSheet
            if #available(iOS 15.0, *) {
                picker.sheetPresentationController?.detents = [.medium(), .large()]
                picker.sheetPresentationController?.prefersGrabberVisible = true
                picker.sheetPresentationController?.preferredCornerRadius = 24
            }
            present(picker, animated: true)
        } else {
            toggleLocalSave(v)
        }
    }

    @objc private func onBookmarkTap() {
        ThemeManager.shared.haptic()
        let v = currentVideo
        guard AccountSession.shared.isLoggedIn else {
            toggleLocalSave(v)
            return
        }
        let priorFav = serverFavouriteState ?? UserBookmarks.shared.checkVideoBookmarksContain(v)
        var loadingCfg = bookmarkButton.configuration
        loadingCfg?.showsActivityIndicator = true
        bookmarkButton.configuration = loadingCfg
        bookmarkButton.isEnabled = false

        Task { [weak self] in
            guard let self = self else { return }
            let result = await ModernAPIService.shared.toggleFavorite(viewKey: v.videoID, currentlyFavorited: priorFav)
            await MainActor.run {
                var cfg = self.bookmarkButton.configuration
                cfg?.showsActivityIndicator = false
                self.bookmarkButton.configuration = cfg
                self.bookmarkButton.isEnabled = true

                guard result.ok else {
                    self.showToast("Favori impossible : \(result.message)")
                    return
                }
                self.serverFavouriteState = result.added
                if result.added {
                    UserBookmarks.shared.saveVideoToBookmark(video: v)
                } else {
                    UserBookmarks.shared.removeVideoBookmark(video: v)
                }
                self.refreshButtons()
                self.showToast(result.message)
            }
        }
    }

    private func toggleLocalSave(_ v: Video) {
        if UserBookmarks.shared.checkVideoBookmarksContain(v) {
            UserBookmarks.shared.removeVideoBookmark(video: v)
        } else {
            UserBookmarks.shared.saveVideoToBookmark(video: v)
        }
        refreshButtons()
        showToast(UserBookmarks.shared.checkVideoBookmarksContain(v) ? "Ajouté aux vidéos enregistrées" : "Retiré des vidéos enregistrées")
    }

    @objc private func onShareTap() {
        ThemeManager.shared.haptic()
        let v = currentVideo
        guard let url = URL(string: v.url ?? AccountSession.shared.videoURL(for: v.videoID)) else { return }
        let ac = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        ac.popoverPresentationController?.sourceView = shareButton
        present(ac, animated: true)
    }

    // MARK: - V41 Hors ligne & reprise

    private func setupDownloadButton() {
        downloadButton.translatesAutoresizingMaskIntoConstraints = false
        downloadButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        downloadButton.titleLabel?.adjustsFontSizeToFitWidth = true

        // Appui long sur « Lire » → depuis le début
        playButton.menu = makePlayMenu()
        playButton.showsMenuAsPrimaryAction = false
    }

    private func refreshPlayAndDownloadState() {
        let v = currentVideo
        let id = v.videoID
        let accent = ThemeManager.shared.accentColor
        let mgr = OfflineDownloadManager.shared
        let offline = mgr.isDownloaded(id)
        let resume = AppSettings.shared.autoResumePlayback ? PlaybackPositionStore.shared.resumePosition(for: id) : nil

        // Bouton Lire
        var pCfg = playButton.configuration
        if let r = resume {
            pCfg?.title = "Reprendre à \(OfflineFormat.time(r))"
            pCfg?.image = UIImage(systemName: "play.fill")
        } else {
            pCfg?.title = "Lire la vidéo"
            pCfg?.image = UIImage(systemName: "play.fill")
        }
        pCfg?.subtitle = offline ? "Hors ligne · aucune connexion nécessaire" : nil
        playButton.configuration = pCfg
        // Petit bouton « Reprendre du début » uniquement si la vidéo est déjà commencée
        let showRestart = resume != nil
        if restartButton.isHidden == showRestart {
            UIView.animate(withDuration: 0.2) {
                self.restartButton.isHidden = !showRestart
                self.restartButton.alpha = showRestart ? 1 : 0
                self.playRow.layoutIfNeeded()
            }
        }
        playButton.menu = makePlayMenu()

        // Barre de progression sur la miniature
        if let f = PlaybackPositionStore.shared.fraction(for: id) {
            heroProgress.isHidden = false
            heroProgress.fraction = CGFloat(f)
        } else {
            heroProgress.isHidden = true
        }

        // Bouton Télécharger
        var cfg = UIButton.Configuration.tinted()
        cfg.cornerStyle = .medium
        cfg.buttonSize = .medium
        cfg.imagePadding = 8
        cfg.baseBackgroundColor = accent
        cfg.baseForegroundColor = accent
        let entry = mgr.entry(for: id)
        var menuActions: [UIMenuElement] = []

        switch entry?.state {
        case .some(.completed) where offline:
            cfg.title = "Disponible hors ligne"
            cfg.subtitle = [entry?.qualityLabel, (entry?.bytes ?? 0) > 0 ? OfflineFormat.bytes(entry?.bytes ?? 0) : nil]
                .compactMap { $0 }.joined(separator: " · ")
            cfg.image = UIImage(systemName: "checkmark.circle.fill")
            cfg.baseForegroundColor = .systemGreen
            cfg.baseBackgroundColor = .systemGreen
            menuActions.append(UIAction(title: "Lire hors ligne", image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.startPlayback(fromBeginning: false)
            })
            menuActions.append(UIAction(title: "Voir mes vidéos hors ligne", image: UIImage(systemName: "arrow.down.circle")) { [weak self] _ in
                self?.openOfflineLibrary()
            })
            menuActions.append(UIAction(title: "Supprimer le téléchargement", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                OfflineDownloadManager.shared.delete(id)
                self?.showToast("Téléchargement supprimé")
            })
        case .some(.preparing):
            cfg.title = "Préparation du téléchargement…"
            cfg.showsActivityIndicator = true
            menuActions.append(cancelAction(id))
        case .some(.downloading):
            let p = entry?.progress ?? 0
            cfg.title = "Téléchargement… \(OfflineFormat.percent(p))"
            // V43.2 : vitesse + temps restant
            if let t = OfflineDownloadManager.shared.transferText(for: id) {
                cfg.subtitle = "\(t) · touchez pour mettre en pause"
            } else {
                cfg.subtitle = "Touchez pour mettre en pause"
            }
            cfg.image = UIImage(systemName: "pause.circle.fill")
            menuActions.append(cancelAction(id))
        case .some(.paused):
            cfg.title = "En pause · \(OfflineFormat.percent(entry?.progress ?? 0))"
            cfg.subtitle = "Touchez pour reprendre"
            cfg.image = UIImage(systemName: "play.circle.fill")
            menuActions.append(cancelAction(id))
        case .some(.failed):
            cfg.title = "Échec — Réessayer"
            cfg.subtitle = entry?.errorMessage
            cfg.image = UIImage(systemName: "exclamationmark.arrow.circlepath")
            cfg.baseForegroundColor = .systemRed
            cfg.baseBackgroundColor = .systemRed
            menuActions.append(cancelAction(id))
        default:
            cfg.title = "Télécharger hors ligne"
            cfg.subtitle = "\(AppSettings.shared.offlineQuality)p · maintenir pour choisir la qualité"
            cfg.image = UIImage(systemName: "arrow.down.circle.fill")
            let qualities = AppSettings.offlineQualityOptions.map { q in
                UIAction(title: "\(q)p\(q == AppSettings.shared.offlineQuality ? " (par défaut)" : "")",
                         image: UIImage(systemName: q >= 720 ? "sparkles.tv" : "tv")) { [weak self] _ in
                    self?.startDownload(quality: q)
                }
            }
            menuActions.append(UIMenu(title: "Qualité du téléchargement", options: .displayInline, children: qualities))
        }
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { inc in
            var out = inc
            out.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            return out
        }
        downloadButton.configuration = cfg
        downloadButton.menu = menuActions.isEmpty ? nil : UIMenu(children: menuActions)
        downloadButton.showsMenuAsPrimaryAction = false
    }

    private func cancelAction(_ id: String) -> UIAction {
        UIAction(title: "Annuler le téléchargement", image: UIImage(systemName: "xmark.circle"), attributes: .destructive) { [weak self] _ in
            OfflineDownloadManager.shared.delete(id)
            self?.showToast("Téléchargement annulé")
        }
    }

    @objc private func onDownloadTap() {
        ThemeManager.shared.haptic()
        let id = currentVideo.videoID
        let mgr = OfflineDownloadManager.shared
        guard let e = mgr.entry(for: id) else {
            startDownload(quality: nil)
            return
        }
        switch e.state {
        case .completed:
            if mgr.isDownloaded(id) { startPlayback(fromBeginning: false) } else { mgr.retry(id) }
        case .downloading:
            mgr.pause(id)
        case .paused:
            mgr.resume(id)
        case .failed:
            mgr.retry(id)
        case .preparing:
            break
        }
    }

    private func startDownload(quality: Int?) {
        let go = { [weak self] in
            guard let self = self else { return }
            let r = OfflineDownloadManager.shared.download(video: self.currentVideo, quality: quality)
            switch r {
            case .started:
                ThemeManager.shared.notificationHaptic(.success)
                self.showToast("Téléchargement lancé · retrouvez-le dans Compte › Vidéos hors ligne")
            case .alreadyRunning:
                self.showToast("Téléchargement déjà en cours")
            case .alreadyDownloaded:
                self.showToast("Déjà disponible hors ligne")
            }
        }
        if !NetworkStatus.shared.isConnected {
            showToast("Pas de connexion internet")
            return
        }
        if AppSettings.shared.warnCellularDownloads && NetworkStatus.shared.isCellular {
            let alert = UIAlertController(title: "Données mobiles",
                                          message: "Vous n'êtes pas en Wi-Fi. Une vidéo en 720p pèse souvent 150 à 300 Mo. Télécharger quand même ?",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
            alert.addAction(UIAlertAction(title: "Télécharger", style: .default) { _ in go() })
            present(alert, animated: true)
        } else {
            go()
        }
    }

    private func openOfflineLibrary() {
        let vc = OfflineVideosViewController()
        let nav = UINavigationController(rootViewController: vc)
        vc.showsCloseButton = true
        present(nav, animated: true)
    }

    @objc private func onOfflineChanged(_ note: Notification) {
        if let id = note.object as? String, id != currentVideo.videoID { return }
        refreshPlayAndDownloadState()
    }

    @objc private func onPositionsChanged() {
        refreshPlayAndDownloadState()
    }

    private func showToast(_ msg: String) {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = UIColor.black.withAlphaComponent(0.86)
        container.layer.cornerRadius = 14
        container.layer.cornerCurve = .continuous
        container.alpha = 0

        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.text = msg
        l.textColor = .white
        l.font = .preferredFont(forTextStyle: .subheadline)
        l.adjustsFontForContentSizeCategory = true
        l.textAlignment = .center
        l.numberOfLines = 0
        container.addSubview(l)

        view.addSubview(container)
        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            l.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            l.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            l.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            container.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            container.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24)
        ])
        UIView.animate(withDuration: 0.2) { container.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            UIView.animate(withDuration: 0.2, animations: { container.alpha = 0 }) { _ in
                container.removeFromSuperview()
            }
        }
    }
}

extension VideoDetailViewController: LoginViewControllerDelegate {
    func loginDidSucceed() {
        dismiss(animated: true) { [weak self] in
            self?.loadDetailAndWatchState()
        }
    }

    func loginDidCancel() {
        dismiss(animated: true)
    }
}
