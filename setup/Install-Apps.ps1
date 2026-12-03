#Requires -RunAsAdministrator
<#
Installs/updates the standard app set. Runs automatically every time as part of Step1-Accounts-Apps.ps1 -
every machine should have this full set, so it always fires rather than being a manual menu choice.

Starts by making sure winget is actually ready to use: it's provisioned per-user by an
asynchronous Store process on first login, so it may not exist yet on a brand-new account
(pcsadmin is, per the documented process, the very first account ever logged into on a
freshly-reset machine) - see Wait-ForWinget below.

For each app: checks both `winget list` and `scoop list` (catches apps installed manually or via
either tool in a previous run - not just ones winget itself installed). If found via either,
updates through that same tool. If not found anywhere, installs via winget, falling back to
Scoop only for apps that actually have a real, official Scoop manifest (see ScoopId below - not
every app does, and a couple of previous entries here were guessed rather than verified against
ScoopInstaller/Extras directly, which was a mistake - fixed 2026-07-24).

Scoop itself gets installed with -RunAsAdmin (its installer otherwise refuses to run in an
elevated session, which this whole pipeline always is), in --global scope to
C:\ProgramData\scoop (so installed apps are usable by any account on the machine, not just
whichever admin ran setup), and with Git installed right after - Scoop requires Git to add/use
any bucket besides the built-in "main" one.

All winget/scoop command output is captured (never left to print directly to the console AND
leak into the pipeline) and logged to C:\MerionIT\InstallLog.csv in a Details column, so a
failure is actually diagnosable from the log afterward instead of a bare "failed" with no reason.

Zoom and Logitech Unifying are intentionally not included - both retired/no-longer-needed for Merion.

Adobe Acrobat (2026-12-03): Reader is the default for everyone. If paid Acrobat (Pro/Standard) is
already installed, nothing Adobe is touched. Otherwise Reader is installed/updated as usual AND the full
Acrobat installer is downloaded (~1.6 GB) and unpacked to C:\MerionIT\Installers\AcrobatPro, so a Pro
user can be set up later without a download: run "Adobe Acrobat\setup.exe" from there, then sign in to
Acrobat as them. Reader's own in-app "Upgrade now" to Pro fails even when run as admin (MRQ3049-LT601,
2026-12-03), so the staged installer is the supported path. It is only staged, never installed: the
full installer runs as a trial until a licensed user signs in. A failed download is a warning, not a
build failure - run this script again later.

-SkipInstall: touch nothing. No installs, no updates, no Scoop bootstrap, no winget. For slow internet;
run the script again later without it.
-AllowHashMismatch: if winget refuses an install with "Installer hash does not match", retry that one
app with winget's hash check overridden. Off by default. The override setting is switched back off
right after each retry.
#>
param(
    [string]$LogPath = "C:\MerionIT\InstallLog.csv",
    [switch]$SkipInstall,
    [switch]$AllowHashMismatch
)

# ScoopId is $null where there's no real, official ScoopInstaller/Extras manifest for the app -
# confirmed directly against https://github.com/ScoopInstaller/Extras/tree/master/bucket on
# 2026-07-24 (adobe-reader and microsoft-teams do NOT exist there - a previous version of this
# script guessed those names without checking, which is exactly why they always failed).
$Apps = @(
    @{ Name = "Adobe Acrobat Reader"; WingetId = "Adobe.Acrobat.Reader.64-bit"; ScoopId = $null }
    @{ Name = "Google Chrome";        WingetId = "Google.Chrome";               ScoopId = "extras/googlechrome" }
    @{ Name = "7-Zip";                WingetId = "7zip.7zip";                   ScoopId = "7zip" }
    @{ Name = "Microsoft Teams";      WingetId = "Microsoft.Teams";             ScoopId = $null }
    # WingetId is $null here on purpose: winget's Famatech.AdvancedIPScanner package runs the
    # real vendor installer (Program Files, registry entries, the works). Scoop's manifest for
    # the same tool is portable instead - just downloads the archive and extracts it with a shim,
    # no real install - confirmed by reading the manifest directly. Since this is only needed
    # occasionally (not a daily-use app), portable is the better fit, so route it through Scoop
    # only and skip winget's real installer entirely.
    @{ Name = "Advanced IP Scanner";  WingetId = $null;                         ScoopId = "extras/advanced-ip-scanner" }
)

$ScoopGlobalDir = "C:\ProgramData\scoop"
$ScoopShimsDir = Join-Path $ScoopGlobalDir "shims"

function Test-WingetAvailable {
    return [bool](Get-Command winget -ErrorAction SilentlyContinue)
}

