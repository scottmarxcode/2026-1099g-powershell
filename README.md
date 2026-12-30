# 2026 Form 1099-G CSV exporter

Repository: [scottmarxcode/2026-1099g-powershell](https://github.com/scottmarxcode/2026-1099g-powershell).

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
By default, PDFs are read from `forms` and the CSV and error log are written to
`output`, both beside `Export-1099G.ps1`. These defaults are resolved relative to
the script's location, even when it is run from another working directory.
Create the `forms` folder and place your PDFs there. The `output` folder is
created automatically. You can configure either folder or override it for a run.

~~~powershell
param(
    [Parameter(Position = 0)][string] $Directory = (Join-Path $PSScriptRoot 'forms'),
    [string] $OutputDirectory = (Join-Path $PSScriptRoot 'output'),
    [string] $FieldMapPath = ''
)
~~~

Run the script with the default folders or your configured values. Passing only
`-Directory` changes the input folder; the default output remains `output` beside
the script unless `-OutputDirectory` is also supplied.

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
page or PDF. Pages that fail the layout checks described below or calendar-year
validation are logged and skipped. A page with any missing required data is also skipped, with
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

Without a saved map, the reader supports interactive form fields and flattened
PDFs using the IRS December 2026 Copy B field positions. Built-in coordinate
extraction checks for a US Letter page (612 x 792 points); it does not require the
printed `1099-G`, `December 2026`, or `Copy B` labels. The field positions still
need to match the built-in rectangles. With a saved map, the script uses the
mapped rectangles without checking the printed form number or other labels. Both
paths require calendar year 2026 and all required data, including a nonzero box
10 amount. Coordinate extraction requires selectable text or an OCR text layer;
image-only scans require OCR first.

The script has been verified against fillable and flattened examples, including a ten-page PDF with one form per page.

## Updating PdfPig

Keep `Update-PdfPig.ps1` beside `Export-1099G.ps1` and `lib`. It uses the existing
PowerShell 7.4 or later runtime and updates only this solution. No .NET SDK,
NuGet client installation, administrator access, or machine configuration change
is required. Internet access is needed for online updates.

Check the latest listed stable release without changing solution files:

```powershell
pwsh -NoProfile -File .\Update-PdfPig.ps1 -CheckOnly
```

Update the bundled libraries to that release:

```powershell
pwsh -NoProfile -File .\Update-PdfPig.ps1
```

The updater skips prereleases and does nothing when the target version is already
installed. Use `-Version 0.1.16` to select a particular stable release or `-Force`
to reinstall the same version. Downgrades are rejected. Close other PowerShell
sessions using this solution's PdfPig DLLs and do not run exports during updates.

Downloads, staging files, fictional sample PDFs, logs, and retained backups stay
under `.pdfpig-updates/run-<id>` beside the updater. A lock prevents two updater
instances from changing the libraries at once. The updater selects a framework
compatible with the minimum PowerShell 7.4/.NET 8 runtime, copies the complete
PdfPig assembly set, and checks the actual exporter in a fresh PowerShell process
before and after installation. The sample checks confirm the six exported values
from flattened and interactive forms. They do not use your `forms`, `output`, or
coordinate file, and they are not a replacement for reviewing your issuer's PDFs.

If a candidate fails before installation, the installed files are left alone.
If installation or the final check fails, the updater attempts to restore the
previous libraries and documentation. Backups remain in `previous-lib` and
`previous-files` under the run folder. An error requiring manual recovery prints
those paths. To recover manually with all exporting sessions closed, move the
current `lib` aside, copy `previous-lib` back as `lib`, and copy the saved files
from `previous-files` back beside the exporter. Start a fresh PowerShell process
after updating or restoring libraries.

Successful updates refresh `lib/README.md`, write `lib/pdfpig-version.json`,
refresh the documented version, and obtain the upstream LICENSE and NOTICES.txt
at the NuGet package's source commit. Review and commit the updated libraries,
license file, and documentation together. `.pdfpig-updates` is ignored by Git.

An official package already downloaded inside the solution can be used offline:

```powershell
pwsh -NoProfile -File .\Update-PdfPig.ps1 -PackagePath .\PdfPig.0.1.16.nupkg -Force
```

For an offline change to a newer version, also pass `-LicensePath` pointing to a
local file containing that release's combined LICENSE and NOTICES.txt. A
same-version offline reinstall retains the existing notices. Releases requiring
additional dependency packages are rejected without changing installed files;
those dependencies need a compatibility review before this standalone updater
can support them. Exit code 0 means success, already current, or check-only;
exit code 1 means the update failed. Logs are retained with the update files.

## Third-party libraries and tools

### Libraries and applications used when running the project

| Library or tool | Description and use in this project | Included or installed separately |
| --- | --- | --- |
| [PowerShell](https://github.com/PowerShell/PowerShell) 7.4 or later | Runs `Export-1099G.ps1`, reads the configured folders, validates extracted data, writes the CSV and error log, and displays the batch summary. Its built-in CSV commands handle quoting and escaping; its syntax parser reads saved coordinate files as literal data. | Install separately. |
| [.NET](https://github.com/dotnet/runtime) | Supplies the runtime used by PowerShell and PdfPig, including file access, text encoding, and numeric parsing. | Supplied with PowerShell; a separate .NET SDK is not required to run this script. |
| [PdfPig](https://github.com/UglyToad/PdfPig) 0.1.16 | Opens PDFs for the exporter, reads interactive form values, and extracts words and their page positions for coordinate-based reading. This is the PDF-reading library used by the PowerShell script. | Its `UglyToad.PdfPig*.dll` assemblies are bundled in `lib/`. Apache-2.0; see [PdfPig-LICENSE.txt](PdfPig-LICENSE.txt). |
| [Mozilla PDF.js](https://github.com/mozilla/pdf.js), `pdfjs-dist` 5.4.624 | Parses and renders the PDF preview in the Field Mapper. Its page-coordinate conversions let the mapper translate drawn rectangles into PDF points. The standalone mapper uses its in-page processing mode. | Bundled inside `PDF-Field-Mapper.html`, including its rendering resources. Apache-2.0; see [PDFjs-LICENSES.txt](PDFjs-LICENSES.txt). |
| [Microsoft Edge](https://www.microsoft.com/edge) or [Google Chrome](https://www.google.com/chrome/) | Runs the mapper's HTML and JavaScript. Browser APIs provide the PDF canvas, local file selection, rectangle editing, clipboard copying, and coordinate-file downloads. | Install a current browser separately. |

### Components and resources included with the PDF libraries

These are supplied through the PDF libraries rather than installed individually.
PDF.js resources listed below are embedded in the mapper's HTML for offline use;
their versions follow the bundled PDF.js distribution.

| Component or resource | Description and use | Attribution reference |
| --- | --- | --- |
| PDFBox/FontBox-derived components in PdfPig | PDF and font-reading code incorporated into PdfPig, supporting interpretation of document structures and fonts. These are part of the bundled .NET library. | [PdfPig-LICENSE.txt](PdfPig-LICENSE.txt) includes the inherited notices. |
| Adobe Font Metrics in PdfPig | Metrics for the PDF Core 14 fonts, used when interpreting character sizes and positions. | Adobe AFM notice in [PdfPig-LICENSE.txt](PdfPig-LICENSE.txt). |
| Adobe character maps (CMaps) | Character-code mappings for fonts used in PDFs, including CID fonts and East Asian text. The mapper bundles PDF.js's compressed `.bcmap` files. | Adobe CMap notice in [PdfPig-LICENSE.txt](PdfPig-LICENSE.txt) and the [PDF.js CMap notice](https://github.com/mozilla/pdfjs-dist/blob/master/cmaps/LICENSE). |
| Foxit/PDFium standard fonts | Bundled Type 1 font resources that PDF.js uses when a document relies on standard fonts without embedding them. | `standard_fonts/LICENSE_FOXIT` in [PDFjs-LICENSES.txt](PDFjs-LICENSES.txt). |
| Liberation Sans | Bundled TrueType font resources used by PDF.js for font substitution when rendering text. | SIL Open Font License 1.1; `standard_fonts/LICENSE_LIBERATION` in [PDFjs-LICENSES.txt](PDFjs-LICENSES.txt). |
| OpenJPEG and PDF.js's OpenJPEG integration | Decodes JPEG 2000 images embedded in PDFs. The mapper bundles `openjpeg.wasm`. | `wasm/LICENSE_OPENJPEG` and `wasm/LICENSE_PDFJS_OPENJPEG` in [PDFjs-LICENSES.txt](PDFjs-LICENSES.txt). |
| JBIG2 decoder and PDF.js's JBIG2 integration | Decodes JBIG2 monochrome images, a format commonly used for scanned document pages. The mapper bundles `jbig2.wasm`. | `wasm/LICENSE_JBIG2` and `wasm/LICENSE_PDFJS_JBIG2` in [PDFjs-LICENSES.txt](PDFjs-LICENSES.txt). |
| qcms and PDF.js's qcms integration | Applies ICC color-profile conversions when rendering PDF images and colors. The mapper bundles `qcms_bg.wasm`. | `wasm/LICENSE_QCMS` and `wasm/LICENSE_PDFJS_QCMS` in [PDFjs-LICENSES.txt](PDFjs-LICENSES.txt). |
| [core-js](https://github.com/zloirock/core-js) | JavaScript compatibility helpers included in PDF.js's legacy build, supplying standard JavaScript features where needed by the viewer. | [core-js MIT license](https://github.com/zloirock/core-js/blob/master/LICENSE). |

Image decoders make scanned pages visible in the mapper; they do not perform OCR
or add a text layer for the exporter.

### Tools used for development, packaging, and verification

These tools were used to prepare or check the project. They are not required to
run the downloaded exporter or mapper, except for the PowerShell runtime and
browser described above.

| Tool | Description and use |
| --- | --- |
| [Node.js](https://nodejs.org/en/about) | Runs the development scripts that bundle PDF.js and its resources into the standalone HTML, runs JavaScript parser tests, and serves temporary local previews for browser checks. |
| [npm](https://docs.npmjs.com/about-npm) | Provides the `pdfjs-dist` package used to obtain the PDF.js scripts, fonts, character maps, and image-decoding resources. |
| [NuGet](https://www.nuget.org/) | Supplies PdfPig packages and stable-release metadata to `Update-PdfPig.ps1` through its HTTPS API. No NuGet client installation is required. The updater fetches license notices from the corresponding upstream source commit on GitHub. |
| [pdf-lib](https://github.com/Hopding/pdf-lib) | Creates and fills fictional test forms, copies pages, and flattens test PDFs to verify extraction and mapper behavior. It is used for development fixtures rather than the shipped exporter's PDF reading. [MIT license](https://github.com/Hopding/pdf-lib/blob/master/LICENSE.md). |
| [Git](https://git-scm.com/) and [GitHub](https://github.com/) | Provide version control and repository hosting for the script, mapper, documentation, and bundled dependencies. GitHub's Download ZIP option distributes a copy of the repository. |

The library and resource notices above describe their respective components.
The full notice files retain the attribution and terms supplied with those
components.
