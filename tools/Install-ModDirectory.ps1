function Install-ModDirectory([string]$Source, [string]$Destination, [string[]]$Files,
                              [string]$PalworldDir, [string]$ModName, [switch]$Link, [switch]$PreserveConfig) {
    $mods = Join-Path $PalworldDir "Mods\NativeMods\UE4SS\Mods"
    foreach ($file in $Files) {
        if (-not (Test-Path -LiteralPath (Join-Path $Source $file) -PathType Leaf)) {
            throw "Missing distribution file: $Source/$file"
        }
    }
    $existing = Get-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue
    if ($existing -and ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        if ($Link -and $existing.LinkTarget -eq $Source) { return }
        $existing.Delete()
    } elseif ($existing -and $Link) {
        # Keep the original directory, including local edits, outside the mod loader's search path.
        $backup = Join-Path $PalworldDir ("$ModName-backup-" + [guid]::NewGuid())
        if (-not $existing.FullName.StartsWith([IO.Path]::GetFullPath($mods) + "\", [StringComparison]::OrdinalIgnoreCase)) {
            throw "Unexpected mod path: $Destination"
        }
        Move-Item -LiteralPath $existing.FullName -Destination $backup
        Write-Host "Previous copy backed up to $backup"
    }
    if ($Link) {
        New-Item -ItemType Junction -Path $Destination -Target $Source | Out-Null
    } else {
        foreach ($file in $Files) {
            $path = Join-Path $Destination $file
            if ($PreserveConfig -and $file -eq 'config.lua' -and (Test-Path -LiteralPath $path -PathType Leaf)) {
                continue
            }
            [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
            Copy-Item -LiteralPath (Join-Path $Source $file) -Destination $path -Force
        }
    }
    Write-Host "Deployed $Destination"
}