function Wait-ForWinget {
    <#
    winget (via the App Installer package) is provisioned per-user by an asynchronous Store
    process on first login - it will not exist yet on a brand-new account (e.g. pcsadmin, which
    per the documented process is the very first account ever logged into on a freshly-reset
    machine) until that finishes. Force a re-register (fast, no download, works fine for a real
    user account - just not for SYSTEM) and give it a few seconds to catch up before falling
    back to Scoop for everything.
    #>
    if (Test-WingetAvailable) { return }

    Write-Warning "winget not found yet - this is normal on a brand-new account (e.g. pcsadmin's very first login). Attempting to register it..."
    try {
        Add-AppxPackage -RegisterByFamilyName -MainPackage "Microsoft.DesktopAppInstaller_8wekyb3d8bbwe" -ErrorAction Stop
    } catch {
        Write-Warning "Add-AppxPackage registration attempt failed: $($_.Exception.Message)"
    }

    $retries = 0
    while (-not (Test-WingetAvailable) -and $retries -lt 6) {
        Start-Sleep -Seconds 5
        $retries++
    }

    if (-not (Test-WingetAvailable)) {
        Write-Warning "winget still not available after waiting - every app below will fall back to Scoop where possible. If that's unexpected, install 'App Installer' from the Microsoft Store manually (archive/installwinget.ps1 has an old, unverified third-party fallback method if that doesn't work)."
    }
}

function Test-ScoopInstalled {
    if (Get-Command scoop -ErrorAction SilentlyContinue) { return $true }
    return Test-Path (Join-Path $ScoopShimsDir "scoop.ps1")
}

function Install-Scoop {
    Write-Host "Scoop not found - installing it (admin + global scope)..."
    # Scoop's installer refuses to run elevated unless told to explicitly, and by default
    # installs per-user - neither works here: this whole pipeline runs elevated, and apps need
    # to be usable by whoever actually uses the machine (TempUser etc.), not just whichever
    # admin account ran setup.
    $env:SCOOP_GLOBAL = $ScoopGlobalDir
    $out = Invoke-Expression "& {$(Invoke-RestMethod get.scoop.sh)} -RunAsAdmin -ScoopDir '$ScoopGlobalDir' -ScoopGlobalDir '$ScoopGlobalDir'" 2>&1 | Out-String

    # Scoop only updates the *current user's* PATH, even for a global install - make the shims
    # folder reachable machine-wide so every account can actually run what gets installed. This
    # needs real admin rights (not just "elevated enough for winget") - warn and continue rather
    # than fail the whole app run if it can't write HKLM for some reason.
    try {
        $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
        if ($machinePath -notlike "*$ScoopShimsDir*") {
            [System.Environment]::SetEnvironmentVariable("Path", "$machinePath;$ScoopShimsDir", "Machine")
        }
    } catch {
        Write-Warning "Could not add Scoop's shims folder to the machine-wide PATH ($($_.Exception.Message)). Apps installed via Scoop may only be runnable by the account that installed them until this is fixed."
    }
    # Refresh this process's PATH so we can call `scoop`/`git` immediately without a new session.
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")

    # Scoop needs Git to add/use any bucket besides the built-in "main" one.
    $out += "`n--- installing git ---`n" + (& scoop install git 2>&1 | Out-String)
    return $out
}

function Test-GitAvailable {
    return [bool](Get-Command git -ErrorAction SilentlyContinue)
}

function Ensure-ScoopReady {
    <#
    Scoop needs Git for anything beyond the built-in "main" bucket, and (in current Scoop
    versions) even to update an already-installed app, since update checks for a newer Scoop
    release via Git first. Install-Scoop always installs Git right after bootstrapping Scoop
    itself - but if Scoop was already present on the machine from an earlier/manual setup, that
    bootstrap never runs, so Git can still be missing. Check for it independently every time.
    #>
    $output = ""
    if (-not (Test-ScoopInstalled)) {
        $output += Install-Scoop
    } elseif (-not (Test-GitAvailable)) {
        Write-Host "Scoop is installed but Git is missing - installing it..."
        $output += "`n--- installing git ---`n" + (& scoop install git 2>&1 | Out-String)
    }
    return $output
}

function Install-ViaScoop {
    param($App)
    $output = Ensure-ScoopReady
    if ($App.ScoopId -like "*/*") {
        $bucket = $App.ScoopId.Split('/')[0]
        $output += "`n--- adding bucket $bucket ---`n" + (& scoop bucket add $bucket 2>&1 | Out-String)
    }
    $output += "`n--- scoop install ---`n" + (& scoop install $App.ScoopId --global 2>&1 | Out-String)
    return $output
}

