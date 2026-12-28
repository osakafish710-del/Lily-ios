---
version: alpha
name: Hibiki (Lily base)
description: 承認済みモックの並びを固定し、色・質感・タイポグラフィ・動きだけで「おぉ」と思わせる。表現案A/B/Cは未決定。
colors:
  primary: "#7C60C4"
  on-primary: "#FFFFFF"
  surface: "#F6F4FB"
  on-surface: "#1E1C28"
  on-surface-secondary: "#78748C"
  chip-unselected: "#E8E4F2"
  nav-unselected: "#8C86A0"
  concept-a:
    player-surface: "#4A2056"
    on-player: "#FFF6F0"
    on-player-secondary: "#FFD6C4"
    play: "#FF7A45"
    accent: "#FFB266"
    home-surface: "#FCF0E8"
    on-home: "#2B1A26"
    on-home-secondary: "#8C696E"
  concept-b:
    surface: "#FAF8F3"
    on-surface: "#181614"
    on-surface-secondary: "#6E6860"
    accent: "#C63426"
    play: "#181614"
    on-play: "#FAF8F3"
  concept-c:
    player-surface: "#262A2E"
    on-player: "#ECEEF0"
    on-player-secondary: "#9EA6AC"
    play: "#D2D8DE"
    on-play: "#1E2226"
    accent: "#5EC8BE"
    home-surface: "#2C3136"
    mini-player: "#181B1E"
typography:
  player-title:
    fontFamily: SF Pro / Hiragino Sans (system)
    fontSize: 34px
    fontWeight: 700
    lineHeight: 1.15
    letterSpacing: -0.02em
  section-title:
    fontFamily: SF Pro / Hiragino Sans (system)
    fontSize: 20px
    fontWeight: 700
    lineHeight: 1.25
  body:
    fontFamily: SF Pro / Hiragino Sans (system)
    fontSize: 15px
    fontWeight: 600
    lineHeight: 1.35
  caption:
    fontFamily: SF Pro / Hiragino Sans (system)
    fontSize: 13px
    fontWeight: 400
    lineHeight: 1.35
  time-and-format:
    fontFamily: SF Pro / Hiragino Sans (system)
    fontSize: 13px
    fontWeight: 500
    lineHeight: 1.2
    fontFeature: "\"tnum\" 1"
rounded:
  panel: 8px
  artwork: 6px
  genre-tile: 14px
  full: 9999px
spacing:
  page-padding: 16px
  card-gap: 12px
  row-height: 56px
  genre-tile-height: 96px
motion:
  state-change:
    duration: 120ms
    delay: 0ms
    timingFunction: ease-out
  surface-enter:
    duration: 220ms
    delay: 0ms
    timingFunction: ease-out
  artwork-dye:
    duration: 500ms
    delay: 0ms
    timingFunction: ease-in-out
components:
  chip-selected:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    rounded: "{rounded.full}"
  chip-unselected:
    backgroundColor: "{colors.chip-unselected}"
    textColor: "{colors.on-surface}"
    rounded: "{rounded.full}"
  genre-tile:
    textColor: "{colors.on-primary}"
    typography: "{typography.section-title}"
    rounded: "{rounded.genre-tile}"
    height: 96px
  mini-player-approved:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    rounded: "{rounded.genre-tile}"
---

# Hibiki デザイン

## Overview

**骨格は決定済み、表現は選択待ち。** 要素の並び・順序・役割は承認済みモック
（`ui-mock.png`、旧 `../metrolist-ui/metrolist-ui-mock7.png`）から崩さない。
ユーザー指示は「基本の並びとか初めに送ったやつのは崩すなよ」
「もっとおもろいというかおぉて思わせて」。したがって驚きは新しい要素や
再配置ではなく、**ジャケットの色が画面と操作部品に染み渡ること、
質感の手触り、文字の格、押した瞬間の反応**で作る。太くするのはこの一点
（染まる）だけにし、周囲は静かに保つ。

状態の区別（捏造防止）:

| 区分 | 内容 | 出典 |
|---|---|---|
| 決定 | 下記「固定する並び」、却下3件、Audiowideの「hibiki」白文字・紫グラデーションのアイコン | ユーザー決定・承認済みモック |
| 候補 | 表現案A「染まる」／B「活版」／C「金属」の色と質感 | `ui-mock2.png` / `mock2.py`。**未選択** |
| 既存 | Lilyの余白・角丸・動きの数値 | Lilyコード（下記適用先） |

A/B/Cのどれか（または混ぜ方）をユーザーが選ぶまで、候補トークンを
「決定」としてコードへ入れない。選んだらこの表とトークンを同じ変更で更新する。

### 固定する並び（変更禁止）

- **ホーム**: 右上アカウント → チップ列（すべて／曲／アルバム／アーティスト）
  → 「最近再生した曲」2列カード → 「端末内のファイル」行
  （ファイル名＋形式・kHz・bit/kbps）→ ミニプレーヤー
  → 文字なし下部ナビ4つ（ホーム・検索・ライブラリ・設定）。
  ホームにアプリ名・テーマ切替・ニュースは出さない。
