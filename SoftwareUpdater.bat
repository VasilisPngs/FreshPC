@echo off
setlocal EnableExtensions DisableDelayedExpansion

>nul 2>&1 fltmc
if %errorlevel% neq 0 (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'cmd.exe' -ArgumentList '/c ""%~f0""' -Verb RunAs"
    exit /b
)

set "SCRIPT_PATH=%~f0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$path=$env:SCRIPT_PATH; $lines=Get-Content -LiteralPath $path; $marker=':POWERSHELL'; $index=[System.Array]::IndexOf($lines,$marker); if($index -lt 0){exit 1}; $code=$lines[($index+1)..($lines.Count-1)] -join [Environment]::NewLine; & ([scriptblock]::Create($code))"

pause
exit /b

:POWERSHELL

$logPath = Join-Path ([Environment]::GetFolderPath("Desktop")) "WindowsMaintenance.log"
Start-Transcript -LiteralPath $logPath -Force

function Get-OperationResultName {
    param(
        [int]$Code
    )

    switch ($Code) {
        0 { "NotStarted" }
        1 { "InProgress" }
        2 { "Succeeded" }
        3 { "SucceededWithErrors" }
        4 { "Failed" }
        5 { "Aborted" }
        default { "Unknown ($Code)" }
    }
}

function ConvertTo-Hex32 {
    param(
        [long]$Value
    )

    $bytes = [System.BitConverter]::GetBytes([int32]$Value)
    $uint32 = [System.BitConverter]::ToUInt32($bytes, 0)

    return ("0x{0:X8}" -f $uint32)
}

function Get-HResultDescription {
    param(
        [long]$Value
    )

    $hex = ConvertTo-Hex32 -Value $Value

    try {
        $hr = [int32]$Value
        $exception = New-Object System.Runtime.InteropServices.COMException("HRESULT $hex", $hr)
        return "$hex - $($exception.Message)"
    } catch {
        return $hex
    }
}

function Format-Bytes {
    param(
        [decimal]$Bytes
    )

    if ($Bytes -lt 1KB) {
        return "{0:N0} B" -f $Bytes
    }

    if ($Bytes -lt 1MB) {
        return "{0:N2} KB" -f ($Bytes / 1KB)
    }

    if ($Bytes -lt 1GB) {
        return "{0:N2} MB" -f ($Bytes / 1MB)
    }

    return "{0:N2} GB" -f ($Bytes / 1GB)
}

function Get-RegistryValueSafe {
    param(
        [string]$Path,
        [string]$Name
    )

    try {
        if (Test-Path -LiteralPath $Path) {
            return Get-ItemPropertyValue -LiteralPath $Path -Name $Name -ErrorAction Stop
        }

        return $null
    } catch {
        return $null
    }
}

function Show-ElevationStatus {

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    $isAdministrator = $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )

    Write-Host ""
    Write-Host "========================================"
    Write-Host "           SECURITY CONTEXT"
    Write-Host "========================================"
    Write-Host ""

    Write-Host "User:                    $($identity.Name)"
    Write-Host "Administrator:           $isAdministrator"
    Write-Host "Integrity level:         $(
        try {
            $identity.Groups |
                Where-Object { $_.Value -eq "S-1-16-12288" } |
                ForEach-Object { "High" }
        } catch {
            "Unknown"
        }
    )"

    Write-Host ""
}

function Show-OptionalUpdateSettings {

    $policyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
    $uxPath = "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings"

    $allowOptionalContent = Get-RegistryValueSafe `
        -Path $policyPath `
        -Name "SetAllowOptionalContent"

    $continuousInnovation = Get-RegistryValueSafe `
        -Path $uxPath `
        -Name "IsContinuousInnovationOptedIn"

    $allowMU = Get-RegistryValueSafe `
        -Path $uxPath `
        -Name "AllowMUUpdateService"

    Write-Host ""
    Write-Host "========================================"
    Write-Host "       WINDOWS UPDATE SETTINGS"
    Write-Host "========================================"
    Write-Host ""

    if ($null -eq $allowOptionalContent) {
        Write-Host "AllowOptionalContent policy: NOT CONFIGURED"
    } else {
        switch ([int]$allowOptionalContent) {
            1 { $description = "Automatically receive optional updates including CFRs" }
            2 { $description = "Automatically receive optional updates" }
            3 { $description = "Users can select which optional updates to receive" }
            default { $description = "Optional updates not automatically enabled" }
        }

        Write-Host "AllowOptionalContent policy: $allowOptionalContent"
        Write-Host "Policy description:          $description"
    }

    if ($null -eq $continuousInnovation) {
        Write-Host "Latest updates toggle:       NOT CONFIGURED"
        Write-Host "IsContinuousInnovationOptedIn: NOT CONFIGURED"
    } else {
        Write-Host "Latest updates toggle:       $(if ([int]$continuousInnovation -eq 1) { 'ENABLED' } else { 'DISABLED' })"
        Write-Host "IsContinuousInnovationOptedIn: $continuousInnovation"
    }

    if ($null -eq $allowMU) {
        Write-Host "Microsoft Update UX setting: NOT CONFIGURED"
        Write-Host "AllowMUUpdateService:        NOT CONFIGURED"
    } else {
        Write-Host "Microsoft Update UX setting: $(if ([int]$allowMU -eq 1) { 'ENABLED' } else { 'DISABLED' })"
        Write-Host "AllowMUUpdateService:        $allowMU"
    }

    Write-Host ""
}

