param(
    [string]$DeviceId = "emulator-5554",
    [int]$HttpPort = 18080,
    [int]$WebSocketPort = 18081
)

$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$artifacts = Join-Path $root "artifacts"
$example = Join-Path $root "examples\counter_app"
$mobile = Join-Path $root "apps\fluttergo_mobile"
$cli = Join-Path $root "packages\fluttergo_cli\bin\fluttergo_cli.dart"
$adb = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
$serverOut = Join-Path $artifacts "e2e-server.out.log"
$serverErr = Join-Path $artifacts "e2e-server.err.log"
$sourcePath = Join-Path $example "lib\main.dart"
$originalSource = [IO.File]::ReadAllText($sourcePath)
$serverProcess = $null

New-Item -ItemType Directory -Force -Path $artifacts | Out-Null
Remove-Item -LiteralPath $serverOut, $serverErr -Force -ErrorAction SilentlyContinue

function Wait-ForLog([string]$Pattern, [int]$TimeoutSeconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        if ((Test-Path $serverOut) -and
            (Select-String -Path $serverOut -Pattern $Pattern -Quiet)) {
            return
        }
        Start-Sleep -Milliseconds 500
    }
    throw "Timed out waiting for server log: $Pattern"
}

try {
    & $adb -s $DeviceId get-state | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Android device $DeviceId is not connected."
    }
    $flutterVersion = (& flutter --version --machine | ConvertFrom-Json)

    Push-Location $mobile
    try {
        & flutter build apk --debug --target-platform android-x64 `
            "--dart-define=FLUTTERGO_ENGINE_REVISION=$($flutterVersion.engineRevision)"
        if ($LASTEXITCODE -ne 0) { throw "Host APK build failed." }
        & $adb -s $DeviceId install -r "build\app\outputs\flutter-apk\app-debug.apk"
        if ($LASTEXITCODE -ne 0) { throw "Host APK install failed." }
    } finally {
        Pop-Location
    }

    $arguments = "run `"$cli`" start --port $HttpPort --ws-port $WebSocketPort"
    $serverProcess = Start-Process -FilePath "dart" -ArgumentList $arguments `
        -WorkingDirectory $example -RedirectStandardOutput $serverOut `
        -RedirectStandardError $serverErr -WindowStyle Hidden -PassThru

    Wait-ForLog '^\{"server"' 180
    $payload = Get-Content $serverOut |
        Where-Object { $_ -match '^\{"server"' } |
        Select-Object -Last 1
    $session = $payload | ConvertFrom-Json
    $session.server = "10.0.2.2"
    $devicePayload = $session | ConvertTo-Json -Compress
    $uri = "fluttergo://connect?payload=$([Uri]::EscapeDataString($devicePayload))"

    & $adb -s $DeviceId shell am force-stop dev.fluttergo.fluttergo_mobile
    $startCommand = "am start -W -a android.intent.action.VIEW -d '$uri' " +
        "-n dev.fluttergo.fluttergo_mobile/.MainActivity"
    $startResult = & $adb -s $DeviceId shell $startCommand
    if ($LASTEXITCODE -ne 0 -or $startResult -match "Error:") {
        throw "Could not launch FlutterGo: $startResult"
    }
    Wait-ForLog 'Hot reload revision 0 fell back' 180

    $sizeOutput = & $adb -s $DeviceId shell wm size
    if ($sizeOutput -notmatch '(\d+)x(\d+)') {
        throw "Could not determine emulator display size."
    }
    $width = [int]$Matches[1]
    $height = [int]$Matches[2]
    Start-Sleep -Seconds 2
    $tapX = [int]($width * 0.5)
    $tapY = [int]($height * 0.60)
    1..3 | ForEach-Object {
        & $adb -s $DeviceId shell input tap $tapX $tapY
        Start-Sleep -Milliseconds 350
    }

    $updated = $originalSource.Replace(
        "FlutterGo Counter Reloaded",
        "FlutterGo Counter E2E"
    )
    if ($updated -eq $originalSource) {
        $updated = $originalSource.Replace(
            "FlutterGo Counter",
            "FlutterGo Counter E2E"
        )
    }
    [IO.File]::WriteAllText($sourcePath, $updated)
    Wait-ForLog 'Hot reload revision 1 succeeded' 180

    & $adb -s $DeviceId shell screencap -p /sdcard/fluttergo-e2e-final.png
    & $adb -s $DeviceId pull /sdcard/fluttergo-e2e-final.png `
        (Join-Path $artifacts "fluttergo-e2e-final.png") | Out-Null
    Write-Host "FlutterGo Android E2E passed."
} finally {
    [IO.File]::WriteAllText($sourcePath, $originalSource)
    if ($serverProcess -and -not $serverProcess.HasExited) {
        Stop-Process -Id $serverProcess.Id -Force -ErrorAction SilentlyContinue
    }
    Get-NetTCPConnection -LocalPort $HttpPort, $WebSocketPort `
        -State Listen -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty OwningProcess -Unique |
        ForEach-Object {
            Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue
        }
}
