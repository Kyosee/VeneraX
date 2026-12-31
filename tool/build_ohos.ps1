param(
    [Parameter(Mandatory = $true)][string]$FlutterSdk,
    [Parameter(Mandatory = $true)][string]$DevEcoStudio,
    [ValidateSet('ohos-x64', 'ohos-arm64')][string]$TargetPlatform = 'ohos-arm64',
    [string]$Target = 'lib/main.dart',
    [ValidateSet('debug', 'profile', 'release')][string]$BuildMode = 'debug',
    [switch]$CodeSign,
    [switch]$UsePreparedNativeLibraries,
    [string]$OnnxSource,
    [string]$EigenSource,
    [string]$WebViewSource
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$windowsHost = $env:OS -eq 'Windows_NT'
$pathVariable = if ($windowsHost) { 'Path' } else { 'PATH' }
$commandSuffix = if ($windowsHost) { '.bat' } else { '' }
$flutter = Join-Path $FlutterSdk "bin/flutter$commandSuffix"
$dart = Join-Path $FlutterSdk "bin/dart$commandSuffix"
$environmentNames = @(
    'OS', 'DEVECO_SDK_HOME', 'JAVA_HOME', 'NODE_HOME', $pathVariable,
    'FLUTTER_NATIVE_ASSETS', 'FLUTTER_DART_DATA_ASSETS'
)
$previousEnvironment = @{}
foreach ($name in $environmentNames) {
    $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

$standardLock = Join-Path $projectRoot 'pubspec.lock'
$ohosLock = Join-Path $projectRoot 'pubspec.ohos.lock'
$originalLockBytes = $null
Push-Location $projectRoot
try {
    if (-not (Test-Path -LiteralPath $ohosLock)) { throw 'Missing HarmonyOS dependency lock.' }
    $originalLockBytes = [IO.File]::ReadAllBytes($standardLock)
    [IO.File]::WriteAllBytes($standardLock, [IO.File]::ReadAllBytes($ohosLock))
    $env:DEVECO_SDK_HOME = Join-Path $DevEcoStudio 'sdk'
    if (Test-Path -LiteralPath (Join-Path $DevEcoStudio 'jbr')) {
        $env:JAVA_HOME = Join-Path $DevEcoStudio 'jbr'
    }
    if (Test-Path -LiteralPath (Join-Path $DevEcoStudio 'tools/node')) {
        $env:NODE_HOME = Join-Path $DevEcoStudio 'tools/node'
    }
    $buildPath = @(
        (Join-Path $FlutterSdk 'bin'), $env:NODE_HOME,
        (Join-Path $DevEcoStudio 'bin'),
        (Join-Path $DevEcoStudio 'tools/ohpm/bin'),
        (Join-Path $DevEcoStudio 'tools/hvigor/bin'), $previousEnvironment[$pathVariable]
    ) -join [IO.Path]::PathSeparator
    [Environment]::SetEnvironmentVariable($pathVariable, $buildPath, 'Process')
    # OHOS native code is built by CMake. Upstream Dart hooks target Linux.
    $env:FLUTTER_NATIVE_ASSETS = 'false'
    $env:FLUTTER_DART_DATA_ASSETS = 'true'

    & $flutter pub get --enforce-lockfile
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency resolution failed.' }
    $prepareArguments = @('tool/prepare_ohos.dart')
    if ($WebViewSource) { $prepareArguments += $WebViewSource }
    & $dart @prepareArguments
    if ($LASTEXITCODE -ne 0) { throw 'HarmonyOS dependency preparation failed.' }
    $sdkPackages = Join-Path $FlutterSdk 'packages/flutter_tools/.dart_tool/package_config.json'
    & $dart "--packages=$sdkPackages" .dart_tool/ohos/refresh_plugins.dart $FlutterSdk
    if ($LASTEXITCODE -ne 0) { throw 'HarmonyOS plugin registration failed.' }
    if (-not $UsePreparedNativeLibraries) {
        $abi = if ($TargetPlatform -eq 'ohos-arm64') { 'arm64-v8a' } else { 'x86_64' }
        & (Join-Path $PSScriptRoot 'build_ohos_rhttp.ps1') -NativeSdk (Join-Path $DevEcoStudio 'sdk/default/openharmony/native') -Abi $abi
        & (Join-Path $PSScriptRoot 'build_ohos_onnx.ps1') -NativeSdk (Join-Path $DevEcoStudio 'sdk/default/openharmony/native') -Abi $abi -SourceRoot $OnnxSource -EigenRoot $EigenSource
    }
    $abi = if ($TargetPlatform -eq 'ohos-arm64') { 'arm64-v8a' } else { 'x86_64' }
    $rustArch = if ($TargetPlatform -eq 'ohos-arm64') { 'aarch64' } else { 'x86_64' }
    $nativeSdk = Join-Path $DevEcoStudio 'sdk/default/openharmony/native'
    $clang = Join-Path $nativeSdk $(if ($windowsHost) { 'llvm/bin/clang.exe' } else { 'llvm/bin/clang' })
    $python = if ($windowsHost) { 'python' } else { 'python3' }
    & $python native/ocr/build.py --target "$rustArch-unknown-linux-ohos" `
        --output "ohos/entry/libs/$abi/libvenera_ocr.so" `
        "--linker=$clang" "--link-arg=--target=$rustArch-linux-ohos" `
        "--link-arg=--sysroot=$nativeSdk/sysroot" --link-arg=-Wl,-soname,libvenera_ocr.so
    if ($LASTEXITCODE -ne 0) { throw "HarmonyOS OCR library build failed for $abi." }
    $buildArguments = @('build', 'hap', "--$BuildMode", '--target-platform', $TargetPlatform, '--no-pub', '-t', $Target)
    if (-not $CodeSign) { $buildArguments += '--no-codesign' }
    & $flutter @buildArguments
    if ($LASTEXITCODE -ne 0) { throw 'HarmonyOS HAP build failed.' }
} finally {
    if ($null -ne $originalLockBytes) {
        [IO.File]::WriteAllBytes($standardLock, $originalLockBytes)
    }
    foreach ($name in $environmentNames) {
        if ($null -eq $previousEnvironment[$name]) {
            Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        } else {
            [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process')
        }
    }
    Pop-Location
}
