import ActivityKit
import Foundation
import UIKit

/// 休憩の終了時刻を表示へ伝える先（休憩タイマーから呼ぶ。テストで差し替える）。
@MainActor
protocol RestCountdownLiveDisplaying {
    func setEndDate(_ date: Date?)
}

/// トレーニング中のライブアクティビティに出す中身（記録から作る）。
struct WorkoutLiveSnapshot: Equatable {
    let sessionId: UUID
    let startedAt: Date
    let exerciseName: String?
    let exerciseNumber: Int
    let exerciseCount: Int
    let completedSets: Int
    let totalSets: Int
}

/// 本人がロック画面から消したトレーニングを覚えておく（同じトレーニングの間は出し直さない。再起動しても覚えている）。
struct LiveActivityMemory: Codable, Equatable {
    /// 表示を出したトレーニング（表示が見当たらなくなったら、本人が消したとみなす）
    var shown: UUID?
    /// 本人が表示を消したトレーニング
    var dismissed: Set<UUID> = []

    private static let key = "workoutLiveActivityMemory"

    static func load(from defaults: UserDefaults) -> LiveActivityMemory {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(LiveActivityMemory.self, from: $0) } ?? LiveActivityMemory()
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// 表示をどうするか（今ある表示と、覚えていることから決める）。
enum LiveActivityAction: Equatable {
    /// 今ある表示を書き換える
    case update
    /// 新しく出す
    case request
    /// 何もしない（本人が消した・アプリが裏にいる）
    case none
}

/// トレーニング中のライブアクティビティを出し入れする（2026-12-18 本人要望）。
/// - トレーニングを開始したら出し、終了・削除したら消す。種目やセットが変わったら書き換える
/// - 休憩タイマーの終了時刻を同じ表示に載せる（休憩タイマーと同じ終了時刻。表示を2つにしない）
/// - 経過時間と休憩の残りはシステムが数える。定期的な更新やプッシュのサーバーは使わない
/// - ActivityKit の表示は、アプリが前面にあるときだけ新しく出せる。断られても記録やタイマーは止めない
/// - 本人が消した表示は、同じトレーニングの間は出し直さない（消した表示が一覧から消えたあとも）
/// - 休憩の終了時刻を表示の期限（staleDate）にし、アプリが裏で止まっていても休憩が終われば休憩の表示を外す
@MainActor
final class WorkoutLiveActivity: RestCountdownLiveDisplaying {
    static let shared = WorkoutLiveActivity()

    private typealias Live = Activity<WorkoutActivityAttributes>
    private(set) var snapshot: WorkoutLiveSnapshot?
    private(set) var restStartsAt: Date?
    private(set) var restEndsAt: Date?
    private var operation: Task<Void, Never>?
    private var restExpiration: Task<Void, Never>?
    private var revision = 0
    private let now: () -> Date
    private let defaults: UserDefaults
    private(set) var memory: LiveActivityMemory

    init(now: @escaping () -> Date = Date.init, defaults: UserDefaults = .standard) {
        self.now = now
        self.defaults = defaults
        self.memory = LiveActivityMemory.load(from: defaults)
    }

    /// 表示をどうするか決め、覚えることを更新する（値だけで決まる）。
    /// 出したはずの表示が見当たらないときは、本人が消したとみなして、同じトレーニングの間は出し直さない。
    nonisolated static func decide(sessionId: UUID, hasLive: Bool, hasDismissed: Bool, appActive: Bool,
                                   memory: LiveActivityMemory) -> (LiveActivityAction, LiveActivityMemory) {
        var memory = memory
        // ほかのトレーニングの覚えは要らない
        memory.dismissed = memory.dismissed.filter { $0 == sessionId }
        if memory.shown != nil && memory.shown != sessionId { memory.shown = nil }
        if hasLive {
            memory.shown = sessionId
            memory.dismissed.remove(sessionId)
            return (.update, memory)
        }
        if hasDismissed || memory.dismissed.contains(sessionId) || memory.shown == sessionId {
            memory.dismissed.insert(sessionId)
            memory.shown = nil
            return (.none, memory)
        }
        return (appActive ? .request : .none, memory)
    }

    /// 表示の期限。休憩中は休憩の終了時刻（過ぎたら表示側で休憩を外す）。休憩中でなければ期限なし。
    nonisolated static func staleDate(for state: WorkoutActivityAttributes.ContentState) -> Date? {
        state.restEndsAt
    }

    private func remember(_ memory: LiveActivityMemory) {
        guard memory != self.memory else { return }
        self.memory = memory
        memory.save(to: defaults)
    }

