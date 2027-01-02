function Initialize-WidgetConfigFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,
        [Parameter(Mandatory = $true)]
        [string]$DefaultConfigPath
    )

    if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
        return
    }

    if (-not (Test-Path -LiteralPath $DefaultConfigPath -PathType Leaf)) {
        return
    }

    $temporaryPath = Join-Path (Split-Path -Parent $ConfigPath) (
        [System.IO.Path]::GetFileName($ConfigPath) + "." +
        [guid]::NewGuid().ToString("N") + ".tmp"
    )

    try {
        [System.IO.File]::Copy($DefaultConfigPath, $temporaryPath, $false)
        try {
            [System.IO.File]::Move($temporaryPath, $ConfigPath)
        }
        catch [System.IO.IOException] {
            if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
                return
            }

            throw
        }
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath -PathType Leaf) {
            Remove-Item -LiteralPath $temporaryPath -Force
        }
    }
}

function Get-WidgetRuntimeData {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [int]$BatteryHistoryCount
    )

    $runtimeData = @{
        WindowX = $null
        WindowY = $null
        MinutesPerPercentHistory = @()
    }

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $runtimeData
    }

    try {
        $document = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -eq $document -or
            $document -isnot [System.Management.Automation.PSCustomObject]) {
            return $runtimeData
        }

        foreach ($coordinateName in @("WindowX", "WindowY")) {
            $coordinateProperty = $document.PSObject.Properties[$coordinateName]
            if ($null -eq $coordinateProperty) {
                continue
            }

            $coordinate = ConvertTo-FiniteNumber $coordinateProperty.Value
            if ($null -ne $coordinate -and
                $coordinate -eq [Math]::Truncate($coordinate) -and
                $coordinate -ge [int]::MinValue -and
                $coordinate -le [int]::MaxValue) {
                $runtimeData[$coordinateName] = [int]$coordinate
            }
        }

        if ($BatteryHistoryCount -le 0) {
            return $runtimeData
        }

        $historyProperty = $document.PSObject.Properties["MinutesPerPercentHistory"]
        if ($null -eq $historyProperty -or
            $historyProperty.Value -isnot [System.Array]) {
            return $runtimeData
        }

        $validHistory = @(
            foreach ($value in @($historyProperty.Value)) {
                $number = ConvertTo-FiniteNumber $value
                if ($null -ne $number -and $number -gt 0) {
                    $number
                }
            }
        )
        if ($validHistory.Count -gt $BatteryHistoryCount) {
            $validHistory = @($validHistory | Select-Object -Last $BatteryHistoryCount)
        }
        $runtimeData.MinutesPerPercentHistory = $validHistory
    }
    catch {
        return @{
            WindowX = $null
            WindowY = $null
            MinutesPerPercentHistory = @()
        }
    }

    return $runtimeData
}

function Save-WidgetRuntimeData {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [int]$WindowX,
        [Parameter(Mandatory = $true)]
        [int]$WindowY,
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$MinutesPerPercentHistory
    )

    $document = @{
        WindowX = $WindowX
        WindowY = $WindowY
        MinutesPerPercentHistory = @($MinutesPerPercentHistory)
    }
    $json = ConvertTo-Json -InputObject $document -Depth 4
    $temporaryPath = Join-Path (Split-Path -Parent $Path) (
        [System.IO.Path]::GetFileName($Path) + "." +
        [guid]::NewGuid().ToString("N") + ".tmp"
    )
    $backupPath = Join-Path (Split-Path -Parent $Path) (
        [System.IO.Path]::GetFileName($Path) + "." +
        [guid]::NewGuid().ToString("N") + ".bak"
    )

    try {
        [System.IO.File]::WriteAllText(
            $temporaryPath,
            $json,
            (New-Object System.Text.UTF8Encoding($false))
        )
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            [System.IO.File]::Replace($temporaryPath, $Path, $backupPath)
        }
        else {
            [System.IO.File]::Move($temporaryPath, $Path)
        }
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath -PathType Leaf) {
            Remove-Item -LiteralPath $temporaryPath -Force
        }
        if (Test-Path -LiteralPath $backupPath -PathType Leaf) {
            Remove-Item -LiteralPath $backupPath -Force
        }
    }
}

