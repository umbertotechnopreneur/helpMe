# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Architecture,
    [Parameter(Mandatory)][string]$WorkDirectory,
    [string]$OutputDirectory,
    [ValidatePattern('^[A-Fa-f0-9]{40}$')][string]$CertificateThumbprint,
    [string]$SdkBinDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Windows distribution packaging requires Windows.' }
. (Join-Path $PSScriptRoot '../artifacts.ps1')
. (Join-Path $PSScriptRoot '../bundled-skills.ps1')

$repository = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
$work = Resolve-HelpMeArtifactPath (Join-Path $WorkDirectory 'windows')
$output = Resolve-HelpMeArtifactPath $(if ($OutputDirectory) { $OutputDirectory } else { "artifacts/windows/$Architecture" })
$pathComparison = [StringComparison]::OrdinalIgnoreCase
if ($work.Equals($output, $pathComparison) -or $output.StartsWith($work + '\', $pathComparison) -or
    $work.StartsWith($output + '\', $pathComparison)) {
    throw 'Windows package output and working directories must be separate.'
}
if (Test-Path -LiteralPath $work) { throw 'Windows package working directory already exists.' }

$version = Get-HelpMeSourceVersion
$versionParts = $version.Split('.')
if ([long]$versionParts[0] -gt 255 -or [long]$versionParts[1] -gt 255 -or [long]$versionParts[2] -gt 65535) {
    throw 'The source version is outside the range supported by Windows Installer.'
}

$wix = (Get-Command wix -CommandType Application -ErrorAction Stop).Source
$wixVersion = & $wix --version
if ($LASTEXITCODE -ne 0 -or $wixVersion -notmatch '^5\.') { throw 'Windows MSI packaging requires WiX 5.' }

$officialThumbprint = $env:VIBEWARE_RELEASE_CERTIFICATE_THUMBPRINT
if ($officialThumbprint -notmatch '^[A-Fa-f0-9]{40}$') {
    throw 'Set VIBEWARE_RELEASE_CERTIFICATE_THUMBPRINT to the official Certum certificate thumbprint.'
}
if (-not $CertificateThumbprint) { $CertificateThumbprint = $officialThumbprint }
if ($CertificateThumbprint -ine $officialThumbprint) { throw 'Use the configured official Certum certificate.' }
$certificate = Get-Item -LiteralPath "Cert:\CurrentUser\My\$CertificateThumbprint"
if (-not $certificate.HasPrivateKey -or $certificate.Issuer -notmatch 'Certum' -or
    $certificate.Subject -notmatch '(?:^|,\s*)CN=Open Source Developer Umberto Giacobbi(?:,|$)' -or
    [DateTime]::Now -lt $certificate.NotBefore -or [DateTime]::Now -gt $certificate.NotAfter) {
    throw 'Connect the official Certum certificate with its private key before packaging.'
}

if (-not $SdkBinDirectory) {
    $sdkRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin'
    $sdkHost = if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') { 'arm64' } else { 'x64' }
    $sdk = Get-ChildItem -LiteralPath $sdkRoot -Directory | Where-Object {
        $_.Name -match '^10\.0\.\d+\.0$' -and (Test-Path -LiteralPath (Join-Path $_.FullName "$sdkHost/SignTool.exe"))
    } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
    if (-not $sdk) { throw 'Install the Windows SDK or supply the path to its SignTool directory.' }
    $SdkBinDirectory = Join-Path $sdk.FullName $sdkHost
}
$signTool = Join-Path $SdkBinDirectory 'SignTool.exe'
if (-not (Test-Path -LiteralPath $signTool -PathType Leaf)) { throw 'SignTool.exe is unavailable.' }

function Sign-HelpMeWindowsFile {
    param([Parameter(Mandatory)][string]$Path)
    & $signTool sign /fd SHA256 /s My /sha1 $CertificateThumbprint /tr http://time.certum.pl /td SHA256 $Path | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Could not sign $Path." }
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ine $CertificateThumbprint -or
        -not $signature.TimeStamperCertificate) {
        throw "The expected timestamped signature is missing from $Path."
    }
}

$project = Join-Path $repository 'HelpMe/HelpMe.csproj'
$runtime = "win-$Architecture"
$payload = Join-Path $work 'payload'
$build = Join-Path $work 'build'
$baseName = "HelpMe-win-$Architecture"
$stagedMsi = Join-Path $work "$baseName.msi"
$stagedZip = Join-Path $work "$baseName.zip"
[void][IO.Directory]::CreateDirectory($work)
try {
    & dotnet publish $project --configuration Release --runtime $runtime --self-contained false `
        --artifacts-path $build --output $payload -p:PublishSingleFile=false -p:RollForward=LatestMinor `
        -p:DebugType=None -p:DebugSymbols=false -p:UseSharedCompilation=false
    if ($LASTEXITCODE -ne 0) { throw "Windows publish failed for $runtime." }

    foreach ($file in @('hm.exe', 'hm.dll', 'hm.runtimeconfig.json', 'VibeWare.Licensing.dll')) {
        if (-not (Test-Path -LiteralPath (Join-Path $payload $file) -PathType Leaf)) { throw "Missing Windows payload file: $file." }
    }
    $dependency = Join-Path $repository 'Dependencies/VibeWare.Licensing/VibeWare.Licensing.dll'
    $payloadLibrary = Join-Path $payload 'VibeWare.Licensing.dll'
    if ((Get-FileHash -LiteralPath $payloadLibrary).Hash -ne (Get-FileHash -LiteralPath $dependency).Hash) {
        throw 'The published trial library does not match the repository dependency.'
    }
    & (Join-Path $PSScriptRoot 'export-third-party-notices.ps1') -Runtime $runtime -OutputDirectory $payload `
        -AssetsFile (Join-Path $build 'obj/HelpMe/project.assets.json')

    $executable = Join-Path $payload 'hm.exe'
    Add-Type -AssemblyName System.Reflection.Metadata
    $stream = [IO.File]::OpenRead($executable)
    try {
        $reader = [Reflection.PortableExecutable.PEReader]::new($stream)
        try {
            $machine = if ($Architecture -eq 'x64') { 'Amd64' } else { 'Arm64' }
            if ($reader.PEHeaders.CoffHeader.Machine.ToString() -ne $machine) {
                throw "hm.exe is not a Windows $Architecture executable."
            }
        } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }

    $skills = @(Get-BundledSkillFiles)
    $items = @(Get-ChildItem -LiteralPath $payload -Recurse -Force)
    foreach ($item in $items) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked payload item: $($item.Name)" }
        if ($item.PSIsContainer) { continue }
        $relative = [IO.Path]::GetRelativePath($payload, $item.FullName).Replace('\', '/')
        if ($item.Name -in @('desktop.ini', 'repos-icon.ico', 'folder-atlas.ico')) {
            Remove-Item -LiteralPath $item.FullName -Force
            continue
        }
        if ($item.Name -match '(?i)(?:^\.env(?:\.|$)|\.(?:db|sqlite|log|pfx|p12|pem|key)$)' -or
            ($relative.StartsWith('skills/', [StringComparison]::OrdinalIgnoreCase) -and $skills -cnotcontains $relative)) {
            throw "Unexpected direct distribution payload file: $relative"
        }
    }
    foreach ($skill in $skills) {
        if (-not (Test-Path -LiteralPath (Join-Path $payload $skill) -PathType Leaf)) { throw "Missing bundled skill: $skill" }
    }

    Sign-HelpMeWindowsFile $executable
    $wixSource = Join-Path $work 'HelpMe.wxs'
    & (Join-Path $PSScriptRoot 'write-helpme-wix-source.ps1') -Payload $payload -Destination $wixSource `
        -Version $version -Architecture $Architecture
    $wixUiSource = Join-Path $PSScriptRoot 'HelpMeInstallerUI.wxs'
    & $wix build $wixSource $wixUiSource -ext WixToolset.UI.wixext -ext WixToolset.Netfx.wixext `
        -arch $Architecture -pdbtype none -intermediateFolder (Join-Path $work 'wix') -o $stagedMsi | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'HelpMe MSI packaging failed.' }
    $installer = New-Object -ComObject WindowsInstaller.Installer
    $summary = $null
    try {
        $summary = $installer.SummaryInformation($stagedMsi, 0)
        if (($summary.Property(7) -split ';')[0] -ine $Architecture) { throw 'HelpMe MSI architecture does not match the payload.' }
    } finally {
        if ($summary) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($summary) }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($installer)
    }
    Sign-HelpMeWindowsFile $stagedMsi
    [IO.Compression.ZipFile]::CreateFromDirectory($payload, $stagedZip)

    $checksums = Join-Path $work "$baseName.sha256"
    Get-FileHash -LiteralPath @($stagedMsi, $stagedZip) -Algorithm SHA256 | ForEach-Object {
        '{0}  {1}' -f $_.Hash.ToLowerInvariant(), [IO.Path]::GetFileName($_.Path)
    } | Set-Content -LiteralPath $checksums -Encoding utf8
    [void][IO.Directory]::CreateDirectory($output)
    foreach ($file in @($stagedMsi, $stagedZip, $checksums)) {
        $destination = Join-Path $output ([IO.Path]::GetFileName($file))
        Assert-HelpMeNoLinks $destination
        [IO.File]::Move($file, $destination, $true)
        Write-Output $destination
    }
} finally {
    if (Test-Path -LiteralPath $build -PathType Container) {
        try {
            & dotnet clean $project --configuration Release --runtime $runtime --artifacts-path $build --output $payload --verbosity quiet
            if ($LASTEXITCODE -ne 0) { Write-Warning 'dotnet clean failed. Removing the isolated working directory.' }
        } finally { Remove-HelpMeArtifactPath $work }
    } else { Remove-HelpMeArtifactPath $work }
}
