# PDF field mapper

Open PDF-Field-Mapper.html in a current version of Microsoft Edge or Google Chrome.
The PDF renderer, fonts, character maps, and image decoders are bundled in the HTML.
The tool runs locally and does not send your PDF to a server.

## Map your form

1. Click Open PDF and select your file.
2. Select a field in the left panel.
3. Drag a rectangle around its filled-in value. You can also click two opposite corners.
4. Use the four numeric inputs to fine-tune the rectangle, then click Apply coordinates.
5. Repeat for the fields present on your form.
6. Click Copy block or Save .ps1 to get the PowerShell coordinate block.

Include Calendar year and Name. An optional field that is absent from the PDF can
remain unboxed, and its value will be blank in the export.

A box can be moved by dragging it and resized using its corner handles.
Undo restores previous changes. Clear all boxes can also be undone.
Mappings are held in memory while this tab is open. Save your block before closing.

Coordinates are in PDF points in this order.

    (Left, Bottom, Right, Top)

The origin is at the bottom-left. One inch is 72 points. Zooming only changes the
preview size. The rectangle coordinates stay in PDF points. The current page's
dimensions are shown below the preview.

The same field layout is shown across pages. Use the page controls to check it
against additional forms. Opening another PDF keeps the current layout.

## Apply your layout to the PowerShell exporter

Replace the $fieldBoxes section near the top of Export-1099G.ps1 with your copied
block. The field keys match the six-column exporter created in this conversation.

    Customer_ID   Account number
    Amount        Box 10 amount
    SSN           Recipient TIN
    Name          Recipient name
    Address       Street address plus apartment
    CityStateZip  City plus state/province plus postal code

Calendar year is used to validate 2026 forms.

If the script reports "skipped; expected IRS 1099-G Copy B", its template
recognition check also needs to match your form. In Get-1099GRows, replace the
$matchesTemplate assignment with the following check for the form number.

    $pageText = $words.Text -join ' '
    $matchesTemplate = $pageText -match '(?i)\b1099\s*-\s*G\b'

Use input PDFs with one recipient form per page. The field coordinates must match
that issuer's layout. Check the first exported row against the PDF.

The tool can display image-only scans so you can measure them. The PowerShell
exporter still needs selectable text or an OCR text layer to read their values.

The tool uses PDF.js 5.4.624. License and attribution texts are in
PDFjs-LICENSES.txt and embedded in the HTML source.