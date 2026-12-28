# 2026 Form 1099-G CSV exporter

## PDF Field Mapper

Use [PDF-Field-Mapper.html](PDF-Field-Mapper.html) to draw rectangles around fields
in your own PDF and generate the PowerShell coordinate block.

Choose Code > Download ZIP on GitHub, extract the repository, and open
PDF-Field-Mapper.html in a current version of Edge or Chrome. The viewer and its
PDF resources are bundled in the HTML and run locally in your browser.
The standalone viewer loads PDF.js in the page without starting a separate web
worker, avoiding the cross-origin worker error when opening a local HTML file.

Select a field, draw a box, and use Copy block or Save .ps1 to export the
coordinates. The tool supports zoom, page navigation, moving and resizing boxes,
numeric coordinate entry, and undo.
Use **Load .ps1** to restore a previously saved coordinate file before or after
opening a PDF. Adjust the restored boxes and use Save .ps1 to download the revised
layout. Loading replaces the current layout and can be undone; invalid files
leave the existing boxes unchanged. The loader reads literal coordinates without
executing PowerShell code.

Save the mapper's `1099g-fieldBoxes.ps1` beside `Export-1099G.ps1`. The exporter
loads it automatically on the next run. See the [mapper guide](PDF-Field-Mapper-Guide.md)
for details and alternative file locations. PDF.js license and
attribution texts are in [PDFjs-LICENSES.txt](PDFjs-LICENSES.txt).

## PowerShell exporter
PowerShell script for exporting the six fields below from 2026 IRS Form 1099-G Copy B PDFs.

| CSV column | Form field |
| --- | --- |
| Customer_ID | Account number |
| Amount | Box 10 dollar amount |
| SSN | Recipient TIN as shown |
| Name | Recipient name |
| Address | Recipient street address and apartment number |
| CityStateZip | Recipient city, state or province, and postal code |

Use PowerShell 7.4 or later. Keep the included lib folder beside Export-1099G.ps1.

Set the Directory, OutputDirectory, and optional FieldMapPath defaults at the top of Export-1099G.ps1.
OutputDirectory defaults to the input folder. You can set it to another path,
such as 'C:\Tax Exports'.

~~~powershell
param(
    [Parameter(Position = 0)][string] $Directory = 'C:\Tax Forms',
    [string] $OutputDirectory = $Directory,
    [string] $FieldMapPath = ''
)
~~~

Run the script with the configured folders.

~~~powershell
pwsh -File .\Export-1099G.ps1
~~~

You can override both folders for one run.

~~~powershell
pwsh -File .\Export-1099G.ps1 -Directory "C:\Tax Forms" -OutputDirectory "C:\Tax Exports"
~~~

To use a mapper file in another location, configure FieldMapPath or pass it for one run.

~~~powershell
pwsh -File .\Export-1099G.ps1 -Directory "C:\Tax Forms" -OutputDirectory "C:\Tax Exports" -FieldMapPath "C:\Tax Layouts\1099g-fieldBoxes.ps1"
~~~

With FieldMapPath blank, the script looks for `1099g-fieldBoxes.ps1` beside the
exporter and uses the built-in IRS layout if no file exists. A configured file
must exist. Relative map paths are resolved beside the exporter. Invalid maps
stop the export without replacing the previous CSV.

Saved coordinates take precedence over PDF form-field names and are used for
every input PDF and page. Use one recipient form per page, with the same layout
throughout the batch. Map Calendar year and every required data element listed
below. Apartment number is optional. The script reads the coordinate file as literal data without executing
its PowerShell code.

The script reads PDFs directly in the input folder and saves `2026-1099g.csv` in
the output folder, which is created when needed. If at least one eligible row is
read, the new CSV replaces the existing CSV, including when some pages or files
have errors. If no rows are read, or a setup/output error stops the batch, the
previous CSV is preserved.

## Error log and incomplete records

Every run creates or replaces `2026-1099g-errors.log` in OutputDirectory. Each
entry includes a timestamp, PDF filename, page number, and error description.
When a PDF cannot be opened, its page is recorded as unavailable. An error that
prevents creation of the output folder or log can only be printed to the console.

An unreadable page or file is logged and processing continues with the next
page or PDF. Pages that fail form recognition or calendar-year validation are
logged and skipped. A page with any missing required data is also skipped, with
a log entry for each missing element: account number, box 10 amount,
recipient TIN, name, street address, city, state/province, and ZIP/postal code.
Apartment number is optional. Missing map rectangles for those elements are also
logged and cause the page to be skipped. Every required element is checked, so
a page missing several values has several log entries. Missing-value log entries
name the field without recording its value. No incomplete rows are exported.

Box 10 must contain a valid, nonzero US dollar amount. Blank values, zero in
forms such as `0`, `0.00`, or `$0.00`, and nonnumeric text are logged and cause
the page to be skipped. Commas, a dollar sign, and accounting parentheses are
supported. The original amount text is retained in the CSV.

A clean run leaves an empty log. Exit codes are 0 for an export without errors,
1 for errors when eligible rows were exported, or a setup/output error, and
2 when no PDFs or eligible rows are found. Review the log before using an export
that completed with errors.

## Batch summary

At the end of every run, the console shows these totals, including runs with no
eligible records or an error.

```text
Batch summary
PDFs processed: 4
Pages processed: 8
Records exported: 3
Pages skipped: 5
Unreadable PDFs: 1 (their page counts are unavailable and excluded from page totals)
```

PDFs processed counts files the script attempted to open, including unreadable
PDFs. Pages processed counts pages attempted in PDFs whose page count could be
read, including pages that fail reading or validation. Each skipped page is
counted once even if it has multiple error log entries. Page counts from PDFs
that cannot be opened are unavailable and excluded from both page totals; those
PDFs are listed separately as unreadable. Records exported counts rows saved to
the final CSV for this run, and is zero if the CSV could not be saved or the
previous CSV was preserved. An interrupted batch can have pages processed that
were neither skipped nor saved.

Address components are joined with a space. CityStateZip uses the format City, State ZIP. A blank apartment number is allowed. TINs and account numbers are exported as text with the original masking and leading zeros.

Without a saved map, the reader supports interactive form fields and flattened PDFs using the IRS December 2026 Copy B layout. With a saved map, it uses the mapped rectangles and checks for the 1099-G form number in the page text and calendar year 2026 in the year rectangle. Coordinate extraction requires selectable text or an OCR text layer; image-only scans require OCR first.

The script has been verified against fillable and flattened examples, including a ten-page PDF with one form per page.

PDF reading uses the included PdfPig 0.1.16 libraries. Their license and attribution text are in PdfPig-LICENSE.txt.