function Update-ViaScoop {
    param($App)
    $output = Ensure-ScoopReady
    $output += (& scoop update $App.ScoopId --global 2>&1 | Out-String)
    return $output
}

function Test-WingetAppInstalled {
    param($WingetId)
    $out = & winget list --id $WingetId --source winget --accept-source-agreements 2>&1 | Out-String
    return ($LASTEXITCODE -eq 0) -and ($out -match [regex]::Escape($WingetId))
}

function Test-ScoopAppInstalled {
    param($ScoopId)
    if (-not $ScoopId -or -not (Test-ScoopInstalled)) { return $false }
    $bareName = $ScoopId.Split('/')[-1]
    $out = & scoop list $bareName 2>&1 | Out-String
    return ($out -match [regex]::Escape($bareName))
}

function Test-AlreadyPresentFromOutput {
    <#
    winget install can fail (non-zero exit) even when the app is genuinely already there - e.g.
    it was installed by some means winget's own upgrade-matching recognizes but our
    Test-WingetAppInstalled pre-check didn't catch. Rather than treat that as a real failure and
    trigger an unnecessary Scoop install alongside an app that's already present (this happened
    with Google Chrome in testing - installed a redundant second copy via Scoop), check winget's
    own message for the standard "nothing to do" phrasing first.
    #>
    param($Output)
    return ($Output -match "No available upgrade found" -or $Output -match "already installed")
}

function Sync-AdvancedIPScannerToAppsDir {
    <#
    Advanced IP Scanner is the only genuinely portable app in this list (see the comment on its
    entry above - Scoop just unpacks it, no real installer). Copy the whole installed version
    folder (exe + its Qt DLLs, ~35MB - the exe alone won't run without them) into MerionIT\apps
    so a tech has a real, standalone, grab-and-go copy without needing Scoop on whatever machine
    they're troubleshooting from. Re-copies every run so it stays in sync with Scoop's own copy.
    #>
    $scoopAppRoot = Join-Path $ScoopGlobalDir "apps\advanced-ip-scanner"
    $current = Join-Path $scoopAppRoot "current"
    $source = if (Test-Path $current) {
        $current
    } else {
        Get-ChildItem $scoopAppRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $source) {
        Write-Warning "Could not find the installed Advanced IP Scanner folder under $scoopAppRoot to copy into apps\."
        return
    }

    $appsDir = Join-Path (Split-Path $PSScriptRoot -Parent) "apps"
    $dest = Join-Path $appsDir "advanced-ip-scanner"
    New-Item -ItemType Directory -Path $appsDir -Force | Out-Null
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    Copy-Item -Path $source -Destination $dest -Recurse -Force
    Write-Host "Copied Advanced IP Scanner to $dest for standalone use."
}

$AcrobatProUrl   = 'https://trials.adobe.com/AdobeProducts/APRO/Acrobat_HelpX/win32/Acrobat_DC_Web_x64_WWMUI.zip'
$AcrobatProStage = 'C:\MerionIT\Installers\AcrobatPro'
$AcrobatProSetup = Join-Path $AcrobatProStage 'Adobe Acrobat\setup.exe'

function Get-AcrobatMode {
    <#
    Returns 'Paid' (Acrobat Pro/Standard), 'Reader' or 'None'.
    The Uninstall list can't tell them apart: Reader from winget and full Acrobat both show as
    "Adobe Acrobat (64-bit)" (Adobe ships one app now). The old name-based check therefore treated
    every Reader machine as full Acrobat on a re-run (MRM8075-LT101's InstallLog, 2026-10-09).
    SCAPackageLevel in the installer key does tell them apart: 1 on Reader (MRM8075-LT101), 3 on Pro
    (MRQ3049-LT601), both checked 2026-12-03. 2 is assumed to be Standard (never seen); anything
    above 1 is paid either way.
    #>
    $k = Get-ItemProperty 'HKLM:\SOFTWARE\Adobe\Adobe Acrobat\DC\Installer' -ErrorAction SilentlyContinue
    if (-not $k -or -not $k.Path -or -not (Test-Path -LiteralPath $k.Path)) { return 'None' }
    $level = 0
    [void][int]::TryParse([string]$k.SCAPackageLevel, [ref]$level)
    if ($level -ge 2) { return 'Paid' }
    return 'Reader'
}

function Save-AcrobatProInstaller {
    <#
    Downloads the full Acrobat installer (the same zip Adobe's 64-bit download page gives you) and
    unpacks it to $AcrobatProStage. Unpacks into a temp folder first and only moves it into place once
    setup.exe is there and signed by Adobe, so a half-finished run never looks staged. The zip is
    deleted afterwards. Returns Ok + Detail; never throws.
    #>
    if (Test-Path -LiteralPath $AcrobatProSetup) {
        return [pscustomobject]@{ Ok = $true; Detail = "already staged at $AcrobatProSetup" }
    }
    $freeGB = [math]::Round((Get-PSDrive C).Free / 1GB, 1)
    if ($freeGB -lt 5) {
        return [pscustomobject]@{ Ok = $false; Detail = "only $freeGB GB free on C: (needs 5 GB to download and unpack) - not staged" }
    }
    $zip = Join-Path $AcrobatProStage 'download.zip'
    $tmp = Join-Path $AcrobatProStage 'unpacking'
    try {
        New-Item -ItemType Directory -Path $AcrobatProStage -Force | Out-Null
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        Write-Host "Downloading the full Adobe Acrobat installer (~1.6 GB) to $AcrobatProStage for a future Pro user..."
        $out = & curl.exe -L --fail --silent --show-error --retry 3 --retry-delay 10 -o $zip $AcrobatProUrl 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw "download failed (curl exit $LASTEXITCODE): $out - Adobe may have moved the file; the current link is on https://helpx.adobe.com/acrobat/kb/download-64-bit-installer.html" }
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $out = & tar.exe -xf $zip -C $tmp 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw "unzip failed (tar exit $LASTEXITCODE): $out" }
        $setup = Join-Path $tmp 'Adobe Acrobat\setup.exe'
        if (-not (Test-Path -LiteralPath $setup)) { throw "no 'Adobe Acrobat\setup.exe' in the zip - Adobe changed the package layout" }
        $sig = Get-AuthenticodeSignature -FilePath $setup
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Adobe Inc\.') {
            throw "setup.exe signature check failed (status $($sig.Status), signer '$($sig.SignerCertificate.Subject)')"
        }
        # A leftover 'Adobe Acrobat' folder without setup.exe (manual copy, old attempt) would make
        # Move-Item nest the new one inside it.
        $final = Join-Path $AcrobatProStage 'Adobe Acrobat'
        if (Test-Path -LiteralPath $final) { Remove-Item -LiteralPath $final -Recurse -Force }
        Move-Item -LiteralPath (Join-Path $tmp 'Adobe Acrobat') -Destination $AcrobatProStage
        return [pscustomobject]@{ Ok = $true; Detail = "staged at $AcrobatProSetup (signed by Adobe Inc.)" }
    } catch {
        return [pscustomobject]@{ Ok = $false; Detail = "$($_.Exception.Message)" }
    } finally {
        foreach ($p in $zip, $tmp) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue } }
    }
}

