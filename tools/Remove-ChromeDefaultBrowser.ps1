#Requires -RunAsAdministrator
<#
Undoes Set-ChromeDefaultBrowser.ps1: removes the "default associations" policy so Windows stops
resetting the browser to Chrome at every sign-in.

It does NOT switch anyone back to Edge. Each user keeps whatever default they have right now and
can change it in Settings > Apps > Default apps, and the change now sticks.

The policy is machine-wide, so this applies to every user on the PC. Note: the next Step2 run or a
fleet run of Set-ChromeDefaultBrowser.ps1 would turn it back on.
Runs as SYSTEM with nobody logged on (Kaseya). Ends with a RESULT| line; exit 2 if it couldn't remove it.
#>

$ScriptVersion = '2026-12-17.1'
$XmlPath = "$env:ProgramData\MerionIT\DefaultAssociations-Chrome.xml"
$PolKey  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
$PolName = 'DefaultAssociationsConfiguration'

Write-Output "Remove-ChromeDefaultBrowser v$ScriptVersion on $env:COMPUTERNAME"
$current = (Get-ItemProperty $PolKey -Name $PolName -ErrorAction SilentlyContinue).$PolName
$state = 'ok'
if (-not $current) {
    Write-Output 'No default-associations policy set. Nothing to do.'
    $state = 'not-set'
} elseif ($current -ne $XmlPath) {
    # Someone else's policy (not ours). Leave it alone rather than guess.
    Write-Output "ACTION NEEDED: the policy points at '$current', not the Merion Chrome file. Left it alone."
    $state = 'other-policy'
} else {
    Remove-ItemProperty -Path $PolKey -Name $PolName -Force -ErrorAction SilentlyContinue
    if ((Get-ItemProperty $PolKey -Name $PolName -ErrorAction SilentlyContinue).$PolName) {
        Write-Output 'ACTION NEEDED: policy is still there after removing it.'
        $state = 'FAILED'
    } else {
        Write-Output 'Removed. Users keep their current default and can change it in Settings.'
        $state = 'removed'
    }
}
if ($state -in @('removed', 'not-set') -and (Test-Path $XmlPath)) { Remove-Item $XmlPath -Force -ErrorAction SilentlyContinue }

Write-Output "RESULT|$env:COMPUTERNAME|chromedefault=$state|v=$ScriptVersion"
if ($state -in @('FAILED', 'other-policy')) { exit 2 }
exit 0
