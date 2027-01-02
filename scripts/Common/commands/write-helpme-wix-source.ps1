# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Payload,
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Architecture
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../artifacts.ps1')
$payloadRoot = Resolve-HelpMeArtifactPath $Payload
$destinationPath = Resolve-HelpMeArtifactPath $Destination
$nodes = @(Get-ChildItem -LiteralPath $payloadRoot -Force -Recurse)
if ($nodes | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) {
    throw 'HelpMe installer payload paths must not be links or junctions.'
}

[xml]$source = '<Wix xmlns="http://wixtoolset.org/schemas/v4/wxs" />'
function Add-HelpMeWixElement {
    param([Xml.XmlElement]$Parent, [string]$Name, [hashtable]$Attributes = @{})
    $element = $Parent.OwnerDocument.CreateElement($Name, $Parent.NamespaceURI)
    foreach ($key in $Attributes.Keys) { $element.SetAttribute($key, [string]$Attributes[$key]) }
    [void]$Parent.AppendChild($element)
    return $element
}

function Get-HelpMeWixId {
    param([string]$Kind, [string]$RelativePath)
    $inputBytes = [Text.Encoding]::UTF8.GetBytes("$Architecture/$Kind/$($RelativePath.ToUpperInvariant())")
    return $Kind + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($inputBytes)).Substring(0, 32)
}

$upgradeCode = if ($Architecture -eq 'x64') { '825C41E0-0AC4-4FE4-85F5-C9BD04A8B145' } else { '44A842B6-5410-4949-9B35-47B2FF15B638' }
$package = Add-HelpMeWixElement $source.DocumentElement 'Package' @{
    Name = 'HelpMe'; Manufacturer = 'Umberto Giacobbi'; Version = $Version; UpgradeCode = $upgradeCode
    Scope = 'perUser'; Language = '1033'; InstallerVersion = '500'; Compressed = 'yes'
}
[void](Add-HelpMeWixElement $package 'Binary' @{
    Id = 'HelpMeSetupIcon'; SourceFile = (Join-Path $PSScriptRoot '../../../assets/HelpMe.ico')
})
[void](Add-HelpMeWixElement $package 'UIRef' @{ Id = 'HelpMeInstallerUI' })
$runtimeCheck = $source.CreateElement('netfx', 'DotNetCompatibilityCheck', 'http://wixtoolset.org/schemas/v4/wxs/netfx')
foreach ($entry in @{
    Property = 'HELPME_DOTNET_RESULT'; RuntimeType = 'core'; Platform = $Architecture
    Version = '10.0.0'; RollForward = 'latestMinor'
}.GetEnumerator()) { $runtimeCheck.SetAttribute($entry.Key, [string]$entry.Value) }
[void]$package.AppendChild($runtimeCheck)
[void](Add-HelpMeWixElement $package 'CustomAction' @{
    Id = 'HelpMeRequireRuntime'
    Error = "Install Microsoft .NET 10 Runtime for $Architecture from https://dotnet.microsoft.com/en-us/download/dotnet/10.0, then run setup again."
})
[void](Add-HelpMeWixElement $package 'CustomAction' @{
    Id = 'HelpMeStartApplication'; FileRef = (Get-HelpMeWixId 'F' 'hm.exe')
    ExeCommand = ''; Execute = 'immediate'; Return = 'asyncNoWait'
})
$executeSequence = Add-HelpMeWixElement $package 'InstallExecuteSequence'
[void](Add-HelpMeWixElement $executeSequence 'Custom' @{
    Action = 'HelpMeRequireRuntime'; After = 'LaunchConditions'
    Condition = 'NOT Installed AND NOT (HELPME_DOTNET_RESULT = "0")'
})
[void](Add-HelpMeWixElement $package 'MajorUpgrade' @{ DowngradeErrorMessage = 'A newer version of HelpMe is already installed.' })
[void](Add-HelpMeWixElement $package 'MediaTemplate' @{ EmbedCab = 'yes' })
[void](Add-HelpMeWixElement $package 'Property' @{ Id = 'ARPNOMODIFY'; Value = '1' })
$osBuild = Add-HelpMeWixElement $package 'Property' @{ Id = 'HELPME_WINDOWS_BUILD'; Secure = 'yes' }
[void](Add-HelpMeWixElement $osBuild 'RegistrySearch' @{
    Id = 'FindWindowsBuild'; Root = 'HKLM'; Key = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    Name = 'CurrentBuildNumber'; Type = 'raw'; Bitness = 'always64'
})
[void](Add-HelpMeWixElement $package 'Launch' @{
    Condition = 'Installed OR (VersionNT64 AND HELPME_WINDOWS_BUILD >= 22000)'
    Message = 'HelpMe requires Windows 11, build 22000 or later.'
})

