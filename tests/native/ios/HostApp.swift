import UIKit

@main
final class HostApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Make a synthetic file available to the OS document picker.
        if let source = Bundle.main.url(forResource: "fixture", withExtension: "json"),
           let destination = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let file = destination.appendingPathComponent("DepoPulseFixture.json")
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.copyItem(at: source, to: file)
        }
        window = UIWindow(frame: UIScreen.main.bounds)
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        let label = UILabel(frame: CGRect(x: 24, y: 120, width: 340, height: 100))
        label.numberOfLines = 0
        label.text = "Synthetic files for disposable DepoPulse acceptance tests."
        controller.view.addSubview(label)
        window?.rootViewController = controller
        window?.makeKeyAndVisible()
        return true
    }
}
