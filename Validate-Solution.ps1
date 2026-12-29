#Requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$solutionRoot = $PSScriptRoot
$fixtures = Join-Path $solutionRoot 'validation/fixtures'
$runRoot = Join-Path $solutionRoot ('.validation/run-' + [guid]::NewGuid().ToString('N'))
[void] [IO.Directory]::CreateDirectory($runRoot)
$results = [Collections.Generic.List[object]]::new()
$pwsh = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
$columns = 'Customer_ID', 'Amount', 'SSN', 'Name', 'Address', 'CityStateZip'
$baseRecord = [pscustomobject][ordered]@{
    Customer_ID = '00000123'; Amount = '1,250.00'; SSN = 'XXX-XX-1234'
    Name = 'Jordan Sample'; Address = '12 Example Lane'; CityStateZip = 'Albany, NY 01234'
}

function Assert-True([bool] $Condition, [string] $Message) {
    if (!$Condition) { throw $Message }
}

function Assert-Equal($Actual, $Expected, [string] $Message) {
    if ([string] $Actual -cne [string] $Expected) {
        throw "$Message Expected '$Expected'; got '$Actual'."
    }
}

function New-AppCopy([string] $Name) {
    $path = Join-Path $runRoot $Name
    [void] [IO.Directory]::CreateDirectory($path)
    Copy-Item -LiteralPath (Join-Path $solutionRoot 'Export-1099G.ps1') -Destination $path
    Copy-Item -LiteralPath (Join-Path $solutionRoot 'lib') -Destination $path -Recurse
    return $path
}

function New-Case([string] $Name) {
    $path = Join-Path $runRoot $Name
    $inputPath = Join-Path $path 'forms'
    $outputPath = Join-Path $path 'output'
    [void] [IO.Directory]::CreateDirectory($inputPath)
    [void] [IO.Directory]::CreateDirectory($outputPath)
    return [pscustomobject]@{ Root = $path; Input = $inputPath; Output = $outputPath }
}

function Add-Fixture($Case, [string] $Fixture, [string] $Name = '') {
    if (!$Name) { $Name = $Fixture }
    Copy-Item -LiteralPath (Join-Path $fixtures $Fixture) -Destination (Join-Path $Case.Input $Name)
}

