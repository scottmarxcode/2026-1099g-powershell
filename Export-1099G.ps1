#Requires -Version 7.4
[CmdletBinding()]
# Configure the PDF input folder, CSV output folder, and optional mapper file.
param(
    [Parameter(Position = 0)][string] $Directory = 'C:\Tax Forms',
    [string] $OutputDirectory = $Directory,
    # Blank: use 1099g-fieldBoxes.ps1 beside this script if present, else IRS defaults.
    [string] $FieldMapPath = ''
)

$ErrorActionPreference = 'Stop'
$headers = 'Customer_ID', 'Amount', 'SSN', 'Name', 'Address', 'CityStateZip'

# IRS Form 1099-G Copy B, revision December 2026.
# Rectangles are left, bottom, right, top in PDF points.
$fieldBoxes = [ordered]@{
    'f2_1[0]'  = @(417.6, 687, 446.4, 696.1) # Calendar year
    'f2_11[0]' = @(172.8, 648, 295.2, 662.1) # Recipient TIN
    'f2_12[0]' = @(52.4, 624, 294.5, 638.1) # Recipient name
    'f2_13[0]' = @(52.4, 600, 229.7, 614.1) # Recipient street
    'f2_14[0]' = @(231.4, 600, 294.2, 614.1) # Recipient apartment
    'f2_15[0]' = @(52.4, 576, 136.1, 590.1) # Recipient city/town
    'f2_16[0]' = @(137.8, 576, 193.7, 590.1) # Recipient state/province
    'f2_18[0]' = @(230.4, 576, 295.2, 590.1) # Recipient postal code
    'f2_19[0]' = @(50.4, 552, 295.2, 566.1) # Account number
    'f2_28[0]' = @(403.2, 588, 495.8, 600.1) # Box 10 family leave benefits
}
$useMappedCoordinates = $false
$errorWriter = $null
$exportErrorCount = 0
$exportSummary = [ordered]@{
    PdfsProcessed = 0
    PdfsUnreadable = 0
    PagesProcessed = 0
    RecordsExported = 0
    PagesSkipped = 0
}

function Write-BatchSummary {
    Write-Host ''
    Write-Host 'Batch summary'
    Write-Host "PDFs processed: $($script:exportSummary.PdfsProcessed)"
    Write-Host "Pages processed: $($script:exportSummary.PagesProcessed)"
    Write-Host "Records exported: $($script:exportSummary.RecordsExported)"
    Write-Host "Pages skipped: $($script:exportSummary.PagesSkipped)"
    if ($script:exportSummary.PdfsUnreadable -gt 0) {
        Write-Host "Unreadable PDFs: $($script:exportSummary.PdfsUnreadable) (their page counts are unavailable and excluded from page totals)"
    }
}

function Write-ExportError([string] $PdfName, [Nullable[int]] $PageNumber, [string] $Message) {
    $script:exportErrorCount++
    $pageLabel = if ($null -eq $PageNumber) { 'unavailable (file or batch error)' } else { [string] $PageNumber }
    $safeName = $PdfName -replace '[\r\n\t]', ' '
    $safeMessage = $Message -replace '[\r\n\t]', ' '
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz') | PDF: $safeName | Page: $pageLabel | $safeMessage"
    [Console]::Error.WriteLine($line)
    if ($null -ne $script:errorWriter) {
        $script:errorWriter.WriteLine($line)
    }
}

