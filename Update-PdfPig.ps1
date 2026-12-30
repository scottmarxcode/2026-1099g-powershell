#Requires -Version 7.4
<#
.SYNOPSIS
Updates only this solution's bundled PdfPig libraries to a stable release.
.EXAMPLE
pwsh -NoProfile -File .\Update-PdfPig.ps1 -CheckOnly
.EXAMPLE
pwsh -NoProfile -File .\Update-PdfPig.ps1
.EXAMPLE
pwsh -NoProfile -File .\Update-PdfPig.ps1 -PackagePath .\PdfPig.0.1.16.nupkg -Force
#>
[CmdletBinding()]
param(
    [ValidatePattern('^\d+\.\d+\.\d+(?:\.\d+)?$')][string] $Version,
    [string] $PackagePath,
    [string] $LicensePath,
    [switch] $CheckOnly,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
$solutionRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$libraryPath = Join-Path $solutionRoot 'lib'
$updateRoot = Join-Path $solutionRoot '.pdfpig-updates'
$runRoot = $null
$updateLock = $null
$previousLibrary = $null
$libraryMoved = $false
$candidateInstalled = $false
$changedFiles = [Collections.Generic.List[string]]::new()
$originalFiles = @{}
$utf8 = [Text.UTF8Encoding]::new($false)

function Assert-LocalPath([string] $Path) {
    $full = [IO.Path]::GetFullPath($Path)
    if (!$full.StartsWith($solutionRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Path is outside this solution: $full"
    }
    $part = $full
    while ($part -ne $solutionRoot) {
        if (Test-Path -LiteralPath $part) {
            if ((Get-Item -Force -LiteralPath $part).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Linked paths are not supported: $part"
            }
        }
        $part = [IO.Path]::GetDirectoryName($part)
    }
}

function Write-UpdateMessage([string] $Message) {
    Write-Host $Message
    if ($runRoot) {
        [IO.File]::AppendAllText((Join-Path $runRoot 'update.log'), "$(Get-Date -Format o) $Message`n", $utf8)
    }
}

function Get-VersionNumber([string] $Text) {
    $parts = @($Text.Split('.'))
    while ($parts.Count -lt 4) { $parts += '0' }
    return [version]($parts -join '.')
}

function Read-ZipText($Archive, [string] $Name) {
    $entry = $Archive.GetEntry($Name)
    if (!$entry) { throw "Package entry is missing: $Name" }
    $reader = [IO.StreamReader]::new($entry.Open())
    try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
}

function Get-PdfPigMetadata([string] $Path) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        [xml] $xml = Read-ZipText $zip 'PdfPig.nuspec'
        $metadata = $xml.SelectSingleNode('/*[local-name()="package"]/*[local-name()="metadata"]')
        if ([string]$metadata.id -ine 'PdfPig' -or [string]$metadata.version -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$') {
            throw 'Expected a stable PdfPig NuGet package.'
        }
        return $metadata
    }
    finally { $zip.Dispose() }
}

function Invoke-ExporterProcess([string] $Folder, [string] $InputFolder, [string] $OutputFolder) {
    $processInfo = [Diagnostics.ProcessStartInfo]::new()
    $processInfo.FileName = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true
    $processInfo.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.WorkingDirectory = $Folder
    foreach ($argument in @('-NoLogo','-NoProfile','-NonInteractive','-File', (Join-Path $Folder 'Export-1099G.ps1'),
            '-Directory',$InputFolder,'-OutputDirectory',$OutputFolder)) {
        $processInfo.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $processInfo
    try {
        [void] $process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(60000)) {
            $process.Kill($true)
            $process.WaitForExit()
            throw 'The sample export exceeded 60 seconds.'
        }
        $outputText = $stdout.GetAwaiter().GetResult() + $stderr.GetAwaiter().GetResult()
        [IO.File]::WriteAllText((Join-Path $Folder 'sample-export.log'), $outputText, $utf8)
        if ($process.ExitCode -ne 0) { throw "Sample export failed. See $(Join-Path $Folder 'sample-export.log')" }
    }
    finally { $process.Dispose() }
}

