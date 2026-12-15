# AGENTS.md — iPhone筋トレ記録アプリ

設計の正本は `docs/SPEC.md`（v2.2, 2026-12-12）。作業前に必ず読むこと。
種目カタログの正本は `catalog.csv`（表示用は `CATALOG.md`）。種目を追加・変更する場合は CSV を編集して CATALOG.md を再生成すること。

## プロジェクト概要
- iOS 17以降 / SwiftUI + SwiftData / Swift Charts
- 記録の操作手順と集計方法を既存アプリに学び、画面と素材は独自に制作する。参考にしたアプリの
画像・アニメーション・ロゴ・文案は複製しない（アセットは自作）。

## ビルド・テスト（費用ゼロルート。SPEC.md §11 参照）
- 依頼者は Mac を持たないため、ビルドは GitHub Actions の macOS ランナーで行い、
  成果物（署名なし IPA）を AltStore 経由で iPhone に入れる。手元に Xcode はない。
- CI のビルドコマンド: `xcodebuild -scheme FitLog -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO`
- テスト: `xcodebuild -scheme FitLog -destination 'platform=iOS Simulator,name=iPhone 16' test`（CI 上のシミュレータで実行）
- 変更のたびに CI でビルドとテストを実行し、結果を作業ログに残す。
  シミュレータもプレビューも手元にないため、小さく作ってこまめに CI を回すこと。
- Xcode プロジェクトは Xcode 16 のフォルダー同期形式。`FitLog/` と `FitLogTests/` に置いたファイルは
  自動的にビルドに入るため、`project.pbxproj` を手で編集しない（例外: `Info.plist` と `FitLog.entitlements` は対象外に指定済み）。
- セッション・種目・セットの作成と削除は `WorkoutStore` を通す（SPEC.md §5 のデータ一貫性ルール）。

## 検証の要点
- 計算仕様は SPEC.md §6 の検証式（ボリューム合計・kcalは有酸素のみ・前回比）で確認する。
- 画面の仕上がりは SPEC.md §13 の受け入れ基準チェックリストで確認する。
- 未確認仕様（印）は推測で実装せず、依頼者へ確認してから進める。

## 禁止事項
- 参考アプリのアセット・データを抽出/転用しない。
- 部位カラーと計算仕様を SPEC.md と異なる形に勝手に変えない。

## デザイン原則（さわり心地）（2026-12-16 依頼者指示）
配色は SPEC.md のシックな配色のまま。原則は画面の動き・反応・遷移だけに適用する。新しい画面も最初からこれで作る。
- 押した瞬間に反応する: 自前の見た目のボタンや行は `.buttonStyle(.pressable)`（`FitLog/Views/TouchFeel.swift`）を付ける。行の選択に `onTapGesture` を使わない（指を離すまで無反応になる）。
- 動きはばね（`TouchFeel.reveal` / `.toggle` / `.press`）で、固定時間の easeIn/easeOut を使わない。途中で次の操作が来ても、その場から向きを変えられるようにする。
- ドラッグ・スワイプは指に1対1で追従させ、離したときの速度を引き継いで収める。スクロールの端の伸び縮み・シートの定位置への吸いつきは、iOS 標準の ScrollView・List・sheet に任せる（止めない）。
- 開いた場所へ戻す: 出てきた部品は、出てきた起点へ戻る（例: S02 の項目は FAB から出て FAB へ戻る）。
- 重なりには半透明の素材感（`.ultraThinMaterial` など）で奥行きを出してよい。配色そのものは変えない。
- 触覚は節目だけ、控えめに: セット完了（`.sensoryFeedback`、`.impact(flexibility: .soft)`）、休憩の終了。完了を外すなどの戻す操作では鳴らさない。
- CI でビルドできない間は、変更を画面ごとの小さなコミットに区切り、実機で触って確かめる点を作業ログに書く。
