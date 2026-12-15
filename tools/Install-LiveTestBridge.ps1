param(
    [Parameter(Mandatory)][string]$UE4SSRoot,
    [Parameter(Mandatory)][string]$ModName
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $UE4SSRoot).Path
if (!(Test-Path -LiteralPath (Join-Path $root "Mods/$ModName/Scripts") -PathType Container)) {
    throw "$ModName is missing from this UE4SS installation."
}
$modDir = Join-Path $root 'Mods/UEBridge'
if (Test-Path -LiteralPath $modDir) {
    throw 'UEBridge already exists. Review its settings before using it with this test.'
}

$revision = 'b7dd1450088d510e767fcd5276cc87980340acac'
$source = "https://raw.githubusercontent.com/littleRabbit94/ue4ss-bridge/$revision"
$scripts = New-Item -ItemType Directory -Path (Join-Path $modDir 'Scripts')
foreach ($file in 'main.lua', 'json.lua', 'settings.lua') {
    Invoke-WebRequest -Uri "$source/ue4ss/UEBridge/scripts/$file" -OutFile (Join-Path $scripts.FullName $file)
}
Invoke-WebRequest -Uri "$source/LICENSE" -OutFile (Join-Path $modDir 'LICENSE.txt')

$main = Join-Path $scripts.FullName 'main.lua'
$code = Get-Content -LiteralPath $main -Raw
$original = 'local UE4SS_DIR = ue4ssDir()'
if (!$code.Contains($original)) { throw 'Unexpected UEBridge layout. The mod is disabled.' }
$fixed = @'
local UE4SS_DIR = debug.getinfo(1, "S").source:gsub("^@", ""):gsub(string.char(92), "/"):match("^(.+)/Mods/[^/]+/[^/]+/[^/]+$") or ue4ssDir()
'@
Set-Content -LiteralPath $main -Value $code.Replace($original, $fixed.TrimEnd()) -NoNewline -Encoding utf8
New-Item -ItemType File -Path (Join-Path $modDir 'enabled.txt') | Out-Null
Write-Output "UEBridge 1.2.0 installed at $modDir. It starts with the next full game launch."
