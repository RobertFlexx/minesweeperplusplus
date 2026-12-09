# Minesweeper++ installer for Windows (64-bit).
#
#   irm https://raw.githubusercontent.com/RobertFlexx/minesweeperplusplus/main/install.ps1 | iex
#
# Before running it you can set:
#   $env:MINESWEEPER_VERSION = 'v1.2.0'   install that release instead of the latest
#   $env:MINESWEEPER_UNINSTALL = '1'      remove the game (keeps saves)
#   $env:MINESWEEPER_PURGE = '1'          with UNINSTALL, also delete saves and online settings
#
# The game goes in %LOCALAPPDATA%\Programs\Minesweeper++ with Start Menu shortcuts.
# Everything runs inside one script block, so a partial download does nothing.

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $repo = 'RobertFlexx/minesweeperplusplus'
    $asset = 'minesweeper-plus-windows-x86_64.zip'
    $files = @('minesweeper.exe', 'minesweeper-online.exe', 'msnet.dll')
    $dir = Join-Path $env:LOCALAPPDATA 'Programs\Minesweeper++'
    $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Minesweeper++'
    $config = Join-Path $env:APPDATA 'minesweeper-plus'
    $base = if ($env:MINESWEEPER_BASE_URL) { $env:MINESWEEPER_BASE_URL } else { "https://github.com/$repo/releases" }

    if ($env:MINESWEEPER_UNINSTALL -eq '1') {
        foreach ($f in $files) { Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $dir $f) }
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $menu
        if ($env:MINESWEEPER_PURGE -eq '1') {
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $dir, $config
            Write-Host 'Removed Minesweeper++, its saves and online settings.'
        } else {
            Write-Host "Removed Minesweeper++. Saves remain in $dir."
        }
        return
    }

    if (-not [Environment]::Is64BitOperatingSystem) { throw 'Minesweeper++ needs 64-bit Windows.' }
    # Windows PowerShell 5.1 may default to older TLS versions.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $version = $env:MINESWEEPER_VERSION
    if ($version -and $version -notmatch '^v') { $version = "v$version" }
    $url = if ($version) { "$base/download/$version" } else { "$base/latest/download" }
    $label = if ($version) { $version } else { 'latest' }

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("minesweeper-" + [Guid]::NewGuid())
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        Write-Host "Downloading Minesweeper++ $label..."
        $zip = Join-Path $tmp $asset
        Invoke-WebRequest -UseBasicParsing -Uri "$url/$asset" -OutFile $zip

        $sums = Join-Path $tmp 'SHA256SUMS'
        $haveSums = $true
        try { Invoke-WebRequest -UseBasicParsing -Uri "$url/SHA256SUMS" -OutFile $sums } catch { $haveSums = $false }
        if ($haveSums) {
            $line = Get-Content $sums | Where-Object { ((($_ -split '\s+')[1]) -replace '^\*', '') -eq $asset } | Select-Object -First 1
            if (-not $line) { throw "SHA256SUMS has no entry for $asset." }
            $want = ($line -split '\s+')[0].ToLower()
            $got = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLower()
            if ($got -ne $want) { throw "Checksum mismatch for $asset; try again later." }
            Write-Host 'Checksum verified.'
        } else {
            Write-Warning 'This release publishes no checksums; relying on HTTPS alone.'
        }

        $unpacked = Join-Path $tmp 'x'
        Expand-Archive -Path $zip -DestinationPath $unpacked
        foreach ($f in $files) {
            if (-not (Test-Path (Join-Path $unpacked $f))) { throw "$f missing from $asset." }
        }
        if (Get-Process -Name 'minesweeper', 'minesweeper-online' -ErrorAction SilentlyContinue) {
            throw 'Close Minesweeper++ before installing.'
        }
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($f in $files) { Copy-Item -Force (Join-Path $unpacked $f) (Join-Path $dir $f) }
    } finally {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tmp
    }

    # The game keeps its save in its working directory, so shortcuts start in the game folder.
    New-Item -ItemType Directory -Force -Path $menu | Out-Null
    $shell = New-Object -ComObject WScript.Shell
    foreach ($s in @(@('Minesweeper++', 'minesweeper.exe'), @('Minesweeper++ Online', 'minesweeper-online.exe'))) {
        $link = $shell.CreateShortcut((Join-Path $menu ($s[0] + '.lnk')))
        $link.TargetPath = Join-Path $dir $s[1]
        $link.WorkingDirectory = $dir
        $link.Save()
    }
    Write-Host "Installed Minesweeper++ $label to $dir"
    Write-Host 'Start it from the Start Menu: Minesweeper++ or Minesweeper++ Online.'
}
