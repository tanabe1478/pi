# Per-user setup for the official stable desktop package and local Pi server.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$server = Join-Path $env:LOCALAPPDATA 'Pi\install\bin\pi-roam.cmd'
$publisher = 'CN=Earendil Inc, O=Earendil Inc, L=Wilmington, S=Delaware, C=US'
$app = Get-AppxPackage -Name Earendil.PiRoam
if (!$app) {
    Write-Host 'Downloading Pi Roam for Windows...'
    $base = 'https://dl.earendil.com/pi-roam-windows/stable'
    $feed = New-Object System.Xml.XmlDocument
    $feed.XmlResolver = $null
    $feed.Load((Invoke-WebRequest "$base/Pi.appinstaller" -UseBasicParsing).RawContentStream)
    $uri = $feed.AppInstaller.MainBundle.Uri
    if ($uri -cnotmatch '^https://dl\.earendil\.com/pi-roam-windows/stable/files/Pi-Roam_[0-9.]+\.msixbundle$') {
        throw 'Unexpected desktop download address.'
    }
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
    $app = Get-AppxPackage -Name Earendil.PiRoam
}
if (!$app -or $app.Publisher -ne $publisher -or $app.Status -ne 'Ok') {
    throw 'Pi Roam package registration failed.'
}
if (!(Test-Path -LiteralPath $server)) {
    Write-Host 'Installing the local Pi Roam server from pi.dev...'
    $env:PI_ROAM_CHANNEL = 'stable'
    $installer = Invoke-RestMethod 'https://pi.dev/roam/install.ps1' -MaximumRedirection 0
    & ([scriptblock]::Create($installer)) | Out-Null
    if (!(Test-Path -LiteralPath $server)) { throw 'Missing Pi Roam server launcher.' }
}

# Keep the shortcut independent of this checkout. Never store a private owner link.
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Pi Roam (Local).lnk'))
$link.TargetPath = "$PSHOME\powershell.exe"
$link.Arguments = '-NoProfile -Command "& (Join-Path $env:LOCALAPPDATA ''Pi\install\bin\pi-roam.cmd'') | Out-Null; if ($LASTEXITCODE) { Read-Host ''Pi failed to start. Press Enter''; exit 1 }; Start-Process explorer.exe shell:AppsFolder\' + $app.PackageFamilyName + '!Pi"'
$link.WindowStyle = 7
$link.IconLocation = "$($app.InstallLocation)\Pi.exe,0"
$link.Save()
Write-Host 'Opening Pi Roam (Local)...'
Start-Process $link.FullName
