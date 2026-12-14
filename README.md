# FIT LOG — iPhone 筋トレ記録アプリ

記録の操作手順と集計方法を既存アプリに学び、画面と素材を独自に制作した iPhone 用トレーニング記録アプリ。
設計の正本は `docs/SPEC.md`（v2.2）。

- iOS 17 以降 / SwiftUI + SwiftData / Swift Charts
- カラダ記録はアプリ内入力なし。Apple ヘルスケア（HealthKit）からその日の
  体重・体脂肪率・除脂肪体重を読み取る
- 基調色はシックな配色（参考アプリのライムグリーンは使わない）
- 初期種目カタログ 104 種目（`FitLog/Resources/catalog.csv`）

## 開発環境（費用ゼロルート）

開発者は Mac を持たない前提。ビルドは GitHub Actions の macOS ランナーで行い、
署名なし IPA を AltStore 経由で iPhone に入れる。Apple Developer Program には加入しない。

## ビルド（CI）

`main` への push / Pull Request で `.github/workflows/ios.yml` が走る。

1. `xcodebuild build`（generic/platform=iOS）
2. `xcodebuild test -destination 'platform=iOS Simulator,name=iPhone 16'`（CI の iPhone 16 シミュレーターで実行）
3. `xcodebuild archive`（署名なし、`CODE_SIGNING_ALLOWED=NO`）
4. `.app` を `Payload/` に入れて zip し、署名なし IPA として Artifacts にアップロードする

手元に Xcode がないため、ローカルビルドは行わない。CI が検証の経路。

## iPhone へのインストール（AltStore）

1. Windows に AltServer をインストールし、同じ Wi-Fi 内で起動しておく
2. CI の Artifacts から `FitLog-unsigned.ipa` をダウンロードする
3. AltStore（iPhone）で IPA を開き、無料の Apple ID でインストールする
4. Live Activity（Dynamic Island / ロック画面の休憩タイマー）を使うには、AltStore で FIT LOG のアプリ拡張を残してインストールする。追加の App ID 枠が1つ必要で、端末で FIT LOG のライブアクティビティも許可しておく
5. 証明書は 7 日で切れるが、AltStore が同一 Wi-Fi 内で自動更新する

## プロジェクト構成

Xcode 16 のフォルダー同期形式のため、`FitLog/` と `FitLogTests/` にファイルを置くだけでビルドに入る。

```
FitLog/
  FitLogApp.swift          @main。SwiftData ModelContainer + 初回シード
  Models.swift             SwiftData モデル（SPEC.md §5）
  Views/
    ContentView.swift      下部タブ4つ（ホーム／カレンダー／メニュー／ルーティン）
    HomeView.swift         体重グラフ・週間目標・休息リング＋FAB
    CalendarView.swift     月カレンダー＋部位フィルタ
    MenuView.swift         種目マスタ（検索・部位タブ・お気に入り）
    RoutineView.swift      MYルーティンリスト
    Theme.swift            シックな配色・部位カラー
  Services/
    HealthKitService.swift 体重・体脂肪率・除脂肪体重の読み取り＋変更検知
    CatalogSeed.swift      catalog.csv → Exercise の初回投入
    Calculations.swift     SPEC.md §6 の計算仕様（推定1RM 等）
    AnimationAssets.swift  カタログIDから動画・静止画・サムネイルを引く
    WorkoutStore.swift     セッション・種目・セットの作成、削除の連鎖、中断復帰
  Resources/
    catalog.csv            初期種目カタログ（104種目）
  Assets.xcassets
  Info.plist
FitLogTests/
  FitLogTests.swift        §6 の検証式のテスト
  WorkoutStoreTests.swift  §5 のデータ一貫性ルールのテスト
```

## 開発フェーズ（SPEC.md §10）

1. Phase 1: 種目マスタ、記録フロー（S04/S06/S08/S09/S13）、計算仕様
2. Phase 2: ホーム、履歴読み込み（S05）、最近の記録（S12）
3. Phase 3: 種目詳細・種目メニュー、スーパーセット、ルーティン、カレンダー
4. Phase 4: アニメーションアセット差し替え、仕上げ
