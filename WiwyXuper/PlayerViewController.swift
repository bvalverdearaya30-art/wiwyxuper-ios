import UIKit
import AVKit
import AVFoundation

class PlayerViewController: UIViewController {
    private let urls: [String]
    private var index = 0
    private var player: AVPlayer?
    private var statusObservation: NSKeyValueObservation?
    private var attemptTimer: Timer?
    private var lastError = ""
    private let playerVC = AVPlayerViewController()
    private let detailLabel = UILabel()
    private let backButton = UIButton(type: .system)
    var onClose: (() -> Void)?

    override var prefersStatusBarHidden: Bool { return true }

    init(name: String, items: [[String: Any]]) {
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

        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.text = ""
        detailLabel.textColor = UIColor(red: 1, green: 0.62, blue: 0.62, alpha: 1)
        detailLabel.font = UIFont.systemFont(ofSize: 13)
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 3
        detailLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        detailLabel.layer.cornerRadius = 6
        detailLabel.clipsToBounds = true
        detailLabel.isHidden = true
        detailLabel.isUserInteractionEnabled = false
        view.addSubview(detailLabel)
        NSLayoutConstraint.activate([
            detailLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 30),
            detailLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -30),
            detailLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -66)
        ])

        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.setTitle("‹", for: .normal)
        backButton.setTitleColor(.white, for: .normal)
        backButton.titleLabel?.font = UIFont.systemFont(ofSize: 34, weight: .light)
        backButton.backgroundColor = UIColor.black.withAlphaComponent(0.22)
        backButton.layer.cornerRadius = 20
        backButton.alpha = 0.28
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        backButton.addTarget(self, action: #selector(backDown), for: .touchDown)
        backButton.addTarget(self, action: #selector(backUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        view.addSubview(backButton)
        NSLayoutConstraint.activate([
            backButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            backButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            backButton.widthAnchor.constraint(equalToConstant: 40),
            backButton.heightAnchor.constraint(equalToConstant: 40)
        ])

        tryNext()
    }

    @objc private func backDown() { backButton.alpha = 0.9 }
    @objc private func backUp() { backButton.alpha = 0.28 }
    @objc private func backTapped() { dismiss(animated: true) }

    private func tryNext() {
        attemptTimer?.invalidate()
        attemptTimer = nil
        statusObservation = nil
        detailLabel.isHidden = true
        detailLabel.text = ""

        if index >= urls.count {
            detailLabel.text = lastError.isEmpty ? "No se pudo abrir la señal." : lastError
            detailLabel.isHidden = false
            return
        }
        let raw = urls[index]
        index += 1
        guard let url = URL(string: raw) else {
            lastError = "URL inválida"
            tryNext()
            return
        }

        let item = AVPlayerItem(url: url)
        var handled = false

        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            guard let self = self, !handled else { return }
            if observed.status == .failed {
                handled = true
                let reason = observed.error?.localizedDescription ?? "error desconocido"
                self.lastError = reason + " · " + (url.host ?? "")
                DispatchQueue.main.async { self.tryNext() }
            } else if observed.status == .readyToPlay {
                handled = true
                self.statusObservation = nil
                self.attemptTimer?.invalidate()
                self.attemptTimer = nil
                DispatchQueue.main.async {
                    self.detailLabel.isHidden = true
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
            self.lastError = "Tiempo de espera agotado · " + (url.host ?? "")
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
