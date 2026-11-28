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
    private let playerVC = AVPlayerViewController()
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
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
        titleLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        titleLabel.layer.cornerRadius = 8
        titleLabel.clipsToBounds = true
        view.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            titleLabel.heightAnchor.constraint(equalToConstant: 36)
        ])

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setTitle("✕ Cerrar", for: .normal)
        closeButton.setTitleColor(.white, for: .normal)
        closeButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        closeButton.layer.cornerRadius = 8
        closeButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16)
        ])

        tryNext()
    }

    @objc private func closeTapped() {
        onClose?()
        dismiss(animated: true)
    }

    private func tryNext() {
        attemptTimer?.invalidate()
        attemptTimer = nil
        statusObservation = nil

        if index >= urls.count {
            titleLabel.text = "No se pudo abrir la señal"
            return
        }
        let raw = urls[index]
        index += 1
        guard let url = URL(string: raw) else {
            tryNext()
            return
        }

        titleLabel.text = "Abriendo \(channelName)…"
        let item = AVPlayerItem(url: url)
        var handled = false

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            guard let self = self, !handled else { return }
            if observed.status == .failed {
                handled = true
                DispatchQueue.main.async { self.tryNext() }
            } else if observed.status == .readyToPlay {
                handled = true
                self.statusObservation = nil
                self.attemptTimer?.invalidate()
                self.attemptTimer = nil
                DispatchQueue.main.async {
                    self.titleLabel.text = self.channelName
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
