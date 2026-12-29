# Regression check for teardown on launch failure. No installed app or MSI required.
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path "$PSScriptRoot/../..").Path
$Before = Get-Location
$Benchmark = $env:MDVU_BENCHMARK_RUNS
$Smoke = $env:MDVU_GUI_SMOKE
$Scratch = Join-Path ([IO.Path]::GetTempPath()) ("mdvu-runner-" + [Guid]::NewGuid())
New-Item -ItemType Directory -Path $Scratch | Out-Null
try {
    Set-Location $Root
    $Sentinel = Join-Path $Scratch 'portable/sentinel.txt'
    New-Item -ItemType Directory -Path (Split-Path $Sentinel) | Out-Null
    Set-Content -LiteralPath $Sentinel -Value 'existing'
    $Invalid = Join-Path $Scratch 'invalid.exe'
    Set-Content -LiteralPath $Invalid -Value 'not executable'
    $env:MDVU_BENCHMARK_RUNS = '23'
    $env:MDVU_GUI_SMOKE = 'off'
    foreach ($Name in 'startup','gui','system') {
        $Script = (Resolve-Path "scripts/test-windows-$Name.ps1").Path
        $Params = @{Exe = $Invalid}
        if ($Name -ne 'gui') { $Params.Output = $Scratch }
        if ($Name -eq 'system') {
            $Params.Exe = Join-Path $Scratch 'missing.exe'
            $Params.SkipUI = $true
            $Params.FixtureFilter = 'test-onescreen.md'
        }
        try { & $Script @Params } catch {
            Write-Host "Expected $Name launch failure" $_.Exception.Message
            continue
        }
        throw "Unexpected success for $Name"
    }
    if ((Get-Content -LiteralPath $Sentinel) -ne 'existing') { throw 'Existing portable file changed' }
    if ($env:MDVU_BENCHMARK_RUNS -ne '23') { throw 'Lost benchmark setting' }
    if ($env:MDVU_GUI_SMOKE -ne 'off') { throw 'Lost smoke setting' }
    if (Get-ChildItem -LiteralPath $Scratch -Filter 'portable-*') { throw 'Leaked private portable directory' }
} finally {
    $env:MDVU_BENCHMARK_RUNS = $Benchmark
    $env:MDVU_GUI_SMOKE = $Smoke
    Set-Location $Before
    Remove-Item -LiteralPath $Scratch -Recurse -Force
}
