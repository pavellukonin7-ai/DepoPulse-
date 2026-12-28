#requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Get-FileDigest([string]$Path, [string]$Algorithm = 'SHA256') {
    $hasher = [Security.Cryptography.HashAlgorithm]::Create($Algorithm)
    $stream = [IO.File]::OpenRead($Path)
    try { return ([BitConverter]::ToString($hasher.ComputeHash($stream))).Replace('-','').ToLowerInvariant() }
    finally { $stream.Dispose(); $hasher.Dispose() }
}
$directory = Join-Path $env:LOCALAPPDATA 'LogicPulse\DepoPulse\tools'
[IO.Directory]::CreateDirectory($directory) | Out-Null
$manifest = New-Object System.Xml.XmlDocument
$manifest.XmlResolver = $null
$manifest.LoadXml((Invoke-WebRequest -UseBasicParsing -TimeoutSec 40 -Uri 'https://dl.google.com/android/repository/repository2-1.xml').Content)
$package = $manifest.SelectSingleNode('//*[local-name()="remotePackage" and @path="build-tools;36.0.0"]')
if ($null -eq $package) { throw 'Official build-tools 36.0.0 metadata not found.' }
$archive = $package.SelectSingleNode('./*[local-name()="archives"]/*[local-name()="archive"][*[local-name()="host-os"]="windows"]/*[local-name()="complete"]')
if ($null -eq $archive) { throw 'Official Windows archive not found.' }
$name = $archive.SelectSingleNode('./*[local-name()="url"]').InnerText
if ($name -notmatch '^[A-Za-z0-9_.-]+\.zip$') { throw 'Unexpected SDK archive path.' }
$checksum = $archive.SelectSingleNode('./*[local-name()="checksum"]')
$kind = $checksum.GetAttribute('type').ToLowerInvariant()
if ($kind -eq '' -or $kind -eq 'sha1') { $algorithm = 'SHA1' }
elseif ($kind -eq 'sha256') { $algorithm = 'SHA256' }
else { throw 'Unsupported official archive checksum type.' }
$expected = $checksum.InnerText.Trim()
$zipPath = Join-Path $directory $name
if (-not (Test-Path -LiteralPath $zipPath) -or
    (Get-FileDigest $zipPath $algorithm) -ne $expected) {
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        & curl.exe --fail --location --silent --show-error --proto '=https' --tlsv1.2 --connect-timeout 15 --max-time 180 --retry 1 --output $zipPath ('https://dl.google.com/android/repository/' + $name)
        if ($LASTEXITCODE -ne 0) { throw 'Official SDK archive download failed.' }
    } else {
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 180 -Uri ('https://dl.google.com/android/repository/' + $name) -OutFile $zipPath
    }
}
if ((Get-FileDigest $zipPath $algorithm) -ne $expected) { throw 'Official SDK archive checksum mismatch.' }
$size = [int64]$archive.SelectSingleNode('./*[local-name()="size"]').InnerText
if ((Get-Item -LiteralPath $zipPath).Length -ne $size) { throw 'Official SDK archive size mismatch.' }
$jar = Join-Path $directory 'apksigner.jar'
$zip = [IO.Compression.ZipFile]::OpenRead($zipPath)
try {
    $entries = @($zip.Entries | Where-Object { $_.FullName -match '^[^/]+/lib/apksigner\.jar$' })
    if ($entries.Count -ne 1 -or $entries[0].Length -gt 32MB) { throw 'Unexpected apksigner archive contents.' }
    $archiveStream = $entries[0].Open()
    $jarStream = [IO.File]::Open($jar, [IO.FileMode]::Create, [IO.FileAccess]::Write)
    try { $archiveStream.CopyTo($jarStream) } finally { $archiveStream.Dispose(); $jarStream.Dispose() }
} finally { $zip.Dispose() }
$java = (Get-Command java.exe -ErrorAction Stop).Source
& $java -jar $jar --version
if ($LASTEXITCODE -ne 0) { throw 'The verified signing tool cannot run on the installed Java runtime.' }
$receipt = [pscustomobject]@{
    source = 'https://dl.google.com/android/repository/repository2-1.xml'
    build_tools = '36.0.0'; archive_name = $name; archive_checksum = $expected
    apk_signer_jar = $jar; apk_signer_sha256 = (Get-FileDigest $jar)
    private_key_created = $false
}
$receipt | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $directory 'tools-receipt.json') -Encoding UTF8
$receipt | ConvertTo-Json
