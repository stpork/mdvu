# Regression check for teardown on launch failure. No installed app or MSI required.
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path "$PSScriptRoot/../..").Path
$Before = Get-Location
$Scratch = Join-Path ([IO.Path]::GetTempPath()) ("mdvu-runner-" + [Guid]::NewGuid())
$Expected = @{
    MDVU_BENCHMARK_RUNS = '23'
    MDVU_GUI_SMOKE = 'off'
    WEBVIEW2_USER_DATA_FOLDER = Join-Path $Scratch 'profile'
    MDVU_UI_SCRIPT = Join-Path $Scratch 'caller.js'
    MDVU_UI_RESULT_FILE = Join-Path $Scratch 'caller.json'
    WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--lang=en-US'
}
$Original = @{}
New-Item -ItemType Directory -Path $Scratch | Out-Null
try {
    Set-Location $Root
    $Sentinel = Join-Path $Scratch 'portable/sentinel.txt'
    New-Item -ItemType Directory -Path (Split-Path $Sentinel) | Out-Null
    Set-Content -LiteralPath $Sentinel -Value 'existing'
    $Invalid = Join-Path $Scratch 'invalid.exe'
    Set-Content -LiteralPath $Invalid -Value 'not executable'
    foreach ($Key in $Expected.Keys) {
        $Original[$Key] = [Environment]::GetEnvironmentVariable($Key)
        [Environment]::SetEnvironmentVariable($Key, $Expected[$Key])
    }
    foreach ($Name in 'startup','gui','system') {
        $Script = (Resolve-Path "scripts/test-windows-$Name.ps1").Path
        $Params = @{Exe = $Invalid}
        if ($Name -ne 'gui') { $Params.Output = $Scratch }
        if ($Name -eq 'system') {
            $Params.Exe = Join-Path $Scratch 'missing.exe'
            $Params.SkipUI = $true
            $Params.FixtureFilter = 'test-onescreen.md'
        }
        $Failed = $false
        try { & $Script @Params } catch {
            $Failed = $true
            Write-Host "Expected $Name launch failure" $_.Exception.Message
        }
        if (-not $Failed) { throw "Unexpected success for $Name" }
        foreach ($Key in $Expected.Keys) {
            if ([Environment]::GetEnvironmentVariable($Key) -cne $Expected[$Key]) {
                throw "$Name failed to restore $Key"
            }
        }
    }
    if ((Get-Content -LiteralPath $Sentinel) -ne 'existing') { throw 'Existing portable file changed' }
    if (Get-ChildItem -LiteralPath $Scratch -Filter 'portable-*') { throw 'Leaked private portable directory' }
} finally {
    foreach ($Key in $Original.Keys) {
        if ($null -eq $Original[$Key]) {
            Remove-Item -LiteralPath "Env:$Key" -ErrorAction SilentlyContinue
        } else {
            [Environment]::SetEnvironmentVariable($Key, $Original[$Key])
        }
    }
    Set-Location $Before
    Remove-Item -LiteralPath $Scratch -Recurse -Force
}
