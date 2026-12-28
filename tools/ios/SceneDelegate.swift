import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var shield: Shield?

  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions
  ) {
    connectionOptions.urlContexts.forEach { Inbox.take($0.url) }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if kBlockCapture, let s = scene as? UIWindowScene { shield = Shield(s) }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    URLContexts.forEach { Inbox.take($0.url) }
    super.scene(scene, openURLContexts: URLContexts)
  }

  override func sceneWillResignActive(_ scene: UIScene) {
    shield?.away = true
    super.sceneWillResignActive(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    shield?.away = false
    super.sceneDidBecomeActive(scene)
  }
}

/// 앱 위를 통째로 덮는 흰 창: 앱을 떠나 있을 때(앱 전환 화면)와 화면이 녹화·미러링될 때.
/// iOS 에는 스크린샷을 막는 공식 기능이 없다. 여기서 막는 것은 녹화·미러링·앱 전환 화면뿐이다.
@MainActor
final class Shield {
  private let window: UIWindow
  private let note = UILabel()
  private var watch: NSObjectProtocol?

  var away = false { didSet { update() } }

  init(_ scene: UIWindowScene) {
    window = UIWindow(windowScene: scene)
    window.windowLevel = .alert + 1
    let host = UIViewController()
    host.view.backgroundColor = .white
    let logo = UIImageView(image: UIImage(named: "LaunchImage"))
    note.text = "화면을 녹화하거나 다른 화면에 띄우는 동안에는\n교재가 보이지 않아요"
    note.font = .systemFont(ofSize: 16)
    note.textColor = UIColor(red: 0x1C / 255, green: 0x21 / 255, blue: 0x26 / 255, alpha: 1)
    note.textAlignment = .center
    note.numberOfLines = 0
    for v in [logo, note] {
      v.translatesAutoresizingMaskIntoConstraints = false
      host.view.addSubview(v)
      v.centerXAnchor.constraint(equalTo: host.view.centerXAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      logo.centerYAnchor.constraint(equalTo: host.view.centerYAnchor),
      note.topAnchor.constraint(equalTo: logo.bottomAnchor, constant: 32),
      note.widthAnchor.constraint(lessThanOrEqualTo: host.view.widthAnchor, constant: -48),
    ])
    window.rootViewController = host
    watch = NotificationCenter.default.addObserver(
      forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
    if #available(iOS 17.0, *) {
      scene.registerForTraitChanges([UITraitSceneCaptureState.self]) { [weak self] (_: UIWindowScene, _: UITraitCollection) in
        self?.update()
      }
    }
    update()
  }

  deinit {
    if let watch { NotificationCenter.default.removeObserver(watch) }
  }

  private var captured: Bool {
    #if targetEnvironment(simulator)
      if ProcessInfo.processInfo.arguments.contains("-SolvitPretendCaptured") { return true }  // 가상 기기 시험용
    #endif
    guard let scene = window.windowScene else { return false }
    if #available(iOS 17.0, *), scene.traitCollection.sceneCaptureState == .active { return true }
    return scene.screen.isCaptured
  }

  private func update() {
    let on = captured
    note.isHidden = !on
    window.isHidden = !(on || away)
  }
}
