#Requires -RunAsAdministrator
<#
Makes Google Chrome the default browser for every user on this PC (web links and .htm/.html files).

Windows does not let a script set a user's default browser directly (the per-user choice is
hash-protected). The supported route is a default-associations XML plus the machine policy
"Set a default associations configuration file". Windows applies it at each sign-in, so:
  - it takes effect at the user's NEXT sign-in, not right away
  - if a user switches back to Edge, it flips to Chrome again at their next sign-in

A user who wants to keep their own choice: run tools\Remove-ChromeDefaultBrowser.ps1. That removes
the policy; whatever default they have at that point stays.

Skips (changes nothing) if Chrome isn't installed, so a PC is never pointed at a missing browser.
Safe to repeat. Runs as SYSTEM with nobody logged on (Kaseya). -ReportOnly changes nothing.
Ends with a RESULT| line; exit 2 if the policy should be set but isn't.
#>
param([switch]$ReportOnly)

$ScriptVersion = '2026-12-17.1'
$XmlDir  = "$env:ProgramData\MerionIT"
$XmlPath = "$XmlDir\DefaultAssociations-Chrome.xml"
$PolKey  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
$PolName = 'DefaultAssociationsConfiguration'

$xml = @'
<?xml version="1.0" encoding="UTF-8"?>
<DefaultAssociations>
  <Association Identifier=".htm" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier=".html" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier="http" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
  <Association Identifier="https" ProgId="ChromeHTML" ApplicationName="Google Chrome" />
</DefaultAssociations>
'@

Write-Output "Set-ChromeDefaultBrowser v$ScriptVersion on $env:COMPUTERNAME"
$chrome = Test-Path 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\ChromeHTML\shell\open\command'
$current = (Get-ItemProperty $PolKey -Name $PolName -ErrorAction SilentlyContinue).$PolName
$xmlOk = (Test-Path $XmlPath) -and ((Get-Content $XmlPath -Raw) -eq $xml)
Write-Output "Chrome installed (machine-wide): $chrome"
Write-Output "Policy now: $(if ($current) { $current } else { 'not set' })   XML current: $xmlOk"

$state = 'ok'
if (-not $chrome) {
    $state = 'skipped-no-chrome'
    Write-Output 'Chrome is not installed machine-wide, so nothing changed.'
} elseif ($current -eq $XmlPath -and $xmlOk) {
    Write-Output 'Already set.'
} elseif ($ReportOnly) {
    $state = 'not-set'
} else {
    New-Item -ItemType Directory -Path $XmlDir -Force | Out-Null
    [IO.File]::WriteAllText($XmlPath, $xml, (New-Object Text.UTF8Encoding($false)))
    if (-not (Test-Path $PolKey)) { New-Item -Path $PolKey -Force | Out-Null }
    Set-ItemProperty -Path $PolKey -Name $PolName -Value $XmlPath -Type String -Force
    $readBack = (Get-ItemProperty $PolKey -Name $PolName -ErrorAction SilentlyContinue).$PolName
    if ($readBack -eq $XmlPath -and (Test-Path $XmlPath)) {
        $state = 'set'
        Write-Output "Set. Chrome becomes the default at each user's next sign-in."
    } else {
        $state = 'FAILED'
        Write-Output 'ACTION NEEDED: policy did not read back after setting it.'
    }
}

Write-Output "RESULT|$env:COMPUTERNAME|chromedefault=$state|mode=$(if ($ReportOnly) { 'report' } else { 'apply' })|v=$ScriptVersion"
if ($state -in @('FAILED', 'not-set')) { exit 2 }
exit 0
