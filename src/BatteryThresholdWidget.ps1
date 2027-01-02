# -----------------------------------------------------------------
#
# usage: 
#   powershell   BatteryThresholdWidget.ps1
#
# Appendix:
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned
# 
# powershell.exe ^
#    -WindowStyle Hidden ^
#    -ExecutionPolicy Bypass ^
#    -File BatteryThresholdWidget.ps1
#
#-----------------------------------------------------------------
# BOMを付けてUTF-8保存 for 日本語

# 本アプリの名称
Set-Variable -Name WIDGET_NAME -Value "BatteryThresholdWidget" -Option Constant
Set-Variable -Name WIDGET_NAME_JP -Value "バッテリー残量到達予測ウィジェット" -Option Constant

# 表示するガジェットライクのウィンドウの横幅、縦幅
Set-Variable -Name WINDOW_WIDTH -Value 140 -Option Constant
Set-Variable -Name WINDOW_HEIGHT -Value 75 -Option Constant

# 表示するテキストのサイズ
Set-Variable -Name FONT_SIZE -Value 11 -Option Constant

# 自身のパスを取得
$MySelfDir = $PSScriptRoot
if (-not $MySelfDir) {
    $MySelfDir = $ScriptRoot
}
$script:IS_COMPILED = [string]::IsNullOrEmpty($PSScriptRoot)

# <BUILD:VERSION>
$versionFilePath = Join-Path (Split-Path -Parent $MySelfDir) "version.json"
if (-not (Test-Path -LiteralPath $versionFilePath -PathType Leaf)) {
    throw "バージョンファイルが見つかりません: $versionFilePath"
}

$versionInfo = Get-Content -LiteralPath $versionFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($null -eq $versionInfo -or $versionInfo.version -notmatch '^\d+\.\d+\.\d+$') {
    throw "バージョンファイルの version は x.y.z 形式で指定してください: $versionFilePath"
}
$script:WIDGET_VERSION = [string]$versionInfo.version
# </BUILD:VERSION>

# 設定ファイルから読み込む：相対パス
Set-Variable -Name CONFIG_PATH -Value (Join-Path $MySelfDir "config.json") -Option Constant
Set-Variable -Name RUNTIME_STATE_PATH -Value (Join-Path $MySelfDir "runtime-state.json") -Option Constant
# 絶対パスを使う場合
# Set-Variable -Name CONFIG_PATH -Value "C:\Tools\BatteryWidget\config.json" -Option Constant
$defaultConfig = @{
    # 表示するガジェットライクのウィンドウの背景色（LightYellow, LightGreen, LightBlue, LightPink, LightGrayなど）
    UiBackgroundColor = "LightYellow"

    # 表示するガジェットライクのウィンドウの透明度（0.0～1.0）
    UiWindowOpacity = 0.5

    # 値を更新するインターバル秒数：デフォルト値は10秒
    UiUpdateIntervalSec = 10

    # === 以下はバッテリー表示固有の設定 ===
    # バッテリー駆動の下限値（パーセンテージ）。この値に達するまで「残り分？」を表示する
    BatteryChargeRemainingThreshold = 30

    # 1%あたりの時間の中央値を算出するための履歴件数：デフォルトは11件
    # ※サンプルは稼働時間ベースで約1分ごとに取得する。
    BatteryHistoryCount = 11
}

function Read-WidgetConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CONFIG_PATH
    )

    $config = $null
    try {
        $config = Get-Content -Path $CONFIG_PATH -Encoding UTF8 -Raw | ConvertFrom-Json
    }
    catch {
        $config = $null
    }

    if ($null -eq $config) {
        $config = [pscustomobject]@{}
    }

    foreach ($key in $defaultConfig.Keys) {
        if ($null -eq $config.$key) {
            $config | Add-Member -NotePropertyName $key -NotePropertyValue $defaultConfig[$key]
        }
    }

    # 共通設定を反映
    $script:BACKGROUND_COLOR = [string]$config.UiBackgroundColor
    $script:WINDOW_OPACITY = [double]$config.UiWindowOpacity
    $script:UPDATE_INTERVAL_SEC = [int]$config.UiUpdateIntervalSec
    
    # === 以下はバッテリー表示固有の設定 ===
    $script:THRESHOLD_BATTERY_CHARGE_REMAINING = [int]$config.BatteryChargeRemainingThreshold
    $script:HISTORY_COUNT = [int]$config.BatteryHistoryCount
}

