[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root = [IO.Path]::GetFullPath($PSScriptRoot)
$Client = [IO.Path]::GetFullPath((Join-Path $Root 'android-client'))
$Out = [IO.Path]::GetFullPath((Join-Path $Client 'out'))
$Materialized = Join-Path $Root 'materialized'
$ApkName = 'KM2_ATV14_Unlock_Helper.apk'

if (-not $Out.StartsWith($Client + [IO.Path]::DirectorySeparatorChar,
        [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe output path: $Out"
}
if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Recurse -Force }
New-Item -ItemType Directory -Force -Path $Out, (Join-Path $Out 'classes'),
    (Join-Path $Out 'dex'), $Materialized | Out-Null

$sdkRoots = @()
if ($env:ANDROID_SDK_ROOT) { $sdkRoots += $env:ANDROID_SDK_ROOT }
if ($env:ANDROID_HOME) { $sdkRoots += $env:ANDROID_HOME }
$sdkRoots += 'C:\Android-SDK'
$Sdk = $sdkRoots | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $Sdk) { throw 'Khong tim thay Android SDK.' }

$AndroidJar = Join-Path $Sdk 'platforms\android-35\android.jar'
$BuildTools = Join-Path $Sdk 'build-tools\35.0.1'
$Aapt = Join-Path $BuildTools 'aapt.exe'
$D8 = Join-Path $BuildTools 'd8.bat'
$ZipAlign = Join-Path $BuildTools 'zipalign.exe'
$ApkSigner = Join-Path $BuildTools 'apksigner.bat'
$Javac = 'C:\Program Files\Java\jdk-24\bin\javac.exe'
if (-not (Test-Path -LiteralPath $Javac)) {
    $javacCommand = Get-Command javac.exe -ErrorAction SilentlyContinue
    if ($javacCommand) { $Javac = $javacCommand.Source }
}
$required = @($AndroidJar, $Aapt, $D8, $ZipAlign, $ApkSigner, $Javac)
foreach ($path in $required) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Thieu build tool: $path" }
}

$Manifest = Join-Path $Client 'AndroidManifest.xml'
$Source = Join-Path $Client 'src\org\openfirmware\km2\atv14\unlock\SystemControlProvider.java'
$Classes = Join-Path $Out 'classes'
$Dex = Join-Path $Out 'dex'
$Unsigned = Join-Path $Out 'unsigned.apk'
$Aligned = Join-Path $Out 'aligned.apk'
$Signed = Join-Path $Out $ApkName
$Keystore = Join-Path $Client 'signing\km2-atv14-local.p12'
if (-not (Test-Path -LiteralPath $Keystore)) { throw "Thieu keystore: $Keystore" }

& $Aapt package -f -M $Manifest -I $AndroidJar -F $Unsigned
if ($LASTEXITCODE -ne 0) { throw 'aapt package failed' }
& $Javac -encoding UTF-8 -source 8 -target 8 -bootclasspath $AndroidJar -d $Classes $Source
if ($LASTEXITCODE -ne 0) { throw 'javac failed' }
$classFiles = @(Get-ChildItem -LiteralPath $Classes -Recurse -File -Filter '*.class' |
    ForEach-Object { $_.FullName })
& $D8 --lib $AndroidJar --min-api 28 --output $Dex @classFiles
if ($LASTEXITCODE -ne 0) { throw 'd8 failed' }
Push-Location $Dex
try {
    & $Aapt add $Unsigned 'classes.dex'
    if ($LASTEXITCODE -ne 0) { throw 'aapt add classes.dex failed' }
} finally {
    Pop-Location
}
& $ZipAlign -f 4 $Unsigned $Aligned
if ($LASTEXITCODE -ne 0) { throw 'zipalign failed' }
& $ApkSigner sign --ks $Keystore --ks-type PKCS12 --ks-key-alias leaps1atv14 `
    --ks-pass 'pass:changeit' --key-pass 'pass:changeit' --out $Signed $Aligned
if ($LASTEXITCODE -ne 0) { throw 'apksigner sign failed' }
& $ApkSigner verify --verbose $Signed
if ($LASTEXITCODE -ne 0) { throw 'apksigner verify failed' }

$Final = Join-Path $Materialized $ApkName
Copy-Item -LiteralPath $Signed -Destination $Final -Force
$stream = [IO.File]::OpenRead($Final)
try {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hashBytes = $sha.ComputeHash($stream) } finally { $sha.Dispose() }
} finally {
    $stream.Dispose()
}
$hash = ([BitConverter]::ToString($hashBytes)).Replace('-', '')
$checksumText = "$hash  $ApkName`r`n"
[IO.File]::WriteAllText("$Final.sha256", $checksumText,
    [Text.UTF8Encoding]::new($false))
Write-Host "APK=$Final"
Write-Host "SHA256=$hash"
Write-Host 'BUILD_OK=YES'