function Get-WidgetWindowLocation {
    param(
        [object]$SavedX,
        [object]$SavedY,
        [int]$Width,
        [int]$Height,
        [System.Drawing.Rectangle[]]$WorkingAreas
    )

    $x = ConvertTo-FiniteNumber $SavedX
    $y = ConvertTo-FiniteNumber $SavedY
    if ($null -eq $x -or $null -eq $y -or
        $x -ne [Math]::Truncate($x) -or $y -ne [Math]::Truncate($y) -or
        $x -lt [int]::MinValue -or $x -gt [int]::MaxValue -or
        $y -lt [int]::MinValue -or $y -gt [int]::MaxValue) {
        return New-Object System.Drawing.Point(0, 0)
    }

    if ($WorkingAreas.Count -eq 0) {
        return New-Object System.Drawing.Point([int]$x, [int]$y)
    }

    $bestPoint = $null
    $bestDistance = [double]::PositiveInfinity
    foreach ($area in $WorkingAreas) {
        $maxX = [Math]::Max($area.Left, $area.Right - $Width)
        $maxY = [Math]::Max($area.Top, $area.Bottom - $Height)
        $candidateX = [Math]::Min([Math]::Max([int]$x, $area.Left), $maxX)
        $candidateY = [Math]::Min([Math]::Max([int]$y, $area.Top), $maxY)
        $distanceX = [double]$candidateX - [double]$x
        $distanceY = [double]$candidateY - [double]$y
        $distance = ($distanceX * $distanceX) + ($distanceY * $distanceY)

        if ($distance -lt $bestDistance) {
            $bestDistance = $distance
            $bestPoint = New-Object System.Drawing.Point($candidateX, $candidateY)
        }
    }

    return $bestPoint
}

function New-BatteryRuntimeState {
    return @{
        RemainingMinutes = $null
        LastUnbiasedTime = $null
        LastSampleUnbiasedTime = $null
        MinutesPerPercentHistory = @()
        LastObservedPercent = $null
        IsEstimateRecalculationPending = $false
        IsDischarging = $false
        IsInitialized = $false
    }
}

function ConvertTo-FiniteNumber {
    param([object]$Value)

    $number = 0.0
    if ($null -eq $Value -or -not [double]::TryParse([string]$Value, [ref]$number)) {
        return $null
    }

    if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) {
        return $null
    }

    return $number
}

function Get-BatteryRuntimeStatus {
    param(
        [bool]$BatteryPresent,
        [string]$PowerLineStatus,
        [int]$BatteryChargeStatus,
        [object]$BatteryPercent
    )

    if (-not $BatteryPresent) {
        return "Missing"
    }

    $percent = ConvertTo-FiniteNumber $BatteryPercent
    if ($null -eq $percent -or $percent -lt 0 -or $percent -gt 100) {
        return "Unknown"
    }

    if (($BatteryChargeStatus -band 128) -ne 0 -or $BatteryChargeStatus -eq 255) {
        return "Unknown"
    }

    if ($PowerLineStatus -eq "Offline") {
        return "Discharging"
    }

    if ($PowerLineStatus -ne "Online") {
        return "Unknown"
    }

    if (($BatteryChargeStatus -band 8) -ne 0) {
        return "Charging"
    }

    if ($percent -ge 100) {
        return "FullyCharged"
    }

    return "AcConnected"
}

function Get-BatteryRuntimeMedian {
    param([double[]]$Values)

    $sortedValues = @($Values | Sort-Object)
    if ($sortedValues.Count -eq 0) {
        return $null
    }

    $middleIndex = [int][Math]::Floor($sortedValues.Count / 2)
    if ($sortedValues.Count % 2 -eq 0) {
        return ($sortedValues[$middleIndex - 1] + $sortedValues[$middleIndex]) / 2.0
    }

    return $sortedValues[$middleIndex]
}

