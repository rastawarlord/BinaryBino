// BinaryBinoApp.swift
// App entry point. SwiftUI calls this struct's `body` once at launch to build the window.

import SwiftUI   // Provides App, Scene, WindowGroup and the whole SwiftUI framework

/// `@main` tells the compiler this type holds the program's entry point (replaces AppDelegate boilerplate).
@main
/// The app itself. Conforming to `App` makes SwiftUI manage the process lifecycle for us.
struct BinaryBinoApp: App {
    /// The scene graph. A single `WindowGroup` = one window that can be restored on iPad/iPhone.
    var body: some Scene {
        /// Create the root view. All persistent state lives inside ContentView's @State/@AppStorage.
        WindowGroup {
            ContentView()
        }
    }
}