function Show-SearcherConfiguration {
    param(
        $Searcher,
        [string]$Name
    )

    Write-Host ""
    Write-Host "========================================"
    Write-Host "        $Name SEARCHER CONFIGURATION"
    Write-Host "========================================"
    Write-Host ""

    Write-Host "Client application ID:             $($Searcher.ClientApplicationID)"
    Write-Host "Server selection:                  $($Searcher.ServerSelection)"
    Write-Host "Service ID:                        $($Searcher.ServiceID)"
    Write-Host "Online:                            $($Searcher.Online)"
    Write-Host "Include potentially superseded:   $($Searcher.IncludePotentiallySupersededUpdates)"
    Write-Host "Can auto-upgrade WUA service:      $($Searcher.CanAutomaticallyUpgradeService)"
    Write-Host ""
}

function Show-UpdateDetails {
    param(
        $Update,
        [int]$Index,
        [string]$Source,
        [string]$SearchType
    )

    $kb = ""
    try {
        if ($Update.KBArticleIDs.Count -gt 0) {
            $kb = ($Update.KBArticleIDs | ForEach-Object { "KB$_" }) -join ", "
        }
    } catch {
    }

    $categories = ""
    try {
        if ($Update.Categories.Count -gt 0) {
            $categories = ($Update.Categories | ForEach-Object { $_.Name }) -join ", "
        }
    } catch {
    }

    $cves = ""
    try {
        if ($Update.CveIDs.Count -gt 0) {
            $cves = ($Update.CveIDs | ForEach-Object { $_ }) -join ", "
        }
    } catch {
    }

    $securityBulletins = ""
    try {
        if ($Update.SecurityBulletinIDs.Count -gt 0) {
            $securityBulletins = ($Update.SecurityBulletinIDs | ForEach-Object { $_ }) -join ", "
        }
    } catch {
    }

    $supportUrl = "N/A"
    try {
        if ($Update.SupportUrl) {
            $supportUrl = $Update.SupportUrl
        }
    } catch {
    }

    $deploymentTime = "N/A"
    try {
        if ($Update.LastDeploymentChangeTime) {
            $deploymentTime = $Update.LastDeploymentChangeTime
        }
    } catch {
    }

    Write-Host "[$Index] $($Update.Title)"
    Write-Host "    Source:                  $Source"
    Write-Host "    Search type:             $SearchType"
    Write-Host "    Update ID:               $($Update.Identity.UpdateID)"
    Write-Host "    Revision:                $($Update.Identity.RevisionNumber)"
    Write-Host "    KB:                      $(if ($kb) { $kb } else { 'N/A' })"
    Write-Host "    Category:                $(if ($categories) { $categories } else { 'N/A' })"
    Write-Host "    CVE IDs:                 $(if ($cves) { $cves } else { 'N/A' })"
    Write-Host "    Security bulletin:       $(if ($securityBulletins) { $securityBulletins } else { 'N/A' })"
    Write-Host "    MSRC severity:           $($Update.MsrcSeverity)"
    Write-Host "    Is downloaded:           $($Update.IsDownloaded)"
    Write-Host "    Is installed:            $($Update.IsInstalled)"
    Write-Host "    Is hidden:               $($Update.IsHidden)"
    Write-Host "    Is mandatory:            $($Update.IsMandatory)"
    Write-Host "    Is uninstallable:        $($Update.IsUninstallable)"
    Write-Host "    Is beta:                 $($Update.IsBeta)"
    Write-Host "    Is present:              $($Update.IsPresent)"
    Write-Host "    Reboot required:         $($Update.RebootRequired)"
    Write-Host "    Max download size:       $($Update.MaxDownloadSize) bytes"
    Write-Host "    Min download size:       $($Update.MinDownloadSize) bytes"
    Write-Host "    Last deployment change:  $deploymentTime"
    Write-Host "    Support URL:             $supportUrl"
    Write-Host ""
}

