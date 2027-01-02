# 設定ファイルの仕様

`config.json` にウィジェットの設定を保存します。初回起動時に、配布ZIPに含まれる
`config.json.default` をもとに `BatteryThresholdWidget.exe` と同じフォルダーへ作成されます。
`config.json.default` は初期設定用のひな型であり、利用者が編集するファイルではありません。
ひな型がない場合は `config.json` を作成せず、アプリ内の既定値をメモリー上で使用します。

既存環境を更新するときは、新しい配布ZIPを既存のフォルダーへ展開してください。
配布ZIPには `config.json` が含まれないため、既存の設定は上書きされません。
アプリ起動時も、すでに `config.json` がある場合はその内容を維持します。

設定変更には設定ダイアログの使用を推奨します。ファイルを直接編集する場合は、
`config.json` のバックアップを作成し、以下の設定値だけを変更してください。
保存後、現在適用中の `UiUpdateIntervalSec` の間隔で設定ファイルが再読み込みされ、
次回の読込時に変更が反映されます。ウィジェットの再起動は不要です。
JSONの残りの構造は変更しないでください。

## 設定項目

| キー | 型 | 既定値 | 設定可能な値 | 説明 |
| --- | --- | --- | --- | --- |
| `UiBackgroundColor` | 文字列 | `LightYellow` | .NETの色名、または `#RRGGBB`（16進数6桁） | ウィンドウの背景色 |
| `UiWindowOpacity` | 数値 | `0.5` | `0.1` ～ `1.0` | ウィンドウの不透明度。`1.0`で完全不透明 |
| `UiUpdateIntervalSec` | 整数 | `10` | `1`以上 | 表示を更新する間隔（秒） |
| `BatteryChargeRemainingThreshold` | 整数 | `30` | `0` ～ `100` | 残り時間を予測するバッテリー残量の閾値（%） |
| `BatteryHistoryCount` | 整数 | `11` | `1` ～ `61` | 1%あたりの所要時間を予測する際に使う直近の履歴件数 |

たとえば、バッテリー残量の閾値を25%にする場合は、該当する値だけを変更します。

```json
"BatteryChargeRemainingThreshold": 25,
```

後ろに別の項目が続く場合は、末尾のカンマを残してください。ファイルは正しいJSON形式である必要があります。
キー名と文字列値はダブルクォートで囲み、コメントは記述できません。

## 設定画面用の補助情報

`config.json.default` には、`UiBackgroundColor_Reference`、`UiWindowOpacity_Slider`、
`BatteryChargeRemainingThreshold_CustomStyle`、`BatteryHistoryCount_CustomStyle` なども含まれます。
これらは設定ダイアログで使う説明、表示名、入力範囲などの情報であり、利用者向けの設定値ではありません。
これらの情報は初回作成される `config.json` に引き継がれます。変更せず、そのまま残してください。
特に `*_CustomStyle` を変更・削除すると、対応する設定項目が
ダイアログに表示されなくなることがあります。

設定値がない場合は、その項目の既定値が使われます。不正なJSONや記載した範囲外の値を設定すると、
正常に動作しないことがあります。
