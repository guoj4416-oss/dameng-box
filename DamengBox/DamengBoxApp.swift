import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        AppDelegate.orientationLock
    }

    static func setOrientation(_ mode: String) {
        let mask: UIInterfaceOrientationMask
        let target: UIInterfaceOrientation

        switch mode.lowercased() {
        case "landscape":
            mask = .landscapeRight
            target = .landscapeRight
        case "auto":
            mask = [.portrait, .landscapeLeft, .landscapeRight]
            target = .portrait
        default:
            mask = .portrait
            target = .portrait
        }

        orientationLock = mask

        DispatchQueue.main.async {
            if #available(iOS 16.0, *) {
                guard let scene = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .first else { return }
                let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
                scene.requestGeometryUpdate(preferences) { _ in }
                scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            } else {
                UIDevice.current.setValue(target.rawValue, forKey: "orientation")
                UIViewController.attemptRotationToDeviceOrientation()
            }
        }
    }
}

@main
struct DamengBoxApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            HomeView()
        }
    }
}