function Show-UpdateHistory {
    param(
        $Searcher,
        [string]$Name,
        [int]$Count = 20
    )

    Write-Host ""
    Write-Host "========================================"
    Write-Host "        $Name UPDATE HISTORY"
    Write-Host "========================================"
    Write-Host ""

    try {
        $totalHistoryCount = $Searcher.GetTotalHistoryCount()

        Write-Host "Total history events: $totalHistoryCount"
        Write-Host ""

        if ($totalHistoryCount -le 0) {
            Write-Host "No update history events found."
            Write-Host ""
            return
        }

        $historyCount = [Math]::Min($Count, $totalHistoryCount)
        $history = $Searcher.QueryHistory(0, $historyCount)

        for ($i = 0; $i -lt $history.Count; $i++) {
            $entry = $history.Item($i)

            Write-Host "[$($i + 1)]"
            Write-Host "    Date:                  $($entry.Date)"
            Write-Host "    Title:                 $($entry.Title)"
            Write-Host "    Description:           $($entry.Description)"
            Write-Host "    Operation:             $($entry.Operation)"
            Write-Host "    Result code:           $($entry.ResultCode)"
            Write-Host "    Result:                $(Get-OperationResultName -Code ([int]$entry.ResultCode))"
            Write-Host "    HResult:               $($entry.HResult)"
            Write-Host "    HResult decoded:       $(Get-HResultDescription -Value ([long]$entry.HResult))"
            Write-Host "    Server selection:      $($entry.ServerSelection)"
            Write-Host "    Service ID:            $($entry.ServiceID)"
            Write-Host "    Update ID:             $($entry.UpdateIdentity.UpdateID)"
            Write-Host "    Revision:              $($entry.UpdateIdentity.RevisionNumber)"
            Write-Host "    Client application ID: $($entry.ClientApplicationID)"
            Write-Host ""
        }
    } catch {
        Write-Host "History query failed."
        Write-Host "Exception type: $($_.Exception.GetType().FullName)"
        Write-Host "Error: $($_.Exception.Message)"
        Write-Host ""
    }
}

function Search-UpdateSource {
    param(
        $Session,
        [string]$SourceName,
        [int]$ServerSelection,
        [string]$ServiceID,
        [string]$SearchType,
        [string]$Criteria,
        $AllUpdates,
        $SeenUpdates,
        [hashtable]$SourceSummary
    )

    $searcher = $Session.CreateUpdateSearcher()
    $searcher.ServerSelection = $ServerSelection
    $searcher.Online = $true
    $searcher.IncludePotentiallySupersededUpdates = $false
    $searcher.CanAutomaticallyUpgradeService = $false

    if ($ServerSelection -eq 3) {
        $searcher.ServiceID = $ServiceID
    }

    Write-Host ""
    Write-Host "----------------------------------------"
    Write-Host "$SourceName - $SearchType"
    Write-Host "----------------------------------------"
    Write-Host ""
    Write-Host "Criteria:"
    Write-Host $Criteria
    Write-Host ""

    try {
        $results = $searcher.Search($Criteria)
        $resultName = Get-OperationResultName -Code ([int]$results.ResultCode)

        Write-Host "Result code:      $($results.ResultCode)"
        Write-Host "Result:           $resultName"
        Write-Host "Updates returned: $($results.Updates.Count)"
        Write-Host "Warnings:         $($results.Warnings.Count)"
        Write-Host ""

        $SourceSummary[$SearchType] = @{
            ResultCode = [int]$results.ResultCode
            Result = $resultName
            Count = $results.Updates.Count
        }

        if ($results.Warnings.Count -gt 0) {
            Write-Host "SEARCH WARNINGS"
            Write-Host "---------------"

            for ($i = 0; $i -lt $results.Warnings.Count; $i++) {
                $warning = $results.Warnings.Item($i)

                Write-Host "[$($i + 1)]"
                Write-Host "    Message:          $($warning.Message)"
                Write-Host "    HResult:          $($warning.HResult)"
                Write-Host "    HResult decoded:  $(Get-HResultDescription -Value ([long]$warning.HResult))"
                Write-Host "    Context:          $($warning.Context)"
                Write-Host ""
            }
        }

        for ($i = 0; $i -lt $results.Updates.Count; $i++) {
            $update = $results.Updates.Item($i)

            if (-not $update.EulaAccepted) {
                try {
                    $update.AcceptEula() | Out-Null
                } catch {
                }
            }

            $key = "$($update.Identity.UpdateID)|$($update.Identity.RevisionNumber)"

            if ($SeenUpdates.ContainsKey($key)) {
                Write-Host "Duplicate skipped:"
                Write-Host "    $($update.Title)"
                Write-Host "    Existing source: $($SeenUpdates[$key])"
                Write-Host ""
            } else {
                $SeenUpdates[$key] = "$SourceName / $SearchType"
                $AllUpdates.Add($update) | Out-Null

                Show-UpdateDetails `
                    -Update $update `
                    -Index $AllUpdates.Count `
                    -Source $SourceName `
                    -SearchType $SearchType
            }
        }
    } catch {
        Write-Host "$SourceName search failed."
        Write-Host "Exception type: $($_.Exception.GetType().FullName)"
        Write-Host "Error: $($_.Exception.Message)"
        Write-Host "HResult: $($_.Exception.HResult)"
        Write-Host "HResult decoded: $(Get-HResultDescription -Value ([long]$_.Exception.HResult))"
        Write-Host ""

        $SourceSummary[$SearchType] = @{
            ResultCode = $null
            Result = "Failed"
            Count = 0
        }
    }
}