function Invoke-WingetInstall {
    <#
    Returns the output and the exit code together, because switching the override setting back off
    runs another winget command and would overwrite $LASTEXITCODE before the caller read it.
    #>
    param([string]$WingetId)
    $wingetArgs = @('install', '--id', $WingetId, '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements')
    $out = & winget @wingetArgs 2>&1 | Out-String
    $exit = $LASTEXITCODE
    if ($exit -ne 0 -and $AllowHashMismatch -and $out -match 'hash does not match') {
        Write-Warning "winget says the installer hash does not match for $WingetId. -AllowHashMismatch was given, so retrying with the hash check overridden."
        & winget settings --enable InstallerHashOverride | Out-Null
        try {
            $out += "`n--- retry with hash check overridden ---`n" + (& winget @wingetArgs --ignore-security-hash 2>&1 | Out-String)
            $exit = $LASTEXITCODE
        } finally {
            & winget settings --disable InstallerHashOverride | Out-Null
        }
    }
    return [pscustomobject]@{ Output = $out; ExitCode = $exit }
}

if ($SkipInstall) {
    Write-Host "-SkipInstall: skipping every app install and update. Run Install-Apps.ps1 again later without it."
    return
}

Wait-ForWinget

$acrobatModeAtStart = Get-AcrobatMode
Write-Host "Adobe Acrobat on this machine: $acrobatModeAtStart"