$feature = Add-HelpMeWixElement $package 'Feature' @{ Id = 'Application'; Title = 'HelpMe'; Level = '1' }
$local = Add-HelpMeWixElement $package 'StandardDirectory' @{ Id = 'LocalAppDataFolder' }
$programs = Add-HelpMeWixElement $local 'Directory' @{ Id = 'UserPrograms'; Name = 'Programs' }
$install = Add-HelpMeWixElement $programs 'Directory' @{ Id = 'INSTALLFOLDER'; Name = "HelpMe-$Architecture" }
$directories = @{ '.' = $install }
$registryKey = "Software\UmbertoGiacobbi\HelpMe\Installer\$Architecture"

function Add-HelpMeInstallerComponent {
    param([Xml.XmlElement]$Directory, [string]$Kind, [string]$RelativePath)
    $id = Get-HelpMeWixId $Kind $RelativePath
    $guid = [guid]::ParseExact($id.Substring(1), 'N').ToString('D')
    $component = Add-HelpMeWixElement $Directory 'Component' @{ Id = $id; Guid = $guid; Bitness = 'always64' }
    [void](Add-HelpMeWixElement $component 'RegistryValue' @{
        Root = 'HKCU'; Key = $registryKey; Name = $id; Type = 'integer'; Value = '1'; KeyPath = 'yes'
    })
    [void](Add-HelpMeWixElement $feature 'ComponentRef' @{ Id = $id })
    return $component
}

foreach ($directory in @($nodes | Where-Object PSIsContainer | Sort-Object { $_.FullName.Length })) {
    $relative = [IO.Path]::GetRelativePath($payloadRoot, $directory.FullName)
    $parent = [IO.Path]::GetRelativePath($payloadRoot, $directory.Parent.FullName)
    $id = Get-HelpMeWixId 'D' $relative
    $directories[$relative] = Add-HelpMeWixElement $directories[$parent] 'Directory' @{ Id = $id; Name = $directory.Name }
}
foreach ($relative in $directories.Keys) {
    $component = Add-HelpMeInstallerComponent $directories[$relative] 'R' $relative
    [void](Add-HelpMeWixElement $component 'RemoveFolder' @{ Id = (Get-HelpMeWixId 'X' $relative); On = 'uninstall' })
}
foreach ($file in @($nodes | Where-Object { -not $_.PSIsContainer } | Sort-Object FullName)) {
    $relative = [IO.Path]::GetRelativePath($payloadRoot, $file.FullName)
    $parent = [IO.Path]::GetRelativePath($payloadRoot, $file.Directory.FullName)
    $component = Add-HelpMeInstallerComponent $directories[$parent] 'C' $relative
    [void](Add-HelpMeWixElement $component 'File' @{
        Id = (Get-HelpMeWixId 'F' $relative); Name = $file.Name; Source = $file.FullName; KeyPath = 'no'
    })
}
$pathComponent = Add-HelpMeInstallerComponent $install 'E' 'UserPath'
[void](Add-HelpMeWixElement $pathComponent 'Environment' @{
    Id = 'HelpMeUserPath'; Name = 'PATH'; Action = 'set'; Part = 'last'
    System = 'no'; Permanent = 'no'; Value = '[INSTALLFOLDER]'
})
$source.Save($destinationPath)
