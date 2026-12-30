import SwiftUI

@main struct TrialApp: App {
  let screen = UserDefaults.standard.string(forKey: "screen") ?? "none"
  @State var ready = false
  init() { print("screen", screen); if screen == "crash" { fatalError("on purpose") } }
  var body: some Scene {
    WindowGroup {
      Group {
        if screen == "blank" { Color.white }
        else if screen == "moving" { TimelineView(.animation) { Text("\($0.date.timeIntervalSince1970)").font(.largeTitle) } }
        else if !ready { Color.white.task { try? await Task.sleep(for: .seconds(7)); ready = true } }
        else { List(1..<9) { Text("\(screen) row \($0)") } }
      }
    }
  }
}