$results = foreach ($app in $Apps) {
    $method = $null
    $uninstallCmd = $null
    $success = $false
    $details = ""

    if ($app.WingetId -eq "Adobe.Acrobat.Reader.64-bit" -and $acrobatModeAtStart -eq 'Paid') {
        Write-Host "Paid Adobe Acrobat (Pro/Standard) is already installed - leaving Adobe alone."
        $success = $true
        $method = "skipped (paid Acrobat installed)"
        $uninstallCmd = "n/a"
        $details = "SCAPackageLevel is 2 or higher, so this is full Acrobat, not Reader. Reader's installer would refuse to run over it anyway (Adobe product conflict), and Acrobat covers PDF viewing."
    } elseif (-not $app.WingetId) {
        # Scoop-only/portable app - no real installer involved at all (see the comment on this
        # app's entry above for why).
        if (Test-ScoopAppInstalled -ScoopId $app.ScoopId) {
            Write-Host "$($app.Name) already installed (scoop) - checking for updates..."
            $details = Update-ViaScoop -App $app
            $success = $true
            $method = "scoop --global (already installed)"
            $uninstallCmd = "scoop uninstall $($app.ScoopId) --global"
        } else {
            Write-Host "Installing $($app.Name) via Scoop (portable, no real install)..."
            $details = Install-ViaScoop -App $app
            if ($LASTEXITCODE -eq 0) {
                $success = $true
                $method = "scoop --global (portable)"
                $uninstallCmd = "scoop uninstall $($app.ScoopId) --global"
            }
        }
    } elseif (Test-WingetAppInstalled -WingetId $app.WingetId) {
        Write-Host "$($app.Name) already installed (winget) - checking for updates..."
        $details = & winget upgrade --id $app.WingetId --source winget --silent --accept-package-agreements --accept-source-agreements 2>&1 | Out-String
        # A non-zero exit here usually just means "no update available" - the app being present
        # at all is success for our purposes.
        $success = $true
        $method = "winget (already installed)"
        $uninstallCmd = "winget uninstall --id $($app.WingetId)"
    } elseif (Test-ScoopAppInstalled -ScoopId $app.ScoopId) {
        Write-Host "$($app.Name) already installed (scoop) - checking for updates..."
        $details = Update-ViaScoop -App $app
        $success = $true
        $method = "scoop --global (already installed)"
        $uninstallCmd = "scoop uninstall $($app.ScoopId) --global"
    } else {
        Write-Host "Installing $($app.Name) via winget..."
        $install = Invoke-WingetInstall -WingetId $app.WingetId
        $details = $install.Output
        if ($install.ExitCode -eq 0) {
            $success = $true
            $method = "winget"
            $uninstallCmd = "winget uninstall --id $($app.WingetId)"
        } elseif (Test-AlreadyPresentFromOutput -Output $details) {
            Write-Host "$($app.Name) is already present per winget's own message - not a real failure, skipping Scoop."
            $success = $true
            $method = "winget (already installed - detected from install output)"
            $uninstallCmd = "winget uninstall --id $($app.WingetId)"
        } elseif ($app.ScoopId) {
            Write-Warning "$($app.Name) failed via winget - trying Scoop..."
            $scoopDetails = Install-ViaScoop -App $app
            $details += "`n--- Scoop fallback ---`n" + $scoopDetails
            if ($LASTEXITCODE -eq 0) {
                $success = $true
                $method = "scoop --global"
                $uninstallCmd = "scoop uninstall $($app.ScoopId) --global"
            }
        }
    }

    if ($success -and $app.Name -eq "Advanced IP Scanner") {
        Sync-AdvancedIPScannerToAppsDir
    }

    if (-not $success) {
        $viaText = if (-not $app.WingetId) { "Scoop" } elseif ($app.ScoopId) { "winget or Scoop" } else { "winget (no verified Scoop manifest exists for this app - see comments at the top of this script)" }
        Write-Warning "Failed to install $($app.Name) via $viaText - install it manually. See the Details column in $LogPath for why."
        $method = "FAILED"
        $uninstallCmd = "n/a"
    }

    [PSCustomObject]@{
        App       = $app.Name
        Method    = $method
        Uninstall = $uninstallCmd
        Details   = ($details -replace "\s+", " ").Trim()
        Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }
}

# Stage the full Acrobat installer for a possible Pro user, unless paid Acrobat is already here.
# Checked again now in case it changed during the run.
$results = @($results)
if ((Get-AcrobatMode) -ne 'Paid') {
    $stage = Save-AcrobatProInstaller
    if ($stage.Ok) {
        Write-Host "Acrobat Pro installer: $($stage.Detail)"
    } else {
        Write-Warning "Acrobat Pro installer not staged: $($stage.Detail). Reader is unaffected. Run Install-Apps.ps1 again later to retry."
    }
    $results += [PSCustomObject]@{
        App       = "Adobe Acrobat Pro installer (staged, not installed)"
        Method    = $(if ($stage.Ok) { "staged" } else { "FAILED (warning only)" })
        Uninstall = "delete $AcrobatProStage"
        Details   = $stage.Detail
        Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }
}

$results | Export-Csv -Path $LogPath -NoTypeInformation -Append
Write-Host "Install log written to $LogPath"