function Reset-BatteryRuntimeState {
    param([hashtable]$State)

    $State.RemainingMinutes = $null
    $State.LastUnbiasedTime = $null
    $State.LastSampleUnbiasedTime = $null
    $State.LastObservedPercent = $null
    $State.IsEstimateRecalculationPending = $false
    $State.IsDischarging = $false
    $State.IsInitialized = $false
}

function Set-BatteryRuntimeEstimate {
    param(
        [hashtable]$State,
        [object]$Percent,
        [int]$Threshold,
        [int]$BatteryHistoryCount
    )

    $validPercent = ConvertTo-FiniteNumber $Percent
    if ($BatteryHistoryCount -le 0 -or $null -eq $validPercent) {
        $State.RemainingMinutes = $null
        return
    }

    if ($validPercent -le $Threshold) {
        $State.RemainingMinutes = 0.0
        return
    }

    $median = Get-BatteryRuntimeMedian -Values ([double[]]$State.MinutesPerPercentHistory)
    if ($null -eq $median) {
        $State.RemainingMinutes = $null
        return
    }

    $State.RemainingMinutes = [Math]::Max(
        0.0,
        ($validPercent - $Threshold) * $median
    )
}

function Add-BatteryRuntimeSample {
    param(
        [hashtable]$State,
        [object]$Percent,
        [object]$EstimatedRunTime,
        [int]$Threshold,
        [int]$BatteryHistoryCount,
        [switch]$RecalculateEstimate
    )

    if ($BatteryHistoryCount -le 0) {
        $State.MinutesPerPercentHistory = @()
        $State.RemainingMinutes = $null
        return
    }

    $validPercent = ConvertTo-FiniteNumber $Percent
    $validRunTime = ConvertTo-FiniteNumber $EstimatedRunTime
    # Win32_Battery does not document sentinel values; reject these suspicious values defensively.
    if ($null -ne $validPercent -and $validPercent -gt 0 -and
        $validPercent -le 100 -and $null -ne $validRunTime -and
        $validRunTime -gt 0 -and $validRunTime -ne 71582788 -and
        $validRunTime -ne 4294967295) {
        $State.MinutesPerPercentHistory = @($State.MinutesPerPercentHistory) +
            @($validRunTime / $validPercent)

        if ($State.MinutesPerPercentHistory.Count -gt $BatteryHistoryCount) {
            $State.MinutesPerPercentHistory = @(
                $State.MinutesPerPercentHistory | Select-Object -Last $BatteryHistoryCount
            )
        }
    }

    if ($RecalculateEstimate) {
        Set-BatteryRuntimeEstimate -State $State -Percent $Percent `
            -Threshold $Threshold -BatteryHistoryCount $BatteryHistoryCount
    }
}

function Update-BatteryRuntime {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$State,
        [Parameter(Mandatory = $true)]
        [ValidateSet("Discharging", "Charging", "AcConnected", "FullyCharged", "Unknown", "Missing")]
        [string]$Status,
        [object]$BatteryPercent,
        [object]$EstimatedRunTime,
        [object]$CurrentUnbiasedTime,
        [int]$Threshold = 30,
        [int]$BatteryHistoryCount = 11,
        [UInt64]$SampleIntervalTicks = 600000000
    )

    if ($Status -eq "Charging" -or $Status -eq "AcConnected" -or
        $Status -eq "FullyCharged") {
        Reset-BatteryRuntimeState -State $State
        return $State
    }

    if ($BatteryHistoryCount -le 0) {
        $State.MinutesPerPercentHistory = @()
        $State.RemainingMinutes = $null
        $State.LastObservedPercent = $null
        $State.IsEstimateRecalculationPending = $false
        $State.IsInitialized = $false
        if ($Status -eq "Discharging") {
            $State.IsDischarging = $true
            $State.LastObservedPercent = ConvertTo-FiniteNumber $BatteryPercent
        }
        $State.LastUnbiasedTime = $CurrentUnbiasedTime
        $State.LastSampleUnbiasedTime = $CurrentUnbiasedTime
        return $State
    }

    if ($Status -eq "Discharging") {
        if (-not $State.IsDischarging -or -not $State.IsInitialized) {
            $State.RemainingMinutes = $null
            $State.IsDischarging = $true
            $State.IsInitialized = $true
            $State.LastObservedPercent = ConvertTo-FiniteNumber $BatteryPercent
            $State.IsEstimateRecalculationPending = $false
            $State.LastUnbiasedTime = $CurrentUnbiasedTime
            $State.LastSampleUnbiasedTime = $CurrentUnbiasedTime
            Add-BatteryRuntimeSample -State $State -Percent $BatteryPercent `
                -EstimatedRunTime $EstimatedRunTime -Threshold $Threshold `
                -BatteryHistoryCount $BatteryHistoryCount -RecalculateEstimate
            return $State
        }
    }
    elseif (-not $State.IsDischarging) {
        return $State
    }

    if ($Status -eq "Discharging") {
        $validPercent = ConvertTo-FiniteNumber $BatteryPercent
        if ($null -ne $validPercent) {
            if ($null -ne $State.LastObservedPercent -and
                $validPercent -ne [double]$State.LastObservedPercent) {
                $State.IsEstimateRecalculationPending = $true
            }
            $State.LastObservedPercent = $validPercent
        }
    }

    if ($null -eq $CurrentUnbiasedTime) {
        $State.LastUnbiasedTime = $null
        $State.LastSampleUnbiasedTime = $null
        return $State
    }

    if ($null -eq $State.LastUnbiasedTime) {
        $State.LastUnbiasedTime = $CurrentUnbiasedTime
        if ($null -eq $State.LastSampleUnbiasedTime) {
            $State.LastSampleUnbiasedTime = $CurrentUnbiasedTime
        }
        return $State
    }

    $currentTime = [UInt64]$CurrentUnbiasedTime
    $lastTime = [UInt64]$State.LastUnbiasedTime
    if ($currentTime -lt $lastTime) {
        Write-Warning "The unbiased interrupt-time counter moved backwards; skipped decrement."
        $State.LastUnbiasedTime = $currentTime
        $State.LastSampleUnbiasedTime = $currentTime
        return $State
    }

    $elapsedTicks = [double]($currentTime - $lastTime)
    if ($null -ne $State.RemainingMinutes) {
        $elapsedMinutes = $elapsedTicks / 10000000.0 / 60.0
        $State.RemainingMinutes = [Math]::Max(
            0.0,
            [double]$State.RemainingMinutes - $elapsedMinutes
        )
    }
    $State.LastUnbiasedTime = $currentTime

    if ($Status -eq "Discharging") {
        $validPercent = ConvertTo-FiniteNumber $BatteryPercent
        if ($null -ne $validPercent) {
            if ($BatteryHistoryCount -gt 0 -and $validPercent -le $Threshold) {
                $State.RemainingMinutes = 0.0
            }
        }

        if ($null -ne $State.LastSampleUnbiasedTime -and
            $currentTime -ge [UInt64]$State.LastSampleUnbiasedTime) {
            $sampleElapsedTicks = [double](
                $currentTime - [UInt64]$State.LastSampleUnbiasedTime
            )

            if ($sampleElapsedTicks -ge [double]$SampleIntervalTicks) {
                Add-BatteryRuntimeSample -State $State -Percent $BatteryPercent `
                    -EstimatedRunTime $EstimatedRunTime -Threshold $Threshold `
                    -BatteryHistoryCount $BatteryHistoryCount `
                    -RecalculateEstimate:(
                        $State.IsEstimateRecalculationPending -or
                        $null -eq $State.RemainingMinutes
                    )
                $State.IsEstimateRecalculationPending = $false
                $State.LastSampleUnbiasedTime = $currentTime
            }
        }
    }

    return $State
}

Export-ModuleMember -Function Initialize-WidgetConfigFile, Get-WidgetRuntimeData, `
    Save-WidgetRuntimeData, Get-WidgetWindowLocation, New-BatteryRuntimeState, `
    Get-BatteryRuntimeStatus, Update-BatteryRuntime