# These two tiny, fictional PDFs are generated only while updating. They are not
# a separate validation application and never use the user's forms or saved map.
function New-SamplePdf([string] $Path, [bool] $Interactive) {
    $account = if ($Interactive) { 'UPDATE-FORM' } else { 'UPDATE-FLAT' }
    $values = [ordered]@{
        'f2_1[0]' = @('2026',420,690)
        'f2_11[0]' = @('XXX-XX-1234',175,651)
        'f2_12[0]' = @('Sample Recipient',55,627)
        'f2_13[0]' = @('123 Sample Street',55,603)
        'f2_14[0]' = @('Apt 2',234,603)
        'f2_15[0]' = @('Sample City',55,579)
        'f2_16[0]' = @('FL',140,579)
        'f2_18[0]' = @('32501',234,579)
        'f2_19[0]' = @($account,55,555)
        'f2_28[0]' = @('125.00',410,591)
    }
    $objects = [Collections.Generic.List[string]]::new()
    $objects.Add('<< /Type /Catalog /Pages 2 0 R' + $(if ($Interactive) { ' /AcroForm 6 0 R' }) + ' >>')
    $objects.Add('<< /Type /Pages /Kids [3 0 R] /Count 1 >>')
    $annotationRefs = if ($Interactive) { (8..17 | ForEach-Object { "$_ 0 R" }) -join ' ' } else { '' }
    $objects.Add("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R /Annots [$annotationRefs] >>")
    $objects.Add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>')
    $commands = if ($Interactive) { 'BT /F1 8 Tf 50 720 Td (Fictional update sample) Tj ET' } else {
        ($values.Values | ForEach-Object { "BT /F1 8 Tf $($_[1]) $($_[2]) Td ($($_[0])) Tj ET" }) -join "`n"
    }
    $objects.Add("<< /Length $([Text.Encoding]::ASCII.GetByteCount($commands)) >>`nstream`n$commands`nendstream")
    if ($Interactive) {
        $objects.Add('<< /Fields [7 0 R] /NeedAppearances true /DR << /Font << /F1 4 0 R >> >> /DA (/F1 8 Tf 0 g) >>')
        $objects.Add("<< /T (CopyB[0]) /Kids [$annotationRefs] >>")
        foreach ($key in $values.Keys) {
            $value, $x, $y = $values[$key]
            $objects.Add("<< /Type /Annot /Subtype /Widget /FT /Tx /Parent 7 0 R /P 3 0 R /T ($key) /V ($value) /Rect [$x $y $($x+100) $($y+10)] /DA (/F1 8 Tf 0 g) >>")
        }
    }
    $pdfText = [Text.StringBuilder]::new("%PDF-1.4`n")
    $offsets = [Collections.Generic.List[int]]::new()
    for ($i = 0; $i -lt $objects.Count; $i++) {
        $offsets.Add($pdfText.Length)
        [void] $pdfText.Append("$($i+1) 0 obj`n$($objects[$i])`nendobj`n")
    }
    $xref = $pdfText.Length
    [void] $pdfText.Append("xref`n0 $($objects.Count+1)`n0000000000 65535 f `n")
    foreach ($offset in $offsets) { [void] $pdfText.Append($offset.ToString('D10') + " 00000 n `n") }
    [void] $pdfText.Append("trailer`n<< /Size $($objects.Count+1) /Root 1 0 R >>`nstartxref`n$xref`n%%EOF`n")
    [IO.File]::WriteAllText($Path, $pdfText.ToString(), [Text.Encoding]::ASCII)
}