function Import-FieldMap([string] $Path) {
    $tokens = $null
    $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref] $tokens, [ref] $parseErrors)
    if ($parseErrors.Count -gt 0) {
        throw "Invalid coordinate file '$Path': $($parseErrors[0].Message)"
    }
    # Read the mapper's literal data without running the .ps1 file.
    if ($null -ne $ast.ParamBlock -or $null -ne $ast.BeginBlock -or
        $null -ne $ast.ProcessBlock -or $null -ne $ast.CleanBlock -or
        $null -ne $ast.DynamicParamBlock -or $ast.UsingStatements.Count -gt 0 -or
        $ast.EndBlock.Traps.Count -gt 0 -or $ast.EndBlock.Statements.Count -ne 1) {
        throw 'The coordinate file must contain only the $fieldBoxes assignment saved by PDF Field Mapper.'
    }
    $assignment = $ast.EndBlock.Statements[0]
    if ($assignment -isnot [Management.Automation.Language.AssignmentStatementAst] -or
        $assignment.Operator -ne 'Equals' -or
        $assignment.Left -isnot [Management.Automation.Language.VariableExpressionAst] -or
        $assignment.Left.VariablePath.UserPath -cne 'fieldBoxes' -or
        $assignment.Right -isnot [Management.Automation.Language.CommandExpressionAst] -or
        $assignment.Right.Redirections.Count -gt 0) {
        throw 'Expected a literal $fieldBoxes = [ordered]@{ ... } assignment.'
    }
    $literal = $assignment.Right.Expression
    if ($literal -is [Management.Automation.Language.ConvertExpressionAst] -and
        $literal.Type.TypeName.FullName -ieq 'ordered') {
        $literal = $literal.Child
    }
    if ($literal -isnot [Management.Automation.Language.HashtableAst]) {
        throw 'Expected a literal coordinate hashtable.'
    }
    $result = [ordered]@{}
    foreach ($pair in $literal.KeyValuePairs) {
        $key = $pair.Item1.SafeGetValue()
        if ($key -isnot [string] -or !$fieldBoxes.Contains($key)) {
            throw "Unknown coordinate field key: $key"
        }
        if ($result.Contains($key)) {
            throw "Duplicate coordinate field key: $key"
        }
        $coordinates = @($pair.Item2.SafeGetValue())
        if ($coordinates.Count -ne 4) {
            throw "Field $key requires four coordinates: Left, Bottom, Right, Top."
        }
        foreach ($coordinate in $coordinates) {
            if (($coordinate -isnot [int] -and $coordinate -isnot [long] -and
                 $coordinate -isnot [double] -and $coordinate -isnot [decimal]) -or
                ![double]::IsFinite([double] $coordinate)) {
                throw "Field $key contains an invalid numeric coordinate."
            }
        }
        $box = [double[]] $coordinates
        if ($box[0] -ge $box[2] -or $box[1] -ge $box[3]) {
            throw "Field $key requires Left < Right and Bottom < Top."
        }
        $result[$key] = $box
    }
    foreach ($required in 'f2_1[0]', 'f2_12[0]') {
        if (!$result.Contains($required)) {
            throw "Coordinate file must include Calendar year (f2_1[0]) and Name (f2_12[0]). Missing: $required"
        }
    }
    return $result
}

function Get-CopyBFields($Fields, [bool] $InCopyB = $false) {
    foreach ($field in $Fields) {
        $fieldName = $field.Information.PartialName
        if ($field -is [UglyToad.PdfPig.AcroForms.Fields.AcroNonTerminalField]) {
            Get-CopyBFields $field.Children ($InCopyB -or $fieldName -ceq 'CopyB[0]')
        }
        elseif ($InCopyB -and $field -is [UglyToad.PdfPig.AcroForms.Fields.AcroTextField] -and
            $null -ne $fieldName -and $fieldBoxes.Contains($fieldName)) {
            $field
        }
    }
}

function Get-PdfReferences($Pdf, $Dictionary, [string] $Key) {
    $token = $null
    if (!$Dictionary.Data.TryGetValue($Key, [ref] $token)) {
        return
    }
    if ($token -is [UglyToad.PdfPig.Tokens.IndirectReferenceToken]) {
        $token = $Pdf.Structure.GetObject($token.Data).Data
    }
    if ($token -is [UglyToad.PdfPig.Tokens.ArrayToken]) {
        foreach ($item in $token.Data) {
            if ($item -is [UglyToad.PdfPig.Tokens.IndirectReferenceToken]) {
                $item.Data
            }
        }
    }
}

