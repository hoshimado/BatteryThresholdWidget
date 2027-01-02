$sourceDirectory = Join-Path (Split-Path $PSScriptRoot -Parent) "src"
$modulePath = Join-Path $sourceDirectory "BatteryWidgetCore.psm1"
Add-Type -AssemblyName System.Drawing
Import-Module $modulePath -Force

Describe "Get-BatteryRuntimeStatus" {
    It "distinguishes discharge, charging, AC idle, full, unknown, and missing" {
        (Get-BatteryRuntimeStatus -BatteryPresent $true -PowerLineStatus Offline `
            -BatteryChargeStatus 0 -BatteryPercent 75) | Should -Be "Discharging"
        (Get-BatteryRuntimeStatus -BatteryPresent $true -PowerLineStatus Online `
            -BatteryChargeStatus 8 -BatteryPercent 75) | Should -Be "Charging"
        (Get-BatteryRuntimeStatus -BatteryPresent $true -PowerLineStatus Online `
            -BatteryChargeStatus 0 -BatteryPercent 75) | Should -Be "AcConnected"
        (Get-BatteryRuntimeStatus -BatteryPresent $true -PowerLineStatus Online `
            -BatteryChargeStatus 0 -BatteryPercent 100) | Should -Be "FullyCharged"
        (Get-BatteryRuntimeStatus -BatteryPresent $true -PowerLineStatus Unknown `
            -BatteryChargeStatus 0 -BatteryPercent 75) | Should -Be "Unknown"
        (Get-BatteryRuntimeStatus -BatteryPresent $true -PowerLineStatus Online `
            -BatteryChargeStatus 255 -BatteryPercent 75) | Should -Be "Unknown"
        (Get-BatteryRuntimeStatus -BatteryPresent $true -PowerLineStatus Online `
            -BatteryChargeStatus 0 -BatteryPercent 101) | Should -Be "Unknown"
        (Get-BatteryRuntimeStatus -BatteryPresent $false -PowerLineStatus Unknown `
            -BatteryChargeStatus 255 -BatteryPercent $null) | Should -Be "Missing"
    }
}

Describe "Initialize-WidgetConfigFile" {
    BeforeEach {
        $script:configFixtureDirectory = Join-Path ([System.IO.Path]::GetTempPath()) (
            [guid]::NewGuid().ToString("N")
        )
        New-Item -ItemType Directory -Path $script:configFixtureDirectory | Out-Null
        $script:configFixturePath = Join-Path $script:configFixtureDirectory "config.json"
        $script:defaultConfigFixturePath = Join-Path $script:configFixtureDirectory "config.json.default"
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:configFixtureDirectory -PathType Container) {
            Remove-Item -LiteralPath $script:configFixtureDirectory -Recurse -Force
        }
    }

    It "creates a valid config from the default file when missing" {
        $defaultJson = '{"UiBackgroundColor":"LightYellow","UiWindowOpacity":0.5}'
        Set-Content -LiteralPath $script:defaultConfigFixturePath -Value $defaultJson -Encoding UTF8

        Initialize-WidgetConfigFile `
            -ConfigPath $script:configFixturePath `
            -DefaultConfigPath $script:defaultConfigFixturePath

        $createdConfig = Get-Content -LiteralPath $script:configFixturePath -Raw -Encoding UTF8 |
            ConvertFrom-Json
        $createdConfig.UiBackgroundColor | Should -Be "LightYellow"
        $createdConfig.UiWindowOpacity | Should -Be 0.5
    }

    It "preserves an existing config on repeated initialization" {
        $existingJson = '{"UiWindowOpacity":0.8}'
        $defaultJson = '{"UiWindowOpacity":0.5}'
        Set-Content -LiteralPath $script:configFixturePath -Value $existingJson -Encoding UTF8
        Set-Content -LiteralPath $script:defaultConfigFixturePath -Value $defaultJson -Encoding UTF8

        Initialize-WidgetConfigFile `
            -ConfigPath $script:configFixturePath `
            -DefaultConfigPath $script:defaultConfigFixturePath
        Initialize-WidgetConfigFile `
            -ConfigPath $script:configFixturePath `
            -DefaultConfigPath $script:defaultConfigFixturePath

        (Get-Content -LiteralPath $script:configFixturePath -Raw -Encoding UTF8).Trim() |
            Should -Be $existingJson
    }

    It "leaves config creation to the in-memory defaults when the default file is missing" {
        Initialize-WidgetConfigFile `
            -ConfigPath $script:configFixturePath `
            -DefaultConfigPath $script:defaultConfigFixturePath

        Test-Path -LiteralPath $script:configFixturePath | Should -Be $false
    }
}