function ConvertTo-WidgetColor {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ColorValue
    )

    if ($ColorValue -match '^#([0-9A-Fa-f]{6})$') {
        $hex = $Matches[1]
        return [System.Drawing.Color]::FromArgb(
            [Convert]::ToInt32($hex.Substring(0, 2), 16),
            [Convert]::ToInt32($hex.Substring(2, 2), 16),
            [Convert]::ToInt32($hex.Substring(4, 2), 16)
        )
    }

    return [System.Drawing.Color]::FromName($ColorValue)
}

# ウィジェットのコア処理（現状は以下が対象）はUIから分離し、単体テスト可能なモジュールで管理する。
# - バッテリー状態と残り時間の算出
# - バッテリー履歴の更新
# - 設定ファイルの初期化
# - ウィンドウ位置・バッテリー履歴の状態管理ファイルの読み書き
# - ウィンドウ位置の有効性確認と画面内への補正
# ビルド時には、このモジュールをメインスクリプトへインライン展開する。
# <BUILD:INLINE BatteryWidgetCore.psm1>
Import-Module (Join-Path $MySelfDir "BatteryWidgetCore.psm1") -Force
# </BUILD:INLINE BatteryWidgetCore.psm1>

try {
    Initialize-WidgetConfigFile `
        -ConfigPath $CONFIG_PATH `
        -DefaultConfigPath (Join-Path $MySelfDir "config.json.default")
}
catch {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show(
        "設定ファイルを初期化できません。`r`n$($_.Exception.Message)",
        "設定エラー",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    exit 1
}
Read-WidgetConfig -CONFIG_PATH $CONFIG_PATH


# 設定ここまで　----------------------------------------------------------------



$script:batteryRuntimeState = New-BatteryRuntimeState
$script:widgetRuntimeData = Get-WidgetRuntimeData `
    -Path $RUNTIME_STATE_PATH `
    -BatteryHistoryCount $script:HISTORY_COUNT
$script:batteryRuntimeState.MinutesPerPercentHistory = @(
    $script:widgetRuntimeData.MinutesPerPercentHistory
)

# 表示データを取得して返す。
# ※バッテリー以外のガジェットを作る場合は、この関数だけ差し替える。
# ※その際は、「設定」側の独自パラメータ（**UI以外**。例えば、バッテリーのしきい値など）も必要に応じて修正し、Read-WidgetConfig関数での反映部分も修正する。
function Get-WidgetData {
    $batteries = @()
    try {
        $batteries = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop)
    }
    catch {
        Write-Warning ("バッテリー情報を取得できません: {0}" -f $_.Exception.Message)
    }

    $battery = if ($batteries.Count -eq 1) { $batteries[0] } else { $null }
    $percent = $null
    $estimatedRunTime = $null
    if ($null -ne $battery) {
        $percent = $battery.EstimatedChargeRemaining
        $estimatedRunTime = $battery.EstimatedRunTime
        $validatedPercent = 0.0
        $hasValidPercent = $null -ne $percent -and
            [double]::TryParse([string]$percent, [ref]$validatedPercent)
        if (-not $hasValidPercent -or [double]::IsNaN($validatedPercent) -or
            [double]::IsInfinity($validatedPercent) -or
            $validatedPercent -lt 0 -or $validatedPercent -gt 100) {
            $percent = $null
        }

        try {
            $powerStatus = [System.Windows.Forms.SystemInformation]::PowerStatus
            $status = Get-BatteryRuntimeStatus `
                -BatteryPresent $true `
                -PowerLineStatus ([string]$powerStatus.PowerLineStatus) `
                -BatteryChargeStatus ([int]$powerStatus.BatteryChargeStatus) `
                -BatteryPercent $percent
        }
        catch {
            Write-Warning ("電源状態を取得できません: {0}" -f $_.Exception.Message)
            $status = "Unknown"
        }
    }
    elseif ($batteries.Count -gt 1) {
        $status = "Unknown"
        Write-Warning "複数のバッテリー情報が見つかったため、残量予測を更新できません。"
    }
    else {
        $status = "Missing"
    }

    $currentUnbiasedTime = Get-UnbiasedInterruptTime
    Update-BatteryRuntime -State $script:batteryRuntimeState `
        -Status $status `
        -BatteryPercent $percent `
        -EstimatedRunTime $estimatedRunTime `
        -CurrentUnbiasedTime $currentUnbiasedTime `
        -Threshold $script:THRESHOLD_BATTERY_CHARGE_REMAINING `
        -BatteryHistoryCount $script:HISTORY_COUNT | Out-Null

    $textBattery = if ($null -ne $percent) { "$percent%" } else { "-" }
    $textRemainThreshold1 = ""
    $textRemainThreshold2 = ""
    $textRemainZero = ""
    switch ($status) {
        "Discharging" {
            if ($null -eq $script:batteryRuntimeState.RemainingMinutes) {
                $textRemainThreshold1 = "$($script:THRESHOLD_BATTERY_CHARGE_REMAINING)%まで"
                $textRemainThreshold2 = " - "
            }
            else {
                $remainHour = [int][Math]::Floor(
                    $script:batteryRuntimeState.RemainingMinutes / 60
                )
                $remainMinute = [int][Math]::Floor(
                    $script:batteryRuntimeState.RemainingMinutes % 60
                )
                $textRemainThreshold1 = "$($script:THRESHOLD_BATTERY_CHARGE_REMAINING)%まで"
                $textRemainThreshold2 = "${remainHour}h ${remainMinute}m"
            }

            $minutesPerPercentHistory = @(
                $script:batteryRuntimeState.MinutesPerPercentHistory | Sort-Object
            )
            if ($minutesPerPercentHistory.Count -eq 0) {
                $textRemainZero = "" # 空行とする
            }
            else {
                $middleIndex = [int][Math]::Floor($minutesPerPercentHistory.Count / 2)
                if ($minutesPerPercentHistory.Count % 2 -eq 0) {
                    $minutesPerPercent = (
                        [double]$minutesPerPercentHistory[$middleIndex - 1] +
                        [double]$minutesPerPercentHistory[$middleIndex]
                    ) / 2.0
                }
                else {
                    $minutesPerPercent = [double]$minutesPerPercentHistory[$middleIndex]
                }

                $minutesUntilEmpty = [Math]::Max(
                    0.0,
                    [double]$percent * $minutesPerPercent
                )
                $emptyHour = [int][Math]::Floor($minutesUntilEmpty / 60)
                $emptyMinute = [int][Math]::Floor($minutesUntilEmpty % 60)
                $textRemainZero = "(0%まで ${emptyHour}h ${emptyMinute}m)"
            }
        }
        "Charging" { $textRemainThreshold1 = "充電中" }
        "AcConnected" { $textRemainThreshold1 = "AC接続中" }
        "FullyCharged" { $textRemainThreshold1 = "満充電" }
        "Missing" {
            $textBattery = "-"
            $textRemainThreshold1 = "バッテリー情報なし"
        }
        default { $textRemainThreshold1 = "状態不明" }
    }

    return @{
        Text1 = $textRemainThreshold1 + " " + $textRemainThreshold2
        Text2 = $textRemainZero
        Text3 = "Battery残量: " + $textBattery
    }
}


