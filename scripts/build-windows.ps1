# Build and package script for MDVu Windows Release (.zip, .msi, Scoop, WinGet, Chocolatey)
param(
    [string]$Configuration = "release"
)

$ErrorActionPreference = "Stop"
Set-Location (Split-Path $PSScriptRoot -Parent)

Write-Host "==> Building MDVu Windows ($Configuration)..." -ForegroundColor Cyan

$Target = $env:CARGO_BUILD_TARGET
if (-not $Target) { $Target = ((rustc -vV | Select-String '^host: ').Line -replace '^host: ', '').Trim() }
if ($Target -notin @('x86_64-pc-windows-msvc', 'x86_64-pc-windows-gnu')) {
    throw "Windows x64 packaging requires an x86_64 Windows target, got $Target"
}
$DynamicLoader = $Target -eq 'x86_64-pc-windows-gnu'
$BuildArgs = @('build', '--locked', '--target', $Target, '--message-format=json-render-diagnostics', '-p', 'mdvu-windows', '--bin', 'mdvu')
if ($Configuration -eq "release") { $BuildArgs += @('--release', '--config', 'scripts/windows-release.toml') }
$PreviousErrorAction = $ErrorActionPreference
$PreviousFlags = $env:RUSTFLAGS
try {
    if (-not $DynamicLoader) {
        # An explicit target keeps CRT flags off host build scripts and proc macros.
        $env:RUSTFLAGS = "$PreviousFlags -C target-feature=+crt-static".Trim()
    }
    # Windows PowerShell 5 treats redirected native stderr as ErrorRecords.
    # Cargo writes successful progress there; its exit code determines failure.
    $ErrorActionPreference = 'Continue'
    $BuildMessages = & cargo @BuildArgs
    $BuildExitCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $PreviousErrorAction
    $env:RUSTFLAGS = $PreviousFlags
}
if ($BuildExitCode -ne 0) { throw "cargo build failed with exit code $BuildExitCode" }
$ExeSource = $BuildMessages | ForEach-Object { $_ | ConvertFrom-Json } |
    Where-Object { $_.reason -eq 'compiler-artifact' -and $_.target.name -eq 'mdvu' -and $_.executable } |
    Select-Object -Last 1 -ExpandProperty executable
if (-not $ExeSource -or -not (Test-Path $ExeSource)) { throw 'Cargo did not return the built mdvu executable' }

$DistDir = "dist/windows"
if (Test-Path $DistDir) {
    # Old versions created disposable browser data beside the EXE. A release
    # directory contains deliverables only; current profiles use LocalAppData.
    Get-ChildItem -Path $DistDir -Directory -Filter '*.WebView2' | Remove-Item -Recurse -Force
    Get-ChildItem -Path $DistDir -File | Remove-Item -Force
}
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

if ($ExeSource) {
    Copy-Item $ExeSource (Join-Path $DistDir "mdvu.exe") -Force
    $ExeSize = (Get-Item (Join-Path $DistDir "mdvu.exe")).Length
    Write-Host "  [OK] Copied $ExeSource -> mdvu.exe ($([math]::Round($ExeSize / 1MB, 2)) MB standalone)" -ForegroundColor Green
} else {
    throw "Binary mdvu.exe not found in target directories"
}

# webview2-com-sys links WebView2LoaderStatic on MSVC.
if ($DynamicLoader) {
    $LoaderDll = Get-ChildItem -Path (Join-Path (Split-Path $ExeSource -Parent) "build") -Recurse -Filter "WebView2Loader.dll" -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -like "*x64*WebView2Loader.dll" } |
        Select-Object -First 1
    if (-not $LoaderDll) { throw "WebView2Loader.dll is missing from the Cargo build output" }
    Copy-Item $LoaderDll.FullName (Join-Path $DistDir "WebView2Loader.dll") -Force
}

Copy-Item "README.md" (Join-Path $DistDir "README.txt") -Force
Copy-Item "LICENSE" (Join-Path $DistDir "LICENSE.txt") -Force

$Version = (Get-Content "version.txt").Trim()

# ---------------------------------------------------------------------------
# 1. Create Portable ZIP Archive
# ---------------------------------------------------------------------------
$ZipPath = "dist/mdvu-$Version-windows-x86_64.zip"
Write-Host "==> Creating portable release archive: $ZipPath" -ForegroundColor Cyan

