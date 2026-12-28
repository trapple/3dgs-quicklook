# SPZ Quick Look 拡張 設計書

日付: 2026-07-12
ステータス: 承認済み (2026-07-12 描画方式を MetalSplatter に変更 — 改訂理由は「技術選定」参照)

## 目的

3D Gaussian Splatting の圧縮フォーマット .spz (Niantic Labs) を Finder のスペースキー (Quick Look) でプレビューできる macOS 拡張を自作する。

動機: .spz に対応した macOS 用 Quick Look ツールが存在しない (ifc-quicklook と同じ動機)。

## 要件

- 対応形式: **.spz (QL プレビュー) と 3DGS .ply (ホストアプリ内ビューア)** (.splat / .ksplat / .sog はスコープ外)
  - .ply は 2026-07-13 に追加 (v1.1.0)。パーサは SplatIO の PLY リーダーをそのまま使う
  - **.ply の QL スペースキープレビューは実現不可** (macOS 26.4 実測): .ply の UTI `public.polygon-file-format` は Apple の Preview/Hydra 系システムハンドラが処理する (プレビュー時に HydraQLPreviewExtension プロセスの起動を本機で確認。Preview.app の Info.plist も同 UTI を `LSIsAppleDefaultForType: true` で登録)。同じ UTI を第三者 QL 拡張で claim すること自体は可能だが、`LSHandlerRank: Default`・デフォルトハンドラ変更 (duti) を行ってもディスパッチされないことを実測確認済み。**この優先順位は Apple の公開 API 仕様には明記されていない (empirical)** — 将来の OS で変わる可能性はある
  - 代替として **ホストアプリ SPZQuickLook.app をビューア化**: .ply / .spz のダブルクリック (デフォルトハンドラ登録済み) で同じ Metal ビューアのウィンドウが開く。ifc-quicklook の単体ビューア内蔵と同じ形
  - `QLSupportedContentTypes` の `public.polygon-file-format` claim は残す (現状は Apple が勝つため不活性だが、将来 OS 側が claim をやめた場合に有効になる)
- スコープ: **プレビューのみ** (Finder サムネイル拡張は作らない)
- 機能: カメラ操作 (ドラッグ回転 + ズーム + 二本指横スクロールでパン) と背景色切替、**上下反転ボタン**
  - 上下反転が必要な理由: 3DGS データに上下軸の標準がない。COLMAP 系学習出力は Y 下向き (デフォルト補正で正立)、SuperSplat/Luma 系エクスポートは Y 上向き (補正で逆さになる)。自動判別は不可能なのでワンボタンで反転できるようにする
- **自動回転なし**。アニメーション (動的スプラット列) なし
- 配布: 自分用 (公証不要、対応 OS 下限は開発機の macOS でよい)

## 技術選定

### 描画 + パーサ: MetalSplatter (SplatIO 含む)