# ----------------------------------------------------------------
# 以下は、ガジェットライクのウィンドウを表示するための共通コード。

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ドラッグ移動と稼働時間取得で使うネイティブメソッド
Add-Type @"
using System;
using System.Runtime.InteropServices;

public class NativeMethods {
    [DllImport("user32.dll")]
    public static extern bool ReleaseCapture();

    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, int Msg, int wParam, int lParam);

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool QueryUnbiasedInterruptTime(out ulong unbiasedTime);
}
"@

function Get-UnbiasedInterruptTime {
    [UInt64]$unbiasedTime = 0
    if ([NativeMethods]::QueryUnbiasedInterruptTime([ref]$unbiasedTime)) {
        return $unbiasedTime
    }

    Write-Warning "稼働時間カウンターを取得できないため、今回の時間減算をスキップします。"
    return $null
}

function Show-WidgetVersionDialog {
    param(
        [System.Windows.Forms.Form]$Owner
    )

    $dialog = New-Object System.Windows.Forms.Form
    $appIcon = $null
    $iconBitmap = $null

    try {
        $dialog.Text = "バージョン情報"
        $dialog.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $dialog.ShowInTaskbar = $false
        $dialog.MaximizeBox = $false
        $dialog.MinimizeBox = $false
        $dialog.ClientSize = New-Object System.Drawing.Size(380, 150)
        $hasOwner = $null -ne $Owner -and -not $Owner.IsDisposed
        if ($hasOwner) {
            $dialog.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
        }
        else {
            $dialog.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        }

        $versionLabel = New-Object System.Windows.Forms.Label
        $versionLabel.Text = "$script:WIDGET_NAME `r`n- $script:WIDGET_NAME_JP -`r`n`r`nバージョン $script:WIDGET_VERSION"
        $versionLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
        $versionLabel.Location = New-Object System.Drawing.Point(20, 25)
        $versionLabel.Size = New-Object System.Drawing.Size(340, 55)

        if ($script:IS_COMPILED) {
            $process = [System.Diagnostics.Process]::GetCurrentProcess()
            try {
                $executablePath = $process.MainModule.FileName
            }
            finally {
                $process.Dispose()
            }

            $appIcon = [System.Drawing.Icon]::ExtractAssociatedIcon($executablePath)
            if ($null -eq $appIcon) {
                throw "EXE のアイコンを取得できません: $executablePath"
            }

            $iconBitmap = $appIcon.ToBitmap()
            $iconPicture = New-Object System.Windows.Forms.PictureBox
            $iconPicture.Location = New-Object System.Drawing.Point(28, 46)
            $iconPicture.Size = New-Object System.Drawing.Size(32, 32)
            $iconPicture.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::CenterImage
            $iconPicture.Image = $iconBitmap
            $dialog.Controls.Add($iconPicture)

            $versionLabel.Location = New-Object System.Drawing.Point(80, 25)
            $versionLabel.Size = New-Object System.Drawing.Size(275, 55)
        }

        $dialog.Controls.Add($versionLabel)

        $closeButton = New-Object System.Windows.Forms.Button
        $closeButton.Text = "閉じる"
        $closeButton.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $closeButton.Location = New-Object System.Drawing.Point(285, 105)
        $closeButton.Size = New-Object System.Drawing.Size(75, 28)
        $dialog.Controls.Add($closeButton)
        $dialog.AcceptButton = $closeButton

        if ($hasOwner) {
            [void]$dialog.ShowDialog($Owner)
        }
        else {
            [void]$dialog.ShowDialog()
        }
    }
    finally {
        $dialog.Dispose()
        if ($null -ne $iconBitmap) {
            $iconBitmap.Dispose()
        }
        if ($null -ne $appIcon) {
            $appIcon.Dispose()
        }
    }
}

