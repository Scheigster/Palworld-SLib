[CmdletBinding()]
param(
    [string]$PalworldDir = "D:\SteamLibrary\steamapps\common\Palworld",
    [switch]$Link
)

$ErrorActionPreference = "Stop"
$PalworldDir = [IO.Path]::GetFullPath($PalworldDir, $PWD.Path)
$mods = Join-Path $PalworldDir "Mods\NativeMods\UE4SS\Mods"
if (-not (Test-Path -LiteralPath $mods -PathType Container)) { throw "Missing UE4SS Mods directory: $mods" }
$ModName = "SLib"
. (Join-Path $PSScriptRoot 'tools\Install-ModDirectory.ps1')
$options = @{ PalworldDir = $PalworldDir; ModName = $ModName; Link = $Link }
$modules = @(
    'color', 'context', 'i18n', 'journal', 'json', 'darn_menu', 'hud_toast', 'inventory',
    'inventory_cells', 'inventory_coordination', 'inventory_input', 'inventory_sections', 'inventory_view',
    'inventory_layout', 'item_transfer', 'session', 'pal_ui', 'sphere_stock', 'spheres', 'style', 'ue4ss_read',
    'gestures', 'input', 'hud', 'pal_controls', 'pal_picker', 'pal_status', 'pals', 'shortcuts', 'targets', 'version', 'widgets'
)
$runtime = @('main.lua')
$runtime += $modules | ForEach-Object { "$ModName/$_.lua" }
$target = Join-Path $mods $ModName
New-Item -ItemType Directory -Force -Path $target | Out-Null
Install-ModDirectory (Join-Path $PSScriptRoot "Scripts") (Join-Path $target "Scripts") $runtime @options
New-Item -ItemType File -Path (Join-Path $target "enabled.txt") -Force | Out-Null
