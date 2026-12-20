import BackgroundTasks
import Flutter
import HealthKit
import UIKit

/// Tvar odesílaných dat a pravidla, která jdou ověřit bez HealthKitu.
enum RunUpload {
  /// Čas přesně na milisekundy jako v otevřené aplikaci, jinak by databáze
  /// nepoznala, že jde o stejný běh. Zlomek se skládá z celých čísel, aby ho
  /// formátování nezaokrouhlilo jinak.
  static func timestamp(_ date: Date) -> String {
    let millis = HealthKitBridge.millis(date)
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
    let seconds = formatter.string(from: Date(timeIntervalSince1970: Double(millis / 1000)))
    return seconds + String(format: ".%03dZ", Int(millis % 1000))
  }

  /// Běhy do 10 m se nepočítají ani při otevřené aplikaci.
  static func row(start: Date, end: Date, meters: Double) -> [String: Any]? {
    guard meters > 10, start < end else { return nil }
    return ["start_time": timestamp(start), "end_time": timestamp(end), "km": meters.rounded() / 1000]
  }

  /// Trénink s vlastní vzdáleností je úplný hned. Jinak se vzdálenost sčítá ze
  /// vzorků, které mohou z hodinek ještě docházet; uložený běh se už neopravuje.
  static func isReady(end: Date, hasOwnDistance: Bool, now: Date) -> Bool {
    hasOwnDistance || now.timeIntervalSince(end) >= 15 * 60
  }
}

/// Ukládání běhů se zavřenou aplikací. HealthKit aplikaci probudí, když přibude
/// trénink, a běhy odešle tento kód bez Flutteru, protože na pozadí nemusí běžet.
/// Místo přihlášení uživatele používá vlastní klíč zařízení.
@MainActor
final class BackgroundSync {
  static let shared = BackgroundSync()

  nonisolated private static let refreshTaskId = "cz.xmkrejc33.teamrunchallenge.background-sync"

  private struct Outcome {
    var message: String
    var sentPayload: String?
    /// Něco zbývá odeslat, zkusit to dřív.
    var retrySoon = false
    /// Server klíč nezná (smazaný účet), dál nemá smysl nic odesílat.
    var keyRevoked = false
  }

  private let store = HKHealthStore()
  private let reader = HealthKitBridge()
  private var observer: HKObserverQuery?
  private var isSyncing = false
  private var syncAgain = false
  private var waitingCompletions: [() -> Void] = []
  private var backgroundTask = UIBackgroundTaskIdentifier.invalid
  private var refreshTask: BGTask?

  // MARK: - Spuštění

