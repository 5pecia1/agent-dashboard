import FlutterMacOS
import my_dashboard_frb

class MainFlutterWindow: DashboardFlutterWindow {
  private var ollamaKeychainBridge: DashboardOllamaKeychain?

  override func registerDashboardPlugins(_ registry: FlutterPluginRegistry) {
    RegisterGeneratedPlugins(registry: registry)
    ollamaKeychainBridge = DashboardOllamaKeychain(
      messenger: registry.registrar(forPlugin: "OllamaKeychainBridge").messenger)
  }
}