function Invoke-Export([string[]] $Arguments, [string] $AppPath = $script:appPath) {
    # Run only an isolated copy inside this solution's .validation folder.
    $commandArgs = @('-NoProfile', '-File', (Join-Path $AppPath 'Export-1099G.ps1')) + $Arguments
    Push-Location -LiteralPath $runRoot
    try {
        $output = @(& $pwsh @commandArgs 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally { Pop-Location }
    return [pscustomobject]@{ ExitCode = $exitCode; Text = ($output | ForEach-Object { [string] $_ }) -join "`n" }
}

function Invoke-CaseExport($Case, [string] $Map = '') {
    $arguments = @('-Directory', $Case.Input, '-OutputDirectory', $Case.Output)
    if ($Map) { $arguments += @('-FieldMapPath', $Map) }
    return Invoke-Export $arguments
}

function Assert-Summary($Run, [int] $Pdfs, [int] $Pages, [int] $Records, [int] $Skipped) {
    foreach ($entry in ([ordered]@{
        'PDFs processed' = $Pdfs; 'Pages processed' = $Pages
        'Records exported' = $Records; 'Pages skipped' = $Skipped
    }).GetEnumerator()) {
        $pattern = '(?m)^' + [regex]::Escape($entry.Key) + ': ' + $entry.Value + '\r?$'
        Assert-True ([regex]::IsMatch($Run.Text, $pattern)) "Incorrect summary for $($entry.Key). $($Run.Text)"
    }
}

function Read-Rows($Case) {
    Import-Csv -LiteralPath (Join-Path $Case.Output '2026-1099g.csv')
}

function Read-Log($Case) {
    return [IO.File]::ReadAllText((Join-Path $Case.Output '2026-1099g-errors.log'))
}

function Assert-Record($Actual, $Expected) {
    Assert-Equal ($Actual.PSObject.Properties.Name -join ',') ($columns -join ',') 'CSV columns changed.'
    foreach ($column in $columns) { Assert-Equal $Actual.$column $Expected.$column "CSV value mismatch for $column." }
}

function Test-Case([string] $Name, [scriptblock] $Check) {
    try {
        & $Check
        $results.Add([pscustomobject]@{ Name = $Name; Passed = $true; Error = '' })
        Write-Host "PASS $Name"
    }
    catch {
        $results.Add([pscustomobject]@{ Name = $Name; Passed = $false; Error = $_.Exception.Message })
        Write-Host "FAIL $Name - $($_.Exception.Message)" -ForegroundColor Red
    }
}

$appPath = New-AppCopy 'exporter-copy'
$map = Join-Path $fixtures 'custom-layout.ps1'
$mapText = [IO.File]::ReadAllText($map)

Test-Case 'Solution files and PowerShell syntax' {
    foreach ($file in 'Export-1099G.ps1', 'PDF-Field-Mapper.html', 'PdfPig-LICENSE.txt', 'PDFjs-LICENSES.txt', 'validation/Validate-Mapper.html') {
        Assert-True (Test-Path -LiteralPath (Join-Path $solutionRoot $file) -PathType Leaf) "Missing solution file: $file"
    }
    $tokens = $null; $parseErrors = $null
    [void] [Management.Automation.Language.Parser]::ParseFile((Join-Path $appPath 'Export-1099G.ps1'), [ref] $tokens, [ref] $parseErrors)
    Assert-Equal $parseErrors.Count 0 'PowerShell syntax errors found.'
    $manifest = [IO.File]::ReadAllText((Join-Path $solutionRoot 'validation/manifest.json')) | ConvertFrom-Json
    foreach ($asset in $manifest.Files.PSObject.Properties) {
        $assetPath = Join-Path $solutionRoot $asset.Name
        if ([IO.Path]::GetExtension($assetPath) -ieq '.pdf') {
            $actualHash = (Get-FileHash -LiteralPath $assetPath -Algorithm SHA256).Hash
        }
        else {
            $text = [IO.File]::ReadAllText($assetPath).TrimStart([char] 0xFEFF).Replace("`r`n", "`n")
            $actualHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text)))
        }
        Assert-Equal $actualHash.ToLowerInvariant() $asset.Value "Validation bundle is out of date or changed: $($asset.Name)."
    }
}

Test-Case 'Default forms/output folders work from another working directory' {
    $defaultApp = New-AppCopy 'default-folders-copy'
    [void] [IO.Directory]::CreateDirectory((Join-Path $defaultApp 'forms'))
    Copy-Item -LiteralPath (Join-Path $fixtures 'synthetic-fillable.pdf') -Destination (Join-Path $defaultApp 'forms/sample.pdf')
    $run = Invoke-Export @() $defaultApp
    Assert-Equal $run.ExitCode 0 $run.Text
    Assert-Summary $run 1 10 10 0
    Assert-True (Test-Path -LiteralPath (Join-Path $defaultApp 'output/2026-1099g.csv')) 'Default CSV missing.'
    Assert-True (Test-Path -LiteralPath (Join-Path $defaultApp 'output/2026-1099g-errors.log')) 'Default log missing.'
    $alternateInput = Join-Path $defaultApp 'alternate-forms'
    [void] [IO.Directory]::CreateDirectory($alternateInput)
    Copy-Item -LiteralPath (Join-Path $fixtures 'synthetic-fillable.pdf') -Destination $alternateInput
    $inputOverride = Invoke-Export @('-Directory', $alternateInput) $defaultApp
    Assert-Equal $inputOverride.ExitCode 0 $inputOverride.Text; Assert-Summary $inputOverride 1 10 10 0
    $alternateOutput = Join-Path $defaultApp 'alternate-output'
    $outputOverride = Invoke-Export @('-OutputDirectory', $alternateOutput) $defaultApp
    Assert-Equal $outputOverride.ExitCode 0 $outputOverride.Text; Assert-Summary $outputOverride 1 10 10 0
    Assert-True (Test-Path -LiteralPath (Join-Path $alternateOutput '2026-1099g.csv')) 'Output override was not used.'
}