$ArchiveNames = @('mdvu.exe','README.txt','LICENSE.txt')
if ($DynamicLoader) { $ArchiveNames += 'WebView2Loader.dll' }
$ArchiveFiles = $ArchiveNames | ForEach-Object { Get-Item (Join-Path $DistDir $_) }
# SDK DLLs can have a reproducible 1970 timestamp, outside ZIP's 1980..2107 range.
$ArchiveFiles | Where-Object { $_.LastWriteTime.Year -lt 1980 -or $_.LastWriteTime.Year -gt 2107 } |
    ForEach-Object { $_.LastWriteTime = [datetime]'1980-01-01' }
$ArchiveItems = $ArchiveFiles | Select-Object -ExpandProperty FullName
Compress-Archive -Path $ArchiveItems -DestinationPath $ZipPath -Force

$ZipHash = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLower()
# shasum on macOS treats the CR in CRLF as part of the filename.
Set-Content -LiteralPath "$ZipPath.sha256" -Encoding ascii -NoNewline -Value "$ZipHash  $(Split-Path $ZipPath -Leaf)`n"

# ---------------------------------------------------------------------------
# 2. Build Windows MSI Installer (WiX Toolset v7)
# ---------------------------------------------------------------------------
$MsiPath = "dist/mdvu-$Version-windows-x86_64.msi"
Write-Host "==> Building Windows MSI installer: $MsiPath" -ForegroundColor Cyan

# Verify the cached MSI and extract a fresh CLI and UI extension for this build.
# Administrative extraction does not install WiX or require a global .NET tool.
$WixCache = (New-Item -ItemType Directory -Force -Path 'target').FullName
$WixMsi = Join-Path $WixCache 'wix-cli-7.0.1-x64.msi'
$WixStage = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('mdvu-wix-' + [IO.Path]::GetRandomFileName()))).FullName
try {
    $WixInput = Join-Path $WixStage 'wix-cli-x64.msi'
    if (Test-Path -LiteralPath $WixMsi -PathType Leaf) {
        Copy-Item -LiteralPath $WixMsi -Destination $WixInput
    } else {
        Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/wixtoolset/wix/releases/download/v7.0.1/wix-cli-x64.msi' -OutFile $WixInput
    }
    if ((Get-FileHash $WixInput -Algorithm SHA256).Hash -ne '93673c89ab33b1fd3f07ad5e609b7cae694bd716b2914259b61a41c02303b64c') {
        throw 'WiX CLI download failed its SHA-256 integrity check'
    }
    if (-not (Test-Path -LiteralPath $WixMsi -PathType Leaf)) {
        Copy-Item -LiteralPath $WixInput -Destination $WixMsi
    }
    $WixRoot = Join-Path $WixStage 'extracted'
    $WixLog = Join-Path $WixCache 'wix-7.0.1-extract.log'
    $Extract = Start-Process msiexec.exe -ArgumentList "/a `"$WixInput`" /qn TARGETDIR=`"$WixRoot`" /L*v `"$WixLog`"" -Wait -PassThru
    if ($Extract.ExitCode -ne 0) { throw "WiX extraction failed: $($Extract.ExitCode). See $WixLog" }
    $WixExe = Join-Path $WixRoot 'PFiles64\WiX Toolset v7.0\bin\wix.exe'
    $WixUI = Join-Path $WixRoot 'CFiles64\WixToolset\extensions\WixToolset.UI.wixext\7.0.1\wixext7\WixToolset.UI.wixext.dll'
    (Get-Item $WixExe).VersionInfo.ProductVersion | Set-Content -Path "target/wix-version.txt"
    & $WixExe build -acceptEula wix7 -arch x64 -ext $WixUI -culture en-US -d "Version=$Version" -d "DistDir=$DistDir" -d "DynamicLoader=$DynamicLoader" -pdbtype none -o $MsiPath packaging/windows/mdvu.wxs
    if ($LASTEXITCODE -ne 0) { throw "WiX build failed with exit code $LASTEXITCODE" }
} finally {
    Remove-Item -LiteralPath $WixStage -Recurse -Force
}

