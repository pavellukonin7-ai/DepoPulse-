#requires -Version 5.1
<#
Signs an APK with a permanent key that stays on the owner's Windows laptop.
This script has no upload/export operation for the keystore or its password.
Use -WhatIf to review the intended operation. Key creation requires -InitializeKey.
#>
[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [Parameter(Mandatory=$true)][string]$InputApk,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSha256,
    [Parameter(Mandatory=$true)][string]$ApkSignerJar,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSignerSha256,
    [Parameter(Mandatory=$true)][string]$OutputApk,
    [switch]$InitializeKey
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Security
function Get-FileDigest([string]$Path) {
    $hasher = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try { return ([BitConverter]::ToString($hasher.ComputeHash($stream))).Replace('-','').ToLowerInvariant() }
    finally { $stream.Dispose(); $hasher.Dispose() }
}

if (-not (Test-Path -LiteralPath $InputApk -PathType Leaf)) { throw 'Input APK is missing.' }
if (-not (Test-Path -LiteralPath $ApkSignerJar -PathType Leaf)) { throw 'Verified apksigner.jar is missing.' }
if ((Get-FileDigest $InputApk) -ne $ExpectedSha256) { throw 'APK checksum mismatch.' }
if ((Get-FileDigest $ApkSignerJar) -ne $ExpectedSignerSha256) { throw 'Signing tool checksum mismatch.' }
if ([IO.Path]::GetExtension($OutputApk) -ne '.apk') { throw 'Output must be an APK.' }
if (Test-Path -LiteralPath $OutputApk) { throw 'Output already exists; choose a new versioned filename.' }
$java = (Get-Command java.exe -ErrorAction Stop).Source
$keytool = (Get-Command keytool.exe -ErrorAction Stop).Source
$privateDirectory = Join-Path $env:LOCALAPPDATA 'LogicPulse\DepoPulse\signing'
$keyFile = Join-Path $privateDirectory 'depopulse-release.p12'
$passwordFile = Join-Path $privateDirectory 'password.dpapi'
if ((Test-Path -LiteralPath $keyFile) -xor (Test-Path -LiteralPath $passwordFile)) {
    throw 'Incomplete local key pair; refusing to overwrite or regenerate it.'
}
if (-not (Test-Path -LiteralPath $keyFile) -and -not $InitializeKey) {
    throw 'No permanent key exists. Owner approval and -InitializeKey are required.'
}
if (-not $PSCmdlet.ShouldProcess($OutputApk, 'Sign DepoPulse APK using the local-only permanent key')) { return }

[IO.Directory]::CreateDirectory($privateDirectory) | Out-Null
$security = New-Object System.Security.AccessControl.DirectorySecurity
$security.SetAccessRuleProtection($true, $false)
$inheritance = [Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit
foreach ($sid in @([Security.Principal.WindowsIdentity]::GetCurrent().User, [Security.Principal.SecurityIdentifier]::new('S-1-5-18'))) {
    $rule = [Security.AccessControl.FileSystemAccessRule]::new($sid, [Security.AccessControl.FileSystemRights]::FullControl,
        $inheritance, [Security.AccessControl.PropagationFlags]::None, [Security.AccessControl.AccessControlType]::Allow)
    $security.AddAccessRule($rule)
}
[IO.Directory]::SetAccessControl($privateDirectory, $security)
$previousPassword = [Environment]::GetEnvironmentVariable('DEPOPULSE_SIGN_PASSWORD', 'Process')
$created = $false
try {
    if (-not (Test-Path -LiteralPath $keyFile)) {
        $bytes = New-Object byte[] 32
        $random = [Security.Cryptography.RandomNumberGenerator]::Create()
        try { $random.GetBytes($bytes) } finally { $random.Dispose() }
        $passwordText = [Convert]::ToBase64String($bytes)
        [Array]::Clear($bytes, 0, $bytes.Length)
        $plain = [Text.Encoding]::UTF8.GetBytes($passwordText)
        $protected = [Security.Cryptography.ProtectedData]::Protect($plain, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        [Array]::Clear($plain, 0, $plain.Length)
        [IO.File]::WriteAllBytes($passwordFile, $protected)
        [Environment]::SetEnvironmentVariable('DEPOPULSE_SIGN_PASSWORD', $passwordText, 'Process')
        & $keytool -genkeypair -keystore $keyFile -storetype PKCS12 -alias depopulse -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=DepoPulse, O=LogicPulse' -storepass:env DEPOPULSE_SIGN_PASSWORD -keypass:env DEPOPULSE_SIGN_PASSWORD -noprompt
        if ($LASTEXITCODE -ne 0) { throw 'Local key creation failed. Do not remove any partial files without checking them.' }
        $created = $true
    } else {
        $plain = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($passwordFile), $null,
            [Security.Cryptography.DataProtectionScope]::CurrentUser)
        try { $passwordText = [Text.Encoding]::UTF8.GetString($plain) }
        finally { [Array]::Clear($plain, 0, $plain.Length) }
        [Environment]::SetEnvironmentVariable('DEPOPULSE_SIGN_PASSWORD', $passwordText, 'Process')
    }
    $parent = Split-Path -Parent ([IO.Path]::GetFullPath($OutputApk))
    [IO.Directory]::CreateDirectory($parent) | Out-Null
    & $java -jar $ApkSignerJar sign --ks $keyFile --ks-type PKCS12 --ks-key-alias depopulse --ks-pass env:DEPOPULSE_SIGN_PASSWORD --key-pass env:DEPOPULSE_SIGN_PASSWORD --out $OutputApk $InputApk
    if ($LASTEXITCODE -ne 0) { throw 'APK signing failed.' }
    & $java -jar $ApkSignerJar verify --verbose --print-certs $OutputApk
    if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed.' }
    $hash = Get-FileDigest $OutputApk
    [IO.File]::WriteAllText($OutputApk + '.sha256', $hash + "`n", [Text.Encoding]::ASCII)
    [pscustomobject]@{ apk = [IO.Path]::GetFullPath($OutputApk); sha256 = $hash;
        permanent_key_created = $created; private_key_exported = $false;
        password_storage = 'Windows DPAPI CurrentUser'; verification = 'apksigner verify passed' } | ConvertTo-Json
} finally {
    [Environment]::SetEnvironmentVariable('DEPOPULSE_SIGN_PASSWORD', $previousPassword, 'Process')
    $passwordText = $null
}
