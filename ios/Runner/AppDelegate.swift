import Flutter
import GoogleMaps
import StoreKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let googleMapsAPIKey = "AIzaSyC5dhJuUtRPjpahNFgAcilWyo-iqjMrVbc"
  private var isGoogleMapsConfigured = false
  private var googleMapsConfigurationChannel: FlutterMethodChannel?
  private var environmentChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    isGoogleMapsConfigured = GMSServices.provideAPIKey(Self.googleMapsAPIKey)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppEnvironment") {
      let channel = FlutterMethodChannel(
        name: "com.diettime.app/environment",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { call, result in
        guard call.method == "distribution" else {
          result(FlutterMethodNotImplemented)
          return
        }
        Self.resolveDistribution(result)
      }
      environmentChannel = channel
    }
    guard let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "GoogleMapsConfiguration"
    ) else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "com.diettime.diet_time/google_maps_configuration",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "isConfigured" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.isGoogleMapsConfigured ?? false)
    }
    googleMapsConfigurationChannel = channel
  }

  private static func resolveDistribution(_ result: @escaping FlutterResult) {
    #if DEBUG || targetEnvironment(simulator)
      result("development")
    #else
      if #available(iOS 16.0, *) {
        Task { @MainActor in
          do {
            switch try await AppTransaction.shared {
            case .verified(let transaction):
              switch transaction.environment {
              case .production: result("production")
              case .sandbox: result("sandbox")
              case .xcode: result("development")
              default: result(distributionError())
              }
            case .unverified:
              result(distributionError())
            }
          } catch {
            resolveReceiptDistribution(result)
          }
        }
      } else {
        resolveReceiptDistribution(result)
      }
    #endif
  }

  // Legacy iOS support and offline fallback when StoreKit is unavailable.
  // An absent receipt is never treated as an App Store installation.
  private static func resolveReceiptDistribution(_ result: @escaping FlutterResult) {
    guard let receipt = Bundle.main.appStoreReceiptURL else {
      result(distributionError())
      return
    }
    if receipt.lastPathComponent == "sandboxReceipt" {
      result("sandbox")
    } else if receipt.lastPathComponent == "receipt",
      FileManager.default.fileExists(atPath: receipt.path) {
      result("production")
    } else {
      result(distributionError())
    }
  }

  private static func distributionError() -> FlutterError {
    FlutterError(
      code: "DISTRIBUTION_UNAVAILABLE",
      message: "Unable to identify the App Store installation.",
      details: nil
    )
  }
}