- **再生画面**: 左上「閉じる」丸ボタン（右上は勉強モード入口の席）
  → 大きなジャケット → 左「歌詞」ピル／右「MV」ピル（左右対称）
  → 曲名・アーティスト（左）＋線だけのハート（右）
  → 細いシークバー、左に経過・中央に小さいHDバッジ・右に残り
  → シャッフル・前へ・丸い再生・次へ・ループ（曲線矢印2つ）
  → 最下部に丸ボタン4つ（共有・キャスト・プレイリスト・その他）。
  通常モードに時計は出さない。横画面は左ジャケット・右操作系、
  MV時は映像を背景全体に広げ操作系を重ねる（決定済み仕様）。
- **検索**: 「検索」見出し → 検索欄 → ジャンルタイル2列
  （J-POP／ロック／アニメ／ヒップホップ／ジャズ／クラシック／EDM／洋楽）
  → ランキング（日本／グローバル／急上昇チップ＋順位・ジャケット・曲名・アーティスト）
  → ミニプレーヤー → 文字なし下部ナビ4つ。

## Colors

承認済みモック7の紫が基準。`primary` は選択チップ・ミニプレーヤー・
選択中ナビだけに使い、装飾のグラデーションや光る玉（orb）に広げない。
`surface` は薄紫の紙、`on-surface` は紫寄りの墨。純黒・純白の面は
ジャケットや文字の受け皿以外に使わない。

「おぉ」の中心は固定色ではなく**ジャケット由来の色**である。
再生画面の背景はジャケットをぼかした色面（決定済み仕様）で、曲が変わると
色面・シークバーの進み・再生ボタンの差し色・ミニプレーヤーの縁が
同じ色相でそろって移り変わる。ホームと検索は静かな面のままにし、
染まるのは「今鳴っている曲」に触れる場所だけに限る。色がうるさい曲でも
文字が読めるよう、背景は下へ行くほど暗く落とし、文字は白系で固定する。

候補案の色は `concept-a/b/c` トークンのとおり（`mock2.py` のRGBを
そのまま16進化）。Aは夕焼けの橙を再生ボタン1個に集中させ、
Bは朱を曲名の下線・シーク・落款だけに、Cは青緑をシークと選択中ナビだけに使う。
どの案でも差し色は1画面に1役まで。ジャンルタイルはジャンルごとに
固定の落ち着いた単色（`ui-mock.png` の配色）とし、曲やテーマで色を変えない。
タイルにグラデーション・光・模様を足さない。

## Typography

本文と操作はシステムフォント（SF Pro / ヒラギノ角ゴ）で、Dynamic Typeに
追従させる。格は書体を増やすことではなく、**曲名だけ大きく太く詰め、
アーティストと形式表示を一段落とす**落差で作る。時刻・kHz・bit・kbpsは
等幅数字（`tnum`）にして、再生中に数字が跳ねないようにする。
日本語ラベルに全大文字・広い字間・英字の添え書きを付けない。

- Audiowideはアプリアイコンの「hibiki」専用。本文や見出しに流用しない。
- 案Bを選んだ場合だけ、曲名・見出しを明朝（モックはNoto Serif CJK。
  iOSではシステム明朝への置換が前提で、同梱は未決定）にし、朱の下線を添える。
- フォント選択（標準・丸ゴシック・明朝＋癖の強い系）は決定済み機能。
  選択は設定の中だけに閉じ、初期表示は上記トークンのままにする。
  ドット英字系は英数字だけに当て、日本語は標準へ逃がす。

## Layout

並びは上記固定。数値はLily既存の `Metrics` をそのまま使う:
ページ左右16px、カード間12px、行56px、ジャンルタイル高96px。
ジャケットは画面幅に対して大きく取り、余白で小さく見せない。
タップ領域は見た目より小さくしない（ピル・丸ボタンは指の大きさを確保し、
縮小アニメーションでも当たり判定は動かさない）。

## Elevation & Depth

影は「浮いている部品」だけに使う。ミニプレーヤーと再生ボタンのみ
やわらかい影を持ち、カード・タイル・チップは面の色差と細い縁で分ける。
全面ガラス質感・ぼかしの重ね掛けは使わない（ぼかしはジャケット背景の
1枚だけ）。案Cの場合は影の代わりに彫り込み（内側の暗い縁＋上辺の
ハイライト）と四隅のネジで深さを作り、案Bは影なし・墨の罫線と紙の粒で作る。

## Shapes

角丸は役割で分ける: パネル8px、ジャケット6px、ジャンルタイル14px、
ピルと丸ボタンは完全な丸。全要素に同じ角丸を付けない。
ハートは線だけ、ループは曲線矢印2つ、キャストはテレビ左下にWi-Fi扇形
（いずれも承認済みの形）。アイコンは線の太さをそろえ、選択中だけ
色（`primary` またはジャケット由来色）で示し、大きさは変えない。