function Invoke-WuaDownloadWithProgress {
    param(
        $Session,
        $Updates
    )

    $downloader = $Session.CreateUpdateDownloader()
    $downloader.Updates = $Updates

    Write-Host ""
    Write-Host "========================================"
    Write-Host "            DOWNLOAD PHASE"
    Write-Host "========================================"
    Write-Host ""

    $job = $null

    try {
        $job = $downloader.BeginDownload($null, $null, $null)

        while (-not $job.IsCompleted) {
            try {
                $progress = $job.GetProgress()

                $overall = [int]$progress.PercentComplete
                $current = [int]$progress.CurrentUpdatePercentComplete
                $index = [int]$progress.CurrentUpdateIndex
                $downloaded = [decimal]$progress.TotalBytesDownloaded
                $total = [decimal]$progress.TotalBytesToDownload

                $currentTitle = "Update $($index + 1) of $($Updates.Count)"

                if ($index -ge 0 -and $index -lt $Updates.Count) {
                    $currentTitle = $Updates.Item($index).Title
                }

                $byteStatus = "$(Format-Bytes -Bytes $downloaded) / $(Format-Bytes -Bytes $total)"

                if ($total -gt 0) {
                    $bytePercent = [math]::Round(($downloaded / $total) * 100, 1)
                    $byteStatus = "$byteStatus ($bytePercent%)"
                }

                Write-Progress `
                    -Id 1 `
                    -Activity "Downloading Windows updates" `
                    -Status "$currentTitle | $overall% | $byteStatus" `
                    -PercentComplete $overall

                Write-Host "Download: $overall% | Current update: $current% | $byteStatus | $currentTitle"
            } catch {
            }

            Start-Sleep -Milliseconds 500
        }

        Write-Progress -Id 1 -Activity "Downloading Windows updates" -Completed

        $finalProgress = $job.GetProgress()
        $finalDownloaded = [decimal]$finalProgress.TotalBytesDownloaded
        $finalTotal = [decimal]$finalProgress.TotalBytesToDownload

        Write-Host ""
        Write-Host "Download completed."
        Write-Host "Overall download progress: $($finalProgress.PercentComplete)%"
        Write-Host "Downloaded:                $(Format-Bytes -Bytes $finalDownloaded)"
        Write-Host "Total:                     $(Format-Bytes -Bytes $finalTotal)"

        for ($i = 0; $i -lt $Updates.Count; $i++) {
            $result = $finalProgress.GetUpdateResult($i)

            Write-Host ""
            Write-Host "[$($i + 1)] $($Updates.Item($i).Title)"
            Write-Host "    Download result:       $($result.ResultCode)"
            Write-Host "    Download status:       $(Get-OperationResultName -Code ([int]$result.ResultCode))"
            Write-Host "    Download HResult:      $($result.HResult)"
            Write-Host "    Download HResult dec:  $(Get-HResultDescription -Value ([long]$result.HResult))"
            Write-Host "    Is downloaded:         $($Updates.Item($i).IsDownloaded)"
        }

        return $finalProgress
    } catch {
        Write-Progress -Id 1 -Activity "Downloading Windows updates" -Completed

        Write-Host ""
        Write-Host "Windows Update download failed."
        Write-Host "Exception type: $($_.Exception.GetType().FullName)"
        Write-Host "Error: $($_.Exception.Message)"
        Write-Host "HResult: $($_.Exception.HResult)"
        Write-Host "HResult decoded: $(Get-HResultDescription -Value ([long]$_.Exception.HResult))"
        return $null
    } finally {
        if ($job) {
            try {
                $job.CleanUp()
            } catch {
            }
        }
    }
}