function Get-FieldsByPage($Pdf) {
    $byPage = @{}
    $form = $null
    if (!$Pdf.TryGetForm([ref] $form)) {
        return $byPage
    }

    $fields = @(Get-CopyBFields $form.Fields)
    $widgetPages = @{}
    if ($fields.Where({ $null -eq $_.PageNumber }, 'First').Count -gt 0) {
        foreach ($page in $Pdf.GetPages()) {
            foreach ($reference in Get-PdfReferences $Pdf $page.Dictionary 'Annots') {
                $widgetPages[$reference] = @($widgetPages[$reference]) + @($page.Number)
            }
        }
    }

    foreach ($field in $fields) {
        $pageNumber = $field.PageNumber
        if ($null -eq $pageNumber) {
            # PDF producers may store the page's widget under the field's /Kids entry.
            $locations = foreach ($reference in Get-PdfReferences $Pdf $field.Dictionary 'Kids') {
                $widgetPages[$reference]
            }
            $candidatePages = @($locations | Where-Object { $null -ne $_ } | Sort-Object -Unique)
            if ($candidatePages.Count -ne 1) {
                if (![string]::IsNullOrWhiteSpace($field.Value)) {
                    throw "Cannot locate a unique page for field $($field.Information.PartialName)."
                }
                continue
            }
            $pageNumber = $candidatePages[0]
        }

        if (!$byPage.ContainsKey($pageNumber)) {
            $byPage[$pageNumber] = @{}
        }
        $fieldName = $field.Information.PartialName
        if ($byPage[$pageNumber].ContainsKey($fieldName)) {
            throw "Page $pageNumber has more than one field named $fieldName."
        }
        $byPage[$pageNumber][$fieldName] = ([string] $field.Value).Trim()
    }
    return $byPage
}

function Read-Box($Words, [double[]] $Box) {
    $left, $bottom, $right, $top = $Box
    $selected = foreach ($word in $Words) {
        $bounds = $word.BoundingBox
        $x = ($bounds.Left + $bounds.Right) / 2
        $y = ($bounds.Bottom + $bounds.Top) / 2
        if ($x -ge $left -and $x -le $right -and $y -ge $bottom -and $y -le $top) {
            $word
        }
    }
    $sortOrder = @(
        @{ Expression = { [Math]::Round($_.Letters[0].StartBaseLine.Y) }; Descending = $true }
        @{ Expression = { $_.BoundingBox.Left } }
    )
    $ordered = $selected | Sort-Object -Property $sortOrder
    return ($ordered.Text -join ' ')
}

function Join-Populated([string[]] $Parts, [string] $Separator) {
    return (($Parts | Where-Object { ![string]::IsNullOrWhiteSpace($_) }) -join $Separator)
}

