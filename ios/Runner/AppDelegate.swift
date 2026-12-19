import Flutter
import MetricKit
import UIKit
import UniformTypeIdentifiers
import Foundation // 添加此行

@objc class VeneraFlutterViewController: FlutterViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    // Preserve the old frame's proportions until Flutter renders the new size.
    view.layer.contentsGravity = .resizeAspect
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate, FlutterImplicitEngineDelegate {
  private var flutterResult: FlutterResult?
  private var scopedDirectories: [String: [URL]] = [:]
  private var flutterRegistrar: FlutterPluginRegistrar?
  private var flutterViewController: FlutterViewController? {
    // The implicit engine attaches its controller after initialization.
    flutterRegistrar?.viewController as? FlutterViewController
  }

  // 定义插件通道名称
  private var directoryPicker: DirectoryPicker?
  // Scene delegates are held weakly by the engine.
  private let appShortcuts = AppShortcutBridge()
  // Held for the life of the app; MetricKit does not promise to retain it.
  private let systemDiagnostics = SystemDiagnosticsKeeper()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    SystemDiagnosticsKeeper.prepareDirectory()
    MXMetricManager.shared.add(systemDiagnostics)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    ReadingWidgetBridge.register(messenger: engineBridge.applicationRegistrar.messenger())
    flutterRegistrar = engineBridge.pluginRegistry
      .registrar(forPlugin: "VeneraAppDelegate")
    FlutterEventChannel(
      name: "venera/notification_route",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setStreamHandler(appShortcuts)
    flutterRegistrar?.addSceneDelegate(appShortcuts)

    let methodChannel = FlutterMethodChannel(
      name: "venera/method_channel",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    methodChannel.setMethodCallHandler { (call, result) in
      if call.method == "getProxy" {
        if let proxySettings = CFNetworkCopySystemProxySettings()?.takeUnretainedValue() as NSDictionary?,
          let dict = proxySettings.object(forKey: kCFNetworkProxiesHTTPProxy) as? NSDictionary,
          let host = dict.object(forKey: kCFNetworkProxiesHTTPProxy) as? String,
          let port = dict.object(forKey: kCFNetworkProxiesHTTPPort) as? Int {
          let proxyConfig = "\(host):\(port)"
          result(proxyConfig)
        } else {
          result("")
        }
      } else if call.method == "setScreenOn" {
        if let arguments = call.arguments as? Bool {
          let screenOn = arguments
          UIApplication.shared.isIdleTimerDisabled = screenOn
        }
        result(nil)
      } else if call.method == "getDirectoryPath" {
        guard self.flutterResult == nil else {
          result(FlutterError(code: "picker_busy", message: "Directory picker already open", details: nil))
          return
        }
        self.flutterResult = result
        self.getDirectoryPath()
      } else if call.method == "stopAccessingSecurityScopedResource" {
        if let path = call.arguments as? String, let url = self.scopedDirectories[path]?.popLast() {
          url.stopAccessingSecurityScopedResource()
          if self.scopedDirectories[path]?.isEmpty == true {
            self.scopedDirectories.removeValue(forKey: path)
          }
        }
        result(nil)
      } else if call.method == "selectDirectory" {
        self.directoryPicker = DirectoryPicker()
        self.directoryPicker?.selectDirectory(
          result: result,
          presenter: self.flutterViewController
        )
      } else if call.method == "supportsAlternateIcons" {
        result(UIApplication.shared.supportsAlternateIcons)
      } else if call.method == "setLauncherIcon" {
        // Alias name from CFBundleAlternateIcons, or nil/empty to restore the
        // primary icon. iOS shows its own "icon changed" alert; we deliberately
        // do not suppress it, since that requires a private selector.
        let args = call.arguments as? [String: Any]
        let alias = args?["alias"] as? String
        self.setAlternateIcon(alias?.isEmpty == false ? alias : nil, result: result)
      } else if call.method == "setAppShortcuts" {
        result(self.appShortcuts.publish(call.arguments))
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

  }

  /// Swap the home-screen launcher icon to an alternate declared in
  /// CFBundleAlternateIcons. Reports false (not an error) when the device
  /// refuses, matching the Android handler's boolean contract.
  private func setAlternateIcon(_ alias: String?, result: @escaping FlutterResult) {
    guard UIApplication.shared.supportsAlternateIcons else {
      result(false)
      return
    }
    UIApplication.shared.setAlternateIconName(alias) { error in
      // setAlternateIconName may call back off the main thread.
      DispatchQueue.main.async {
        if let error = error {
          NSLog("Venera: set launcher icon failed: \(error.localizedDescription)")
          result(false)
        } else {
          result(true)
        }
      }
    }
  }

  func getDirectoryPath() {
    guard let presenter = flutterViewController, presenter.presentedViewController == nil else {
      flutterResult?(FlutterError(code: "picker_unavailable", message: "Cannot present directory picker", details: nil))
      flutterResult = nil
      return
    }

    let documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
    documentPicker.delegate = self
    documentPicker.allowsMultipleSelection = false
    documentPicker.modalPresentationStyle = .fullScreen

    presenter.present(documentPicker, animated: true, completion: nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = flutterResult else { return }
    flutterResult = nil
    guard let url = urls.first else {
      result(nil)
      return
    }
    if url.startAccessingSecurityScopedResource() {
      scopedDirectories[url.path, default: []].append(url)
    } else if !FileManager.default.isReadableFile(atPath: url.path) {
      result(FlutterError(code: "directory_unreadable", message: "Cannot read selected directory", details: nil))
      return
    }
    result(url.path)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    flutterResult?(nil)
    flutterResult = nil
  }
}

/// Home-screen quick actions. A tap is sent to Dart as a route, the same way
/// Android and HarmonyOS deliver notification and shortcut taps.
final class AppShortcutBridge: NSObject, FlutterStreamHandler, FlutterSceneLifeCycleDelegate {
  private static let symbols = [
    "favorites": "star",
    "follow_updates": "bell.badge",
    "history": "clock.arrow.circlepath",
    "search": "magnifyingglass",
  ]
  private var sink: FlutterEventSink?
  // A cold-start tap arrives before Dart listens.
  private var pending: String?

  /// Arguments are `{route, label}` maps in display order.
  func publish(_ arguments: Any?) -> Bool {
    guard let items = arguments as? [[String: Any]] else { return false }
    UIApplication.shared.shortcutItems = items.compactMap { item in
      guard let route = item["route"] as? String,
        let symbol = Self.symbols[route],
        let label = item["label"] as? String, !label.isEmpty
      else { return nil }
      return UIApplicationShortcutItem(
        type: route,
        localizedTitle: label,
        localizedSubtitle: nil,
        icon: UIApplicationShortcutIcon(systemImageName: symbol),
        userInfo: nil
      )
    }
    return true
  }

  private func deliver(_ item: UIApplicationShortcutItem) -> Bool {
    guard Self.symbols[item.type] != nil else { return false }
    if let sink = sink {
      sink(item.type)
    } else {
      pending = item.type
    }
    return true
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    if let route = pending {
      pending = nil
      events(route)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    if let item = connectionOptions?.shortcutItem {
      _ = deliver(item)
    }
    // A shortcut launch carries no URL; leave the options to other delegates.
    return false
  }

  @objc(windowScene:performActionForShortcutItem:completionHandler:)
  func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) -> Bool {
    guard deliver(shortcutItem) else { return false }
    completionHandler(true)
    return true
  }
}

/// Keeps the crash and hang reports MetricKit delivers on a later launch, as
/// `diagnostics/system-<ms>-<n>.json` under the directory path_provider gives
/// Dart as application support. The diagnostic report reads them from there.
final class SystemDiagnosticsKeeper: NSObject, MXMetricManagerSubscriber {
  private static let maxFiles = 8

  // Same lookup as path_provider_foundation, which adds nothing on iOS.
  private static var directory: URL? {
    guard let base = NSSearchPathForDirectoriesInDomains(
      .applicationSupportDirectory, .userDomainMask, true
    ).first else { return nil }
    return URL(fileURLWithPath: base).appendingPathComponent("diagnostics", isDirectory: true)
  }

  // Dart also writes here, even before the first MetricKit delivery.
  static func prepareDirectory() {
    guard var directory = Self.directory else { return }
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? directory.setResourceValues(values)
  }

  // Called on a background queue.
  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    guard let directory = Self.directory else { return }
    Self.prepareDirectory()
    let time = Int64(Date().timeIntervalSince1970 * 1000)
    for (index, payload) in payloads.enumerated() {
      let data = payload.jsonRepresentation()
      // Other kinds of report would push crashes out of the few kept.
      guard Self.hasCrashOrHang(data) else { continue }
      try? data.write(to: directory.appendingPathComponent("system-\(time)-\(index).json"), options: .atomic)
    }
    Self.prune(directory)
  }

  private static func hasCrashOrHang(_ data: Data) -> Bool {
    guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
    return (json["crashDiagnostics"] as? [Any])?.isEmpty == false
      || (json["hangDiagnostics"] as? [Any])?.isEmpty == false
  }

  private static func prune(_ directory: URL) {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
    let kept = names.compactMap { name -> (Int64, Int, String)? in
      guard name.hasPrefix("system-"), name.hasSuffix(".json") else { return nil }
      let parts = name.dropFirst(7).dropLast(5).split(separator: "-")
      guard parts.count == 2, let time = Int64(parts[0]), let index = Int(parts[1]) else { return nil }
      return (time, index, name)
    }.sorted { ($0.0, $0.1) > ($1.0, $1.1) }
    for (_, _, name) in kept.dropFirst(Self.maxFiles) {
      try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
  }
}
