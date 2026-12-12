import Foundation
import SwiftData

/// 初期種目カタログ（Resources/catalog.csv）を初回起動時に Exercise へ読み込む。
/// カタログの正本は catalog.csv。追加・変更は CSV を編集する（AGENTS.md 参照）。
enum CatalogSeed {

    /// Exercise が1件もなければ CSV から全件投入する。
    static func seedIfNeeded(context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<Exercise>())) ?? 0
        guard count == 0 else { return }
        for exercise in loadFromCSV() {
            context.insert(exercise)
        }
        try? context.save()
    }

    /// CSV をパースして Exercise の配列を返す。ヘッダ行を除く。
    /// 列: id,name,category,tool,part,type,mets,pattern,restSec,confirmed,refVideo
    static func loadFromCSV() -> [Exercise] {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "csv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        var exercises: [Exercise] = []
        let lines = text.components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            guard index > 0, !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let fields = parseCSVLine(line)
            guard fields.count >= 9 else { continue }
            let category = BodyPart(rawValue: fields[2]) ?? .other
            let tool = ExerciseTool(rawValue: fields[3]) ?? .other
            let recordType = RecordType(rawValue: fields[5]) ?? .weightReps
            let mets = Double(fields[6]) ?? 0
            let restSec = Int(fields[8]) ?? 60
            let refVideo = fields.count > 10 && !fields[10].isEmpty ? fields[10] : nil
            exercises.append(Exercise(
                catalogId: fields[0],
                name: fields[1],
                category: category,
                tool: tool,
                partDetail: fields[4],
                recordType: recordType,
                mets: mets,
                defaultRestSec: restSec,
                // アニメーション素材はカタログIDから導く（SPEC.md §7、AnimationAssets）。
                thumbnailAsset: AnimationAssets.thumbnailFileName(for: fields[0]),
                animationAsset: AnimationAssets.videoFileName(for: fields[0]),
                sortOrder: index - 1,
                animationPattern: fields[7],
                refVideo: refVideo
            ))
        }
        return exercises
    }

    /// ダブルクォート対応の最小限の CSV 行パーサ。
    static func parseCSVLine(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        for char in line {
            if char == "\"" {
                inQuotes.toggle()
            } else if char == "," && !inQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        fields.append(current)
        return fields
    }
}

/// 初回起動時のデフォルト設定（マイページ／休息期間／ダッシュボード／通知）を投入する。
enum DefaultsSeed {

    static func seedIfNeeded(context: ModelContext) {
        if (try? context.fetchCount(FetchDescriptor<UserProfile>())) ?? 0 == 0 {
            context.insert(UserProfile())
        }
        if (try? context.fetchCount(FetchDescriptor<GoalSettings>())) ?? 0 == 0 {
            context.insert(GoalSettings())
        }
        if (try? context.fetchCount(FetchDescriptor<NotificationSetting>())) ?? 0 == 0 {
            context.insert(NotificationSetting())
        }
        if (try? context.fetchCount(FetchDescriptor<BodyPartRestSetting>())) ?? 0 == 0 {
            // S21 の初期値: 筋トレ7部位は表示（休息1日）、有酸素・重量上げ・他は非表示。
            let visible: [BodyPart] = [.chest, .back, .shoulder, .biceps, .triceps, .legs, .abs]
            for (order, part) in BodyPart.allCases.enumerated() {
                context.insert(BodyPartRestSetting(
                    bodyPart: part,
                    restDays: 1,
                    isVisible: visible.contains(part),
                    order: order
                ))
            }
        }
        if (try? context.fetchCount(FetchDescriptor<DashboardCardSetting>())) ?? 0 == 0 {
            // S24 の初期値: 3カードとも表示。
            for (order, card) in DashboardCardType.allCases.enumerated() {
                context.insert(DashboardCardSetting(cardType: card, isVisible: true, order: order))
            }
        }
        try? context.save()
    }
}