function Get-1099GRows([string] $PdfPath) {
    $fileName = [IO.Path]::GetFileName($PdfPath)
    $pdf = $null
    $script:exportSummary.PdfsProcessed++
    try {
        $pdf = [UglyToad.PdfPig.PdfDocument]::Open($PdfPath, $null)
        $pageCount = $pdf.NumberOfPages
        # A saved map is authoritative, even when the PDF also has form fields.
        $fieldsByPage = @{}
        if (!$useMappedCoordinates) {
            try { $fieldsByPage = Get-FieldsByPage $pdf }
            catch {
                Write-ExportError $fileName $null "Could not read interactive fields; trying built-in coordinate extraction: $($_.Exception.Message)"
            }
        }
    }
    catch {
        $script:exportSummary.PdfsUnreadable++
        if ($null -ne $pdf) { $pdf.Dispose() }
        Write-ExportError $fileName $null "Could not read PDF: $($_.Exception.Message)"
        return
    }
    try {
        for ($pageNumber = 1; $pageNumber -le $pageCount; $pageNumber++) {
            $script:exportSummary.PagesProcessed++
            $row = $null
            try {
                $page = $pdf.GetPage($pageNumber)
                $values = $fieldsByPage[$pageNumber]
                if ($null -eq $values -or @($values.Values | Where-Object { $_ }).Count -eq 0) {
                    $words = @($page.GetWords())
                    $matchesTemplate = if ($useMappedCoordinates) {
                        # Custom layouts need the form number; the mapped year is checked below.
                        ($words.Text -join ' ') -match '(?i)\b1099\s*-\s*G\b'
                    }
                    else {
                        [Math]::Abs($page.Width - 612) -lt 1 -and
                            [Math]::Abs($page.Height - 792) -lt 1 -and
                            (Read-Box $words @(397, 725, 467, 748)).Contains('1099-G') -and
                            (Read-Box $words @(397, 708, 468, 719)).Contains('December 2026') -and
                            (Read-Box $words @(531, 674, 578, 687)) -ceq 'Copy B'
                    }

                    if (!$matchesTemplate) {
                        $expected = if ($useMappedCoordinates) { '1099-G form number in selectable text' } else { 'IRS 1099-G Copy B' }
                        Write-ExportError $fileName $pageNumber "Page skipped; expected $expected. Check the layout or OCR text layer."
                        continue
                    }

                    $values = @{}
                    foreach ($key in $fieldBoxes.Keys) {
                        $values[$key] = Read-Box $words $fieldBoxes[$key]
                    }
                }

                $missingRequiredData = $false
                if ($values['f2_1[0]'] -ne '2026') {
                    # Do not include the value in the log; a misplaced box could contain a TIN.
                    Write-ExportError $fileName $pageNumber 'Page skipped; Calendar year is missing or is not 2026.'
                    $missingRequiredData = $true
                }
                $requiredData = [ordered]@{
                    'f2_19[0]' = 'Customer_ID (Account number)'
                    'f2_28[0]' = 'Amount (Box 10)'
                    'f2_11[0]' = 'SSN (Recipient TIN)'
                    'f2_12[0]' = 'Name (Recipient name)'
                    'f2_13[0]' = 'Address (Street address)'
                    'f2_15[0]' = 'CityStateZip (City/town)'
                    'f2_16[0]' = 'CityStateZip (State/province)'
                    'f2_18[0]' = 'CityStateZip (ZIP/postal code)'
                }
                foreach ($key in $requiredData.Keys) {
                    if ([string]::IsNullOrWhiteSpace($values[$key])) {
                        $detail = if ($useMappedCoordinates -and !$fieldBoxes.Contains($key)) { 'no rectangle in coordinate file' } else { 'no value found' }
                        Write-ExportError $fileName $pageNumber "Page skipped; missing $($requiredData[$key]): $detail."
                        $missingRequiredData = $true
                    }
                }
                if (![string]::IsNullOrWhiteSpace($values['f2_28[0]'])) {
                    $amount = [decimal] 0
                    $parsed = [decimal]::TryParse(
                        $values['f2_28[0]'], [Globalization.NumberStyles]::Currency,
                        [Globalization.CultureInfo]::GetCultureInfo('en-US'), [ref] $amount)
                    if (!$parsed -or $amount -eq 0) {
                        Write-ExportError $fileName $pageNumber 'Page skipped; Amount (Box 10) must be a valid nonzero dollar amount.'
                        $missingRequiredData = $true
                    }
                }
                if ($missingRequiredData) { continue }

                $address = Join-Populated @($values['f2_13[0]'], $values['f2_14[0]']) ' '
                $stateZip = Join-Populated @($values['f2_16[0]'], $values['f2_18[0]']) ' '
                $cityStateZip = Join-Populated @($values['f2_15[0]'], $stateZip) ', '
                $row = [pscustomobject][ordered]@{
                    Customer_ID  = [string] $values['f2_19[0]']
                    Amount       = [string] $values['f2_28[0]']
                    SSN          = [string] $values['f2_11[0]']
                    Name         = [string] $values['f2_12[0]']
                    Address      = $address
                    CityStateZip = $cityStateZip
                }
            }
            catch {
                Write-ExportError $fileName $pageNumber "Page skipped; could not read data: $($_.Exception.Message)"
            }
            finally {
                # A page can have several errors; count it only once.
                if ($null -eq $row) { $script:exportSummary.PagesSkipped++ }
            }
            if ($null -ne $row) { $row }
        }
    }
    finally {
        $pdf.Dispose()
    }
}

