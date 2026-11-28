param([string]$Executable)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'The no-Rust lane needs an elevated shell for its Windows Firewall rules.'
}
$profiles = Get-NetFirewallProfile -PolicyStore ActiveStore
if (!$profiles -or ($profiles | Where-Object Enabled -NE 'True')) {
    throw 'The no-Rust lane requires Windows Firewall to be enabled on all profiles.'
}
if (!$Executable) { exit 0 }

# The lane's relocated programs run in one PE process. Scope the deny rules
# to that process's copied executable and remove them even if it fails.
$path = (Resolve-Path -LiteralPath $Executable).ProviderPath
$rule = 'nupp-no-rust-' + [guid]::NewGuid()
$stdout = $null
$stderr = $null
try {
    foreach ($direction in 'Inbound', 'Outbound') {
        $name = "$rule-$direction"
        New-NetFirewallRule -Name $name -DisplayName $name -Program $path -Direction $direction -Action Block -Profile Any | Out-Null
        $active = Get-NetFirewallRule -Name $name -PolicyStore ActiveStore
        if ($active.Enabled -ne 'True' -or $active.Action -ne 'Block' -or $active.Direction -ne $direction -or
            ($active | Get-NetFirewallApplicationFilter).Program -ne $path) {
            throw "Windows Firewall did not apply $name to $path."
        }
    }
    $env:Path = Join-Path $env:SystemRoot 'System32'
    $stdout = [IO.Path]::GetTempFileName()
    $stderr = [IO.Path]::GetTempFileName()
    $process = Start-Process -FilePath $path -WorkingDirectory (Get-Location).ProviderPath -Wait -PassThru `
        -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    Get-Content -LiteralPath $stdout
    Get-Content -LiteralPath $stderr | ForEach-Object { [Console]::Error.WriteLine($_) }
    $status = $process.ExitCode
} finally {
    if ($stdout) { Remove-Item -LiteralPath $stdout -ErrorAction SilentlyContinue }
    if ($stderr) { Remove-Item -LiteralPath $stderr -ErrorAction SilentlyContinue }
    foreach ($direction in 'Inbound', 'Outbound') {
        Remove-NetFirewallRule -Name "$rule-$direction" -ErrorAction SilentlyContinue
    }
    if (Get-NetFirewallRule -Name "$rule-*" -PolicyStore ActiveStore -ErrorAction SilentlyContinue) {
        throw "Windows Firewall did not remove $rule."
    }
}
exit $status
