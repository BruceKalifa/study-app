import Flutter
import UIKit

/// 녹화·미러링·앱 전환 화면에서 교재를 가린다 (교재 보호). 배포용은 늘 켬.
/// tools/patch_ios.sh 가 ALLOW_CAPTURE=1 일 때만 false 로 바꾼다 (화면을 찍어 확인하는 시험용).
let kBlockCapture = true

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    BookFolder.protect()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let r = engineBridge.pluginRegistry.registrar(forPlugin: "SolvitChannels") {
      SolvitChannels.register(r.messenger())
    }
  }
}

/// 앱 자료 폴더 (lib/app/storage.dart 의 Documents/pulinote: 교재, 필기, 로그인 정보).
/// iCloud·컴퓨터 백업에 싣지 않고, 기기가 잠긴 동안에는 열리지 않게 한다. 새로 만드는 파일은 폴더의 보호 등급을 따른다.
enum BookFolder {
  static func protect() {
    let fm = FileManager.default
    guard var dir = fm.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("pulinote") else { return }
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try fm.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: dir.path)
      var v = URLResourceValues()
      v.isExcludedFromBackup = true
      try dir.setResourceValues(v)
    } catch {
      NSLog("solvit: could not protect the book folder: \(error)")
    }
  }
}

/// 밖에서 앱으로 들어온 것: 초대 링크 solvit://invite/<코드>, "솔빗으로 열기" 로 받은 .pulinote.
/// Dart 가 takeLink · takeOpened 로 한 번씩 가져간다.
enum Inbox {
  static var link: String?
  static var opened: Data?
  private static let maxBytes = 64 * 1024 * 1024

  static func take(_ url: URL) {
    if url.scheme == "solvit" {
      if url.host == "invite" { link = String(url.absoluteString.prefix(200)) }
      return
    }
    guard url.isFileURL, url.pathExtension.lowercased() == "pulinote" else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    opened = size <= maxBytes ? try? Data(contentsOf: url) : nil
    // iOS 는 받은 파일을 Documents/Inbox 에 복사해 준다. 읽었으면 그 복사본을 남기지 않는다.
    if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: url) }
  }
}

enum SolvitChannels {
  static func register(_ messenger: FlutterBinaryMessenger) {
    // lib/services/text_share.dart — 글자만 보낸다. 파일을 붙이는 길은 만들지 않는다.
    FlutterMethodChannel(name: "solvit/share", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "text":
        result(shareText(call.arguments as? String ?? ""))
      case "kakao":
        // iOS 카카오톡은 카카오 SDK(앱 키 등록)가 있어야 글을 바로 받는다. false 면 Dart 가 공유 창으로 넘어간다.
        result(false)
      case "subscriptions":
        guard let url = URL(string: "https://apps.apple.com/account/subscriptions") else { return result(false) }
        UIApplication.shared.open(url, options: [:]) { result($0) }
      case "takeLink":
        result(Inbox.link)
        Inbox.link = nil
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // lib/services/content_import.dart → BookFiles
    FlutterMethodChannel(name: "pulinote/files", binaryMessenger: messenger).setMethodCallHandler { call, result in
      guard call.method == "takeOpened" else { return result(FlutterMethodNotImplemented) }
      result(Inbox.opened.map { FlutterStandardTypedData(bytes: $0) })
      Inbox.opened = nil
    }
  }

  private static func shareText(_ text: String) -> Bool {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0.delegate as? SceneDelegate }
    guard var top = scenes.first?.window?.rootViewController else { return false }
    while let next = top.presentedViewController { top = next }
    let sheet = UIActivityViewController(activityItems: [String(text.prefix(2000))], applicationActivities: nil)
    // 아이패드는 공유 창이 붙을 자리를 정해 주지 않으면 앱이 꺼진다
    if let pop = sheet.popoverPresentationController {
      pop.sourceView = top.view
      pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
      pop.permittedArrowDirections = []
    }
    top.present(sheet, animated: true)
    return true
  }
}

/// 애플펜슬 (lib/services/pencil.dart).
/// Flutter 는 한 이벤트에 묶인 펜 샘플 가운데 마지막 것만 읽는다 (240Hz 로 재도 60~120개만 온다).
/// 빠르게 쓰면 곡선이 각지므로, 버려지는 앞 샘플을 따로 보내 Dart 가 제자리에 끼워 넣게 한다.
class SolvitViewController: FlutterViewController, UIPencilInteractionDelegate {
  private static let channel = "solvit/pencil"

  override func viewDidLoad() {
    super.viewDidLoad()
    let pencil = UIPencilInteraction()
    pencil.delegate = self
    view.addInteraction(pencil)
  }

  /// 두 번 톡 치기 → 지우개와 펜 바꾸기. 아이패드 설정에서 끈 사람에게는 아무 일도 하지 않는다.
  func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
    guard UIPencilInteraction.preferredTapAction != .ignore else { return }
    binaryMessenger.send(onChannel: Self.channel, message: Data())
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    sendSkipped(touches, event)
    super.touchesMoved(touches, with: event)
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    sendSkipped(touches, event)
    super.touchesEnded(touches, with: event)
  }

  /// 샘플 하나 = Double 네 개: 시각(µs), x, y (화면 픽셀), 누르는 힘. 엔진이 보내는 값과 같은 단위다.
  private func sendSkipped(_ touches: Set<UITouch>, _ event: UIEvent?) {
    guard let pen = touches.first(where: { $0.type == .pencil }),
      let all = event?.coalescedTouches(for: pen), all.count > 1
    else { return }
    let scale = view.window?.windowScene?.screen.scale ?? traitCollection.displayScale
    var out: [Double] = []
    for t in all where t.timestamp < pen.timestamp {
      let p = t.location(in: view)
      out += [(t.timestamp * 1_000_000).rounded(.down), p.x * scale, p.y * scale, t.force]
    }
    guard !out.isEmpty else { return }
    binaryMessenger.send(onChannel: Self.channel, message: out.withUnsafeBytes { Data($0) })
  }
}