function Invoke-1099GExport {
    $temporaryPath = $null
    $currentPdf = $null
    try {
        if ([string]::IsNullOrWhiteSpace($Directory)) {
            throw 'Set the Directory value at the top of the script or pass -Directory.'
        }
        if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
            throw 'Set the OutputDirectory value at the top of the script or pass -OutputDirectory.'
        }
        $outputFolderPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
        $outputFolder = [IO.Directory]::CreateDirectory($outputFolderPath)
        $outputPath = Join-Path $outputFolder.FullName '2026-1099g.csv'
        $logPath = Join-Path $outputFolder.FullName '2026-1099g-errors.log'
        $script:errorWriter = [IO.StreamWriter]::new($logPath, $false, [Text.UTF8Encoding]::new($true))
        $script:errorWriter.AutoFlush = $true
        Write-Host "Error log: $logPath (replaced for this run)"
        $mapPath = if ([string]::IsNullOrWhiteSpace($FieldMapPath)) {
            $autoMap = Join-Path $PSScriptRoot '1099g-fieldBoxes.ps1'
            if (Test-Path -LiteralPath $autoMap) { $autoMap }
        }
        else {
            if ([IO.Path]::IsPathRooted($FieldMapPath)) { $FieldMapPath }
            else { Join-Path $PSScriptRoot $FieldMapPath }
        }
        if ($null -ne $mapPath) {
            $mapFile = Get-Item -LiteralPath $mapPath
            if ($mapFile -isnot [IO.FileInfo]) {
                throw "Expected a coordinate file: $mapPath"
            }
            $script:fieldBoxes = Import-FieldMap $mapFile.FullName
            $script:useMappedCoordinates = $true
            Write-Host "Using saved field coordinates: $($mapFile.FullName)"
        }
        else {
            Write-Host 'Using built-in IRS Copy B field coordinates.'
        }
        $folder = Get-Item -LiteralPath $Directory
        if ($folder -isnot [IO.DirectoryInfo]) {
            throw "Expected a folder path: $Directory"
        }

        $pdfs = @(Get-ChildItem -LiteralPath $folder.FullName -File -Force |
            Where-Object { $_.Extension -ieq '.pdf' } | Sort-Object Name)
        if ($pdfs.Count -eq 0) {
            Write-ExportError '(batch)' $null "No PDF files found in: $($folder.FullName)"
            return 2
        }

        $library = Join-Path $PSScriptRoot 'lib'
        foreach ($assembly in Get-ChildItem -LiteralPath $library -Filter 'UglyToad.PdfPig*.dll' -File) {
            [void] [Reflection.Assembly]::LoadFrom($assembly.FullName)
        }

        $candidatePath = Join-Path $outputFolder.FullName ".2026-1099g-$([guid]::NewGuid().ToString('N')).tmp"
        $stream = [IO.File]::Open($candidatePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
        $temporaryPath = $candidatePath
        $total = 0
        $writer = $null
        try {
            $writer = [IO.StreamWriter]::new($stream, [Text.UTF8Encoding]::new($true))
            $writer.WriteLine($headers -join ',')
            foreach ($file in $pdfs) {
                $currentPdf = $file.Name
                $before = $total
                Get-1099GRows $file.FullName | ForEach-Object {
                    $writer.WriteLine(($_ | ConvertTo-Csv -NoHeader))
                    $total++
                }
                Write-Host "$($file.Name): $($total - $before) row(s)"
                $currentPdf = $null
            }
        }
        finally {
            if ($null -ne $writer) {
                $writer.Dispose()
            }
            else {
                $stream.Dispose()
            }
        }

        if ($total -eq 0) {
            Write-ExportError '(batch)' $null 'No 2026 Form 1099-G rows exported. Previous CSV preserved.'
            return 2
        }

        [IO.File]::Move($temporaryPath, $outputPath, $true)
        $temporaryPath = $null
        $script:exportSummary.RecordsExported = $total
        Write-Host "Exported $total row(s) to $outputPath"
        if ($script:exportErrorCount -gt 0) {
            Write-Host "Completed with $($script:exportErrorCount) error(s). Review $logPath."
            return 1
        }
        return 0
    }
    catch {
        $action = if ($null -eq $currentPdf) { 'Export failed' } else { "Could not process $currentPdf" }
        $errorPdf = if ($null -eq $currentPdf) { '(batch)' } else { $currentPdf }
        Write-ExportError $errorPdf $null "$($action): $($_.Exception.Message)"
        return 1
    }
    finally {
        if ($null -ne $script:errorWriter) {
            $script:errorWriter.Dispose()
            $script:errorWriter = $null
        }
        if ($null -ne $temporaryPath) {
            try {
                [IO.File]::Delete($temporaryPath)
            }
            catch {
                [Console]::Error.WriteLine("Could not remove temporary file $temporaryPath.")
            }
        }
        Write-BatchSummary
    }
}

exit (Invoke-1099GExport)