    /// 表示する中身。休憩が終わっていれば休憩は載せない（値だけで決まるので、どのスレッドからでも呼べる）。
    nonisolated static func contentState(snapshot: WorkoutLiveSnapshot, restStartsAt: Date?, restEndsAt: Date?,
                             now: Date) -> WorkoutActivityAttributes.ContentState {
        let resting = restEndsAt.map { $0 > now } ?? false
        return WorkoutActivityAttributes.ContentState(
            exerciseName: snapshot.exerciseName,
            exerciseNumber: snapshot.exerciseNumber,
            exerciseCount: snapshot.exerciseCount,
            completedSets: snapshot.completedSets,
            totalSets: snapshot.totalSets,
            restStartsAt: resting ? (restStartsAt ?? now) : nil,
            restEndsAt: resting ? restEndsAt : nil
        )
    }

    /// 実施中のトレーニングを表示する（開始・画面を開いた・種目やセットが変わったとき）。同じ中身なら何もしない。
    func show(_ snapshot: WorkoutLiveSnapshot) {
        guard snapshot != self.snapshot else { return }
        self.snapshot = snapshot
        schedule()
    }

    /// トレーニングを終えた・削除したときに消す。ほかのトレーニングの表示は消さない。
    func end(sessionId: UUID) {
        if let current = snapshot?.sessionId, current != sessionId { return }
        var memory = self.memory
        memory.dismissed.remove(sessionId)
        if memory.shown == sessionId { memory.shown = nil }
        remember(memory)
        snapshot = nil
        restStartsAt = nil
        restEndsAt = nil
        restExpiration?.cancel()
        restExpiration = nil
        schedule()
    }

    /// アプリが前面に戻ったとき。記録にある実施中のトレーニングに合わせる（なければ消す）。
    /// 再起動で残った古い表示や、裏で終わった休憩もここで片づける。
    func syncOnForeground(_ snapshot: WorkoutLiveSnapshot?) {
        self.snapshot = snapshot
        if let restEndsAt, restEndsAt <= now() {
            self.restStartsAt = nil
            self.restEndsAt = nil
        }
        schedule()
    }

    /// 休憩タイマーの終了時刻（nil で休憩なし）。
    func setEndDate(_ date: Date?) {
        guard date != restEndsAt else { return }
        restStartsAt = date == nil ? nil : now()
        restEndsAt = date
        restExpiration?.cancel()
        restExpiration = nil
        if let date, date > now() {
            restExpiration = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
                } catch {
                    return
                }
                // アプリが開いている間に休憩が終わったら、休憩の表示を外す
                guard let self, self.restEndsAt == date else { return }
                self.setEndDate(nil)
            }
        }
        schedule()
    }

    // MARK: - ActivityKit

    private func schedule() {
        revision += 1
        let currentRevision = revision
        let previous = operation
        operation = Task { [weak self] in
            await previous?.value
            guard let self, self.revision == currentRevision else { return }
            await self.apply()
        }
    }

    private func apply() async {
        // 以前の版の休憩だけの表示は、もう使わないので消す
        for old in Activity<RestActivityAttributes>.activities {
            await old.end(nil, dismissalPolicy: .immediate)
        }
        guard let snapshot, ActivityAuthorizationInfo().areActivitiesEnabled else {
            for activity in Live.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            // こちらで消した表示は、本人が消したものと取り違えない
            var memory = self.memory
            memory.shown = nil
            remember(memory)
            return
        }
        let state = Self.contentState(snapshot: snapshot, restStartsAt: restStartsAt, restEndsAt: restEndsAt, now: now())
        let content = ActivityContent(state: state, staleDate: Self.staleDate(for: state))
        let all = Live.activities
        for other in all where other.attributes.sessionId != snapshot.sessionId {
            await other.end(nil, dismissalPolicy: .immediate)
        }
        let mine = all.filter { $0.attributes.sessionId == snapshot.sessionId }
        let live = mine.filter { $0.activityState == .active || $0.activityState == .stale }
        let (action, memory) = Self.decide(sessionId: snapshot.sessionId, hasLive: !live.isEmpty,
                                           hasDismissed: mine.contains { $0.activityState == .dismissed },
                                           appActive: UIApplication.shared.applicationState == .active,
                                           memory: self.memory)
        remember(memory)
        switch action {
        case .update:
            await live[0].update(content)
            for extra in live.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
        case .request:
            let attributes = WorkoutActivityAttributes(sessionId: snapshot.sessionId, startedAt: snapshot.startedAt)
            if (try? Live.request(attributes: attributes, content: content, pushType: nil)) != nil {
                var shown = self.memory
                shown.shown = snapshot.sessionId
                remember(shown)
            }
        case .none:
            // 本人がロック画面から消した表示は、同じトレーニングの間は出し直さない
            break
        }
    }
}
