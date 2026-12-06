# Build ArcPDF APKs.
# Usage: tool/build_android.ps1 <debug|preview|preview-compressed|full> [extra flutter args]
#   debug              arm64-v8a debug APK
#   preview            arm64-v8a release APK, split per ABI, obfuscated
#   preview-compressed preview with ARCPDF_COMPRESS_NATIVE_LIBS=true
#   full               universal release APK and all three per-ABI release APKs
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('debug', 'preview', 'preview-compressed', 'full')]
    [string]$Mode,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot

function Invoke-Flutter {
    & flutter @args
    if ($LASTEXITCODE -ne 0) { throw "flutter $($args -join ' ') failed with exit code $LASTEXITCODE" }
}

$ReleaseFlags = @('--release', '--target-platform', 'android-arm64', '--split-per-abi',
    '--obfuscate', '--split-debug-info=build/symbols/preview')

# Restore environment variables after the build so the caller's shell is not polluted.
$SavedAbis = $env:ARCPDF_ABIS
$SavedCompress = $env:ARCPDF_COMPRESS_NATIVE_LIBS
$SavedUniversal = $env:ORG_GRADLE_PROJECT_ARCPDF_UNIVERSAL_APK
Push-Location $RepoRoot
try {
    switch ($Mode) {
        'debug' {
            $env:ARCPDF_ABIS = 'arm64-v8a'
            Invoke-Flutter build apk --debug --target-platform android-arm64 @ExtraArgs
        }
        'preview' {
            $env:ARCPDF_ABIS = 'arm64-v8a'
            Invoke-Flutter build apk @ReleaseFlags @ExtraArgs
        }
        'preview-compressed' {
            $env:ARCPDF_ABIS = 'arm64-v8a'
            $env:ARCPDF_COMPRESS_NATIVE_LIBS = 'true'
            Invoke-Flutter build apk @ReleaseFlags @ExtraArgs
        }
        'full' {
            $env:ARCPDF_ABIS = 'arm64-v8a,armeabi-v7a,x86_64'
            $env:ORG_GRADLE_PROJECT_ARCPDF_UNIVERSAL_APK = 'true'
            Invoke-Flutter build apk --release --target-platform 'android-arm,android-arm64,android-x64' `
                --split-per-abi --obfuscate --split-debug-info=build/symbols/full @ExtraArgs
        }
    }
}
finally {
    $env:ARCPDF_ABIS = $SavedAbis
    $env:ARCPDF_COMPRESS_NATIVE_LIBS = $SavedCompress
    $env:ORG_GRADLE_PROJECT_ARCPDF_UNIVERSAL_APK = $SavedUniversal
    Pop-Location
}