function Test-CandidateLibrary([string] $Library, [string] $Name) {
    $sampleRoot = Join-Path $runRoot $Name
    [void] [IO.Directory]::CreateDirectory($sampleRoot)
    Copy-Item -LiteralPath (Join-Path $solutionRoot 'Export-1099G.ps1') -Destination $sampleRoot
    Copy-Item -LiteralPath $Library -Destination (Join-Path $sampleRoot 'lib') -Recurse
    $inputRoot = Join-Path $sampleRoot 'forms'
    $outputRoot = Join-Path $sampleRoot 'output'
    [void] [IO.Directory]::CreateDirectory($inputRoot)
    New-SamplePdf (Join-Path $inputRoot 'flat.pdf') $false
    New-SamplePdf (Join-Path $inputRoot 'form.pdf') $true
    Invoke-ExporterProcess $sampleRoot $inputRoot $outputRoot
    $rows = @(Import-Csv -LiteralPath (Join-Path $outputRoot '2026-1099g.csv'))
    if ($rows.Count -ne 2 -or ($rows.Customer_ID -join ',') -cne 'UPDATE-FLAT,UPDATE-FORM') {
        throw 'Sample PDFs did not produce the two expected records.'
    }
    foreach ($row in $rows) {
        if (($row.PSObject.Properties.Name -join ',') -cne 'Customer_ID,Amount,SSN,Name,Address,CityStateZip' -or
            $row.Amount -cne '125.00' -or $row.SSN -cne 'XXX-XX-1234' -or $row.Name -cne 'Sample Recipient' -or
            $row.Address -cne '123 Sample Street Apt 2' -or $row.CityStateZip -cne 'Sample City, FL 32501') {
            throw 'Sample export values changed; the candidate was not accepted.'
        }
    }
    Write-UpdateMessage "Passed ${Name}: flattened and interactive sample exports."
}

