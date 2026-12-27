[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Probe', 'Prepare', 'Reboot', 'Verify', 'FlashWifiFix')]
    [string]$Mode,
    [Parameter(Mandatory = $true)][string]$Target,
    [string]$ExpectedSerial = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root = $PSScriptRoot
$HelperApk = Join-Path $Root 'materialized\KM2_ATV14_Unlock_Helper.apk'
$HelperChecksum = "$HelperApk.sha256"
$WifiFixDtbo = Join-Path $Root 'materialized\km2_dtbo_a_wifi_fix.img'
$WifiFixChecksum = "$WifiFixDtbo.sha256"
$PackageName = 'org.openfirmware.km2.atv14.unlock'
$Authority = 'org.openfirmware.km2.atv14.unlock'
$Script:HelperInstalled = $false

function Fail([string]$Message) {
    throw $Message
}

function Resolve-ToolPath([string]$ExeName) {
    $candidates = @(
        (Join-Path $Root "resources\adb\$ExeName"),
        "C:\platform-tools\$ExeName",
        "C:\Android-SDK\platform-tools\$ExeName"
    )
    if ($env:ANDROID_SDK_ROOT) {
        $candidates += Join-Path $env:ANDROID_SDK_ROOT "platform-tools\$ExeName"
    }
    if ($env:ANDROID_HOME) {
        $candidates += Join-Path $env:ANDROID_HOME "platform-tools\$ExeName"
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return $candidate
        }
    }
    $cmd = Get-Command $ExeName -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    Fail "Khong tim thay $ExeName."
}

$Adb = Resolve-ToolPath 'adb.exe'
$Fastboot = Resolve-ToolPath 'fastboot.exe'

$SerialTarget = $Target.Trim()
if ($SerialTarget -match '^\d{1,3}(?:\.\d{1,3}){3}$') {
    $SerialTarget = "${SerialTarget}:5555"
}
if ($ExpectedSerial) {
    $ExpectedSerial = $ExpectedSerial.Trim()
    if ($ExpectedSerial -notmatch '^[A-Za-z0-9._-]{6,64}$') {
        Fail "ExpectedSerial khong hop le: '$ExpectedSerial'"
    }
}

