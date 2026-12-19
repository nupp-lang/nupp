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

$llvmBin = $null
if ($arm64) {
    # The MinGW ARM64 Clang can emit x64 objects but has no x64 MSVC builtins.
    $candidates = @(
        (Join-Path $installation 'VC/Tools/Llvm/x64/bin/clang.exe')
        (Join-Path $installation 'VC/Tools/Llvm/ARM64/bin/clang.exe')
        (Join-Path $installation 'VC/Tools/Llvm/bin/clang.exe')
    ) + @(Get-Command clang.exe -All -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source)
    foreach ($clang in $candidates) {
        if (!(Test-Path -LiteralPath $clang -PathType Leaf)) { continue }
        $builtins = & $clang '--target=x86_64-pc-windows-msvc' '-print-libgcc-file-name' 2>$null
        if ($LASTEXITCODE -eq 0 -and $builtins -and (Test-Path -LiteralPath $builtins -PathType Leaf)) {
            $llvmBin = Split-Path -Parent $clang
            Write-Host "Win64 Clang: $clang"
            break
        }
    }
    if (!$llvmBin) { throw 'Clang with the Windows x64 MSVC runtime libraries is required' }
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