| 検討案 | 判定 | 理由 |
|---|---|---|
| [scier/MetalSplatter](https://github.com/scier/MetalSplatter) | ✅ 採用 | Swift/Metal 製 OSS (MIT)。**SPZ をネイティブ入出力サポート** (SplatIO レイヤ、内部は同作者の spz-swift 系実装)。深度ソート + アルファブレンドのレンダリングパイプラインをライブラリが持つ。iOS/macOS/visionOS 対応済み・App Store の同名アプリで実績あり |
| RealityKit `GaussianSplatComponent` (WWDC26) | ✗ 現時点不可 | **macOS 27.0+ (beta) の API**。開発機 (macOS 26 + Xcode 26.4.1) の SDK に存在しないことを swiftinterface の grep で実測確認済み。公式ドキュメントの availability も iOS/macOS/visionOS 27.0+ Beta。macOS 27 正式リリース後の乗り換え候補としてスコープ外へ |
| 自作 Metal レンダラー | ✗ | MetalSplatter が同じものをライブラリとして提供している。車輪の再発明 |
| [nianticlabs/spz](https://github.com/nianticlabs/spz) 公式 C++ パーサ | ✗ | ObjC++ シム層の複雑さを持ち込む。SplatIO で足りる |

パーサも MetalSplatter 同梱の SplatIO を使う (依存は **MetalSplatter 1 パッケージだけ**)。SplatIO で不足があれば同作者の [spz-swift](https://github.com/scier/spz-swift) (`import spz`、macOS 14+、純 Swift) を追加する余地はあるが、YAGNI で最初は入れない。

描画は Metal (MTKView) ベースになるため、ビューは glb-quicklook の SwiftUI RealityView 構成ではなく、**AppKit NSViewController + MTKView** 構成 (ifc-quicklook の ARView + 自作オービットカメラに近い形) を取る。

## アーキテクチャ

Quick Look 拡張は単体配布できないため「ホストアプリ + 拡張」の 2 ターゲット構成 (既存 2 プロジェクトと同じ)。

```
SPZQuickLook.app (ホスト。拡張の登録 + .ply/.spz の単体ビューア)
├── AppDelegate / ViewerViewController … ダブルクリックで開いた .ply/.spz を Shared のビューアで表示
├── Shared/ (app と appex の両方でコンパイル)
│   ├── SplatMetalView         … MTKView + MetalSplatter SplatRenderer + 背景切替ボタン
│   ├── SplatSceneRenderer     … MTKViewDelegate。SplatRenderer に viewport を渡して描画
│   ├── OrbitCamera            … 自作オービットカメラ (ドラッグ回転 + ズーム + パン)
│   ├── SplatLoader              … SplatIO で .spz/.ply をデコード + bbox 計算
│   └── MatrixMath / SplatBounds
└── PreviewExtension.appex (com.apple.quicklook.preview)
    └── PreviewViewController  … QLPreviewingController 実装。入口
※ MetalSplatter (SPM: MetalSplatter + SplatIO) は両ターゲットにリンク
```

- **PreviewViewController**: `preparePreviewOfFile(at:)` で URL を受け取り、SplatLoader でロード → SplatMetalView を載せる薄い層。マウスドラッグ / スクロール / ピンチのイベントは AppKit で直接拾う (QL ホスト内では SwiftUI ジェスチャにピンチ/スクロールが配送されない glb-quicklook の知見)
- **SplatMetalView / OrbitCamera**: MTKView の draw ループで SplatRenderer に viewport (view/projection 行列) を渡して描画。右上に背景色切替ボタンを 1 つだけ置く
- 依存は当初 **MetalSplatter の 1 パッケージだけ** (SPZ v4 対応で zstd と spz-swift を追加)。純 Swift SPM パッケージなので glb-quicklook の GLTFKit2 (バイナリ XCFramework の vendor 取得) より単純に、XcodeGen の SPM 依存としてそのまま宣言する
- ビルドは **XcodeGen (project.yml)** でプロジェクト定義をテキスト管理 (.xcodeproj は git 管理外)。Makefile に `gen` / `build` / `install` / `test` / `ql` / `reset` / `fixtures` ターゲット (既存 2 プロジェクトと同一パターン)
- 対象 UTI: Apple 公式 UTI が無いため `UTImportedTypeDeclarations` で自己宣言
  - 識別子: `com.nianticlabs.spz` (フォーマット提供元 Niantic の逆引きドメイン)
  - `UTTypeConformsTo: [public.data, public.3d-content]`
  - 拡張子: `spz`

## データフロー

1. Finder でスペースキー → 拡張プロセス起動 → `preparePreviewOfFile(at url:)`
2. SplatLoader が SplatIO で .spz を読み込み (gzip 展開 + デコードはライブラリ内部、バックグラウンド実行)
3. デコードした点群を SplatRenderer に追加し、MTKView の draw ループで描画 (深度ソート + アルファブレンドはライブラリ内部)
4. 全 position からバウンディングボックスを計算し、モデル全体が収まるよう初期カメラ距離を決定
5. ドラッグ = オービット、縦スクロール / ピンチ = ズーム、**Shift+ドラッグ / 右ドラッグ = パン**。自動回転なし
   - 横スクロールのパンも実装するが、QL ホストが横スクロールの delta を奪う (dx=0 で届く) ことを qlmanage で実測済みのため、確実に動く経路として修飾キー付きドラッグを正とする

座標系: .spz のデフォルトは RUB (OpenGL/three.js 準拠)。SplatIO/MetalSplatter は SPZ ネイティブ対応なので基本はライブラリ既定に任せるが、実機確認で上下・鏡像の反転が出た場合はロード時またはカメラ側で変換を挟む。

## エラーハンドリング (Fail Fast)

- gzip 展開失敗・ヘッダ不正・非対応バージョン (SPZ 5 以降) → `preparePreviewOfFile` から throw し、Quick Look 標準のフォールバック (ファイル情報表示) に任せる。壊れた 3D 表示を出さない
- ガウシアン数上限を設ける (具体値は実機の描画性能を見て実装時に確定)。**上限超過時は「⚠︎ N 個省略」をオーバーレイで可視化**し、サイレントに切り捨てない (ifc-quicklook の三角形上限と同じ方針)
- 描画中のエラーはログに出し、自動では再試行しない (次の入力時に改めて描画する)。ソート未完了によるフレームドロップだけを再試行する
- タイムアウトは設けない (Quick Look 自体が拡張プロセスを管理・強制終了するため二重管理になる)

## テスト方針

自動テストは最小とし、実物確認を軸にする (glb-quicklook と同方針)。

**開発ループ**: `make build` → アプリを一度起動して拡張登録 (`pluginkit -m` で確認) → `qlmanage -p fixtures/sample.spz` で直接プレビュー起動。

**自動テスト**: SplatLoader のデコード結果検証が中心。ヘッダ値 (numPoints / shDegree)・ガウシアン数・bbox の期待値を固定した XCTest。

**テスト用アセット** (`fixtures/` に取得。取得元は実装時に確定 — 候補: Babylon.js サンプルアセット、nianticlabs/spz のテストデータ、Scaniverse 公開シーン):

| ファイル | 確認内容 |
|---|---|
| 小さいシーン (数万スプラット) | 最小ケースが即座に表示される |
| 中規模シーン (数十万〜百万スプラット) | 実用シーンの見栄えと表示速度 |
| SH 係数付きシーン (shDegree ≥ 1) | 視線方向依存の色が正しく出る |
| 壊れたファイル (自作) | 標準フォールバックへ落ちること |

## マイルストーン (小さく回す)

1. **M1**: MetalSplatter を SPM 依存に取り、fixtures の .spz を SplatIO でデコード → SplatRenderer + MTKView で単体表示できるところまで (**最大リスク = ライブラリ統合なので最初に潰す**)
2. **M2**: オービットカメラ + 初期フレーミング + 背景切替
3. **M3**: QL appex 化 (ホストアプリ・UTI 宣言・サンドボックス)、スペースキーで表示
4. **M4**: エラー表示・上限可視化・仕上げ

## 受け入れ条件

1. Finder でスペースキー → 小さいシーンなら体感即座 (1 秒以内目安) に表示される
2. ドラッグで回転、スクロール / ピンチでズームできる
3. 背景色トグルが効く
4. 勝手に回転しない
5. 不正な .spz でクラッシュせず標準フォールバックする

## QL プレビューの入力制約 (2026-07-13 追記: 「ドラッグ回転が効かない」対策。ifc-quicklook で確立した知見の移植)

- **ドラッグは NSPanGestureRecognizer で受けること (最終解)**。生の mouseDown/mouseDragged は QL ホストとの相性が表示面ごとに異なり信頼できない:
  - スペースキーパネル: 生イベントはビューに届くが **NSEvent の deltaX/deltaY が 0 に潰される** → delta 頼みの回転は無反応
  - Finder プレビュー欄: 生イベントはプロセスには届くが、ホスト側機構 (ファイルドラッグ判定等) に消費されて**ビューの override まで届かない**
  - レコグナイザはホストとのイベント調停に乗るため両面で機能し、`translation(in:)` はデルタ潰しの影響も受けない (Apple 純正 usdz プレビューと同方式)。差分は `setTranslation(.zero)` でリセットし、AppKit 座標は Y 上向きなので dy は反転する。右ドラッグのパンは `buttonMask` 指定の別レコグナイザ。`acceptsFirstMouse(for:) = true` と `acceptsFirstResponder = true` も付ける
- **右/中ボタンは逆にレコグナイザが使えない**: `buttonMask` 指定の NSPanGestureRecognizer は QL スペースキーパネルでは一切発火しない (本リポジトリでも実測: コントロール差分 0 / 右ドラッグ合成 60pt・180pt とも画面差分 0)。一方、右ボタンの生イベント (rightMouseDown/rightMouseDragged) はパネルでもビューまで届く (左と違いホストに食われない。ただし deltaX/deltaY は例によって 0 に潰されるため locationInWindow の位置差分で計算する)。つまり**「左ドラッグ = レコグナイザ / 右(中)ドラッグ = 生イベント + 位置差分」のハイブリッドが全表示面で動く正解構成** (ifc-quicklook cbd1302 で確立)
- Finder プレビュー欄では右ボタンイベント自体が届かないため、**欄でのパンは Shift+ドラッグ (左レコグナイザ経由) を代替手段とする**
- スクロール (scrollingDeltaY) とピンチ (magnification) はどの面でも潰されず届く (ズームだけ効いていた理由)
- **appex の NSLog / os_log は `log show` で観測できない**。appex 内のデバッグはコンテナ tmp (NSTemporaryDirectory) へのファイル追記で行う
- 合成 CGEvent はスペースキーパネルには効くが、Finder プレビュー欄では実マウスと挙動が異なり**偽陰性を出す**。欄の最終確認は実マウスでしか出来ない

## ply2spz CLI (2026-07-13 追加、v1.2.0)

.ply の QL スペースキープレビューが OS 制限で不可能なため、spz へ変換して QL に寄せる導線として変換 CLI を同梱する。

- 自前の小ターゲット `ply2spz` (SplatIO 利用、追加依存なし)。MetalSplatter 同梱の SplatConverter は流用しない (署名パイプライン統合と UX 簡素化のため)
- 使い方: `ply2spz <input.(ply|splat|spz)> [output.spz]`。出力省略時は入力の拡張子を .spz に差し替え。既存ファイルは `-f` なしでは上書きしない (Fail Fast)
- 配布: app バンドル内 `Contents/Helpers/ply2spz` に同梱 (アプリと一緒に署名・公証)。Homebrew cask の `binary` stanza で PATH にリンク
- ビルド統合: Makefile / release.sh が xcodebuild 後に Helpers へコピーし、アプリを再署名する

## SPZ バージョン 4 の読み込み (2026-12-24 追加)

MetalSplatter 1.0.1 が使う spz-swift 2.1.0 は v3 までしか読めず、上流にも v4 対応がない (2026-12-24 時点)。v4 で変わったのはコンテナで、属性のエンコードは v3 と同じなので、コンテナの読み取りだけを自前で持つ。仕様の正は [nianticlabs/spz](https://github.com/nianticlabs/spz) v3.0.0 の README と `src/cc/load-spz.cc`。

- **形式**: 32 バイトの平文ヘッダ + 拡張レコード (任意) + TOC + 属性ごとに独立した ZSTD ストリーム (positions / alphas / colors / scales / rotations / sh の順。長さ 0 のストリームは省かれる)
- **振り分け**: 先頭 4 バイトが `NGSP` なら v4 リーダー (`Shared/SPZV4Reader.swift`)、それ以外は従来どおり `AutodetectSceneReader`。窓口は `Shared/SplatFileReader.swift` で、アプリ・appex・ply2spz が共用する
- **デコード**: 展開したストリームを spz-swift の `PackedGaussians` に入れ、量子化の復元と座標変換 (RUB → RDF) は v3 と同じコードを通す
- **SH 4 次**: v4 は 4 次まで許すが SplatIO / MetalSplatter は 3 次までなので、4 次の係数を捨てて 3 次として表示する
- **拡張レコード**: `tocByteOffset` で読み飛ばす
- **検証**: TOC のサイズがヘッダからの計算値・ファイルサイズと一致しなければ、展開用メモリを確保する前に throw する。点数の上限は spz-swift の v3 以前と同じ 1,000 万
- **追加した依存**: 公式の [facebook/zstd](https://github.com/facebook/zstd) (`libzstd`)。macOS の Compression framework に ZSTD がないため。spz-swift も `PackedGaussians` を使うため直接依存にした (MetalSplatter 経由で元から入っている)
- 上流が v4 に対応したら、このリーダーは削除して乗り換える

## スコープ外 (将来の拡張候補)

- **RealityKit `GaussianSplatComponent` への乗り換え (積極検討)**: macOS 27 正式リリース + Xcode 27 GA が揃ったら、描画層を MetalSplatter から Apple ネイティブ API に乗り換えることをぜひ試したい。SplatIO/spz-swift のデコード結果 (position/scale/rotation/opacity/SH) を `GaussianSplatResource.BufferResource` (LowLevelBuffer + BufferDescriptor) に流し込む形で、パーサ層はそのまま流用できる見込み。WWDC26「Explore advances in RealityKit」参照。SplatLoader を描画層から分離しておくのはこの乗り換えを見据えた設計判断
- Finder サムネイル拡張
- .splat / .ksplat / .sog 対応 (.splat は SplatIO 対応済みなので UTI 追加だけで可能。.sog は SplatIO の対応待ち)
- SPZ 4 の書き込み (読み込みは対応済み。「SPZ バージョン 4 の読み込み」参照) と、SPZ 5 以降の対応
- アニメーション (動的スプラット列) 対応
- Developer ID 署名 + 公証、Homebrew cask 等の配布整備 (glb-quicklook の配布整備 spec と同様、別フェーズで検討)