function Invoke-Tool {
    param(
        [Parameter(Mandatory = $true)][string]$ToolPath,
        [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments,
        [switch]$AllowFailure
    )
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $lines = & $ToolPath @Arguments 2>&1 | ForEach-Object { $_.ToString() }
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    $text = ($lines -join "`n").Trim()
    if (-not $AllowFailure -and $exitCode -ne 0) {
        Fail ("Lenh that bai (exit=$exitCode): $ToolPath $($Arguments -join ' ')`n$text")
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = $text }
}

function Adb-Device {
    param(
        [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments,
        [switch]$AllowFailure
    )
    $allArguments = @('-s', $SerialTarget) + $Arguments
    return Invoke-Tool -ToolPath $Adb @allArguments -AllowFailure:$AllowFailure
}

if ($SerialTarget -match '^\d{1,3}(?:\.\d{1,3}){3}:\d+$') {
    $connect = Invoke-Tool -ToolPath $Adb 'connect' $SerialTarget -AllowFailure
    if ($connect.Output) { Write-Host $connect.Output }
}

function Get-Prop([string]$Name) {
    return (Adb-Device shell getprop $Name).Output.Trim()
}

function Assert-Device {
    $state = (Adb-Device get-state).Output.Trim()
    if ($state -ne 'device') { Fail "ADB chua san sang: state='$state'" }

    $model = Get-Prop 'ro.product.model'
    $product = Get-Prop 'ro.product.name'
    $device = Get-Prop 'ro.product.device'
    $release = Get-Prop 'ro.build.version.release'
    $sdk = Get-Prop 'ro.build.version.sdk'
    $serial = Get-Prop 'ro.serialno'

    if ($model -notmatch '(?i)(4K Android TV Box|KM2)' -or
            $product -notin @('HP4423-STRONG', 'HP4414-MECOOL') -or $device -ne 'YYC') {
        Fail "Sai thiet bi: model='$model', product='$product', device='$device'."
    }
    if ($product -eq 'HP4414-MECOOL') {
        $memInfo = (Adb-Device shell cat /proc/meminfo).Output
        if ($memInfo -notmatch '(?m)^MemTotal:\s+(\d+)\s+kB') {
            Fail "Khong doc duoc MemTotal tu /proc/meminfo; khong the xac nhan box la KM2 Plus Deluxe."
        }
        $memTotalKb = [long]$Matches[1]
        if ($memTotalKb -lt 3000000) {
            Fail "RAM khong du: MemTotal=$memTotalKb kB (can it nhat 3000000 kB). Firmware HP4414-MECOOL cung dung cho KM2 Plus thuong (2 GB), ban va nay khong ap dung cho dong do."
        }
    }
    if ($release -ne '14' -or $sdk -ne '34') {
        Fail "Tool chi danh cho Android 14 (SDK 34); hien tai release='$release', sdk='$sdk'."
    }
    if ($ExpectedSerial -and $serial -and $ExpectedSerial -ne $serial) {
        Fail "Serial Android khong khop: expected='$ExpectedSerial', actual='$serial'."
    }

    Write-Host "Validated KM2 Plus Deluxe ATV14 ($product): model=$model, device=$device, serial=$serial"
    return [pscustomobject]@{ Model = $model; Product = $product; Device = $device; Serial = $serial }
}

function Get-BundleValue([string]$Text, [string]$Key) {
    $escaped = [regex]::Escape($Key)
    $match = [regex]::Match($Text, "(?:^|[\[\{,])\s*$escaped=([^,\}\]]*)")
    if (-not $match.Success) { return $null }
    return $match.Groups[1].Value.Trim()
}

function Assert-FileChecksum([string]$FilePath, [string]$ChecksumPath, [string]$Label) {
    if (-not (Test-Path -LiteralPath $FilePath)) { Fail "Thieu $Label`: $FilePath" }
    if (-not (Test-Path -LiteralPath $ChecksumPath)) { Fail "Thieu checksum $Label`: $ChecksumPath" }
    $checksumLine = (Get-Content -LiteralPath $ChecksumPath -Raw).Trim()
    if ($checksumLine -notmatch '^([0-9A-Fa-f]{64})(?:\s|$)') {
        Fail "File checksum $Label khong hop le."
    }
    $expected = $Matches[1].ToUpperInvariant()
    $actual = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actual -ne $expected) {
        Fail "Sai SHA256 $Label. Expected=$expected Actual=$actual"
    }
}

function Install-Helper {
    Assert-FileChecksum $HelperApk $HelperChecksum 'helper APK'
    $existing = Adb-Device shell pm path $PackageName -AllowFailure
    if ($existing.ExitCode -eq 0 -and $existing.Output -match '^package:') {
        Fail "Package $PackageName da ton tai tren box. Hay go bang: adb -s $SerialTarget uninstall $PackageName"
    }
    $install = Adb-Device install --no-streaming $HelperApk
    if ($install.Output -notmatch '(?m)^Success\s*$') {
        Fail "Khong cai duoc helper:`n$($install.Output)"
    }
    $script:HelperInstalled = $true
}

function Remove-Helper {
    if ($script:HelperInstalled) {
        [void](Adb-Device uninstall $PackageName -AllowFailure)
        $script:HelperInstalled = $false
    }
}

function Call-Probe {
    $result = Adb-Device shell content call --uri "content://$Authority" --method probe
    if ((Get-BundleValue $result.Output 'ok') -ne 'true') {
        $errorText = Get-BundleValue $result.Output 'error'
        Fail "Helper probe that bai: $errorText`n$($result.Output)"
    }
    return $result.Output
}

function Assert-Snapshot([string]$Text, [switch]$Prepared) {
    $usid = Get-BundleValue $Text 'usid'
    $flag = Get-BundleValue $Text 'factory_flag'
    $lock = Get-BundleValue $Text 'lock'
    $bootcmd = Get-BundleValue $Text 'bootcmd'
    Write-Host "  usid='$usid'"
    Write-Host "  factory_flag='$flag'"
    Write-Host "  lock='$lock'"
    Write-Host "  bootcmd='$bootcmd'"
    if ($ExpectedSerial -and $usid -ne $ExpectedSerial) {
        Fail "UnifyKey usid khong khop: expected='$ExpectedSerial', actual='$usid'."
    }
    if ($Prepared -and ($flag -ne 'unlock' -or $lock -ne '10100000')) {
        Fail 'Trang thai chua duoc prepare: can factory_flag=unlock va lock=10100000.'
    }
    return [pscustomobject]@{
        Usid = $usid
        FactoryFlag = $flag
        Lock = $lock
        Bootcmd = $bootcmd
    }
}

if (($Mode -in @('Prepare', 'Reboot')) -and -not $ExpectedSerial) {
    Fail 'Che do ghi/reboot bat buoc phai truyen ExpectedSerial.'
}

try {
    $dev = Assert-Device

    switch ($Mode) {
        'Verify' {
            $flashLocked = Get-Prop 'ro.boot.flash.locked'
            $vbmetaState = Get-Prop 'ro.boot.vbmeta.device_state'
            $verifiedState = Get-Prop 'ro.boot.verifiedbootstate'
            $verityMode = Get-Prop 'ro.boot.veritymode'
            Write-Host "ro.boot.flash.locked=$flashLocked"
            Write-Host "ro.boot.vbmeta.device_state=$vbmetaState"
            Write-Host "ro.boot.verifiedbootstate=$verifiedState"
            Write-Host "ro.boot.veritymode=$verityMode"
            if ($flashLocked -eq '0' -and $vbmetaState -eq 'unlocked' -and
                    $verifiedState -eq 'orange') {
                Write-Host 'UNLOCK_VERIFIED=YES'
                exit 0
            }
            Write-Host 'UNLOCK_VERIFIED=NO'
            exit 2
        }

        'Probe' {
            Install-Helper
            Write-Host 'Current persistent values:'
            [void](Assert-Snapshot (Call-Probe))
            Write-Host 'PROBE_OK=YES'
        }

        'Prepare' {
            Install-Helper
            Write-Host 'Current persistent values:'
            $before = Assert-Snapshot (Call-Probe)
            if ($before.Lock -eq '10000000') {
                Fail 'OEM Unlock dang tat. Hay bat Mo khoa OEM trong Tuy chon nha phat trien truoc.'
            }
            if ($before.Lock -notin @('10101000', '10100000')) {
                Fail "Gia tri lock khong nam trong tap an toan: '$($before.Lock)'."
            }
            $required = "UNLOCK $ExpectedSerial"
            $answer = Read-Host "Nhap chinh xac '$required' de ghi 2 gia tri persistent"
            if ($answer -cne $required) { Fail 'Da huy: chuoi xac nhan khong khop.' }

            $result = Adb-Device shell content call --uri "content://$Authority" `
                --method prepare --arg $ExpectedSerial `
                --extra 'confirm:s:KM2-PLUS-DELUXE-ATV14-UNLOCK'
            if ((Get-BundleValue $result.Output 'ok') -ne 'true') {
                $errorText = Get-BundleValue $result.Output 'error'
                Fail "Prepare that bai: $errorText`n$($result.Output)"
            }
            Write-Host 'Verified persistent values after write:'
            Write-Host "  usid='$(Get-BundleValue $result.Output 'post_usid')'"
            Write-Host "  factory_flag='$(Get-BundleValue $result.Output 'post_factory_flag')'"
            Write-Host "  lock='$(Get-BundleValue $result.Output 'post_lock')'"
            Write-Host "  wrote_factory_flag=$(Get-BundleValue $result.Output 'wrote_factory_flag')"
            Write-Host "  wrote_lock=$(Get-BundleValue $result.Output 'wrote_lock')"
            Write-Host 'PREPARE_OK=YES'
        }

        'Reboot' {
            Install-Helper
            Write-Host 'Checking prepared values:'
            [void](Assert-Snapshot (Call-Probe) -Prepared)
            Remove-Helper
            $required = "REBOOT $ExpectedSerial"
            $answer = Read-Host "Nhap chinh xac '$required' de reboot bootloader"
            if ($answer -cne $required) { Fail 'Da huy: chuoi xac nhan khong khop.' }
            [void](Adb-Device reboot bootloader)
            Write-Host 'REBOOT_SENT=YES'
            Write-Host 'Tren man hinh TV, chon xac nhan Factory data reset neu duoc hoi.'
        }

        'FlashWifiFix' {
            $flashLocked = Get-Prop 'ro.boot.flash.locked'
            $vbmetaState = Get-Prop 'ro.boot.vbmeta.device_state'
            $verifiedState = Get-Prop 'ro.boot.verifiedbootstate'
            if ($flashLocked -ne '0' -or $vbmetaState -ne 'unlocked' -or
                    $verifiedState -ne 'orange') {
                Fail 'Thiet bị chua unlock bootloader. Hay hoan tat cac buoc 01-04 truoc.'
            }
            Assert-FileChecksum $WifiFixDtbo $WifiFixChecksum 'dtbo WiFi fix'

            $fbSerial = $dev.Serial
            $required = "FLASHWIFI $fbSerial"
            $answer = Read-Host "Nhap chinh xac '$required' de vao fastbootd va flash dtbo va WiFi"
            if ($answer -cne $required) { Fail 'Da huy: chuoi xac nhan khong khop.' }

            Write-Host 'Rebooting into fastbootd...'
            [void](Adb-Device reboot fastboot)

            $fbReady = $false
            for ($i = 0; $i -lt 25; $i++) {
                Start-Sleep -Seconds 1
                $fbList = Invoke-Tool -ToolPath $Fastboot 'devices' -AllowFailure
                if ($fbList.Output -match [regex]::Escape($fbSerial)) {
                    $fbReady = $true
                    break
                }
            }
            if (-not $fbReady) {
                Fail "Khong thay fastbootd USB cho serial '$fbSerial'. Hay kiem tra cap USB noi giua PC va box."
            }

            $unlockedVar = (Invoke-Tool -ToolPath $Fastboot '-s' $fbSerial 'getvar' 'unlocked').Output
            if ($unlockedVar -notmatch 'unlocked:\s*yes') {
                Fail "fastbootd bao chua unlocked:`n$unlockedVar"
            }
            $slotVar = (Invoke-Tool -ToolPath $Fastboot '-s' $fbSerial 'getvar' 'current-slot').Output
            $slot = 'a'
            if ($slotVar -match 'current-slot:\s*([ab])') { $slot = $Matches[1] }
            $dtboPart = "dtbo_$slot"
            Write-Host "Flashing $dtboPart with km2_dtbo_a_wifi_fix.img..."
            $flashRes = Invoke-Tool -ToolPath $Fastboot '-s' $fbSerial 'flash' $dtboPart $WifiFixDtbo
            Write-Host $flashRes.Output
            $rebootRes = Invoke-Tool -ToolPath $Fastboot '-s' $fbSerial 'reboot'
            Write-Host $rebootRes.Output
            Write-Host 'WIFI_FIX_FLASHED=YES'
        }
    }
} finally {
    Remove-Helper
}