Test-Case 'Fillable and flattened PDFs produce the exact 20 expected records' {
    $case = New-Case 'builtin'
    Add-Fixture $case 'synthetic-fillable.pdf'; Add-Fixture $case 'synthetic-flat.pdf'
    $run = Invoke-CaseExport $case
    Assert-Equal $run.ExitCode 0 $run.Text; Assert-Summary $run 2 20 20 0
    $rows = @(Read-Rows $case)
    $expected = @([IO.File]::ReadAllText((Join-Path $fixtures 'expected-ten-records.json')) | ConvertFrom-Json)
    Assert-Equal $rows.Count 20 'Incorrect row count.'
    for ($index = 0; $index -lt 20; $index++) { Assert-Record $rows[$index] $expected[$index % 10] }
    Assert-True ([string]::IsNullOrWhiteSpace((Read-Log $case))) 'Clean run should leave an empty log.'
}

Test-Case 'Saved-map mode accepts pages without a printed form number' {
    $case = New-Case 'mapped'
    Add-Fixture $case 'no-form-number.pdf'
    $run = Invoke-CaseExport $case $map
    Assert-Equal $run.ExitCode 0 $run.Text; Assert-Summary $run 1 1 1 0
    $rows = @(Read-Rows $case); Assert-Equal $rows.Count 1 'Expected one mapped row.'
    Assert-Record $rows[0] $baseRecord
}

Test-Case 'Required fields, invalid years, unreadable pages/files, and continued processing' {
    $case = New-Case 'mixed-batch'
    Add-Fixture $case 'mixed-pages.pdf' '01-mixed.pdf'
    Add-Fixture $case 'no-form-number.pdf' '02-good.PDF'
    Add-Fixture $case 'unreadable.pdf' '03-broken.pdf'
    Add-Fixture $case 'no-form-number.pdf' '04-good.pdf'
    $run = Invoke-CaseExport $case $map
    Assert-Equal $run.ExitCode 1 $run.Text; Assert-Summary $run 4 8 4 4
    Assert-True ($run.Text.Contains('Unreadable PDFs: 1')) 'Unreadable PDF count missing.'
    $rows = @(Read-Rows $case); Assert-Equal $rows.Count 4 'Valid later pages or files were not exported.'
    foreach ($row in $rows) { Assert-Record $row $baseRecord }
    $log = Read-Log $case
    foreach ($pair in @(@('2', 'missing SSN'), @('3', 'Calendar year'), @('4', 'Calendar year'), @('5', 'could not read data'))) {
        Assert-True ([regex]::IsMatch($log, '01-mixed\.pdf \| Page: ' + $pair[0] + ' \| [^\r\n]*' + [regex]::Escape($pair[1]))) "Missing page/error detail: $($pair -join ', ')"
    }
    Assert-True ($log.Contains('03-broken.pdf | Page: unavailable')) 'Unreadable file details missing.'
    Assert-True (!$log.Contains($baseRecord.SSN)) 'Missing-field errors should name fields without logging their values.'
}

Test-Case 'Each missing required field skips the page and multiple errors count once' {
    $case = New-Case 'required-fields'; Add-Fixture $case 'missing-required.pdf'
    $run = Invoke-CaseExport $case $map
    Assert-Equal $run.ExitCode 1 $run.Text; Assert-Summary $run 1 12 1 11
    $rows = @(Read-Rows $case); Assert-Equal $rows.Count 1 'Incomplete rows were exported.'
    Assert-Record $rows[0] $baseRecord
    $log = Read-Log $case
    Assert-Equal @($log -split '\r?\n' | Where-Object { $_ }).Count 20 'Expected all missing-value errors.'
    Assert-Equal @($log -split '\r?\n' | Where-Object { $_ -match 'Page: 9 \|' }).Count 2 'Both missing fields must be logged.'
    Assert-Equal @($log -split '\r?\n' | Where-Object { $_ -match 'Page: 12 \|' }).Count 9 'Blank form errors missing.'
}

Test-Case 'Blank, zero, formatted zero, and nonnumeric box 10 values are rejected' {
    $case = New-Case 'amounts'; Add-Fixture $case 'amount-formats.pdf'
    $run = Invoke-CaseExport $case $map
    Assert-Equal $run.ExitCode 1 $run.Text; Assert-Summary $run 1 15 4 11
    $rows = @(Read-Rows $case)
    Assert-Equal ($rows.Amount -join '|') '0.01|$1,250.00|1,250.00|(125.00)' 'Nonzero amount formatting changed.'
    Assert-Equal @((Read-Log $case) -split '\r?\n' | Where-Object { $_ }).Count 11 'Amount errors missing.'
}

