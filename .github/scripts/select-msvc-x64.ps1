# Select the Windows SDK and a native Perl for builds driven by Git Bash.
$ErrorActionPreference = 'Stop'
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$installation) { throw 'MSVC x64 tools are required' }
$setup = Join-Path $installation 'Common7/Tools/VsDevCmd.bat'
$values = & cmd.exe /d /c "`"$setup`" -arch=amd64 -host_arch=amd64 >nul && set"
if ($LASTEXITCODE) { throw 'MSVC SDK setup failed' }
$compilerBin = $null
foreach ($line in $values) {
    if ($line -match '^(INCLUDE|LIB|LIBPATH|WindowsSdkDir|WindowsSDKVersion|VCToolsInstallDir|VCToolsVersion|VSCMD_ARG_TGT_ARCH)=(.*)$') {
        Add-Content -LiteralPath $env:GITHUB_ENV "$($Matches[1])=$($Matches[2])"
    }
    if ($line -match '^VCToolsInstallDir=(.*)$') {
        $compilerBin = [IO.Path]::Combine($Matches[1], 'bin', 'Hostx64', 'x64')
    }
}
if (!$compilerBin) { throw 'MSVC SDK setup did not locate the x64 compiler' }

$nativePerl = $null
foreach ($candidate in (Get-Command perl.exe -All -ErrorAction SilentlyContinue)) {
    & $candidate.Source -e 'exit($^O eq "MSWin32" && eval { require Locale::Maketext::Simple; 1 } ? 0 : 1)'
    if ($LASTEXITCODE -eq 0) { $nativePerl = $candidate.Source; break }
}
if (!$nativePerl) { throw 'A native Windows Perl with the OpenSSL prerequisites is required' }
$perlBin = [IO.Path]::GetDirectoryName($nativePerl)

Add-Content -LiteralPath $env:GITHUB_ENV "NUPP_NATIVE_MSVC_BIN=$compilerBin"
Add-Content -LiteralPath $env:GITHUB_ENV "NUPP_NATIVE_PERL_BIN=$perlBin"
Add-Content -LiteralPath $env:GITHUB_PATH $compilerBin
Add-Content -LiteralPath $env:GITHUB_PATH $perlBin