function Invoke-WuaInstallWithProgress {
    param(
        $Session,
        $Updates
    )

    $installer = $Session.CreateUpdateInstaller()
    $installer.Updates = $Updates

    Write-Host ""
    Write-Host "========================================"
    Write-Host "           INSTALLATION PHASE"
    Write-Host "========================================"
    Write-Host ""

    $job = $null

    try {
        $job = $installer.BeginInstall($null, $null, $null)

        while (-not $job.IsCompleted) {
            try {
                $progress = $job.GetProgress()

                $overall = [int]$progress.PercentComplete
                $current = [int]$progress.CurrentUpdatePercentComplete
                $index = [int]$progress.CurrentUpdateIndex

                $currentTitle = "Update $($index + 1) of $($Updates.Count)"

                if ($index -ge 0 -and $index -lt $Updates.Count) {
                    $currentTitle = $Updates.Item($index).Title
                }

                Write-Progress `
                    -Id 2 `
                    -Activity "Installing Windows updates" `
                    -Status "$currentTitle - $current%" `
                    -PercentComplete $overall

                Write-Host "Install: $overall% | Current update: $current% | $currentTitle"
            } catch {
            }

            Start-Sleep -Milliseconds 500
        }

        Write-Progress -Id 2 -Activity "Installing Windows updates" -Completed

        $finalProgress = $job.GetProgress()

        Write-Host ""
        Write-Host "Installation completed."
        Write-Host "Overall installation progress: $($finalProgress.PercentComplete)%"

        for ($i = 0; $i -lt $Updates.Count; $i++) {
            $result = $finalProgress.GetUpdateResult($i)

            Write-Host ""
            Write-Host "[$($i + 1)] $($Updates.Item($i).Title)"
            Write-Host "    Install result:         $($result.ResultCode)"
            Write-Host "    Install status:         $(Get-OperationResultName -Code ([int]$result.ResultCode))"
            Write-Host "    Install HResult:        $($result.HResult)"
            Write-Host "    Install HResult dec:    $(Get-HResultDescription -Value ([long]$result.HResult))"
            Write-Host "    Reboot required:        $($result.RebootRequired)"
            Write-Host "    Is installed:           $($Updates.Item($i).IsInstalled)"
        }

        return $finalProgress
    } catch {
        Write-Progress -Id 2 -Activity "Installing Windows updates" -Completed

        Write-Host ""
        Write-Host "Windows Update installation failed."
        Write-Host "Exception type: $($_.Exception.GetType().FullName)"
        Write-Host "Error: $($_.Exception.Message)"
        Write-Host "HResult: $($_.Exception.HResult)"
        Write-Host "HResult decoded: $(Get-HResultDescription -Value ([long]$_.Exception.HResult))"
        return $null
    } finally {
        if ($job) {
            try {
                $job.CleanUp()
            } catch {
            }
        }
    }
}

Show-ElevationStatus

Write-Host ""
Write-Host "========================================"
Write-Host "        APPLICATION UPDATES"
Write-Host "========================================"
Write-Host ""

Write-Host "Updating WinGet sources..."
winget source update
$wingetSourceExitCode = $LASTEXITCODE

Write-Host ""
Write-Host "WinGet source update exit code: $wingetSourceExitCode"
Write-Host ""

Write-Host "Available application updates:"
Write-Host ""

winget list --upgrade-available --include-unknown --accept-source-agreements
$wingetListBeforeExitCode = $LASTEXITCODE