Test-Case 'Optional apartment and omitted apartment rectangle are accepted' {
    $case = New-Case 'optional-apartment'; Add-Fixture $case 'no-form-number.pdf'
    $optionalMap = Join-Path $case.Root 'optional.ps1'
    [IO.File]::WriteAllText($optionalMap, (($mapText -split '\r?\n' | Where-Object { $_ -notmatch "^\s*'f2_14\[0\]'" }) -join "`n"))
    $run = Invoke-CaseExport $case $optionalMap
    Assert-Equal $run.ExitCode 0 $run.Text; Assert-Summary $run 1 1 1 0
}

foreach ($fixture in 'wrong-year.pdf', 'zero-amount.pdf', 'unreadable.pdf') {
    Test-Case "No eligible rows preserve the previous CSV ($fixture)" {
        $case = New-Case ('preserve-' + $fixture); Add-Fixture $case $fixture
        $csv = Join-Path $case.Output '2026-1099g.csv'
        [IO.File]::WriteAllText($csv, 'Previous CSV')
        $run = Invoke-CaseExport $case $map
        Assert-Equal $run.ExitCode 2 $run.Text
        Assert-Equal ([IO.File]::ReadAllText($csv)) 'Previous CSV' 'Previous CSV was replaced.'
        if ($fixture -eq 'unreadable.pdf') { Assert-Summary $run 1 0 0 0 }
        else { Assert-Summary $run 1 1 0 1 }
    }
}

Test-Case 'Empty input preserves the previous CSV' {
    $case = New-Case 'empty-input'
    $csv = Join-Path $case.Output '2026-1099g.csv'; [IO.File]::WriteAllText($csv, 'Previous CSV')
    $run = Invoke-CaseExport $case $map
    Assert-Equal $run.ExitCode 2 $run.Text; Assert-Summary $run 0 0 0 0
    Assert-Equal ([IO.File]::ReadAllText($csv)) 'Previous CSV' 'Empty batch replaced CSV.'
}

Test-Case 'Existing CSV/log are replaced after a clean successful run' {
    $case = New-Case 'overwrite'; Add-Fixture $case 'no-form-number.pdf'
    [IO.File]::WriteAllText((Join-Path $case.Output '2026-1099g.csv'), 'Previous CSV')
    [IO.File]::WriteAllText((Join-Path $case.Output '2026-1099g-errors.log'), 'Previous log')
    $run = Invoke-CaseExport $case $map
    Assert-Equal $run.ExitCode 0 $run.Text
    $rows = @(Read-Rows $case); Assert-Record $rows[0] $baseRecord
    Assert-True ([string]::IsNullOrWhiteSpace((Read-Log $case))) 'Previous log was not replaced.'
}

Test-Case 'Failed CSV save is logged and reports zero exported records' {
    $case = New-Case 'blocked-output'; Add-Fixture $case 'no-form-number.pdf'
    [void] [IO.Directory]::CreateDirectory((Join-Path $case.Output '2026-1099g.csv'))
    $run = Invoke-CaseExport $case $map
    Assert-Equal $run.ExitCode 1 $run.Text; Assert-Summary $run 1 1 0 0
    Assert-True ((Read-Log $case).Contains('Export failed')) 'Output failure was not logged.'
}

Test-Case 'Built-in coordinates accept absent labels and reject mismatched page size' {
    $case = New-Case 'builtin-labels'
    Add-Fixture $case 'built-in-no-labels.pdf'; Add-Fixture $case 'wrong-size.pdf'
    $run = Invoke-CaseExport $case
    Assert-Equal $run.ExitCode 1 $run.Text; Assert-Summary $run 2 2 1 1
    Assert-True ((Read-Log $case).Contains('wrong-size.pdf | Page: 1 |')) 'Wrong-size page was not identified.'
}

