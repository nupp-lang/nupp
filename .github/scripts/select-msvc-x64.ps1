# Select the Windows SDK and a native Perl for builds driven by Git Bash.
$ErrorActionPreference = 'Stop'
$arm64 = $env:RUNNER_ARCH -eq 'ARM64'
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$installation) { throw 'MSVC x64 tools are required' }
$setup = Join-Path $installation 'Common7/Tools/VsDevCmd.bat'
$values = & cmd.exe /d /c "`"$setup`" -arch=amd64 -host_arch=amd64 >nul && set"
if ($LASTEXITCODE) { throw 'MSVC SDK setup failed' }
$compilerBin = $null
$sdkBin = $null
foreach ($line in $values) {
    if ($line -match '^(INCLUDE|LIB|LIBPATH|WindowsSdkDir|WindowsSDKVersion|WindowsSdkVerBinPath|VCToolsInstallDir|VCToolsVersion|VSCMD_ARG_TGT_ARCH)=(.*)$') {
        Add-Content -LiteralPath $env:GITHUB_ENV "$($Matches[1])=$($Matches[2])"
    }
    if ($line -match '^VCToolsInstallDir=(.*)$') {
        $compilerBin = [IO.Path]::Combine($Matches[1], 'bin', 'Hostx64', 'x64')
    }
    if ($line -match '^WindowsSdkVerBinPath=(.*)$') {
        $sdkBin = Join-Path $Matches[1] 'x64'
    }
}
if (!$compilerBin) { throw 'MSVC SDK setup did not locate the x64 compiler' }
if (!$sdkBin -or !(Test-Path (Join-Path $sdkBin 'rc.exe')) -or !(Test-Path (Join-Path $sdkBin 'mt.exe'))) {
    throw 'The Windows x64 SDK resource compiler and manifest tool are required'
}

function Find-Win64Clang([string[]]$candidates) {
    foreach ($clang in $candidates) {
        if (!(Test-Path -LiteralPath $clang -PathType Leaf)) { continue }
        $builtins = & $clang '--target=x86_64-pc-windows-msvc' '--rtlib=compiler-rt' '-print-libgcc-file-name' 2>$null
        if ($LASTEXITCODE -eq 0 -and $builtins -and (Test-Path -LiteralPath $builtins -PathType Leaf)) {
            return $clang
        }
    }
}

function Install-Win64Clang {
    $version = '23.1.1'
    $sha256 = 'c8a12d754b5050c5668b56a5425c806792d46c70f7244b1216046164aa4b6462'
    $url = "https://github.com/llvm/llvm-project/releases/download/llvmorg-$version/clang%2Bllvm-$version-x86_64-pc-windows-msvc.tar.zst"
    $directory = Join-Path $env:RUNNER_TEMP "nupp-win64-llvm-$version"
    $archive = "$directory.tar.zst"
    Write-Host "Downloading pinned Windows x64 LLVM $version"
    & curl.exe --fail --silent --show-error --location --retry 3 --output $archive $url
    if ($LASTEXITCODE) { throw 'Windows x64 LLVM download failed' }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $sha256) {
        throw 'The Windows x64 LLVM archive digest does not match its pin'
    }
    New-Item -ItemType Directory -Force -Path $directory | Out-Null
    & "$env:SystemRoot/System32/tar.exe" -xf $archive -C $directory --strip-components 1
    if ($LASTEXITCODE) { throw 'Windows x64 LLVM extraction failed' }
    return (Join-Path $directory 'bin/clang.exe')
}

$llvmBin = $null
if ($arm64) {
    # The MinGW ARM64 Clang can emit x64 objects but has no x64 MSVC builtins.
    $candidates = @(
        (Join-Path $installation 'VC/Tools/Llvm/x64/bin/clang.exe')
        (Join-Path $installation 'VC/Tools/Llvm/ARM64/bin/clang.exe')
        (Join-Path $installation 'VC/Tools/Llvm/bin/clang.exe')
    ) + @(Get-Command clang.exe -All -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source)
    $clang = Find-Win64Clang $candidates
    if (!$clang) { $clang = Find-Win64Clang @(Install-Win64Clang) }
    if (!$clang) { throw 'Clang with the Windows x64 MSVC runtime libraries is required' }
    $llvmBin = Split-Path -Parent $clang
    Write-Host "Win64 Clang: $clang"
}

$nativePerl = $null
foreach ($candidate in (Get-Command perl.exe -All -ErrorAction SilentlyContinue)) {
    & $candidate.Source -e 'exit($^O eq "MSWin32" && eval { require Locale::Maketext::Simple; 1 } ? 0 : 1)'
    if ($LASTEXITCODE -eq 0) { $nativePerl = $candidate.Source; break }
}
if (!$nativePerl) { throw 'A native Windows Perl with the OpenSSL prerequisites is required' }
$perlBin = [IO.Path]::GetDirectoryName($nativePerl)

$msysBin = 'C:/msys64/usr/bin'
$make = Join-Path $msysBin 'make.exe'
$cmcldeps = 'C:/msys64/clangarm64/bin/cmcldeps.exe'
$packages = @()
if (!(Test-Path $make)) {
    $packages += 'make'
}
if ($arm64 -and !(Test-Path $cmcldeps)) {
    # The clangarm64 CMake package ships its MSVC resource wrapper separately.
    $packages += 'mingw-w64-clang-aarch64-cmake-cmcldeps'
}
if ($packages.Count -gt 0) {
    $bash = Join-Path $msysBin 'bash.exe'
    if (!(Test-Path $bash)) { throw 'MSYS2 is required at C:/msys64' }
    $install = 'pacman -S --needed --noconfirm ' + ($packages -join ' ')
    # The geo redirect can send the package and its signature to different
    # mirrors. Prefer the primary and retain the image's mirrors as fallbacks.
    $mirrorList = 'C:/msys64/etc/pacman.d/mirrorlist.msys'
    $mirrors = Get-Content -LiteralPath $mirrorList -Raw
    try {
        Set-Content -LiteralPath $mirrorList -Value ('Server = https://repo.msys2.org/msys/$arch/' + "`n" + $mirrors)
        & $bash -lc $install
        if ($LASTEXITCODE) {
            & $bash -lc $install
        }
        if ($LASTEXITCODE) { throw 'MSYS2 SDK tool provisioning failed' }
    } finally {
        Set-Content -LiteralPath $mirrorList -Value $mirrors -NoNewline
    }
}
if (!(Test-Path $make)) { throw 'MSYS2 make provisioning failed' }
if ($arm64 -and !(Test-Path $cmcldeps)) { throw 'CMake MSVC resource wrapper is required' }

Add-Content -LiteralPath $env:GITHUB_ENV "NUPP_NATIVE_MSVC_BIN=$compilerBin"
Add-Content -LiteralPath $env:GITHUB_ENV "NUPP_NATIVE_PERL_BIN=$perlBin"
Add-Content -LiteralPath $env:GITHUB_PATH $compilerBin
Add-Content -LiteralPath $env:GITHUB_PATH $sdkBin
Add-Content -LiteralPath $env:GITHUB_PATH $perlBin
if ($llvmBin) { Add-Content -LiteralPath $env:GITHUB_PATH $llvmBin }