function Initialize-WidgetWindow {
    # ガジェットライクのウィンドウをフォームで作成
    $form = New-Object Windows.Forms.Form
    $form.FormBorderStyle = "None"
    $form.TopMost = $true
    $form.ShowInTaskbar = $false
    $form.StartPosition = "Manual"
    $form.Size = New-Object Drawing.Size($WINDOW_WIDTH, $WINDOW_HEIGHT)
    $form.Opacity = $script:WINDOW_OPACITY
    $form.BackColor = ConvertTo-WidgetColor -ColorValue $script:BACKGROUND_COLOR
    $workingAreas = @(
        [System.Windows.Forms.Screen]::AllScreens |
            ForEach-Object { $_.WorkingArea }
    )
    $form.Location = Get-WidgetWindowLocation `
        -SavedX $script:widgetRuntimeData.WindowX `
        -SavedY $script:widgetRuntimeData.WindowY `
        -Width $WINDOW_WIDTH `
        -Height $WINDOW_HEIGHT `
        -WorkingAreas $workingAreas
    $form.Add_FormClosing({
        param($sender, $e)

        try {
            Save-WidgetRuntimeData `
                -Path $RUNTIME_STATE_PATH `
                -WindowX $sender.Location.X `
                -WindowY $sender.Location.Y `
                -MinutesPerPercentHistory $script:batteryRuntimeState.MinutesPerPercentHistory
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show(
                "実行状態を保存できませんでした。`r`n$($_.Exception.Message)",
                "保存エラー",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
        }
    })

    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $settingsItem = $menu.Items.Add("設定ダイアログを開く")
    $settingsItem.Add_Click({
        Show-WidgetSettings -CONFIG_PATH $CONFIG_PATH
    })
    $versionItem = $menu.Items.Add("バージョン情報")
    $versionItem.Add_Click({
        param($sender, $e)

        $menuItem = $sender -as [System.Windows.Forms.ToolStripItem]
        $owner = $null
        if ($null -ne $menuItem) {
            $contextMenu = $menuItem.GetCurrentParent() -as [System.Windows.Forms.ContextMenuStrip]
            if ($null -ne $contextMenu) {
                $owner = $contextMenu.SourceControl -as [System.Windows.Forms.Form]
            }
        }

        Show-WidgetVersionDialog -Owner $owner
    })
    # --- 区切り線 ---
    $menu.Items.Add("-") | Out-Null
    # システムメニューを（タイトルバーごと）非表示にしているため、終了手段として右クリックメニューに配置
    $exitItem = $menu.Items.Add("終了")
    $exitItem.Add_Click({
        param($sender, $e)

        $menuItem = $sender -as [System.Windows.Forms.ToolStripItem]
        if ($null -eq $menuItem) {
            return
        }

        $owner = $menuItem.GetCurrentParent().SourceControl -as [System.Windows.Forms.Form]
        if ($null -ne $owner -and -not $owner.IsDisposed) {
            $owner.Close()
        }
    })
    $form.ContextMenuStrip = $menu

    # 表示用ラベル
    $label = New-Object Windows.Forms.Label
    $label.Dock = "Fill"
    $label.Padding = New-Object Windows.Forms.Padding(10)
    $label.TextAlign = "MiddleCenter"
    $label.Font = New-Object Drawing.Font("Yu Gothic UI", $FONT_SIZE)
    $form.Controls.Add($label)

    # マウスオーバー時は完全不透明、外れたら元の透過率に戻す
    $mouseEnterAction = {
        param($sender, $e)

        $targetForm = if ($sender -is [System.Windows.Forms.Form]) {
            $sender
        }
        else {
            $sender.FindForm()
        }

        if ($null -ne $targetForm -and -not $targetForm.IsDisposed) {
            $targetForm.Opacity = 1.0
        }
    }

    $mouseLeaveAction = {
        param($sender, $e)

        $targetForm = if ($sender -is [System.Windows.Forms.Form]) {
            $sender
        }
        else {
            $sender.FindForm()
        }

        if ($null -ne $targetForm -and -not $targetForm.IsDisposed) {
            $targetForm.Opacity = $WINDOW_OPACITY
        }
    }

    $form.Add_MouseEnter($mouseEnterAction)
    $form.Add_MouseLeave($mouseLeaveAction)
    $label.Add_MouseEnter($mouseEnterAction)
    $label.Add_MouseLeave($mouseLeaveAction)

    # フォームとラベル上の左クリック時だけドラッグ移動できるようにする
    $dragAction = {
        param($sender, $e)

        # 右クリックはコンテキストメニュー表示に使うためドラッグ処理しない
        if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Left) {
            return
        }

        $targetForm = if ($sender -is [System.Windows.Forms.Form]) {
            $sender
        }
        else {
            $sender.FindForm()
        }

        if ($null -eq $targetForm -or $targetForm.IsDisposed -or -not $targetForm.IsHandleCreated) {
            return
        }

        [NativeMethods]::ReleaseCapture() | Out-Null
        [NativeMethods]::SendMessage($targetForm.Handle, 0xA1, 0x2, 0) | Out-Null
    }
    $form.Add_MouseDown($dragAction)
    $label.Add_MouseDown($dragAction)

    # 表示を更新するタイマー
    $timer = New-Object Windows.Forms.Timer
    $timer.Interval = [Math]::Max(1, [int]$script:UPDATE_INTERVAL_SEC) * 1000

    return @{
        Form = $form
        Label = $label
        Timer = $timer
    }
}

function Update-Widget {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Widget
    )

    $data = Get-WidgetData
    $Widget.Label.Text = "$($data.Text1)`r`n$($data.Text2)`r`n$($data.Text3)"
}

function Apply-WidgetConfig {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Widget
    )

    Read-WidgetConfig -CONFIG_PATH $CONFIG_PATH

    if ($null -ne $Widget.Form -and -not $Widget.Form.IsDisposed) {
        $opacity = [Math]::Min(1.0, [Math]::Max(0.0, [double]$script:WINDOW_OPACITY))
        $Widget.Form.Opacity = $opacity

        $colorName = if ([string]::IsNullOrWhiteSpace($script:BACKGROUND_COLOR)) {
            $defaultConfig.UiBackgroundColor
        }
        else {
            $script:BACKGROUND_COLOR
        }

        try {
            $Widget.Form.BackColor = ConvertTo-WidgetColor -ColorValue $colorName
        }
        catch {
            $Widget.Form.BackColor = ConvertTo-WidgetColor -ColorValue $defaultConfig.UiBackgroundColor
        }
    }

    if ($null -ne $Widget.Timer) {
        $newInterval = [Math]::Max(1, [int]$script:UPDATE_INTERVAL_SEC) * 1000
        if ($Widget.Timer.Interval -ne $newInterval) {
            $Widget.Timer.Stop()
            $Widget.Timer.Interval = $newInterval
            $Widget.Timer.Start()
        }
    }
}

function Get-WidgetConfigForEditing {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CONFIG_PATH
    )

    if (Test-Path -LiteralPath $CONFIG_PATH) {
        try {
            $config = Get-Content -LiteralPath $CONFIG_PATH -Encoding UTF8 -Raw |
                ConvertFrom-Json -ErrorAction Stop
        }
        catch {
            throw "設定ファイルを読み込めません: $($_.Exception.Message)"
        }
    }
    else {
        $config = [pscustomobject]@{}
    }

    foreach ($key in $defaultConfig.Keys) {
        if ($null -eq $config.PSObject.Properties[$key]) {
            $config | Add-Member -NotePropertyName $key -NotePropertyValue $defaultConfig[$key]
        }
    }

    return $config
}

function Save-WidgetSettings {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$State
    )

    $stateConfig = $State.Config
    $opacityControl = $State.OpacityControl
    $opacityRange = $State.OpacityRange
    $opacity = $opacityRange.Min +
        (($opacityRange.Max - $opacityRange.Min) * $opacityControl.Value / $opacityControl.Maximum)
    $stateConfig.UiWindowOpacity = [Math]::Round($opacity, 3)

    $updateInterval = 0
    if (-not [int]::TryParse($State.UpdateIntervalControl.Text, [ref]$updateInterval) -or
        $updateInterval -lt 1) {
        throw "更新間隔は1以上の整数で入力してください。"
    }
    $stateConfig.UiUpdateIntervalSec = $updateInterval
    $stateConfig.UiBackgroundColor = $State.SelectedColor

    foreach ($editor in $State.CustomEditors) {
        $value = 0.0
        if (-not [double]::TryParse(
                $editor.Control.Text,
                [System.Globalization.NumberStyles]::Float,
                [System.Globalization.CultureInfo]::InvariantCulture,
                [ref]$value
            ) -or [double]::IsNaN($value) -or [double]::IsInfinity($value)) {
            throw "$($editor.Title) は数値で入力してください。"
        }

        if ($value -lt $editor.Min -or $value -gt $editor.Max) {
            throw "$($editor.Title) は $($editor.Min) ～ $($editor.Max) の範囲で入力してください。"
        }

        $currentValue = $stateConfig.($editor.Key)
        if ($currentValue -is [int] -or $currentValue -is [long]) {
            $stateConfig.($editor.Key) = [long]$value
        }
        else {
            $stateConfig.($editor.Key) = $value
        }
    }

    try {
        $json = ConvertTo-Json -InputObject $stateConfig -Depth 20
        Set-Content -LiteralPath $State.ConfigPath -Value $json -Encoding UTF8
    }
    catch {
        throw "設定ファイルを保存できません: $($_.Exception.Message)"
    }
}

function Show-WidgetSettings {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CONFIG_PATH
    )

    try {
        $config = Get-WidgetConfigForEditing -CONFIG_PATH $CONFIG_PATH
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show(
            $_.Exception.Message, "設定エラー",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
        return
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "$script:WIDGET_NAME の設定"
    $form.StartPosition = "CenterScreen"
    $form.Size = New-Object System.Drawing.Size(560, 320)
    $form.MinimumSize = New-Object System.Drawing.Size(520, 220)
    $form.FormBorderStyle = "Sizable"
    $form.MaximizeBox = $false

    $scrollPanel = New-Object System.Windows.Forms.Panel
    $scrollPanel.Dock = "Fill"
    $scrollPanel.AutoScroll = $true
    $form.Controls.Add($scrollPanel)

    $layout = New-Object System.Windows.Forms.TableLayoutPanel
    $layout.Dock = "Top"
    $layout.AutoSize = $true
    $layout.ColumnCount = 2
    $layout.Padding = New-Object System.Windows.Forms.Padding(12)
    $layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle(
        [System.Windows.Forms.SizeType]::Absolute, 190
    )))
    $layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle(
        [System.Windows.Forms.SizeType]::Percent, 100
    )))
    $scrollPanel.Controls.Add($layout)
    $rowHeight = 42

    $state = @{
        Config = $config
        ConfigPath = $CONFIG_PATH
        CustomEditors = @()
        SelectedColor = [string]$config.UiBackgroundColor
    }
    $form.Tag = $state

    $addRow = {
        param($Title, $Control, $Unit)

        $row = $layout.RowCount
        $layout.RowCount++
        $layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle(
            [System.Windows.Forms.SizeType]::Absolute, $rowHeight
        )))

        $titleLabel = New-Object System.Windows.Forms.Label
        $titleLabel.Text = $Title
        $titleLabel.Dock = "Fill"
        $titleLabel.TextAlign = "MiddleLeft"
        $layout.Controls.Add($titleLabel, 0, $row)

        if ($Unit) {
            $panel = New-Object System.Windows.Forms.FlowLayoutPanel
            $panel.Dock = "Fill"
            $panel.WrapContents = $false
            $panel.Controls.Add($Control)
            $unitLabel = New-Object System.Windows.Forms.Label
            $unitLabel.Text = $Unit
            $unitLabel.AutoSize = $true
            $unitLabel.Margin = New-Object System.Windows.Forms.Padding(5, 7, 0, 0)
            $panel.Controls.Add($unitLabel)
            $layout.Controls.Add($panel, 1, $row)
        }
        else {
            $Control.Dock = "Fill"
            $layout.Controls.Add($Control, 1, $row)
        }
    }.GetNewClosure()

    $colorButton = New-Object System.Windows.Forms.Button
    $colorButton.Text = $state.SelectedColor
    $colorButton.BackColor = ConvertTo-WidgetColor -ColorValue $state.SelectedColor
    $colorButton.Add_Click({
        $dialog = New-Object System.Windows.Forms.ColorDialog
        $dialog.FullOpen = $true
        $dialog.Color = ConvertTo-WidgetColor -ColorValue $form.Tag.SelectedColor
        if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
            $form.Tag.SelectedColor = "#{0:X2}{1:X2}{2:X2}" -f `
                $dialog.Color.R, $dialog.Color.G, $dialog.Color.B
            $colorButton.Text = $form.Tag.SelectedColor
            $colorButton.BackColor = $dialog.Color
        }
    }.GetNewClosure())
    & $addRow "背景色" $colorButton $null

    $opacitySliderConfig = $config.PSObject.Properties["UiWindowOpacity_Slider"]
    $opacityMin = 0.1
    $opacityMax = 1.0
    if ($null -ne $opacitySliderConfig) {
        $opacityMin = [double]$opacitySliderConfig.Value.min
        $opacityMax = [double]$opacitySliderConfig.Value.max
    }
    if ($opacityMin -ge $opacityMax -or $opacityMin -lt 0 -or $opacityMax -gt 1) {
        throw "UiWindowOpacity_Slider の範囲設定が不正です。"
    }
    $opacityTrackBar = New-Object System.Windows.Forms.TrackBar
    $opacityTrackBar.Minimum = 0
    $opacityTrackBar.Maximum = 1000
    $opacityTrackBar.TickFrequency = 100
    $opacityTrackBar.AutoSize = $false
    $opacityTrackBar.Height = 35
    $opacityTrackBar.Width = 245
    $opacityRatio = ([double]$config.UiWindowOpacity - $opacityMin) / ($opacityMax - $opacityMin)
    $opacityTrackBar.Value = [Math]::Min(1000, [Math]::Max(0, [int][Math]::Round($opacityRatio * 1000)))
    $state.OpacityControl = $opacityTrackBar
    $state.OpacityRange = @{ Min = $opacityMin; Max = $opacityMax }

    $opacityPanel = New-Object System.Windows.Forms.FlowLayoutPanel
    $opacityPanel.Dock = "Fill"
    $opacityPanel.WrapContents = $false
    $opacityPanel.Controls.Add($opacityTrackBar)
    $opacityValueLabel = New-Object System.Windows.Forms.Label
    $opacityValueLabel.Width = 65
    $opacityValueLabel.Height = 35
    $opacityValueLabel.TextAlign = "MiddleLeft"
    $opacityPanel.Controls.Add($opacityValueLabel)
    $updateOpacityValue = {
        $value = $opacityMin +
            (($opacityMax - $opacityMin) * $opacityTrackBar.Value / $opacityTrackBar.Maximum)
        $opacityValueLabel.Text = "{0:F1}%" -f ($value * 100)
    }.GetNewClosure()
    $opacityTrackBar.Add_ValueChanged($updateOpacityValue)
    & $updateOpacityValue
    & $addRow "不透明度" $opacityPanel $null

    $intervalInput = New-Object System.Windows.Forms.TextBox
    $intervalInput.Text = [string]$config.UiUpdateIntervalSec
    $intervalInput.Width = 100
    $state.UpdateIntervalControl = $intervalInput
    & $addRow "更新間隔" $intervalInput "秒"

    $reservedKeys = @(
        "UiBackgroundColor", "UiWindowOpacity", "UiUpdateIntervalSec",
        "UiWindowOpacity_Slider", "UiBackgroundColor_Reference"
    )
    foreach ($property in $config.PSObject.Properties) {
        $key = $property.Name
        if ($reservedKeys -contains $key -or $key.EndsWith("_CustomStyle") -or
            $key.EndsWith("_Slider") -or $key.EndsWith("_Reference")) {
            continue
        }

        $styleProperty = $config.PSObject.Properties["${key}_CustomStyle"]
        if ($null -eq $styleProperty) {
            continue
        }

        $style = $styleProperty.Value
        $numericInput = New-Object System.Windows.Forms.TextBox
        $numericInput.Text = [string]$property.Value
        $numericInput.Width = 100
        & $addRow ([string]$style.title) $numericInput ([string]$style.unittext)
        $state.CustomEditors += @{
            Key = $key
            Title = [string]$style.title
            Min = [double]$style.min
            Max = [double]$style.max
            Control = $numericInput
        }
    }

    $buttons = New-Object System.Windows.Forms.TableLayoutPanel
    $buttons.Dock = "Bottom"
    $buttons.Height = 48
    $buttons.ColumnCount = 3
    $buttons.RowCount = 1
    $buttons.Padding = New-Object System.Windows.Forms.Padding(8)
    $buttons.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle(
        [System.Windows.Forms.SizeType]::Percent, 100
    )))
    $buttons.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle(
        [System.Windows.Forms.SizeType]::Absolute, 100
    )))
    $buttons.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle(
        [System.Windows.Forms.SizeType]::Absolute, 90
    )))
    $form.Controls.Add($buttons)
    $buttons.BringToFront()

    $saveButton = New-Object System.Windows.Forms.Button
    $saveButton.Text = "保存"
    $saveButton.Width = 80
    $saveButton.Add_Click({
        try {
            Save-WidgetSettings -State $form.Tag
            $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $form.Close()
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show(
                $_.Exception.Message, "設定エラー",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
        }
    }.GetNewClosure())
    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = "キャンセル"
    $cancelButton.Width = 90
    $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel

    $directEditButton = New-Object System.Windows.Forms.Button
    $directEditButton.Text = "(高度な設定) 設定ファイルを直接編集する"
    $directEditButton.AutoSize = $true
    $directEditButton.Anchor = [System.Windows.Forms.AnchorStyles]::Left
    $directEditButton.Add_Click({
        $form.Tag.OpenDirectEdit = $true
        $form.Close()
    }.GetNewClosure())
    $buttons.Controls.Add($directEditButton, 0, 0)
    $cancelButton.Dock = "Fill"
    $buttons.Controls.Add($cancelButton, 1, 0)
    $saveButton.Dock = "Fill"
    $buttons.Controls.Add($saveButton, 2, 0)

    $form.AcceptButton = $saveButton
    $form.CancelButton = $cancelButton
    $preferredClientHeight = ($layout.RowCount * $rowHeight) +
        $layout.Padding.Vertical + $buttons.Height
    $maxClientHeight = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Height - 80
    $targetClientHeight = [Math]::Min($preferredClientHeight, $maxClientHeight)
    $form.ClientSize = New-Object System.Drawing.Size(
        $form.ClientSize.Width, $targetClientHeight
    )
    $null = $form.ShowDialog()

    if ($form.Tag.OpenDirectEdit) {
        Start-Process -FilePath "notepad.exe" -ArgumentList $CONFIG_PATH
    }
}

function Start-Widget {
    $widget = Initialize-WidgetWindow

    # 初回表示
    Apply-WidgetConfig -Widget $widget
    Update-Widget -Widget $widget

    # 一定時間ごとに表示を更新
    $widget.Timer.Add_Tick({
        Apply-WidgetConfig -Widget $widget
        Update-Widget -Widget $widget
    })

    # タイマー開始
    $widget.Timer.Start()

    # フォーム表示
    $null = $widget.Form.ShowDialog()
}

Start-Widget

