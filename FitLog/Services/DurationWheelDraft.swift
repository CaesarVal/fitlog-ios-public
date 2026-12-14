/// 下部シートの下書き。時・分・秒を一緒に管理し、保存可能な範囲に収める。
struct DurationWheelDraft: Equatable {
    let maximumSeconds: Int
    private(set) var seconds: Int

    init(seconds: Int, maximumSeconds: Int) {
        let limit = min(max(0, maximumSeconds), TimeFormat.maxSeconds)
        self.maximumSeconds = limit
        self.seconds = min(max(0, seconds), limit)
    }

    var hours: Int { seconds / 3_600 }
    var minutes: Int { seconds / 60 % 60 }
    var second: Int { seconds % 60 }

    var hoursRange: ClosedRange<Int> { 0...(maximumSeconds / 3_600) }
    var minutesRange: ClosedRange<Int> { 0...min(59, (maximumSeconds - hours * 3_600) / 60) }
    var secondsRange: ClosedRange<Int> { 0...min(59, maximumSeconds - hours * 3_600 - minutes * 60) }

    mutating func selectHours(_ value: Int) {
        let next = min(max(0, value), hoursRange.upperBound)
        seconds = min(maximumSeconds, next * 3_600 + minutes * 60 + second)
    }

    mutating func selectMinutes(_ value: Int) {
        let next = min(max(0, value), minutesRange.upperBound)
        seconds = min(maximumSeconds, hours * 3_600 + next * 60 + second)
    }

    mutating func selectSeconds(_ value: Int) {
        let next = min(max(0, value), secondsRange.upperBound)
        seconds = hours * 3_600 + minutes * 60 + next
    }
}