$badMaps = [ordered]@{
    MissingName = '$fieldBoxes = [ordered]@{''f2_1[0]'' = @(0,0,10,10)}'
    ReversedRectangle = $mapText.Replace('@(70, 690, 360, 710)', '@(70, 690, 0, 710)')
    UnknownField = $mapText.Replace('f2_19[0]', 'unknown')
    TooFewCoordinates = $mapText.Replace('@(70, 690, 360, 710)', '@(70, 690, 360)')
    DynamicExpression = $mapText.Replace('@(70, 690, 360, 710)', '@(70, 690, (Get-Date), 710)')
    DuplicateField = $mapText.Replace('f2_19[0]', 'f2_1[0]')
    NonnumericCoordinate = $mapText.Replace('@(70, 690, 360, 710)', '@(70, 690, ''bad'', 710)')
    SyntaxError = '$fieldBoxes = [ordered]@{'
}
foreach ($entry in $badMaps.GetEnumerator()) {
    Test-Case "Invalid coordinate file is rejected ($($entry.Key))" {
        $case = New-Case ('invalid-' + $entry.Key); Add-Fixture $case 'no-form-number.pdf'
        $badMap = Join-Path $case.Root 'invalid.ps1'; [IO.File]::WriteAllText($badMap, $entry.Value)
        $csv = Join-Path $case.Output '2026-1099g.csv'; [IO.File]::WriteAllText($csv, 'Previous CSV')
        $run = Invoke-CaseExport $case $badMap
        Assert-Equal $run.ExitCode 1 $run.Text; Assert-Summary $run 0 0 0 0
        Assert-Equal ([IO.File]::ReadAllText($csv)) 'Previous CSV' 'Invalid map replaced CSV.'
    }
}

Test-Case 'Coordinate-file commands are never executed' {
    $case = New-Case 'no-map-execution'; Add-Fixture $case 'no-form-number.pdf'
    $marker = Join-Path $case.Root 'SHOULD-NOT-EXIST.txt'
    $badMap = Join-Path $case.Root 'commands.ps1'
    $command = "`nSet-Content -LiteralPath '$($marker.Replace("'", "''"))' -Value unexpected"
    [IO.File]::WriteAllText($badMap, $mapText + $command)
    $run = Invoke-CaseExport $case $badMap
    Assert-Equal $run.ExitCode 1 $run.Text
    Assert-True (!(Test-Path -LiteralPath $marker)) 'Commands in the map were executed.'
}

Test-Case 'Missing configured map is logged without exporting records' {
    $case = New-Case 'missing-map'; Add-Fixture $case 'no-form-number.pdf'
    $run = Invoke-CaseExport $case (Join-Path $case.Root 'does-not-exist.ps1')
    Assert-Equal $run.ExitCode 1 $run.Text; Assert-Summary $run 0 0 0 0
    Assert-True ((Read-Log $case).Contains('Export failed')) 'Missing map was not logged.'
}

Test-Case 'Automatic map discovery and relative map paths use the copied script directory' {
    $autoApp = New-AppCopy 'auto-map-copy'
    [void] [IO.Directory]::CreateDirectory((Join-Path $autoApp 'forms'))
    Copy-Item -LiteralPath (Join-Path $fixtures 'no-form-number.pdf') -Destination (Join-Path $autoApp 'forms/sample.pdf')
    Copy-Item -LiteralPath $map -Destination (Join-Path $autoApp '1099g-fieldBoxes.ps1')
    $autoRun = Invoke-Export @() $autoApp
    Assert-Equal $autoRun.ExitCode 0 $autoRun.Text; Assert-Summary $autoRun 1 1 1 0
    $relativeRun = Invoke-Export @('-FieldMapPath', '1099g-fieldBoxes.ps1') $autoApp
    Assert-Equal $relativeRun.ExitCode 0 $relativeRun.Text; Assert-Summary $relativeRun 1 1 1 0
}

Test-Case 'Exporter temporary CSV files are cleaned up' {
    $leftovers = @(Get-ChildItem -LiteralPath $runRoot -Recurse -File -Filter '.2026-1099g-*.tmp')
    Assert-Equal $leftovers.Count 0 'Temporary CSV files remain.'
}

$failed = @($results | Where-Object { !$_.Passed }).Count
$report = [ordered]@{
    ExporterChecksPassed = $results.Count - $failed
    ExporterChecksFailed = $failed
    BrowserChecks = 'Run validation/Validate-Mapper.html separately in your existing browser.'
    Results = $results.ToArray()
}
$reportPath = Join-Path $runRoot 'validation-results.json'
[IO.File]::WriteAllText($reportPath, ($report | ConvertTo-Json -Depth 6))
Write-Host ''
Write-Host "Exporter validation: $($report.ExporterChecksPassed) passed; $failed failed."
Write-Host "Report and test output: $reportPath"
Write-Host 'For mapper checks, open validation/Validate-Mapper.html and click Run checks.'
if ($failed -gt 0) { exit 1 }
exit 0
