import UIKit
import AVKit
import AVFoundation

class PlayerViewController: UIViewController {
    private let channelName: String
    private let urls: [String]
    private var index = 0
    private var player: AVPlayer?
    private var statusObservation: NSKeyValueObservation?
    private var attemptTimer: Timer?
    private var lastError = ""
    private let playerVC = AVPlayerViewController()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let backButton = UIButton(type: .system)
    private let retryButton = UIButton(type: .system)
    var onClose: (() -> Void)?

    override var prefersStatusBarHidden: Bool { return true }

    init(name: String, items: [[String: Any]]) {
        self.channelName = name
        var list: [String] = []
        for item in items {
            if let u = item["url"] as? String, !u.isEmpty, !list.contains(u) { list.append(u) }
        }
        self.urls = list
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)

        playerVC.view.translatesAutoresizingMaskIntoConstraints = false
        playerVC.showsPlaybackControls = true
        playerVC.allowsPictureInPicturePlayback = false
        addChild(playerVC)
        view.addSubview(playerVC.view)
        playerVC.didMove(toParent: self)
        NSLayoutConstraint.activate([
            playerVC.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            playerVC.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            playerVC.view.topAnchor.constraint(equalTo: view.topAnchor),
            playerVC.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = channelName
        titleLabel.textColor = UIColor(red: 1, green: 207/255, blue: 51/255, alpha: 1)
        titleLabel.font = UIFont.boldSystemFont(ofSize: 18)
        titleLabel.textAlignment = .center
        titleLabel.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        titleLabel.layer.cornerRadius = 8
        titleLabel.clipsToBounds = true
        view.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            titleLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 34)
        ])

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.text = ""
        detailLabel.textColor = UIColor(red: 1, green: 0.55, blue: 0.55, alpha: 1)
        detailLabel.font = UIFont.systemFont(ofSize: 12)
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 2
        detailLabel.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        detailLabel.isUserInteractionEnabled = false
        view.addSubview(detailLabel)
        NSLayoutConstraint.activate([
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            detailLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            detailLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: 16)
        ])

        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.setTitle("‹ Volver a canales", for: .normal)
        backButton.setTitleColor(.white, for: .normal)
        backButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 17)
        backButton.backgroundColor = UIColor(red: 0.66, green: 0.10, blue: 0.10, alpha: 0.92)
        backButton.layer.cornerRadius = 10
        backButton.contentEdgeInsets = UIEdgeInsets(top: 12, left: 22, bottom: 12, right: 22)
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)
        NSLayoutConstraint.activate([
            backButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            backButton.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])

        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.setTitle("Reintentar", for: .normal)
        retryButton.setTitleColor(.white, for: .normal)
        retryButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 15)
        retryButton.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        retryButton.layer.cornerRadius = 10
        retryButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
        view.addSubview(retryButton)
        NSLayoutConstraint.activate([
            retryButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            retryButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        ])

        tryNext()
    }

    @objc private func backTapped() {
        dismiss(animated: true)
    }

    @objc private func retryTapped() {
        lastError = ""
        index = 0
        tryNext()
    }

    private func tryNext() {
        attemptTimer?.invalidate()
        attemptTimer = nil
        statusObservation = nil

        if index >= urls.count {
            titleLabel.text = "No se pudo abrir la señal"
            detailLabel.text = lastError.isEmpty ? "Prueba otra opción o vuelve a elegir un canal." : lastError
            return
        }
        let raw = urls[index]
        index += 1
        guard let url = URL(string: raw) else {
            lastError = "URL inválida"
            tryNext()
            return
        }

        titleLabel.text = "Abriendo \(channelName)… (\(index)/\(urls.count))"
        detailLabel.text = "\(url.scheme ?? "?")://\(url.host ?? "")"
        let item = AVPlayerItem(url: url)
        var handled = false

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            guard let self = self, !handled else { return }
            if observed.status == .failed {
                handled = true
                self.lastError = observed.error?.localizedDescription ?? "error desconocido en el reproductor"
                DispatchQueue.main.async { self.tryNext() }
            } else if observed.status == .readyToPlay {
                handled = true
                self.statusObservation = nil
                self.attemptTimer?.invalidate()
                self.attemptTimer = nil
                DispatchQueue.main.async {
                    self.titleLabel.text = self.channelName
                    self.detailLabel.text = ""
                    self.player?.play()
                }
            }
        }

        let player = AVPlayer(playerItem: item)
        self.player = player
        playerVC.player = player
        player.play()

        attemptTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self = self, !handled else { return }
            handled = true
            self.lastError = "Tiempo de espera agotado en esta opción"
            DispatchQueue.main.async { self.tryNext() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        attemptTimer?.invalidate()
        player?.pause()
        player = nil
        playerVC.player = nil
        onClose?()
    }
}