Describe "Widget runtime data persistence" {
    BeforeEach {
        $script:runtimeFixtureDirectory = Join-Path ([System.IO.Path]::GetTempPath()) (
            [guid]::NewGuid().ToString("N")
        )
        New-Item -ItemType Directory -Path $script:runtimeFixtureDirectory | Out-Null
        $script:runtimeFixturePath = Join-Path $script:runtimeFixtureDirectory "runtime-state.json"
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:runtimeFixtureDirectory -PathType Container) {
            Remove-Item -LiteralPath $script:runtimeFixtureDirectory -Recurse -Force
        }
    }

    It "round-trips the window position and history" {
        Save-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -WindowX 120 -WindowY 240 -MinutesPerPercentHistory @(1.25, 2.5)

        $runtimeData = Get-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -BatteryHistoryCount 11

        $runtimeData.WindowX | Should -Be 120
        $runtimeData.WindowY | Should -Be 240
        $runtimeData.MinutesPerPercentHistory.Count | Should -Be 2
        $runtimeData.MinutesPerPercentHistory[0] | Should -Be 1.25
        $runtimeData.MinutesPerPercentHistory[1] | Should -Be 2.5
    }

    It "atomically replaces prior data and accepts an empty history" {
        Save-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -WindowX 120 -WindowY 240 -MinutesPerPercentHistory @(1.25)
        Save-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -WindowX 300 -WindowY 400 -MinutesPerPercentHistory @()

        $runtimeData = Get-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -BatteryHistoryCount 11

        $runtimeData.WindowX | Should -Be 300
        $runtimeData.WindowY | Should -Be 400
        $runtimeData.MinutesPerPercentHistory.Count | Should -Be 0
    }

    It "filters invalid samples and retains only the newest configured count" {
        Set-Content -LiteralPath $script:runtimeFixturePath -Encoding UTF8 -Value (
            '{"WindowX":10,"WindowY":20,"MinutesPerPercentHistory":' +
            '[1,0,-1,"invalid",null,2,3,4]}'
        )

        $runtimeData = Get-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -BatteryHistoryCount 2

        $runtimeData.MinutesPerPercentHistory.Count | Should -Be 2
        $runtimeData.MinutesPerPercentHistory[0] | Should -Be 3
        $runtimeData.MinutesPerPercentHistory[1] | Should -Be 4
    }

    It "starts with default runtime data when missing or corrupted" {
        $runtimeData = Get-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -BatteryHistoryCount 11
        $runtimeData.WindowX | Should -Be $null
        $runtimeData.WindowY | Should -Be $null
        $runtimeData.MinutesPerPercentHistory.Count | Should -Be 0

        Set-Content -LiteralPath $script:runtimeFixturePath -Encoding UTF8 -Value "{"
        $runtimeData = Get-WidgetRuntimeData -Path $script:runtimeFixturePath `
            -BatteryHistoryCount 11
        $runtimeData.WindowX | Should -Be $null
        $runtimeData.MinutesPerPercentHistory.Count | Should -Be 0
    }

    It "uses default coordinates for invalid positions and clamps saved positions into a display" {
        $workingArea = New-Object System.Drawing.Rectangle(0, 0, 800, 600)
        $defaultLocation = Get-WidgetWindowLocation -SavedX $null -SavedY 30 `
            -Width 140 -Height 75 -WorkingAreas @($workingArea)
        $defaultLocation.X | Should -Be 0
        $defaultLocation.Y | Should -Be 0

        $clampedLocation = Get-WidgetWindowLocation -SavedX 2000 -SavedY -500 `
            -Width 140 -Height 75 -WorkingAreas @($workingArea)
        $clampedLocation.X | Should -Be 660
        $clampedLocation.Y | Should -Be 0
    }
}

Describe "Update-BatteryRuntime" {
    BeforeEach {
        $script:state = New-BatteryRuntimeState
    }

    It "initializes from the OS estimate and subtracts unbiased elapsed time" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 -BatteryHistoryCount 21 | Out-Null

        $script:state.RemainingMinutes | Should -Be 75.0
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1300000000 `
            -Threshold 30 -BatteryHistoryCount 21 | Out-Null

        $script:state.RemainingMinutes | Should -Be 74.5
    }

    It "does not subtract time spent asleep when the unbiased counter did not advance" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null

        $script:state.RemainingMinutes | Should -Be 75.0
    }

    It "does not recalculate on periodic samples while the percentage is unchanged" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 100 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 -BatteryHistoryCount 1 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 100 -CurrentUnbiasedTime 1600000000 `
            -Threshold 30 -BatteryHistoryCount 1 | Out-Null

        $script:state.RemainingMinutes | Should -Be 61.5
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 200 -CurrentUnbiasedTime 2200000000 `
            -Threshold 30 -BatteryHistoryCount 1 | Out-Null

        $script:state.RemainingMinutes | Should -Be 60.5
        $script:state.MinutesPerPercentHistory[0] | Should -Be 2.5
    }

    It "recalculates once at the first periodic sample after a percentage change" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 100 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 -BatteryHistoryCount 1 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 79 -EstimatedRunTime 120 -CurrentUnbiasedTime 1300000000 `
            -Threshold 30 -BatteryHistoryCount 1 | Out-Null

        $script:state.RemainingMinutes | Should -Be 62.0
        $script:state.IsEstimateRecalculationPending | Should -Be $true

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 79 -EstimatedRunTime 120 -CurrentUnbiasedTime 1600000000 `
            -Threshold 30 -BatteryHistoryCount 1 | Out-Null

        $script:state.RemainingMinutes | Should -Be (49.0 * 120.0 / 79.0)
        $script:state.IsEstimateRecalculationPending | Should -Be $false

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 79 -EstimatedRunTime 200 -CurrentUnbiasedTime 2200000000 `
            -Threshold 30 -BatteryHistoryCount 1 | Out-Null

        $script:state.RemainingMinutes | Should -Be ((49.0 * 120.0 / 79.0) - 1.0)
        $script:state.MinutesPerPercentHistory[0] | Should -Be (200.0 / 79.0)
    }

    It "uses the median and keeps no more than BatteryHistoryCount samples" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 160 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 -BatteryHistoryCount 2 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 80 -CurrentUnbiasedTime 1600000000 `
            -Threshold 30 -BatteryHistoryCount 2 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 40 -CurrentUnbiasedTime 2200000000 `
            -Threshold 30 -BatteryHistoryCount 2 | Out-Null

        $script:state.MinutesPerPercentHistory.Count | Should -Be 2
        $script:state.RemainingMinutes | Should -Be 98.0
    }

    It "keeps the estimate unknown until a valid runtime sample arrives" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 0 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be $null

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1600000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 75.0
    }

    It "rejects negative and explicitly filtered runtime values" {
        foreach ($invalidRunTime in @(-1, 71582788, 4294967295)) {
            $state = New-BatteryRuntimeState
            Update-BatteryRuntime -State $state -Status Discharging `
                -BatteryPercent 80 -EstimatedRunTime $invalidRunTime `
                -CurrentUnbiasedTime 1000000000 -Threshold 30 | Out-Null

            $state.MinutesPerPercentHistory.Count | Should -Be 0
            $state.RemainingMinutes | Should -Be $null
        }
    }

    It "leaves the estimate unknown when BatteryHistoryCount is zero or negative" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 -BatteryHistoryCount 0 | Out-Null

        $script:state.RemainingMinutes | Should -Be $null
        $script:state.MinutesPerPercentHistory.Count | Should -Be 0

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 30 -EstimatedRunTime 120 -CurrentUnbiasedTime 1600000000 `
            -Threshold 30 -BatteryHistoryCount -1 | Out-Null

        $script:state.RemainingMinutes | Should -Be $null
    }

    It "also disables a retained estimate when BatteryHistoryCount becomes zero during missing data" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Missing `
            -CurrentUnbiasedTime 1600000000 -Threshold 30 -BatteryHistoryCount 0 | Out-Null

        $script:state.RemainingMinutes | Should -Be $null
        $script:state.MinutesPerPercentHistory.Count | Should -Be 0
    }

    It "returns zero at or below the target and never goes negative" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 30 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 0.0

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 30 -EstimatedRunTime 120 -CurrentUnbiasedTime 20000000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 0.0
    }

    It "sets the estimate to zero immediately when the percentage reaches the target" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 30 -EstimatedRunTime 120 -CurrentUnbiasedTime 1100000000 `
            -Threshold 30 | Out-Null

        $script:state.RemainingMinutes | Should -Be 0.0
        $script:state.IsEstimateRecalculationPending | Should -Be $true
    }

    It "preserves and continues the previous estimate when battery data is missing or unknown" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Missing `
            -CurrentUnbiasedTime 1600000000 -Threshold 30 | Out-Null

        $script:state.RemainingMinutes | Should -Be 74.0
        $script:state.MinutesPerPercentHistory.Count | Should -Be 1

        Update-BatteryRuntime -State $script:state -Status Unknown `
            -CurrentUnbiasedTime 2200000000 -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 73.0
    }

    It "holds the estimate after a failed or rolled-back counter and re-baselines" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime $null `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 75.0

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 5000000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 75.0

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 4000000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 75.0

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 4300000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 74.5
    }

    It "clears transient prediction state on charge and retains history for discharge" {
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 120 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 | Out-Null
        Update-BatteryRuntime -State $script:state -Status AcConnected `
            -BatteryPercent 80 -CurrentUnbiasedTime 1600000000 -Threshold 30 | Out-Null

        $script:state.RemainingMinutes | Should -Be $null
        $script:state.MinutesPerPercentHistory.Count | Should -Be 1

        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 80 -CurrentUnbiasedTime 2200000000 `
            -Threshold 30 | Out-Null
        $script:state.RemainingMinutes | Should -Be 62.5
    }

    It "uses restored history when reinitializing discharge after restart" {
        $script:state.MinutesPerPercentHistory = @(1.5, 2.0, 2.5)
        Update-BatteryRuntime -State $script:state -Status Discharging `
            -BatteryPercent 80 -EstimatedRunTime 0 -CurrentUnbiasedTime 1000000000 `
            -Threshold 30 -BatteryHistoryCount 3 | Out-Null

        $script:state.RemainingMinutes | Should -Be 100.0
        $script:state.MinutesPerPercentHistory.Count | Should -Be 3
    }
}