$MsiHash = (Get-FileHash -Path $MsiPath -Algorithm SHA256).Hash.ToLower()
Set-Content -LiteralPath "$MsiPath.sha256" -Encoding ascii -NoNewline -Value "$MsiHash  $(Split-Path $MsiPath -Leaf)`n"

# ---------------------------------------------------------------------------
# 3. Generate Windows Package Manager Manifests (Scoop, WinGet, Chocolatey)
# ---------------------------------------------------------------------------
if (Test-Path "packaging/scoop/mdvu.json.template") {
    $ScoopContent = (Get-Content "packaging/scoop/mdvu.json.template" -Raw) `
        -replace "VERSION_PLACEHOLDER", $Version `
        -replace "SHA256_PLACEHOLDER", $ZipHash
    Set-Content -Path "dist/mdvu.json" -Value $ScoopContent -Encoding UTF8
    $Scoop = Get-Content "dist/mdvu.json" -Raw | ConvertFrom-Json
    $ExpectedUrl = "https://github.com/stpork/mdvu/releases/download/v$Version/$(Split-Path $ZipPath -Leaf)"
    if ($Scoop.version -ne $Version -or $Scoop.architecture.'64bit'.url -cne $ExpectedUrl -or $Scoop.architecture.'64bit'.hash -ne $ZipHash) {
        throw 'Scoop manifest does not describe the portable ZIP'
    }
}

if (Test-Path "packaging/winget/com.st.mdvu.yaml.template") {
    $WingetContent = (Get-Content "packaging/winget/com.st.mdvu.yaml.template" -Raw) `
        -replace "VERSION_PLACEHOLDER", $Version `
        -replace "MSI_SHA256_PLACEHOLDER", $MsiHash.ToUpperInvariant()
    $Manifest = "dist/com.st.mdvu.yaml"
    Set-Content -Path $Manifest -Value $WingetContent -Encoding utf8
    $Generated = [IO.File]::ReadAllText((Resolve-Path $Manifest)).Replace("`r", "")
    if ($Generated.Contains('_PLACEHOLDER') -or -not $Generated.Contains("PackageVersion: $Version`n")) {
        throw 'WinGet manifest version or template mismatch'
    }
    # WinGet singleton manifests allow exactly one installer. Scoop carries the ZIP.
    $Url = "https://github.com/stpork/mdvu/releases/download/v$Version/$(Split-Path $MsiPath -Leaf)"
    $Digest = $MsiHash.ToUpperInvariant()
    if ([regex]::Matches($Generated, '(?m)^    InstallerUrl:').Count -ne 1 -or
        -not $Generated.Contains("    InstallerUrl: $Url`n    InstallerSha256: $Digest`n")) {
        throw "WinGet manifest does not describe $MsiPath"
    }
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
        & winget.exe validate --manifest $Manifest
        if ($LASTEXITCODE -ne 0) { throw 'WinGet validation failed' }
    }
}

if (Test-Path "packaging/chocolatey/mdvu.nuspec.template") {
    New-Item -ItemType Directory -Force -Path "dist/chocolatey/tools" | Out-Null
    $NuspecContent = (Get-Content "packaging/chocolatey/mdvu.nuspec.template" -Raw) `
        -replace "VERSION_PLACEHOLDER", $Version
    Set-Content -Path "dist/chocolatey/mdvu.nuspec" -Value $NuspecContent -Encoding UTF8

    if (Test-Path "packaging/chocolatey/tools/chocolateyinstall.ps1.template") {
        $ChocoInstall = (Get-Content "packaging/chocolatey/tools/chocolateyinstall.ps1.template" -Raw) `
            -replace "VERSION_PLACEHOLDER", $Version `
            -replace "MSI_SHA256_PLACEHOLDER", $MsiHash
        Set-Content -Path "dist/chocolatey/tools/chocolateyinstall.ps1" -Value $ChocoInstall -Encoding UTF8
    }
}

Write-Host ""
Write-Host "==> Windows Release Build Complete (v$Version)!" -ForegroundColor Green
Write-Host "    ZIP Archive : $ZipPath ($ZipHash)"
Write-Host "    MSI Package : $MsiPath ($MsiHash)"
Write-Host "    Scoop       : dist/mdvu.json"
Write-Host "    WinGet      : dist/com.st.mdvu.yaml"
Write-Host "    Chocolatey  : dist/chocolatey/mdvu.nuspec"
