$ErrorActionPreference = "Stop"

$repository = "hoshimado/BatteryThresholdWidget"
$owner = "hoshimado"
$workflow = "battery-widget-build.yml"
$artifactName = "BatteryThresholdWidget"
$packageFiles = @(
    "BatteryThresholdWidget.exe",
    "config.json",
    "LICENSE",
    "README.md",
    "CONFIGURATION.md"
)

function Invoke-Git {
    param([string[]]$Arguments)

    $output = & git @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "git $($Arguments -join ' ') failed with exit code $LASTEXITCODE."
    }

    return $output
}

function Invoke-Gh {
    param([string[]]$Arguments)

    $output = & gh @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "gh $($Arguments -join ' ') failed with exit code $LASTEXITCODE."
    }

    return $output
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repositoryRoot
$temporaryDirectory = $null

try {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "Git is required."
    }
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw "GitHub CLI (gh) is required. Install it and authenticate with 'gh auth login'."
    }

    $branch = (Invoke-Git @("branch", "--show-current") | Select-Object -First 1).Trim()
    if ($branch -ne "main") {
        throw "Check out main before creating a release. Current branch: '$branch'."
    }

    $workingTree = Invoke-Git @("status", "--porcelain")
    if ($workingTree) {
        throw "The working tree must be clean. Commit or stash all changes before releasing."
    }

    Invoke-Git @("fetch", "--quiet", "origin", "main") | Out-Null
    $commit = (Invoke-Git @("rev-parse", "HEAD") | Select-Object -First 1).Trim()
    $originMain = (Invoke-Git @("rev-parse", "origin/main") | Select-Object -First 1).Trim()
    if ($commit -ne $originMain) {
        throw "HEAD must match the latest origin/main commit before releasing."
    }

    $authenticatedUser = (Invoke-Gh @("api", "user", "--jq", ".login") | Select-Object -First 1).Trim()
    $repositoryOwner = (Invoke-Gh @("api", "repos/$repository", "--jq", ".owner.login") | Select-Object -First 1).Trim()
    if ($repositoryOwner -ne $owner) {
        throw "The configured repository owner '$owner' does not match GitHub's owner '$repositoryOwner'."
    }
    if (-not [string]::Equals($authenticatedUser, $repositoryOwner, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Only the repository owner '$repositoryOwner' can run this release script. Authenticated as '$authenticatedUser'."
    }

    $versionPath = Join-Path $repositoryRoot "version.json"
    $versionInfo = Get-Content -LiteralPath $versionPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $version = [string]$versionInfo.version
    if ($version -notmatch '^\d+\.\d+\.\d+$') {
        throw "version.json must contain a version in x.y.z format."
    }
    $tag = "v$version"

    $notesPath = Join-Path $repositoryRoot "release-notes\$tag.md"
    if (-not (Test-Path -LiteralPath $notesPath -PathType Leaf)) {
        throw "Release notes are required at '$notesPath'. Copy release-notes\TEMPLATE.md and edit it first."
    }
    if ([string]::IsNullOrWhiteSpace((Get-Content -LiteralPath $notesPath -Raw -Encoding UTF8))) {
        throw "Release notes at '$notesPath' must not be empty."
    }

    $releases = Invoke-Gh @("release", "list", "--repo", $repository, "--limit", "1000", "--json", "tagName,isDraft")
    $existingReleases = @($releases | ConvertFrom-Json)
    if ($existingReleases | Where-Object { $_.tagName -eq $tag }) {
        throw "A GitHub Release for '$tag' already exists. Review or update it on GitHub instead of creating another."
    }

    $runsJson = Invoke-Gh @(
        "run", "list",
        "--repo", $repository,
        "--workflow", $workflow,
        "--commit", $commit,
        "--limit", "100",
        "--json", "databaseId,headSha,status,conclusion"
    )
    $runs = @($runsJson | ConvertFrom-Json)
    $successfulRun = $runs |
        Where-Object { $_.headSha -eq $commit -and $_.status -eq "completed" -and $_.conclusion -eq "success" } |
        Select-Object -First 1
    if (-not $successfulRun) {
        throw "No successful '$workflow' run was found for commit $commit."
    }

    $temporaryDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ("BatteryThresholdWidget-release-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $temporaryDirectory | Out-Null
    Invoke-Gh @(
        "run", "download", [string]$successfulRun.databaseId,
        "--repo", $repository,
        "--name", $artifactName,
        "--dir", $temporaryDirectory
    ) | Out-Null

    foreach ($file in $packageFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $temporaryDirectory $file) -PathType Leaf)) {
            throw "Build artifact is missing required package file '$file'."
        }
    }
    $unexpectedFiles = Get-ChildItem -LiteralPath $temporaryDirectory -File |
        Where-Object { $packageFiles -notcontains $_.Name }
    if ($unexpectedFiles) {
        throw "Build artifact contains unexpected files: $($unexpectedFiles.Name -join ', ')."
    }

    $distDirectory = Join-Path $repositoryRoot "dist"
    New-Item -ItemType Directory -Path $distDirectory -Force | Out-Null
    $zipPath = Join-Path $distDirectory "BatteryThresholdWidget-$tag.zip"
    if (Test-Path -LiteralPath $zipPath) {
        Remove-Item -LiteralPath $zipPath -Force
    }
    $pathsToPackage = $packageFiles | ForEach-Object { Join-Path $temporaryDirectory $_ }
    Compress-Archive -LiteralPath $pathsToPackage -DestinationPath $zipPath -CompressionLevel Optimal

    $remoteTagOutput = Invoke-Git @("ls-remote", "--tags", "origin", "refs/tags/$tag", "refs/tags/$tag^{}")
    $remoteTagLines = @($remoteTagOutput)
    $remoteTagCommit = $null
    foreach ($line in $remoteTagLines) {
        $parts = $line -split "`t"
        if ($parts.Count -eq 2) {
            if ($parts[1] -eq "refs/tags/$tag^{}") {
                $remoteTagCommit = $parts[0]
                break
            }
            if ($parts[1] -eq "refs/tags/$tag") {
                $remoteTagCommit = $parts[0]
            }
        }
    }
    if ($remoteTagCommit -and $remoteTagCommit -ne $commit) {
        throw "Remote tag '$tag' already points to another commit ($remoteTagCommit)."
    }

    $localTagExists = $false
    & git show-ref --verify --quiet "refs/tags/$tag"
    if ($LASTEXITCODE -eq 0) {
        $localTagExists = $true
    }
    elseif ($LASTEXITCODE -ne 1) {
        throw "Could not check whether local tag '$tag' exists."
    }

    if ($localTagExists) {
        $localTagCommit = (Invoke-Git @("rev-parse", "$tag^{commit}") | Select-Object -First 1).Trim()
        if ($localTagCommit -ne $commit) {
            throw "Local tag '$tag' already points to another commit ($localTagCommit)."
        }
    }

    if ($remoteTagCommit) {
        if (-not $localTagExists) {
            Invoke-Git @("fetch", "--quiet", "origin", "refs/tags/$tag:refs/tags/$tag") | Out-Null
        }
    }
    else {
        if (-not $localTagExists) {
            Invoke-Git @("tag", "-a", $tag, "-m", "BatteryThresholdWidget $tag", $commit) | Out-Null
        }
        Invoke-Git @("push", "origin", $tag) | Out-Null
    }

    Invoke-Gh @(
        "release", "create", $tag, $zipPath,
        "--repo", $repository,
        "--title", "BatteryThresholdWidget $tag",
        "--notes-file", $notesPath,
        "--draft",
        "--verify-tag"
    ) | Out-Null

    Write-Host "Draft Release created for $tag."
    Write-Host "Review and publish it at https://github.com/$repository/releases."
    Write-Host "Package: $zipPath"
}
finally {
    if ($temporaryDirectory -and (Test-Path -LiteralPath $temporaryDirectory)) {
        Remove-Item -LiteralPath $temporaryDirectory -Recurse -Force
    }
    Pop-Location
}
