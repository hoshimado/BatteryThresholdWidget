[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

$widgetRoot = Split-Path -Parent $PSScriptRoot
$sourceDirectory = Join-Path $widgetRoot "src"
$entryPath = Join-Path $sourceDirectory "BatteryThresholdWidget.ps1"
$modulePath = Join-Path $sourceDirectory "BatteryRuntimeLogic.psm1"
$versionPath = Join-Path $widgetRoot "version.json"
$outputDirectory = Join-Path $widgetRoot "dist"
$outputPath = Join-Path $outputDirectory "BatteryThresholdWidget-Exe.ps1"
$versionStartMarker = "# <BUILD:VERSION>"
$versionEndMarker = "# </BUILD:VERSION>"
$startMarker = "# <BUILD:INLINE BatteryRuntimeLogic.psm1>"
$endMarker = "# </BUILD:INLINE BatteryRuntimeLogic.psm1>"
$importStatement = 'Import-Module (Join-Path $MySelfDir "BatteryRuntimeLogic.psm1") -Force'

foreach ($path in @($entryPath, $modulePath, $versionPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required source file was not found: $path"
    }
}

$entryText = [System.IO.File]::ReadAllText($entryPath)
$moduleText = [System.IO.File]::ReadAllText($modulePath)
$versionInfo = Get-Content -LiteralPath $versionPath -Raw -Encoding UTF8 | ConvertFrom-Json
$widgetVersion = [string]$versionInfo.version
if ($widgetVersion -notmatch '^\d+\.\d+\.\d+$') {
    throw "The version in '$versionPath' must use the x.y.z format."
}

foreach ($marker in @($versionStartMarker, $versionEndMarker)) {
    $markerCount = [regex]::Matches(
        $entryText,
        [regex]::Escape($marker)
    ).Count
    if ($markerCount -ne 1) {
        throw "Expected exactly one '$marker' marker in '$entryPath'; found $markerCount."
    }
}

$versionStartIndex = $entryText.IndexOf($versionStartMarker, [System.StringComparison]::Ordinal)
$versionEndIndex = $entryText.IndexOf($versionEndMarker, [System.StringComparison]::Ordinal)
if ($versionEndIndex -le $versionStartIndex) {
    throw "The version markers are out of order in '$entryPath'."
}

$versionStartLineIndex = $entryText.LastIndexOf("`n", $versionStartIndex)
$versionStartLineIndex = if ($versionStartLineIndex -lt 0) { 0 } else { $versionStartLineIndex + 1 }
$versionEndAfterMarker = $versionEndIndex + $versionEndMarker.Length
if ($entryText.Substring($versionStartLineIndex, $versionStartIndex - $versionStartLineIndex).Trim().Length -ne 0) {
    throw "The version start marker must be on its own line in '$entryPath'."
}
if ($versionEndAfterMarker -lt $entryText.Length -and
    $entryText[$versionEndAfterMarker] -ne "`r" -and
    $entryText[$versionEndAfterMarker] -ne "`n") {
    throw "The version end marker must be on its own line in '$entryPath'."
}

$versionSetup = $entryText.Substring(
    $versionStartIndex + $versionStartMarker.Length,
    $versionEndIndex - ($versionStartIndex + $versionStartMarker.Length)
).Trim()
$versionSetup = [regex]::Replace($versionSetup, 'throw "[^"]*"', 'throw "<MESSAGE>"')
$expectedVersionSetup = @'
$versionFilePath = Join-Path (Split-Path -Parent $MySelfDir) "version.json"
if (-not (Test-Path -LiteralPath $versionFilePath -PathType Leaf)) {
    throw "<MESSAGE>"
}

$versionInfo = Get-Content -LiteralPath $versionFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($null -eq $versionInfo -or $versionInfo.version -notmatch '^\d+\.\d+\.\d+$') {
    throw "<MESSAGE>"
}
$script:WIDGET_VERSION = [string]$versionInfo.version
'@.Trim()
if ($versionSetup -cne $expectedVersionSetup) {
    throw "The marked version block must contain only the expected version-file loading code."
}

$entryText = $entryText.Substring(0, $versionStartLineIndex) +
    ('$script:WIDGET_VERSION = "' + $widgetVersion + '"') +
    $entryText.Substring($versionEndAfterMarker)

foreach ($marker in @($startMarker, $endMarker)) {
    $markerCount = [regex]::Matches(
        $entryText,
        [regex]::Escape($marker)
    ).Count
    if ($markerCount -ne 1) {
        throw "Expected exactly one '$marker' marker in '$entryPath'; found $markerCount."
    }
}

$startIndex = $entryText.IndexOf($startMarker, [System.StringComparison]::Ordinal)
$endIndex = $entryText.IndexOf($endMarker, [System.StringComparison]::Ordinal)
if ($endIndex -le $startIndex) {
    throw "The inline-module markers are out of order in '$entryPath'."
}

$startLineIndex = $entryText.LastIndexOf("`n", $startIndex)
$startLineIndex = if ($startLineIndex -lt 0) { 0 } else { $startLineIndex + 1 }
$endAfterMarker = $endIndex + $endMarker.Length

if ($entryText.Substring($startLineIndex, $startIndex - $startLineIndex).Trim().Length -ne 0) {
    throw "The start marker must be on its own line in '$entryPath'."
}
if ($endAfterMarker -lt $entryText.Length -and
    $entryText[$endAfterMarker] -ne "`r" -and
    $entryText[$endAfterMarker] -ne "`n") {
    throw "The end marker must be on its own line in '$entryPath'."
}

$importBlock = $entryText.Substring(
    $startIndex + $startMarker.Length,
    $endIndex - ($startIndex + $startMarker.Length)
).Trim()
if ($importBlock -cne $importStatement) {
    throw "The marked block must contain only the expected BatteryRuntimeLogic import statement."
}

$moduleTokens = $null
$moduleParseErrors = $null
$moduleAst = [System.Management.Automation.Language.Parser]::ParseInput(
    $moduleText,
    [ref]$moduleTokens,
    [ref]$moduleParseErrors
)
if ($moduleParseErrors.Count -gt 0) {
    $details = ($moduleParseErrors | ForEach-Object { $_.Message }) -join [Environment]::NewLine
    throw "Could not parse '$modulePath':$([Environment]::NewLine)$details"
}

$exportCommands = @($moduleAst.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.CommandAst] -and
    $node.GetCommandName() -eq "Export-ModuleMember"
}, $true))
if ($exportCommands.Count -ne 1) {
    throw "Expected exactly one Export-ModuleMember command in '$modulePath'; found $($exportCommands.Count)."
}

$exportExtent = $exportCommands[0].Extent
$moduleCode = $moduleText.Remove(
    $exportExtent.StartOffset,
    $exportExtent.EndOffset - $exportExtent.StartOffset
).TrimEnd("`r", "`n")

$prefix = $entryText.Substring(0, $startLineIndex)
$suffix = $entryText.Substring($endAfterMarker)
$mergedText = $prefix + $moduleCode + $suffix

$mergedTokens = $null
$mergedParseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput(
    $mergedText,
    [ref]$mergedTokens,
    [ref]$mergedParseErrors
)
if ($mergedParseErrors.Count -gt 0) {
    $details = ($mergedParseErrors | ForEach-Object { $_.Message }) -join [Environment]::NewLine
    throw "The generated script contains PowerShell syntax errors:$([Environment]::NewLine)$details"
}

if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
}

$utf8WithBom = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($outputPath, $mergedText, $utf8WithBom)

Write-Output "Generated merged script: $outputPath"
