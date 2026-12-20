import Flutter
import HealthKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Musí být hotové při každém startu, i když aplikaci na pozadí spustil HealthKit.
    BackgroundSync.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HealthKitBridge") {
      HealthKitBridge.register(with: registrar)
      BackgroundSync.shared.attach(messenger: registrar.messenger())
    }
  }
}

/// Nativní most k HealthKitu. Používá stejný MethodChannel a stejné metody
/// jako Android implementace (Health Connect), takže Dart kód zůstává společný.
final class HealthKitBridge: NSObject, FlutterPlugin {
  private static let channelName = "team_run_challenge/health_connect"

  private let store = HKHealthStore()

  // Posledních 200 řádků nativního logu pro debug obrazovku v aplikaci
  // (na iPhonu z TestFlightu není NSLog bez Macu vidět).
  private static let logQueue = DispatchQueue(label: "HealthKitBridge.log")
  nonisolated(unsafe) private static var logLines: [String] = []

  static func log(_ message: String) {
    NSLog("HealthKitBridge: %@", message)
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    let line = "\(formatter.string(from: Date())) \(message)"
    Self.logQueue.async {
      Self.logLines.append(line)
      if Self.logLines.count > 200 { Self.logLines.removeFirst(Self.logLines.count - 200) }
    }
  }
  private let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)!

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = HealthKitBridge()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]

    switch call.method {
    case "getNativeLog":
      Self.logQueue.async {
        let lines = Self.logLines
        Self.reply(result, lines)
      }

    case "checkHealthConnectAvailability":
      result(HKHealthStore.isHealthDataAvailable() ? "AVAILABLE" : "NOT_AVAILABLE")

    case "requestDistanceAccess":
      requestAccess(result: result)

    case "getAuthorizationRequestStatus":
      authorizationRequestStatus(result: result)

    case "getRunningSessionsInRange":
      guard let start = Self.date(args["startMillis"]), let end = Self.date(args["endMillis"]) else {
        result(FlutterError(code: "BAD_ARGS", message: "Chybí startMillis/endMillis", details: nil))
        return
      }
      loadRunningSessions(start: start, end: end, result: result)

    case "getDistanceForSession":
      guard let start = Self.date(args["startMillis"]), let end = Self.date(args["endMillis"]) else {
        result(FlutterError(code: "BAD_ARGS", message: "Chybí startMillis/endMillis", details: nil))
        return
      }
      loadDistance(start: start, end: end, result: result)

    case "getRunRouteInfo":
      guard let start = Self.date(args["startMillis"]), let end = Self.date(args["endMillis"]) else {
        result(FlutterError(code: "BAD_ARGS", message: "Chybí startMillis/endMillis", details: nil))
        return
      }
      loadRouteInfo(start: start, end: end, result: result)

    case "requestRouteAccess":
      requestRouteAccess(result: result)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Oprávnění

  private func requestAccess(result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable() else {
      result(false)
      return
    }
    let readTypes: Set<HKObjectType> = [HKObjectType.workoutType(), distanceType]
    store.requestAuthorization(toShare: nil, read: readTypes) { success, error in
      if let error = error {
        Self.log("requestAuthorization error: \(error.localizedDescription)")
      }
      // HealthKit z důvodu soukromí neprozrazuje, zda uživatel čtení povolil.
      // success == true znamená jen, že dialog proběhl; odepřené čtení se
      // projeví prázdnými výsledky dotazů.
      Self.reply(result, success)
    }
  }

  /// Zjistí, zda se aplikace na oprávnění ještě neptala. Neříká, zda uživatel
  /// čtení povolil (to iOS neprozrazuje), jen zda by se zobrazil dialog.
  private func authorizationRequestStatus(result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable() else {
      result("NOT_AVAILABLE")
      return
    }
    let readTypes: Set<HKObjectType> = [HKObjectType.workoutType(), distanceType]
    store.getRequestStatusForAuthorization(toShare: [], read: readTypes) { status, error in
      if let error = error {
        Self.log("getRequestStatusForAuthorization error: \(error.localizedDescription)")
        Self.reply(result, "UNKNOWN")
        return
      }
      switch status {
      case .shouldRequest: Self.reply(result, "SHOULD_REQUEST")
      case .unnecessary: Self.reply(result, "UNNECESSARY")
      default: Self.reply(result, "UNKNOWN")
      }
    }
  }

  // MARK: - Běžecké tréninky

  private func loadRunningSessions(start: Date, end: Date, result: @escaping FlutterResult) {
    let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
      HKQuery.predicateForWorkouts(with: .running),
      HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
    ])
    let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)

    let query = HKSampleQuery(
      sampleType: HKObjectType.workoutType(),
      predicate: predicate,
      limit: HKObjectQueryNoLimit,
      sortDescriptors: [sort]
    ) { _, samples, error in
      if let error = error {
        Self.log("running workouts query failed: \(error.localizedDescription)")
        Self.reply(result, FlutterError(code: "QUERY_FAILED", message: error.localizedDescription, details: nil))
        return
      }
      let workouts = (samples as? [HKWorkout]) ?? []
      let sessions: [[String: Any]] = workouts.map { workout in
        [
          "startMillis": Self.millis(workout.startDate),
          "endMillis": Self.millis(workout.endDate),
          "originPackage": workout.sourceRevision.source.bundleIdentifier,
        ]
      }
      Self.log("running workouts found=\(sessions.count)")
      Self.reply(result, ["runningSessions": sessions])
    }
    store.execute(query)
  }

  // MARK: - Trasy

  /// Trasy mají v HealthKitu vlastní oprávnění, odděleně od tréninků.
  private func requestRouteAccess(result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable() else {
      result(0)
      return
    }
    let readTypes: Set<HKObjectType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
    store.requestAuthorization(toShare: nil, read: readTypes) { _, error in
      if let error = error {
        Self.log("route authorization error: \(error.localizedDescription)")
      }
      Self.reply(result, 0)
    }
  }

  /// Zjistí, které běhy mají GPS trasu. Vrací jen počet bodů, ne souřadnice.
  /// Odepřené čtení tras vypadá stejně jako běh bez trasy (iOS to neprozrazuje).
  private func loadRouteInfo(start: Date, end: Date, result: @escaping FlutterResult) {
    let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
      HKQuery.predicateForWorkouts(with: .running),
      HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
    ])
    let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
    let query = HKSampleQuery(
      sampleType: HKObjectType.workoutType(),
      predicate: predicate,
      limit: HKObjectQueryNoLimit,
      sortDescriptors: [sort]
    ) { [weak self] _, samples, error in
      if let error = error {
        Self.log("route workouts query failed: \(error.localizedDescription)")
        Self.reply(result, FlutterError(code: "QUERY_FAILED", message: error.localizedDescription, details: nil))
        return
      }
      guard let self = self else {
        Self.reply(result, [[String: Any]]())
        return
      }
      self.collectRouteInfo(workouts: (samples as? [HKWorkout]) ?? [], collected: [], result: result)
    }
    store.execute(query)
  }

  /// Projde tréninky postupně, jeden dotaz na trasu za druhým.
  private func collectRouteInfo(workouts: [HKWorkout], collected: [[String: Any]], result: @escaping FlutterResult) {
    guard let workout = workouts.first else {
      Self.log("route info runs=\(collected.count)")
      Self.reply(result, collected)
      return
    }
    let query = HKSampleQuery(
      sampleType: HKSeriesType.workoutRoute(),
      predicate: HKQuery.predicateForObjects(from: workout),
      limit: HKObjectQueryNoLimit,
      sortDescriptors: nil
    ) { _, samples, error in
      if let error = error {
        Self.log("route query failed: \(error.localizedDescription)")
      }
      let points = ((samples as? [HKWorkoutRoute]) ?? []).reduce(0) { $0 + $1.count }
      let info: [String: Any] = [
        "id": workout.uuid.uuidString,
        "startMillis": Self.millis(workout.startDate),
        "originPackage": workout.sourceRevision.source.bundleIdentifier,
        "status": error != nil ? "ERROR" : (points > 0 ? "DATA" : "NO_DATA"),
        "pointCount": points,
      ]
      self.collectRouteInfo(workouts: Array(workouts.dropFirst()), collected: collected + [info], result: result)
    }
    store.execute(query)
  }

  // MARK: - Vzdálenost

  /// Najde běžecký trénink odpovídající rozsahu (s tolerancí 2 s kvůli
  /// zaokrouhlení na milisekundy) a vrátí jeho vzdálenost. Vzdálenost je vázaná
  /// na konkrétní trénink, takže se nesčítá telefon + hodinky dvakrát.
  private func loadDistance(start: Date, end: Date, result: @escaping FlutterResult) {
    let tolerance: TimeInterval = 2
    let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
      HKQuery.predicateForWorkouts(with: .running),
      HKQuery.predicateForSamples(
        withStart: start.addingTimeInterval(-tolerance),
        end: end.addingTimeInterval(tolerance),
        options: [.strictStartDate, .strictEndDate]
      ),
    ])

    let query = HKSampleQuery(
      sampleType: HKObjectType.workoutType(),
      predicate: predicate,
      limit: HKObjectQueryNoLimit,
      sortDescriptors: nil
    ) { [weak self] _, samples, error in
      guard let self = self else { return }
      if let error = error {
        Self.log("distance workout query failed: \(error.localizedDescription)")
        Self.reply(result, Self.distancePayload(meters: 0, used: 0, total: 0))
        return
      }
      let workouts = (samples as? [HKWorkout]) ?? []
      guard let workout = workouts.min(by: {
        abs($0.startDate.timeIntervalSince(start)) < abs($1.startDate.timeIntervalSince(start))
      }) else {
        Self.reply(result, Self.distancePayload(meters: 0, used: 0, total: 0))
        return
      }

      if let meters = self.workoutDistanceMeters(workout) {
        Self.reply(result, Self.distancePayload(meters: meters, used: 1, total: workouts.count))
        return
      }

      // Trénink nemá vlastní souhrnnou vzdálenost: sečteme vzorky vzdálenosti
      // v jeho čase, ale jen ze zdroje, který trénink zapsal.
      self.sumDistanceFromSource(workout: workout) { meters in
        Self.reply(result, Self.distancePayload(meters: meters, used: 1, total: workouts.count))
      }
    }
    store.execute(query)
  }

  func workoutDistanceMeters(_ workout: HKWorkout) -> Double? {
    if #available(iOS 16.0, *) {
      if let sum = workout.statistics(for: distanceType)?.sumQuantity() {
        return sum.doubleValue(for: .meter())
      }
    }
    return workout.totalDistance?.doubleValue(for: .meter())
  }

  func sumDistanceFromSource(workout: HKWorkout, completion: @escaping (Double) -> Void) {
    let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
      HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate, options: []),
      HKQuery.predicateForObjects(from: [workout.sourceRevision.source]),
    ])
    let query = HKStatisticsQuery(
      quantityType: distanceType,
      quantitySamplePredicate: predicate,
      options: .cumulativeSum
    ) { _, stats, error in
      if let error = error {
        Self.log("distance statistics failed: \(error.localizedDescription)")
      }
      completion(stats?.sumQuantity()?.doubleValue(for: .meter()) ?? 0)
    }
    store.execute(query)
  }

  // MARK: - Pomocné funkce

  private static func distancePayload(meters: Double, used: Int, total: Int) -> [String: Any] {
    ["meters": meters, "usedRecordCount": used, "totalRecordCount": total]
  }

  private static func date(_ value: Any?) -> Date? {
    guard let number = value as? NSNumber else { return nil }
    return Date(timeIntervalSince1970: number.doubleValue / 1000.0)
  }

  static func millis(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000.0).rounded())
  }

  /// FlutterResult se musí volat na hlavním vlákně; HealthKit volá completion na pozadí.
  private static func reply(_ result: @escaping FlutterResult, _ value: Any?) {
    DispatchQueue.main.async { result(value) }
  }
}