try {
    foreach ($managedPath in @($libraryPath, $updateRoot, (Join-Path $solutionRoot 'Export-1099G.ps1'),
            (Join-Path $solutionRoot 'PdfPig-LICENSE.txt'), (Join-Path $solutionRoot 'README.md'), (Join-Path $solutionRoot 'README.txt'))) {
        Assert-LocalPath $managedPath
    }
    if (!(Test-Path -LiteralPath (Join-Path $solutionRoot 'Export-1099G.ps1') -PathType Leaf) -or
        !(Test-Path -LiteralPath $libraryPath -PathType Container)) { throw 'Keep this script beside Export-1099G.ps1 and lib.' }
    foreach ($item in Get-ChildItem -LiteralPath $libraryPath -Recurse -Force) { Assert-LocalPath $item.FullName }
    $currentText = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $libraryPath 'UglyToad.PdfPig.dll')).ProductVersion
    if ($currentText -notmatch '^(\d+\.\d+\.\d+(?:\.\d+)?)(?:\+|$)') { throw 'Cannot identify the installed stable PdfPig version.' }
    $currentVersion = $Matches[1]
    $sourceUri = $null
    if ($PackagePath) {
        $PackagePath = (Get-Item -LiteralPath $PackagePath).FullName
        $metadata = Get-PdfPigMetadata $PackagePath
        $targetVersion = [string]$metadata.version
        if ($Version -and (Get-VersionNumber $Version) -ne (Get-VersionNumber $targetVersion)) { throw 'Version does not match PackagePath.' }
    }
    else {
        $feed = Invoke-RestMethod 'https://api.nuget.org/v3/index.json' -TimeoutSec 60 -MaximumRetryCount 2
        $baseAddress = @($feed.resources | Where-Object { $_.'@type' -eq 'PackageBaseAddress/3.0.0' })[0].'@id'
        if (!$baseAddress -or ([uri]$baseAddress).Scheme -ne 'https') { throw 'NuGet package service was not found.' }
        $targetVersion = $Version
        if (!$targetVersion) {
            $searchAddress = @($feed.resources | Where-Object { $_.'@type' -eq 'SearchQueryService/3.5.0' })[0].'@id'
            if (!$searchAddress -or ([uri]$searchAddress).Scheme -ne 'https') { throw 'NuGet stable-version search service was not found.' }
            $result = Invoke-RestMethod ($searchAddress + '?q=packageid%3APdfPig&prerelease=false&semVerLevel=2.0.0&take=1') -TimeoutSec 60 -MaximumRetryCount 2
            $targetVersion = [string](@($result.data | Where-Object { $_.id -ieq 'PdfPig' })[0].version)
        }
        if ($targetVersion -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$') { throw 'NuGet did not return a stable version.' }
        $sourceUri = $baseAddress.TrimEnd('/') + "/pdfpig/$targetVersion/pdfpig.$targetVersion.nupkg"
    }
    Write-Host "Installed: $currentVersion; target stable release: $targetVersion"
    if ($CheckOnly) { Write-Host 'Check only; no solution files changed.'; exit 0 }
    $comparison = (Get-VersionNumber $targetVersion).CompareTo((Get-VersionNumber $currentVersion))
    if ($comparison -lt 0) { throw 'Downgrades are not supported. Restore a retained previous-lib backup instead.' }
    if ($comparison -eq 0 -and !$Force) { Write-Host 'Already installed. Use -Force to reinstall and run the sample export checks.'; exit 0 }
    [void] [IO.Directory]::CreateDirectory($updateRoot)
    $updateLock = [IO.File]::Open((Join-Path $updateRoot 'update.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $runRoot = Join-Path $updateRoot ('run-' + [guid]::NewGuid().ToString('N'))
    [void] [IO.Directory]::CreateDirectory($runRoot)
    Write-UpdateMessage "Updating $currentVersion to $targetVersion. Do not run exports during this update."
    $packageCopy = Join-Path $runRoot 'PdfPig.nupkg'
    if ($PackagePath) { Copy-Item -LiteralPath $PackagePath -Destination $packageCopy }
    else { Invoke-WebRequest $sourceUri -OutFile $packageCopy -TimeoutSec 120 -MaximumRetryCount 2 }
    $metadata = Get-PdfPigMetadata $packageCopy
    if ((Get-VersionNumber ([string]$metadata.version)) -ne (Get-VersionNumber $targetVersion)) { throw 'Downloaded package version mismatch.' }
    $stage = Join-Path $runRoot 'staged'
    [void] [IO.Directory]::CreateDirectory($stage)
    $stageLibrary = Join-Path $stage 'lib'
    Copy-Item -LiteralPath $libraryPath -Destination $stageLibrary -Recurse
    foreach ($oldAssembly in Get-ChildItem -LiteralPath $stageLibrary -Filter 'UglyToad.PdfPig*.dll' -File) {
        Assert-LocalPath $oldAssembly.FullName
        [IO.File]::Delete($oldAssembly.FullName)
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($packageCopy)
    try {
        # Keep compatibility with the solution's minimum PowerShell 7.4/.NET 8,
        # even when the updater itself runs on a newer runtime.
        $frameworks = @($zip.Entries.FullName | ForEach-Object {
            if ($_ -match '^lib/(net([6-8])\.0)/UglyToad\.PdfPig\.dll$') { $Matches[1] }
        } | Sort-Object -Unique -Descending)
        $framework = if ($frameworks.Count) { $frameworks[0] } elseif ($zip.GetEntry('lib/netstandard2.1/UglyToad.PdfPig.dll')) { 'netstandard2.1' } else { throw 'No dependency-free framework compatible with PowerShell 7.4 was found.' }
        $groups = @($metadata.SelectNodes('*[local-name()="dependencies"]/*[local-name()="group"]'))
        $groupName = if ($framework -eq 'netstandard2.1') { @('netstandard2.1','.NETStandard2.1') } else { @($framework) }
        $selectedGroups = @($groups | Where-Object { [string]$_.targetFramework -in $groupName })
        $dependencies = @($metadata.SelectNodes('*[local-name()="dependencies"]/*[local-name()="dependency"]'))
        if ($groups.Count -and !$selectedGroups.Count) { throw "Dependency metadata is missing for $framework." }
        foreach ($group in $selectedGroups) { $dependencies += @($group.SelectNodes('*[local-name()="dependency"]')) }
        if ($dependencies.Count) { throw 'This release needs additional packages. Dependencies must be reviewed before updating this standalone solution.' }
        $dlls = @($zip.Entries | Where-Object { $_.FullName -match "^lib/$([regex]::Escape($framework))/UglyToad\.PdfPig(?:\.[A-Za-z0-9]+)*\.dll$" })
        if (!$dlls.Count) { throw 'The package contains no PdfPig assemblies.' }
        foreach ($dll in $dlls) { [IO.Compression.ZipFileExtensions]::ExtractToFile($dll, (Join-Path $stageLibrary $dll.Name), $true) }
    }
    finally { $zip.Dispose() }
    $candidateVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $stageLibrary 'UglyToad.PdfPig.dll')).ProductVersion
    if ($candidateVersion -notmatch '^(\d+\.\d+\.\d+(?:\.\d+)?)(?:\+|$)') { throw 'Cannot identify the candidate assembly version.' }
    if ((Get-VersionNumber $Matches[1]) -ne (Get-VersionNumber $targetVersion)) { throw 'Package and candidate assembly versions do not match.' }
    if ($LicensePath) { Copy-Item -LiteralPath $LicensePath -Destination (Join-Path $stage 'PdfPig-LICENSE.txt') }
    elseif ($PackagePath -and $comparison -eq 0) { Copy-Item -LiteralPath (Join-Path $solutionRoot 'PdfPig-LICENSE.txt') -Destination $stage }
    elseif ($PackagePath) { throw "For an offline version change, supply -LicensePath with that release's combined LICENSE and NOTICES.txt." }
    else {
        $repository = $metadata.SelectSingleNode('*[local-name()="repository"]')
        if ([string]$repository.url -notmatch '^https://github\.com/UglyToad/PdfPig(?:\.git)?/?$' -or [string]$repository.commit -notmatch '^[a-fA-F0-9]{40}$') { throw 'Cannot find the upstream commit for license notices.' }
        $licenseBase = "https://raw.githubusercontent.com/UglyToad/PdfPig/$($repository.commit)/"
        $license = (Invoke-WebRequest ($licenseBase + 'LICENSE') -TimeoutSec 60 -MaximumRetryCount 2).Content
        $notices = (Invoke-WebRequest ($licenseBase + 'NOTICES.txt') -TimeoutSec 60 -MaximumRetryCount 2).Content
        [IO.File]::WriteAllText((Join-Path $stage 'PdfPig-LICENSE.txt'), "$license`n`n$notices", $utf8)
    }
    if ((Get-Item -LiteralPath (Join-Path $stage 'PdfPig-LICENSE.txt')).Length -lt 100) { throw 'License notices are missing or empty.' }
    [IO.File]::WriteAllText((Join-Path $stageLibrary 'README.md'), "PdfPig $targetVersion $framework assemblies used by Export-1099G.ps1.`n`nPackage: https://www.nuget.org/packages/PdfPig/$targetVersion`nLicense and attribution text: ../PdfPig-LICENSE.txt`n", $utf8)
    [IO.File]::WriteAllText((Join-Path $stageLibrary 'pdfpig-version.json'), (@{Version=$targetVersion;Framework=$framework;PackageSha256=(Get-FileHash -LiteralPath $packageCopy -Algorithm SHA256).Hash;UpdatedUtc=[datetime]::UtcNow.ToString('o')} | ConvertTo-Json), $utf8)
    $managedFiles = @('PdfPig-LICENSE.txt')
    foreach ($readme in @('README.md','README.txt')) {
        if (Test-Path -LiteralPath (Join-Path $solutionRoot $readme) -PathType Leaf) {
            $readmeText = [IO.File]::ReadAllText((Join-Path $solutionRoot $readme))
            $readmeText = $readmeText -replace '(\[PdfPig\]\([^\r\n)]*\)) \d+\.\d+\.\d+(?:\.\d+)?', "`$1 $targetVersion"
            [IO.File]::WriteAllText((Join-Path $stage $readme), $readmeText, $utf8)
            $managedFiles += $readme
        }
    }
    Test-CandidateLibrary $stageLibrary 'before-install'
    $backup = Join-Path $runRoot 'previous-files'
    [void] [IO.Directory]::CreateDirectory($backup)
    foreach ($file in $managedFiles) {
        $originalFiles[$file] = Test-Path -LiteralPath (Join-Path $solutionRoot $file) -PathType Leaf
        if ($originalFiles[$file]) { Copy-Item -LiteralPath (Join-Path $solutionRoot $file) -Destination $backup }
    }
    $previousLibrary = Join-Path $runRoot 'previous-lib'
    Assert-LocalPath $previousLibrary
    [IO.Directory]::Move($libraryPath, $previousLibrary)
    $libraryMoved = $true
    [IO.Directory]::Move($stageLibrary, $libraryPath)
    $candidateInstalled = $true
    foreach ($file in $managedFiles) {
        $changedFiles.Add($file)
        [IO.File]::Copy((Join-Path $stage $file), (Join-Path $solutionRoot $file), $true)
    }
    Test-CandidateLibrary $libraryPath 'after-install'
    Write-UpdateMessage "Installed PdfPig $targetVersion ($framework). Previous libraries: $previousLibrary"
    Write-UpdateMessage 'Start a fresh PowerShell process for your next export. Sample checks do not replace review of your own issuer layouts.'
    exit 0
}
catch {
    $failure = $_.Exception.Message
    $rollbackErrors = [Collections.Generic.List[string]]::new()
    foreach ($file in $changedFiles) {
        try {
            $target = Join-Path $solutionRoot $file
            $saved = Join-Path $runRoot "previous-files/$file"
            if ($originalFiles[$file]) {
                if (!(Test-Path -LiteralPath $target) -or (Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath $saved).Hash) { [IO.File]::Copy($saved, $target, $true) }
            }
            elseif (Test-Path -LiteralPath $target) { [IO.File]::Delete($target) }
        }
        catch { $rollbackErrors.Add($_.Exception.Message) }
    }
    if ($libraryMoved) {
        try {
            if ($candidateInstalled) { [IO.Directory]::Move($libraryPath, (Join-Path $runRoot 'failed-lib')) }
            [IO.Directory]::Move($previousLibrary, $libraryPath)
        }
        catch { $rollbackErrors.Add($_.Exception.Message) }
    }
    [Console]::Error.WriteLine("PdfPig update failed: $failure")
    if ($rollbackErrors.Count) { [Console]::Error.WriteLine("Rollback needs attention. Backup: $previousLibrary. $($rollbackErrors -join ' ')") }
    elseif ($libraryMoved) { [Console]::Error.WriteLine('Previous libraries and documentation restored.') }
    else { [Console]::Error.WriteLine('Installed libraries and documentation were not changed.') }
    if ($runRoot) {
        try { [IO.File]::AppendAllText((Join-Path $runRoot 'update.log'), "FAILED: $failure`nRollback issues: $($rollbackErrors -join ' ')`n", $utf8) }
        catch { [Console]::Error.WriteLine('Could not append the failure to the update log.') }
        [Console]::Error.WriteLine("Update files and logs: $runRoot")
    }
    exit 1
}
finally {
    if ($updateLock) { $updateLock.Dispose() }
}
