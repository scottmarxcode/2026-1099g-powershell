# Validate the downloaded solution

Validation is included in the extracted solution. It uses the bundled PdfPig
libraries, fictional PDF fixtures, PowerShell 7.4 or later, and your existing
Edge or Chrome browser. No package installation or machine configuration is
part of the validation process.

## Exporter checks

From the extracted solution folder, run:

```powershell
pwsh -NoProfile -File .\Validate-Solution.ps1
```

The validator runs **27 checks**. It creates isolated copies of the exporter and
its libraries in a new `.validation/run-<id>` folder under the solution. All
test input, CSVs, logs, and the JSON report stay in that run folder. The validator
uses only its bundled fixtures; your normal `forms` and `output` folders are not
used. It does not change profiles, execution policies, PATH, registry settings,
installed software, or scheduled tasks.

The command exits with 0 if the exporter checks pass and 1 if any check fails.
It prints the path to `validation-results.json`, which lists each check and any
failure details. Run folders are retained so their output can be inspected.

Coverage includes:

- Solution files, syntax, and consistency between the validation bundle and the shipped scripts.
- Default `forms`/`output` folders from a different working directory.
- Exact CSV values from fillable and flattened ten-page PDFs.
- Multiple PDFs and pages, saved maps, missing printed labels, and built-in page dimensions.
- Calendar-year checks, every required field, optional apartment, and nonzero box 10 validation.
- Missing, zero, formatted-zero, and nonnumeric amounts.
- Invalid coordinate maps, command rejection, automatic map discovery, and relative map paths.
- Page/file errors, continued processing, error-log details, summaries, and skipped-page counts.
- CSV/log overwrite, preserving the previous CSV when nothing qualifies, failed saves, and temporary-file cleanup.

## Mapper checks

Open `validation/Validate-Mapper.html` in your existing Edge or Chrome browser
and click **Run checks**. This is a self-contained validation page with an
embedded fictional ten-page PDF and saved coordinates. It runs **24 checks** and
shows a pass/fail list plus a JSON report in the page.

Coverage includes loading PDFs and maps, partial maps and precision, invalid-file
handling, repeated file selection, field selection, drag and two-corner drawing,
moving/resizing boxes, numeric editing, Escape, Undo, Clear, Clear all, page
navigation, zoom, Fit width, clipboard payload/fallback, coordinate-file creation
and reloading, invalid-PDF recovery, and PDF drag-and-drop.

The page simulates file selection and pointer input. Clipboard calls and download
clicks are intercepted during checks, so checking those actions does not change
the system clipboard or create files in a browser download folder. All browser
results remain in that page. Closing it discards the results.

The browser checks are a separate step; a successful exporter result does not
claim that the browser checks ran. Native file-picker dialogs, actual clipboard
permissions, browser download destinations, touch hardware, and password-protected
PDF dialogs are environment-dependent and are outside these automated checks.
If those integrations need verification, exercise them manually in the regular
mapper using the included fictional fixtures and save any files inside this
extracted solution folder.

## Bundled fixtures and maintenance

`validation/fixtures` contains generated fictional records with masked TINs,
expected data, saved coordinates, and deliberately invalid PDFs for error tests.
No fixture is read from a machine-specific developer path.

`validation/Validate-Mapper.html` is generated from the shipped mapper, not a
separate implementation. `validation/manifest.json` records the expected content
of the exporter, mapper, generated browser check page, and fixtures. The exporter
validator checks that they match. After changing those files, maintainers can
regenerate the browser page and manifest with Node.js:

```powershell
node .\validation\build-validation.cjs
```

Node.js is only needed to regenerate these files. The distributed PowerShell
validator and browser check page run without it.