Write-Host ""
Write-Host "WinGet list exit code: $wingetListBeforeExitCode"
Write-Host ""

Write-Host "Installing application updates:"
Write-Host ""

winget upgrade --all --include-unknown --silent --disable-interactivity --accept-package-agreements --accept-source-agreements
$wingetUpgradeExitCode = $LASTEXITCODE

Write-Host ""
Write-Host "WinGet upgrade exit code: $wingetUpgradeExitCode"
Write-Host ""

Write-Host "Remaining application updates:"
Write-Host ""

winget list --upgrade-available --include-unknown --accept-source-agreements
$wingetListAfterExitCode = $LASTEXITCODE

Write-Host ""
Write-Host "WinGet final list exit code: $wingetListAfterExitCode"

Write-Host ""
Write-Host "========================================"
Write-Host "        MICROSOFT DEFENDER"
Write-Host "========================================"
Write-Host ""

try {
    $defenderBefore = Get-MpComputerStatus -ErrorAction Stop

    Write-Host "Defender provider: AVAILABLE"
    Write-Host "Current signature version: $($defenderBefore.AntivirusSignatureVersion)"
    Write-Host "Current signature date:    $($defenderBefore.AntivirusSignatureLastUpdated)"
    Write-Host "Antivirus enabled:         $($defenderBefore.AntivirusEnabled)"
    Write-Host "Antispyware enabled:       $($defenderBefore.AntispywareEnabled)"
    Write-Host ""

    Write-Host "Updating Defender signatures..."

    Update-MpSignature -ErrorAction Stop

    $defenderAfter = Get-MpComputerStatus -ErrorAction Stop

    Write-Host ""
    Write-Host "Defender update: SUCCESS"
    Write-Host "New signature version:     $($defenderAfter.AntivirusSignatureVersion)"
    Write-Host "New signature date:        $($defenderAfter.AntivirusSignatureLastUpdated)"
    Write-Host "Antivirus enabled:         $($defenderAfter.AntivirusEnabled)"
    Write-Host "Antispyware enabled:       $($defenderAfter.AntispywareEnabled)"
} catch {
    Write-Host ""
    Write-Host "Defender provider/update: UNAVAILABLE OR FAILED"
    Write-Host "Exception type: $($_.Exception.GetType().FullName)"
    Write-Host "Error: $($_.Exception.Message)"
}

Show-OptionalUpdateSettings

Write-Host ""
Write-Host "========================================"
Write-Host "          WINDOWS UPDATE SCAN"
Write-Host "========================================"
Write-Host ""

