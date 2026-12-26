# Per-user setup and launcher for official stable releases. Requires Windows PowerShell 5.1.
param([switch]$Launch, [switch]$CheckOnly, [switch]$NoLaunch)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Join-Path $env:LOCALAPPDATA 'Pi\install'
$server = Join-Path $root 'bin\pi-roam.cmd'
$publisher = 'CN=Earendil Inc, O=Earendil Inc, L=Wilmington, S=Delaware, C=US'
$shell = New-Object -ComObject WScript.Shell

function Get-DesktopRelease {
    $base = 'https://dl.earendil.com/pi-roam-windows/stable'
    $feed = New-Object System.Xml.XmlDocument
    $feed.XmlResolver = $null
    $feed.Load((Invoke-WebRequest "$base/Pi.appinstaller" -UseBasicParsing -TimeoutSec 6).RawContentStream)
    $uri = $feed.AppInstaller.MainBundle.Uri
    if ($uri -cnotmatch '^https://dl\.earendil\.com/pi-roam-windows/stable/files/Pi-Roam_[0-9.]+\.msixbundle$') {
        throw 'Unexpected desktop download address.'
    }
    return $feed.AppInstaller.MainBundle
}

function Install-Desktop($release) {
    $uri = $release.Uri
    $bundle = Join-Path $env:TEMP ("Pi-{0}.msixbundle" -f [guid]::NewGuid())
    try {
        Invoke-WebRequest $uri -UseBasicParsing -OutFile $bundle
        $signature = Get-AuthenticodeSignature -LiteralPath $bundle
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -ne $publisher) {
            throw 'Could not verify the Earendil package signature.'
        }
        Add-AppxPackage -Path $bundle
    } finally {
        Remove-Item -LiteralPath $bundle -ErrorAction SilentlyContinue
    }
}

function Install-Server {
    # Only run the reviewed installer, whose manifest selects and checks the release pieces.
    $response = Invoke-WebRequest 'https://pi.dev/roam/install.ps1' -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 30
    $bytes = $response.RawContentStream.ToArray()
    $hash = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes)).Replace('-', '')
    if ($hash -ne '89b51f7ac4cfd11588de6b1d7446bec62e475aa5d65a4e101160e15556d95a94') {
        throw 'The official installer changed. Review it before updating the launcher.'
    }
    $env:PI_ROAM_CHANNEL = 'stable'
    & ([scriptblock]::Create([Text.Encoding]::UTF8.GetString($bytes))) | Out-Null
    if (!(Test-Path -LiteralPath $server)) { throw 'Missing Pi Roam server launcher.' }
}

function Get-ServerBuild {
    if ([IO.File]::ReadAllText($server) -match '\\pi-roam\\([0-9]{12})"') { return [long]$Matches[1] }
    throw 'Not an official server installation.'
}

function Get-RunningBuild {
    $ErrorActionPreference = 'Continue'
    $status = (& $server status 2>$null) -join "`n"
    if ($status -match '(?m)^\s+pid\s+(\d+)\s*$') {
        $process = Get-Process -Id $Matches[1] -ErrorAction SilentlyContinue
        if ($process.Path -like "$root\pi-roam\*" -and $process.Path -match '\\pi-roam\\([0-9]{12})\\') {
            return [long]$Matches[1]
        }
    }
}

function Update-LocalPi($app) {
    $changes = @()
    $desktop = $null
    $restart = $false
    $upgrade = $false
    try {
        $release = Get-DesktopRelease
        if ([version]$release.Version -gt [version]$app.Version) {
            $desktop = $release
            $changes += "App: $($app.Version) -> $($release.Version)"
        }
    } catch { Write-Warning "Desktop check: $_" }
    try {
        $channel = Join-Path $root 'channel'
        if (!(Test-Path $channel) -or (Get-Content $channel -Raw) -match '^stable\b') {
            $installed = Get-ServerBuild
            $running = Get-RunningBuild
            $target = $installed
            try {
                $manifest = Invoke-RestMethod 'https://dl.earendil.com/pi-roam/stable/manifest.json' -TimeoutSec 6
                if ($manifest.format -ne 2 -or $manifest.build -notmatch '^[0-9]{12}$') { throw 'Invalid manifest.' }
                $target = [Math]::Max($installed, [long]$manifest.build)
            } catch { Write-Warning "Server feed: $_" }
            $upgrade = $target -gt $installed
            $restart = $running -and $target -gt $running
            if ($upgrade -or $restart) {
                $current = if ($running) { $running } else { $installed }
                $changes += "Server: $current -> $target"
            }
        }
    } catch { Write-Warning "Server check: $_" }
    if ($CheckOnly) { return $changes }
    if (!$changes.Count) { return }
    $message = ($changes -join "`n") + "`n`n公式安定版に更新しますか？"
    if ($restart) { $message += "`nローカルサーバーを再起動します。実行中の作業が中断されることがあります。" }
    $message += "`n「いいえ」で更新せずに開きます。"
    if ($shell.Popup($message, 0, 'Pi Roam - 更新の確認', 4+32+256) -ne 6) { return }
    if ($desktop) {
        $windows = @(Get-Process Pi -ErrorAction SilentlyContinue | Where-Object Path -eq "$($app.InstallLocation)\Pi.exe")
        foreach ($window in $windows) {
            if (!$window.CloseMainWindow() -or !$window.WaitForExit(10000)) { throw 'Close Pi Roam and retry.' }
        }
        Install-Desktop $desktop
    }
    if ($upgrade) { Install-Server }
    if ($restart -and (Get-ServerBuild) -gt $running) {
        & $server restart | Out-Null
        if ($LASTEXITCODE) { throw 'Server restart failed.' }
    }
}

$app = Get-AppxPackage -Name Earendil.PiRoam
if (!$Launch -and !$CheckOnly) {
    if (!$app) {
        Install-Desktop (Get-DesktopRelease)
        $app = Get-AppxPackage -Name Earendil.PiRoam
    }
    if (!(Test-Path -LiteralPath $server)) { Install-Server }
}
if (!$app -or $app.Publisher -ne $publisher -or $app.Status -ne 'Ok') { throw 'Invalid Pi Roam package.' }
if ($CheckOnly) { Update-LocalPi $app; return }
if (!$Launch) {
    $copy = Join-Path $root 'Launch-LocalPi.ps1'
    Copy-Item -LiteralPath $PSCommandPath -Destination $copy -Force
    $link = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Pi Roam (Local).lnk'))
    $link.TargetPath = "$PSHOME\powershell.exe"
    $link.Arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -File "' + $copy + '" -Launch'
    $link.WindowStyle = 7
    $link.IconLocation = "$($app.InstallLocation)\Pi.exe,0"
    $link.Save()
    if (!$NoLaunch) { Start-Process $link.FullName }
    return
}

$lock = New-Object Threading.Mutex($false, 'Local\PiRoamLocalStartup')
try {
    try { if (!$lock.WaitOne(0)) { return } } catch [Threading.AbandonedMutexException] {}
    try { Update-LocalPi $app } catch { [void]$shell.Popup("更新に失敗しました: $_", 0, 'Pi Roam', 48) }
    & $server | Out-Null
    if ($LASTEXITCODE) { throw 'The local server did not start.' }
    Start-Process explorer.exe "shell:AppsFolder\$($app.PackageFamilyName)!Pi"
} catch { [void]$shell.Popup("起動に失敗しました: $_", 0, 'Pi Roam', 16) }
finally { $lock.Dispose() }