  /// Volat při každém startu aplikace, i když ji na pozadí spustil systém.
  func start() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskId, using: .main) { task in
      DispatchQueue.main.async { BackgroundSync.shared.handle(task) }
    }
    // Po odemčení jde znovu číst Zdraví, a po restartu telefonu i nastavení.
    NotificationCenter.default.addObserver(
      forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
    ) { _ in
      DispatchQueue.main.async {
        let sync = BackgroundSync.shared
        guard sync.loadConfig() != nil else { return }
        sync.startObserving()
        sync.sync {}
      }
    }
    guard loadConfig() != nil else { return }
    startObserving()
    // Opakované zapnutí nevadí a obnoví doručování po aktualizaci aplikace.
    store.enableBackgroundDelivery(for: HKObjectType.workoutType(), frequency: .immediate) { _, error in
      if let error = error {
        HealthKitBridge.log("background delivery failed: \(error.localizedDescription)")
      }
    }
  }

  private func startObserving() {
    guard observer == nil, HKHealthStore.isHealthDataAvailable() else { return }
    let query = HKObserverQuery(
      sampleType: HKObjectType.workoutType(),
      predicate: HKQuery.predicateForWorkouts(with: .running)
    ) { _, completion, error in
      if let error = error {
        HealthKitBridge.log("workout observer failed: \(error.localizedDescription)")
        completion()
        return
      }
      // Potvrzení až po odeslání, do té doby systém nechá aplikaci běžet.
      DispatchQueue.main.async { BackgroundSync.shared.sync(completion) }
    }
    observer = query
    store.execute(query)
  }

  /// Záložní kontrola pro běhy, které při probuzení nešlo přečíst nebo odeslat.
  private func scheduleRefresh(soon: Bool) {
    let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskId)
    request.earliestBeginDate = Date(timeIntervalSinceNow: soon ? 15 * 60 : 60 * 60)
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      HealthKitBridge.log("background refresh not scheduled: \(error.localizedDescription)")
    }
  }

  private func handle(_ task: BGTask) {
    refreshTask = task
    guard loadConfig() != nil else {
      finishRefresh(success: true)
      return
    }
    // Naplánovat další hned, kdyby systém tuto kontrolu ukončil předčasně.
    scheduleRefresh(soon: false)
    task.expirationHandler = { DispatchQueue.main.async { BackgroundSync.shared.finishRefresh(success: false) } }
    sync { self.finishRefresh(success: true) }
  }

  /// Dokončení se smí ohlásit jen jednou, i když systém kontrolu mezitím ukončil.
  private func finishRefresh(success: Bool) {
    refreshTask?.setTaskCompleted(success: success)
    refreshTask = nil
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }

  // MARK: - Synchronizace

  private func sync(_ completion: @escaping () -> Void) {
    waitingCompletions.append(completion)
    if isSyncing {
      syncAgain = true
      return
    }
    guard let config = loadConfig(), let deviceKey = config["deviceKey"] as? String else {
      finishSync()
      return
    }
    isSyncing = true
    backgroundTask = UIApplication.shared.beginBackgroundTask {
      // Systém volá na hlavním vlákně a čeká, že se úloha ukončí hned tady.
      MainActor.assumeIsolated { BackgroundSync.shared.endBackgroundTask() }
    }

    loadRuns { rows, waiting, error in
      let note = waiting == 0 ? "" : ", čeká na úplná data: \(waiting)"
      if let error = error {
        let locked = (error as? HKError)?.code == .errorDatabaseInaccessible
        let message = locked ? "Telefon je zamčený, zkusí se to znovu" : "Chyba čtení: \(error.localizedDescription)"
        self.complete(Outcome(message: message, retrySoon: true), deviceKey: deviceKey)
        return
      }
      let payload = Self.json(rows)
      if rows.isEmpty || payload == config["sentPayload"] as? String {
        self.complete(Outcome(message: "Nic nového\(note)", retrySoon: waiting > 0), deviceKey: deviceKey)
        return
      }
      self.upload(rows, config: config, deviceKey: deviceKey) { outcome in
        var outcome = outcome
        outcome.message += note
        outcome.retrySoon = outcome.retrySoon || waiting > 0
        if outcome.sentPayload != nil { outcome.sentPayload = payload }
        self.complete(outcome, deviceKey: deviceKey)
      }
    }
  }

  private func complete(_ outcome: Outcome, deviceKey: String) {
    HealthKitBridge.log("background sync: \(outcome.message)")
    isSyncing = false
    // Výsledek zapsat, jen pokud ukládání mezitím nikdo nevypnul nebo nepřenastavil.
    if var current = loadConfig(), current["deviceKey"] as? String == deviceKey {
      if outcome.keyRevoked {
        clear()
      } else {
        current["lastRunAt"] = HealthKitBridge.millis(Date())
        current["lastResult"] = outcome.message
        if let sent = outcome.sentPayload { current["sentPayload"] = sent }
        try? save(current)
        scheduleRefresh(soon: outcome.retrySoon)
      }
    }
    endBackgroundTask()
    if syncAgain {
      syncAgain = false
      sync {}
    } else {
      finishSync()
    }
  }

  private func finishSync() {
    let completions = waitingCompletions
    waitingCompletions = []
    completions.forEach { $0() }
  }

  /// Běhy posledních 14 dní, už uložené přeskočí databáze. Výsledek vrací na hlavním vlákně.
  private func loadRuns(completion: @escaping ([[String: Any]], _ waiting: Int, Error?) -> Void) {
    let now = Date()
    let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
      HKQuery.predicateForWorkouts(with: .running),
      HKQuery.predicateForSamples(
        withStart: now.addingTimeInterval(-14 * 24 * 3600), end: now, options: .strictStartDate),
    ])
    let query = HKSampleQuery(
      sampleType: HKObjectType.workoutType(),
      predicate: predicate,
      limit: HKObjectQueryNoLimit,
      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
    ) { _, samples, error in
      let workouts = (samples as? [HKWorkout]) ?? []
      DispatchQueue.main.async {
        if let error = error {
          completion([], 0, error)
          return
        }
        self.collect(workouts, now: now, rows: [], waiting: 0) { rows, waiting in
          completion(rows, waiting, nil)
        }
      }
    }
    store.execute(query)
  }

  /// Projde tréninky postupně a dohledá jejich vzdálenost stejně jako otevřená aplikace.
  private func collect(
    _ workouts: [HKWorkout], now: Date, rows: [[String: Any]], waiting: Int,
    completion: @escaping ([[String: Any]], Int) -> Void
  ) {
    guard let workout = workouts.first else {
      completion(rows, waiting)
      return
    }
    let rest = Array(workouts.dropFirst())
    let ownMeters = reader.workoutDistanceMeters(workout)
    guard RunUpload.isReady(end: workout.endDate, hasOwnDistance: ownMeters != nil, now: now) else {
      collect(rest, now: now, rows: rows, waiting: waiting + 1, completion: completion)
      return
    }
    func next(_ meters: Double) {
      let row = RunUpload.row(start: workout.startDate, end: workout.endDate, meters: meters)
      collect(rest, now: now, rows: rows + (row.map { [$0] } ?? []), waiting: waiting, completion: completion)
    }
    if let ownMeters = ownMeters {
      next(ownMeters)
    } else {
      reader.sumDistanceFromSource(workout: workout) { meters in
        DispatchQueue.main.async { next(meters) }
      }
    }
  }

  private func upload(
    _ rows: [[String: Any]], config: [String: Any], deviceKey: String,
    completion: @escaping (Outcome) -> Void
  ) {
    guard let base = config["url"] as? String, let apiKey = config["apiKey"] as? String,
      let url = URL(string: "\(base)/rest/v1/rpc/upload_runs")
    else {
      completion(Outcome(message: "Neúplné nastavení"))
      return
    }
    // Na probuzení od HealthKitu je jen asi půl minuty.
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.httpMethod = "POST"
    request.setValue(apiKey, forHTTPHeaderField: "apikey")
    request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(Self.json(["device_key": deviceKey, "runs": rows]).utf8)

    URLSession.shared.dataTask(with: request) { data, response, error in
      let outcome = Self.outcome(data: data, status: (response as? HTTPURLResponse)?.statusCode, error: error)
      DispatchQueue.main.async { completion(outcome) }
    }.resume()
  }

  nonisolated private static func outcome(data: Data?, status: Int?, error: Error?) -> Outcome {
    if let error = error {
      return Outcome(message: "Chyba spojení: \(error.localizedDescription)", retrySoon: true)
    }
    let data = data ?? Data()
    guard let status = status, (200..<300).contains(status),
      let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else {
      let detail = String(decoding: data.prefix(200), as: UTF8.self)
      return Outcome(message: "Chyba serveru: HTTP \(status ?? 0) \(detail)", retrySoon: true)
    }
    if body["ok"] as? Bool == true {
      let inserted = body["inserted"] as? Int ?? 0
      return Outcome(message: "Uloženo nových běhů: \(inserted)", sentPayload: "")
    }
    switch body["error"] as? String {
    case "unknown_device": return Outcome(message: "Klíč zařízení už neplatí", keyRevoked: true)
    case "no_team": return Outcome(message: "V profilu chybí tým")
    case let other: return Outcome(message: "Server odmítl běhy: \(other ?? "?")")
    }
  }

  nonisolated private static func json(_ value: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "" }
    return String(decoding: data, as: UTF8.self)
  }

  // MARK: - Nastavení

  /// Soubor obsahuje klíč zařízení, proto nesmí do zálohy telefonu. Čitelný musí
  /// být i se zamčeným telefonem, jinak by aplikace probuzená na pozadí nic neudělala.
  private func fileURL() throws -> URL {
    var directory = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    ).appendingPathComponent("background_sync", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    return directory.appendingPathComponent("config.json")
  }

  private func loadConfig() -> [String: Any]? {
    guard let url = try? fileURL(), let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  private func save(_ config: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: config)
    try data.write(to: fileURL(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  /// Vypne ukládání a vrátí klíč, aby šel zrušit i na serveru.
  @discardableResult
  private func clear() -> String? {
    let deviceKey = loadConfig()?["deviceKey"] as? String
    if let url = try? fileURL() { try? FileManager.default.removeItem(at: url) }
    if let observer = observer { store.stop(observer) }
    observer = nil
    store.disableBackgroundDelivery(for: HKObjectType.workoutType()) { _, _ in }
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskId)
    return deviceKey
  }

  // MARK: - Ovládání z Dartu (stejné metody jako na Androidu)

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "team_run_challenge/background_sync", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      DispatchQueue.main.async { BackgroundSync.shared.handle(call, result: result) }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "status":
      result(status())
    case "requestPermission":
      // Čtení na pozadí nemá na iOS vlastní dialog, platí oprávnění ke Zdraví.
      result(HKHealthStore.isHealthDataAvailable())
    case "configure":
      guard let arguments = call.arguments as? [String: Any] else {
        result(FlutterError(code: "BAD_ARGS", message: "Chybí nastavení", details: nil))
        return
      }
      configure(arguments, result: result)
    case "clear":
      result(clear())
    case "openBackgroundSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func status() -> [String: Any?] {
    let config = loadConfig()
    return [
      "supported": HKHealthStore.isHealthDataAvailable(),
      "permission": true,
      "userId": config?["userId"],
      "lastRunAt": config?["lastRunAt"],
      "lastResult": config?["lastResult"],
      "pausedWhenUnused": false,
      "autostartSetting": false,
      "backgroundRefreshOff": UIApplication.shared.backgroundRefreshStatus != .available,
    ]
  }

  private func configure(_ config: [String: Any], result: @escaping FlutterResult) {
    store.enableBackgroundDelivery(for: HKObjectType.workoutType(), frequency: .immediate) { success, error in
      DispatchQueue.main.async {
        guard success else {
          result(FlutterError(code: "DELIVERY_FAILED", message: error?.localizedDescription, details: nil))
          return
        }
        do {
          try self.save(config)
        } catch {
          result(FlutterError(code: "SAVE_FAILED", message: error.localizedDescription, details: nil))
          return
        }
        // Nový dotaz se ohlásí hned po spuštění, takže první synchronizace proběhne sama.
        self.startObserving()
        result(nil)
      }
    }
  }
}