try {
    Get-CimInstance `
        -Namespace "Root\cimv2\mdm\dmmap" `
        -ClassName "MDM_EnterpriseModernAppManagement_AppManagement01" `
        -ErrorAction Stop |
        Invoke-CimMethod `
            -MethodName UpdateScanMethod `
            -ErrorAction Stop |
        Out-Null

    Write-Host "Windows Update scan request: SUCCESS"
} catch {
    Write-Host "Windows Update scan request: FAILED"
    Write-Host "Exception type: $($_.Exception.GetType().FullName)"
    Write-Host "Error: $($_.Exception.Message)"
}

$session = New-Object -ComObject Microsoft.Update.Session
$session.ClientApplicationID = "WindowsMaintenance"

$softwareMandatoryCriteria = "IsInstalled=0 and IsHidden=0 and Type='Software' and DeploymentAction='Installation'"
$softwareOptionalCriteria = "IsInstalled=0 and IsHidden=0 and Type='Software' and DeploymentAction='OptionalInstallation'"
$driverMandatoryCriteria = "IsInstalled=0 and IsHidden=0 and Type='Driver' and DeploymentAction='Installation'"
$driverOptionalCriteria = "IsInstalled=0 and IsHidden=0 and Type='Driver' and DeploymentAction='OptionalInstallation'"

$allUpdates = New-Object -ComObject Microsoft.Update.UpdateColl
$seenUpdates = @{}

Write-Host ""
Write-Host "========================================"
Write-Host "        MICROSOFT UPDATE SERVICE"
Write-Host "========================================"
Write-Host ""

$serviceManager = New-Object -ComObject Microsoft.Update.ServiceManager

try {
    $serviceManager.AddService2(
        "7971f918-a847-4430-9279-4a52d1efe18d",
        7,
        ""
    ) | Out-Null

    Write-Host "Microsoft Update service registration: SUCCESS"
} catch {
    Write-Host "Microsoft Update service registration: ALREADY AVAILABLE OR SKIPPED"
    Write-Host "Exception type: $($_.Exception.GetType().FullName)"
    Write-Host "Error: $($_.Exception.Message)"
}

Write-Host ""
Write-Host "========================================"
Write-Host "       UPDATE HISTORY BEFORE SEARCH"
Write-Host "========================================"
Write-Host ""

$historySearcher = $session.CreateUpdateSearcher()
$historySearcher.ServerSelection = 2
$historySearcher.Online = $true
$historySearcher.IncludePotentiallySupersededUpdates = $false

Show-SearcherConfiguration `
    -Searcher $historySearcher `
    -Name "WINDOWS UPDATE"

Show-UpdateHistory `
    -Searcher $historySearcher `
    -Name "WINDOWS UPDATE" `
    -Count 20

Write-Host ""
Write-Host "========================================"
Write-Host "          WINDOWS UPDATE"
Write-Host "========================================"
Write-Host ""

$windowsUpdateSearcher = $session.CreateUpdateSearcher()
$windowsUpdateSearcher.ServerSelection = 2
$windowsUpdateSearcher.Online = $true
$windowsUpdateSearcher.IncludePotentiallySupersededUpdates = $false
$windowsUpdateSearcher.CanAutomaticallyUpgradeService = $false

Show-SearcherConfiguration `
    -Searcher $windowsUpdateSearcher `
    -Name "WINDOWS UPDATE"

$windowsSummary = @{}

Search-UpdateSource `
    -Session $session `
    -SourceName "Windows Update" `
    -ServerSelection 2 `
    -ServiceID "" `
    -SearchType "Software - Installation" `
    -Criteria $softwareMandatoryCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $windowsSummary

Search-UpdateSource `
    -Session $session `
    -SourceName "Windows Update" `
    -ServerSelection 2 `
    -ServiceID "" `
    -SearchType "Software - OptionalInstallation" `
    -Criteria $softwareOptionalCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $windowsSummary

Search-UpdateSource `
    -Session $session `
    -SourceName "Windows Update" `
    -ServerSelection 2 `
    -ServiceID "" `
    -SearchType "Driver - Installation" `
    -Criteria $driverMandatoryCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $windowsSummary

Search-UpdateSource `
    -Session $session `
    -SourceName "Windows Update" `
    -ServerSelection 2 `
    -ServiceID "" `
    -SearchType "Driver - OptionalInstallation" `
    -Criteria $driverOptionalCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $windowsSummary

Write-Host ""
Write-Host "========================================"
Write-Host "          MICROSOFT UPDATE"
Write-Host "========================================"
Write-Host ""

$microsoftUpdateSearcher = $session.CreateUpdateSearcher()
$microsoftUpdateSearcher.ServerSelection = 3
$microsoftUpdateSearcher.ServiceID = "7971f918-a847-4430-9279-4a52d1efe18d"
$microsoftUpdateSearcher.Online = $true
$microsoftUpdateSearcher.IncludePotentiallySupersededUpdates = $false
$microsoftUpdateSearcher.CanAutomaticallyUpgradeService = $false

Show-SearcherConfiguration `
    -Searcher $microsoftUpdateSearcher `
    -Name "MICROSOFT UPDATE"

$microsoftSummary = @{}

Search-UpdateSource `
    -Session $session `
    -SourceName "Microsoft Update" `
    -ServerSelection 3 `
    -ServiceID "7971f918-a847-4430-9279-4a52d1efe18d" `
    -SearchType "Software - Installation" `
    -Criteria $softwareMandatoryCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $microsoftSummary

Search-UpdateSource `
    -Session $session `
    -SourceName "Microsoft Update" `
    -ServerSelection 3 `
    -ServiceID "7971f918-a847-4430-9279-4a52d1efe18d" `
    -SearchType "Software - OptionalInstallation" `
    -Criteria $softwareOptionalCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $microsoftSummary

Search-UpdateSource `
    -Session $session `
    -SourceName "Microsoft Update" `
    -ServerSelection 3 `
    -ServiceID "7971f918-a847-4430-9279-4a52d1efe18d" `
    -SearchType "Driver - Installation" `
    -Criteria $driverMandatoryCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $microsoftSummary

Search-UpdateSource `
    -Session $session `
    -SourceName "Microsoft Update" `
    -ServerSelection 3 `
    -ServiceID "7971f918-a847-4430-9279-4a52d1efe18d" `
    -SearchType "Driver - OptionalInstallation" `
    -Criteria $driverOptionalCriteria `
    -AllUpdates $allUpdates `
    -SeenUpdates $seenUpdates `
    -SourceSummary $microsoftSummary

Write-Host ""
Write-Host "========================================"
Write-Host "          UPDATE SUMMARY"
Write-Host "========================================"
Write-Host ""

Write-Host "Windows Update - Software Installation:            $(if ($windowsSummary.ContainsKey('Software - Installation')) { $windowsSummary['Software - Installation'].Count } else { 0 })"
Write-Host "Windows Update - Software OptionalInstallation:    $(if ($windowsSummary.ContainsKey('Software - OptionalInstallation')) { $windowsSummary['Software - OptionalInstallation'].Count } else { 0 })"
Write-Host "Windows Update - Driver Installation:              $(if ($windowsSummary.ContainsKey('Driver - Installation')) { $windowsSummary['Driver - Installation'].Count } else { 0 })"
Write-Host "Windows Update - Driver OptionalInstallation:      $(if ($windowsSummary.ContainsKey('Driver - OptionalInstallation')) { $windowsSummary['Driver - OptionalInstallation'].Count } else { 0 })"
Write-Host ""
Write-Host "Microsoft Update - Software Installation:          $(if ($microsoftSummary.ContainsKey('Software - Installation')) { $microsoftSummary['Software - Installation'].Count } else { 0 })"
Write-Host "Microsoft Update - Software OptionalInstallation:  $(if ($microsoftSummary.ContainsKey('Software - OptionalInstallation')) { $microsoftSummary['Software - OptionalInstallation'].Count } else { 0 })"
Write-Host "Microsoft Update - Driver Installation:            $(if ($microsoftSummary.ContainsKey('Driver - Installation')) { $microsoftSummary['Driver - Installation'].Count } else { 0 })"
Write-Host "Microsoft Update - Driver OptionalInstallation:    $(if ($microsoftSummary.ContainsKey('Driver - OptionalInstallation')) { $microsoftSummary['Driver - OptionalInstallation'].Count } else { 0 })"
Write-Host ""
Write-Host "Unique updates to process:                          $($allUpdates.Count)"
Write-Host ""

if ($allUpdates.Count -eq 0) {
    Write-Host "No unique Windows or driver updates were found."
} else {
    $downloadProgress = Invoke-WuaDownloadWithProgress `
        -Session $session `
        -Updates $allUpdates

    if ($downloadProgress) {
        $installProgress = Invoke-WuaInstallWithProgress `
            -Session $session `
            -Updates $allUpdates
    }
}

Write-Host ""
Write-Host "========================================"
Write-Host "        POST-INSTALLATION STATE"
Write-Host "========================================"
Write-Host ""

for ($i = 0; $i -lt $allUpdates.Count; $i++) {
    $update = $allUpdates.Item($i)

    Write-Host "[$($i + 1)] $($update.Title)"
    Write-Host "    Is installed:           $($update.IsInstalled)"
    Write-Host "    Is downloaded:          $($update.IsDownloaded)"
    Write-Host "    Is present:             $($update.IsPresent)"
    Write-Host "    Reboot required:        $($update.RebootRequired)"
    Write-Host ""
}

Write-Host ""
Write-Host "========================================"
Write-Host "         UPDATE HISTORY AFTER"
Write-Host "========================================"
Write-Host ""

Show-UpdateHistory `
    -Searcher $historySearcher `
    -Name "WINDOWS UPDATE" `
    -Count 20

Write-Host ""
Write-Host "========================================"
Write-Host "             TEMP CLEANUP"
Write-Host "========================================"
Write-Host ""

$tempPaths = @(
    $env:TEMP,
    $env:TMP,
    "$env:SystemRoot\Temp"
) | Where-Object {
    $_ -and (Test-Path -LiteralPath $_)
} | Select-Object -Unique

foreach ($tempPath in $tempPaths) {
    Write-Host "Cleaning: $tempPath"

    Get-ChildItem `
        -LiteralPath $tempPath `
        -Force `
        -ErrorAction SilentlyContinue |
        Remove-Item `
            -Recurse `
            -Force `
            -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "========================================"
Write-Host "               COMPLETED"
Write-Host "========================================"
Write-Host ""
Write-Host "Log file: $logPath"
Write-Host ""

Stop-Transcript