## Motion & Micro-interaction

動きは「押した・変わった」への返事だけにし、常時動く装飾を置かない。

- 押下: 再生ボタンとピルは0.96倍、アイコンボタンは0.88倍まで沈み、
  120msで戻る（Lily既存 `PressScale` / `Theme.fast` の値）。
- 曲の切替: ジャケット背景の色面が500msで染み替わる
  （Lily既存 `NowPlayingBackground` の値）。文字と部品の位置は動かさない。
- シーク: つまみは掴んだ間だけ少し大きく、時刻表示は等幅数字のまま
  その場で更新する。波形は出さない。
- ミニプレーヤー→再生画面: ジャケットがそのまま大きくなる連続感を優先し、
  別画面が飛んでくる演出にしない。
- `prefers-reduced-motion`（iOSの「視差効果を減らす」）では拡大縮小と
  色の移行を止め、即時切替にする。頻繁な操作（再生・一時停止・次へ）は
  演出で遅らせない。

## Components

- **チップ**: 選択中は `primary` の塗り＋白文字、未選択は
  `chip-unselected` の面。枠線だけのチップと塗りチップを混ぜない。
- **ジャンルタイル**: 単色面＋左上に太いジャンル名のみ。絵・模様・
  グラデーションなし。高さ96px、角丸14px。
- **ランキング行**: 順位数字を大きく `primary` で、ジャケット小、
  曲名太字・アーティスト弱色、行間は細い罫線。順位は本物の順序なので
  数字を出してよい（装飾の番号付けは他所でしない）。
- **HDバッジ**: シークバー中央の小さい枠付きラベル。タップで
  形式・kHz・bit・kbpsのシート（決定済み仕様）。
- **ミニプレーヤー**: ジャケット小＋曲名・アーティスト＋再生ボタン。
  面は `primary`（承認済み）か、案選択後はその案の面色。
  進み具合は下辺の細い線で示し、波形にしない。
- **下部ナビ**: 文字なしアイコン4つ。選択中だけ色が付く。
  ラベルはアクセシビリティ用に保持する。

### Lilyコードへの適用先（調査結果、未編集）

| トークン | 適用先 |
|---|---|
| 色全般 | `App/Sources/Theme/Theme.swift`（`Theme` 構造体。ビューは色リテラルを持たない規約）。`primary` は `Theme.lily`（現行 `#D65DB1`）と `Packages/YTMKit/Sources/YTMCore/Persistence/SettingsOptions.swift` の `Accent`、および `App/Resources/Assets.xcassets/AccentColor.colorset` の3か所をそろえる |
| ジャケット由来色 | `App/Sources/Theme/ArtworkColours.swift`（鮮やか色・メッシュ抽出）と `App/Sources/NowPlaying/ArtworkMesh.swift`、`NowPlayingBackground.swift`（500msの染み替えは実装済み）。`Accent.artwork` で既に追従可能 |
| 書体・文字サイズ | `App/Sources/Components/ScaledFont.swift`（システムフォント＋Dynamic Type）。カスタムフォント登録は現状なし＝フォント選択機能と同時に追加 |
| 余白・寸法 | `App/Sources/Theme/Metrics.swift`（16/12/56/96等は既存値と一致） |
| 角丸・動き | `Theme.panelRadius`（8）、`Metrics.cardArtRadius`（6）、`GenreGrid.swift` のタイル半径14、`Theme.fast` 0.12s / `normal` 0.22s、`App/Sources/Components/Buttons.swift` の `PressScale` |
| ジャンルタイル | `App/Sources/Components/Cards/GenreGrid.swift`。現行はアクセント由来グラデーション＋光る玉なので、固定単色へ寄せる場合はここ |
| 下部ナビ | `App/Sources/Shell/TabBar.swift`。現行は文字付き・検索が別円で、承認済みの「文字なし4つ」とは差分がある（並び変更に当たるため要ユーザー確認のうえで触る） |

## Do's and Don'ts

- Do: 並びはモック通り。驚きは色の染み渡り・質感・文字の落差・押下反応で作る。
- Do: 差し色は1画面1役。ジャケット由来色は再生中の曲に触れる場所だけ。
- Do: 時刻と形式表示は等幅数字。長い曲名は横に流し、部品を押しのけない。
- Don't: 波形シークバーを入れない（却下済み）。
- Don't: ニュース表示を入れない（却下済み）。
- Don't: サウンドバー（音量バー型）アイコンを使わない（却下済み）。
- Don't: 紫＋白のグラデーション面、光る玉、全面ガラス、全部同じ角丸と影の
  カード並べなど、生成UIの既定表現に寄せない。
- Don't: 全大文字ラベル、意味のない番号付け、英字の添え書きで格を付けない。
- Don't: A/B/C未選択のまま候補色を決定として実装しない。選定後はこのファイルを更新する。
