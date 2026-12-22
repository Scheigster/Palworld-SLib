#requires -Version 7.4.6
[CmdletBinding()]
param([switch]$Strict, [string]$IndexRoot, [Parameter(ValueFromRemainingArguments)][string[]]$Projects)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

function Install-QualityArchive($Url, $Hash, $Directory, $Entry) {
    $target = Join-Path $Directory $Entry
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        $archive = "$Directory.zip"
        Invoke-WebRequest -Uri $Url -OutFile $archive
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $Hash) {
            throw "SHA-256 mismatch for $Url"
        }
        Expand-Archive -LiteralPath $archive -DestinationPath $Directory -Force
    }
    return $target
}

Push-Location $(if ($env:QUALITY_ROOT) { $env:QUALITY_ROOT } else { Split-Path $PSScriptRoot })
try {
    if ((-not $IsWindows -and -not $IsLinux) -or [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
        throw 'Quality checks support Windows and Linux x64.'
    }
    $cache = New-Item -ItemType Directory -Force -Path .tmp/quality
    $platform = if ($IsWindows) { 'windows' } else { 'linux' }
    $hash = if ($IsWindows) {
        '137708771affeb81cafae6f16fdc34c8c180a9948f7fb1782379bc46edc43c50'
    } else {
        '0614b17b21f02f8ac6f39723c5a2f1920c3421ecefa4e5a79e0e7a871d821849'
    }
    $exe = if ($IsWindows) { 'stylua.exe' } else { 'stylua' }
    $stylua = Install-QualityArchive -Directory "$cache/stylua-2.7.0-$platform" -Entry $exe -Hash $hash `
        -Url "https://github.com/JohnnyMorganz/StyLua/releases/download/v2.7.0/stylua-$platform-x86_64.zip"
    if ($IsLinux) {
        chmod +x $stylua
        if ($LASTEXITCODE) { throw 'Cannot make StyLua executable.' }
    }
    $manifest = Install-QualityArchive -Directory "$cache/PSScriptAnalyzer-1.25.0" -Entry PSScriptAnalyzer.psd1 `
        -Hash '14e634c828eb98efb9f40b2918ba90f139ed5eccdf663a2a747736d996995d60' `
        -Url 'https://github.com/PowerShell/PSScriptAnalyzer/releases/download/1.25.0/PSScriptAnalyzer.1.25.0.nupkg'
    Import-Module $manifest -Force
    $venv = if ($IsWindows) { '.venv-dev/Scripts/python.exe' } else { '.venv-dev/bin/python' }
    if (!(Test-Path $venv) -and (Test-Path "../../$venv")) { $venv = "../../$venv" }
    $pythonExe = if (Test-Path -LiteralPath $venv) { (Resolve-Path $venv).Path } else { 'python' }
    $source = if ($IndexRoot) { $IndexRoot } else { $PWD.Path }
    $ruffPin = (Get-Content -LiteralPath (Join-Path $source requirements-dev.txt) | Where-Object { $_ -like 'ruff==*' }) -replace '==', ' '
    if ((& $pythonExe -m ruff --version) -ne $ruffPin) {
        throw 'Install the pinned tools with python -m pip install -r requirements-dev.txt'
    }

    if (-not $IndexRoot) {
        & $pythonExe tools/check_commit.py
        exit $LASTEXITCODE
    }
    Set-Location -LiteralPath $source
    $files = @(foreach ($project in $Projects) {
        Get-ChildItem -LiteralPath $project -Recurse -File -Force |
            Where-Object Extension -In '.lua','.py','.ps1','.psm1' |
            ForEach-Object { [IO.Path]::GetRelativePath($source, $_.FullName).Replace('\','/') } |
            Where-Object { $_ -notmatch '(^|/)(archive|vendor|Scripts/SLib/json.lua)(/|$)' }
    })
    if ($Projects -notcontains $source) {
        $files += 'tools/check_commit.py','tools/check_lua.py','tools/Test-Quality.ps1','.githooks/validate.py'
    }
    if (-not $files) { throw 'Cannot enumerate source files.' }
    $lua = $files -like '*.lua'
    $python = $files -like '*.py'
    $powershell = $files -match '\.ps(m)?1$'
    Write-Output "Checking $($lua.Count) Lua, $($python.Count) Python and $($powershell.Count) PowerShell files."
    & $stylua --check --output-format Summary @lua
    if ($LASTEXITCODE -notin 0, 1) { throw 'StyLua failed.' }
    $issues = $LASTEXITCODE -eq 1
    & $pythonExe -m ruff check --output-format concise @python
    if ($LASTEXITCODE -notin 0, 1) { throw 'Ruff failed.' }
    if ($LASTEXITCODE -eq 1) {
        $issues = $true
        & $pythonExe -m ruff check --select E9,F @python
        if ($LASTEXITCODE) { throw 'Blocking Python diagnostics.' }
    }
    & $pythonExe -m ruff format --check --output-format concise @python
    if ($LASTEXITCODE -notin 0, 1) { throw 'Ruff format failed.' }
    $issues = $issues -or $LASTEXITCODE -eq 1

    $results = @($powershell | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ })
    $known = [Collections.Generic.List[string]]::new()
    if (Test-Path tools/pssa-baseline.txt) {
        Get-Content tools/pssa-baseline.txt -Encoding utf8 | ForEach-Object { $known.Add($_) }
    }
    $results = @($results | Where-Object {
        $path = [IO.Path]::GetRelativePath($source, $_.ScriptPath).Replace('\','/')
        $line = (Get-Content -LiteralPath $_.ScriptPath)[$_.Line - 1].Trim()
        $_.Severity -eq 'Error' -or -not $known.Remove("$path | $($_.RuleName) | $line")
    })
    $results | Format-Table ScriptName, Line, Severity, RuleName, Message -Wrap
    if ($results.Severity -match 'Error') { throw 'Blocking PowerShell diagnostics.' }
    if ($issues -or $results.Count) {
        if ($Strict) { throw 'Resolve the reported diagnostics and formatting differences.' }
        Write-Warning 'Advisory findings remain. Use -Strict to fail on all findings.'
    }
    exit 0
} finally {
    Pop-Location
}
