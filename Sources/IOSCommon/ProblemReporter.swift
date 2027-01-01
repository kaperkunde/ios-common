#if os(iOS)
  import ObjectiveC
  import SwiftUI
  import UIKit

  /// Opens a screen to report a problem, when the phone is shaken or the app asks for it.
  ///
  /// Make one when the app starts, and keep it. Not for an app extension.
  @MainActor
  @available(iOSApplicationExtension, unavailable)
  public final class ProblemReporter {
    /// Where `UserDefaults.standard` has whether shaking opens the screen. It does until the person
    /// turns it off, which the screen lets them do.
    public nonisolated static let shakeKey = "IOSCommon.shakeToReport"

    private let log: LogCollector
    private let logContents: String?
    private let privateLogs: [PrivateLog]
    private let outbox: ReportOutbox
    private weak var shown: UIViewController?

    /// - Parameters:
    ///   - log: Its lines at the moment the screen opens go along, if the person turns it on
    ///     for that report. Without lines it is not offered.
    ///   - logContents: One plain line that says what the log holds, in the person's language. It is
    ///     shown by the switch for the log.
    ///   - privateLogs: At most four more, each only if the person turns it on. One without lines
    ///     is not offered.
    ///   - folder: Where reports are kept that could not be sent.
    ///   - send: Sends a report the app's own way, and throws when it was not taken. What it
    ///     returns is shown to the person, such as that they have to open a link in a mail; with
    ///     nil they are only told that it was sent. The text of a `LocalizedError` is shown too.
    public init(
      log: LogCollector, logContents: String? = nil, privateLogs: [PrivateLog] = [],
      folder: URL = .applicationSupportDirectory.appending(path: "ProblemReports"),
      send: @escaping @Sendable (ProblemReport) async throws -> String?
    ) {
      precondition(privateLogs.count < ProblemReport.maxLogs, "A report has room for four private logs.")
      self.log = log
      self.logContents = logContents
      self.privateLogs = privateLogs
      outbox = ReportOutbox(folder: folder, sender: send)
    }

    /// From now on, shaking opens the screen, except while text is edited: then it is iOS's own
    /// Shake to Undo. Only the last reporter that called this is told.
    public func listenForShakes() {
      Shakes.listen { window in
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: Self.shakeKey) == nil || defaults.bool(forKey: Self.shakeKey) else { return }
        self.show(in: window)
      }
    }

    /// Opens the screen, for a menu item. Does nothing if it is open.
    public func show() {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
      if let window = scene?.keyWindow ?? scene?.windows.first { show(in: window) }
    }

    /// How many reports could not be sent. The screen offers to send them again.
    public func unsentCount() async -> Int { await outbox.unsent().count }

    /// Forgets the logs, private ones too, and the reports that could not be sent, for when a person signs out.
    public func forget() async {
      log.clear()
      for item in privateLogs { item.log.clear() }
      await outbox.discardAll()
    }

    private func show(in window: UIWindow) {
      guard shown?.presentingViewController == nil, var top = window.rootViewController else { return }
      // Over whatever is open: a sheet of the root alone would not appear then.
      while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
      let draft = ReportDraft(about: Self.about, log: log.text, privateLogs: privateLogs)
      let screen = UIHostingController(
        rootView: ProblemReportScreen(draft: draft, logContents: logContents, outbox: outbox))
      screen.modalPresentationStyle = .formSheet
      shown = screen
      top.present(screen, animated: true)
    }

    /// Such as "My App 1.2.0 (34), iOS 26.1, iPhone17,1".
    private static var about: String {
      let info = Bundle.main.infoDictionary ?? [:]
      let name = info["CFBundleDisplayName"] ?? info["CFBundleName"] ?? "App"
      let version = info["CFBundleShortVersionString"] ?? "?"
      let build = info["CFBundleVersion"] ?? "?"
      let device = UIDevice.current
      return "\(name) \(version) (\(build)), \(device.systemName) \(device.systemVersion), \(model)"
    }

    private static var model: String {
      if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
        return "\(simulated) simulator"
      }
      var system = utsname()
      uname(&system)
      return withUnsafeBytes(of: &system.machine) { name in
        String(decoding: name.prefix(while: { $0 != 0 }), as: UTF8.self)
      }
    }
  }

  /// Tells of shakes that reach a window, which is where they end up wherever the app is.
  @MainActor
  enum Shakes {
    private static var listener: (@MainActor (UIWindow) -> Void)?
    private static var isInstalled = false

    static func listen(_ listener: @escaping @MainActor (UIWindow) -> Void) {
      self.listener = listener
      install()
    }

    /// Goes in front of what `UIWindow` does itself, which still happens. An override in an
    /// extension would replace that, and do so in each app that only links this package.
    private static func install() {
      let selector = #selector(UIResponder.motionEnded(_:with:))
      guard !isInstalled, let method = class_getInstanceMethod(UIWindow.self, selector) else { return }
      isInstalled = true
      typealias Original = @convention(c) (UIWindow, Selector, UIEvent.EventSubtype, UIEvent?) -> Void
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      let replacement: @convention(block) (UIWindow, UIEvent.EventSubtype, UIEvent?) -> Void = {
        window, motion, event in
        original(window, selector, motion, event)
        MainActor.assumeIsolated {
          if motion == .motionShake, !isEditingText(in: window) { listener?(window) }
        }
      }
      class_replaceMethod(
        UIWindow.self, selector, imp_implementationWithBlock(replacement), method_getTypeEncoding(method))
    }

    static func isEditingText(in view: UIView) -> Bool {
      if view.isFirstResponder {
        if let text = view as? UITextView { return text.isEditable }
        return view is any UITextInput
      }
      return view.subviews.contains { isEditingText(in: $0) }
    }
  }
#endif
