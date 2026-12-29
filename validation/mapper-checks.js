// Appended inside the mapper's module by build-validation.cjs.
// All fixtures and results stay in this validation page. No OS file dialogs,
// clipboard writes, real downloads, or external requests are used by the checks.
const checkResults = [];
const checkButton = document.getElementById('run-mapper-checks');
const checkList = document.getElementById('mapper-check-results');
const checkSummary = document.getElementById('mapper-check-summary');
const checkReport = document.getElementById('mapper-check-report');
const fixturePdf = Uint8Array.from(atob(MAPPER_CHECK_DATA.pdf), c => c.charCodeAt(0));
const fixtureMap = MAPPER_CHECK_DATA.map;
const fixtureBoxes = parseFieldMap(fixtureMap);
const snapshotBoxes = () => JSON.stringify(boxes);
const canonical = value => Array.isArray(value) ? value.map(canonical) : value && typeof value === 'object' ? Object.fromEntries(Object.keys(value).sort().map(key => [key, canonical(value[key])])) : value;
const checkEqual = (actual, expected, message) => { if (JSON.stringify(canonical(actual)) !== JSON.stringify(canonical(expected))) throw new Error(message); };
const checkTrue = (value, message) => { if (!value) throw new Error(message); };
const fixtureFile = name => new File([fixturePdf.slice()], name, { type: 'application/pdf' });

async function waitForCheck(condition, message) {
  const until = Date.now() + 10000;
  while (!condition()) {
    if (Date.now() > until) throw new Error(message);
    await new Promise(resolve => setTimeout(resolve, 16));
  }
}

async function mapperCheck(name, action) {
  const result = { name, passed: false, error: '' };
  try { await action(); result.passed = true; }
  catch (error) { result.error = error.message; }
  checkResults.push(result);
  const row = document.createElement('li');
  row.className = result.passed ? 'check-pass' : 'check-fail';
  row.textContent = `${result.passed ? 'PASS' : 'FAIL'} ${name}${result.error ? ': ' + result.error : ''}`;
  checkList.append(row);
  checkReport.value = JSON.stringify(checkResults, null, 2);
}

async function chooseMap(text, name) {
  tell('Reading coordinate fixture…');
  const transfer = new DataTransfer();
  transfer.items.add(new File([text], name, { type: 'text/plain' }));
  $('map-file').files = transfer.files;
  $('map-file').dispatchEvent(new Event('change', { bubbles: true }));
  await waitForCheck(() => $('status').textContent.includes(name) || $('status').classList.contains('error'), 'Coordinate load did not finish.');
  checkTrue(!$('status').classList.contains('error'), $('status').textContent);
}

function pointerOn(target, type, x, y) {
  const rectangle = $('overlay').getBoundingClientRect();
  target.dispatchEvent(new PointerEvent(type, {
    bubbles: true, button: 0, buttons: type === 'pointerup' ? 0 : 1,
    pointerId: 11, pointerType: 'mouse', clientX: rectangle.left + x, clientY: rectangle.top + y
  }));
}

checkButton.onclick = async () => {
  checkButton.disabled = true;
  checkList.replaceChildren();
  checkResults.length = 0;
  checkSummary.textContent = 'Running mapper checks on the embedded fictional sample…';

  await mapperCheck('Offline viewer starts with no separate worker', () => {
    checkTrue(Boolean(pdfjs), 'PDF.js did not load.');
    checkTrue(!$('open').disabled, 'Open PDF is disabled.');
    checkEqual(pdfjs.GlobalWorkerOptions.workerPort, null, 'Unexpected native worker port.');
  });

  await mapperCheck('Saved layout loads before opening a PDF', async () => {
    await chooseMap(fixtureMap, 'initial-layout.ps1');
    checkEqual(boxes, fixtureBoxes, 'Saved coordinates changed.');
    checkEqual($('map-file').value, '', 'Coordinate file input was not reset.');
  });

  await mapperCheck('PDF file-input handler opens and renders the ten-page sample', async () => {
    const transfer = new DataTransfer(); transfer.items.add(fixtureFile('synthetic-sample.pdf'));
    $('file').files = transfer.files;
    $('file').dispatchEvent(new Event('change', { bubbles: true }));
    await waitForCheck(() => pdf?.numPages === 10 && !rendering, 'PDF did not render.');
    checkEqual($('file').value, '', 'PDF file input was not reset.');
    checkEqual($('overlay').querySelectorAll('[data-box]').length, 10, 'Restored rectangles are missing.');
    checkTrue($('pdf-canvas').width > 0 && $('pdf-canvas').height > 0, 'PDF canvas is empty.');
    const imageData = $('pdf-canvas').getContext('2d').getImageData(0, 0, $('pdf-canvas').width, $('pdf-canvas').height).data;
    checkTrue(imageData.some((value, i) => i % 4 !== 3 && value < 200), 'PDF preview has no visible content.');
  });

  await mapperCheck('Field selection displays its saved coordinates', () => {
    const nameButton = [...$('fields').children].find(button => button.dataset.key === 'f2_12[0]');
    nameButton.click();
    checkEqual(selected, 'f2_12[0]', 'Name was not selected.');
    checkEqual(['left', 'bottom', 'right', 'top'].map(id => Number($(id).value)), fixtureBoxes[selected], 'Coordinate inputs do not match the saved box.');
  });

  await mapperCheck('Partial layouts, BOM/CRLF, and imported precision are preserved', async () => {
    const partial = '\uFEFF# Saved partial layout\r\n$fieldBoxes = [ordered]@{\r\n"f2_12[0]" = @(52.45, 624.125, 294.555, 638.111)\r\n}';
    await chooseMap(partial, 'partial-layout.ps1');
    checkEqual(Object.keys(boxes).length, 1, 'Partial layout was merged with old boxes.');
    checkEqual(boxes['f2_12[0]'], [52.45, 624.125, 294.555, 638.111], 'Imported precision was lost.');
  });

  await mapperCheck('Undo restores the layout replaced by an import', () => {
    $('undo').click(); checkEqual(boxes, fixtureBoxes, 'Undo did not restore the full layout.');
  });

  await mapperCheck('Invalid maps and commands leave current boxes and Undo history unchanged', async () => {
    const before = snapshotBoxes(); const beforeHistory = history.length;
    const invalid = [
      '', '$fieldBoxes=@{}', fixtureMap + '\nWrite-Host "unexpected command"',
      fixtureMap.replace('f2_19[0]', 'unknown'), fixtureMap.replace('f2_19[0]', 'f2_12[0]'),
      "$fieldBoxes=@{'f2_12[0]'=@(0,0,0,10)}", "$fieldBoxes=@{'f2_12[0]'=@(0,0,10,1e999)}"
    ];
    for (const text of invalid) {
      await loadFieldMap(new File([text], 'invalid.ps1'));
      checkEqual(snapshotBoxes(), before, 'Invalid file changed the layout.');
      checkEqual(history.length, beforeHistory, 'Invalid file changed Undo history.');
      checkTrue($('status').classList.contains('error'), 'Invalid file was not reported.');
    }
  });

  await mapperCheck('Same coordinate file can be selected repeatedly', async () => {
    await chooseMap(fixtureMap, 'repeat.ps1');
    const priorHistory = history.length;
    // Clear the previous status to observe completion of the next selection.
    tell('Loading the same saved file again…');
    await chooseMap(fixtureMap, 'repeat.ps1');
    checkEqual(history.length, priorHistory + 1, 'Repeated selection did not load.');
  });

  await mapperCheck('Clear selected field and Undo', () => {
    selectField('f2_12[0]'); $('clear-field').click();
    checkTrue(!boxes['f2_12[0]'], 'Selected box was not cleared.');
    $('undo').click(); checkEqual(boxes, fixtureBoxes, 'Undo after Clear did not restore the box.');
  });

  await mapperCheck('Clear all boxes and Undo', () => {
    $('clear-all').click(); checkEqual(Object.keys(boxes).length, 0, 'Clear all failed.');
    $('undo').click(); checkEqual(boxes, fixtureBoxes, 'Undo after Clear all failed.');
  });

  await mapperCheck('Numeric adjustment and invalid coordinate rejection', () => {
    selectField('f2_12[0]'); $('left').value = '52.5'; $('apply').click();
    checkEqual(boxes[selected][0], 52.5, 'Numeric adjustment was not saved.');
    const before = snapshotBoxes(); $('right').value = '0'; $('apply').click();
    checkEqual(snapshotBoxes(), before, 'Invalid numeric coordinates changed a box.');
    $('undo').click(); checkEqual(boxes, fixtureBoxes, 'Undo after numeric adjustment failed.');
  });

  // Synthetic pointer events have no active OS pointer. Capture is simulated only
  // inside this validation page; the application's gesture handlers still run.
  const overlay = $('overlay');
  const originalCapture = [overlay.setPointerCapture, overlay.hasPointerCapture, overlay.releasePointerCapture];
  let captured = false;
  overlay.setPointerCapture = () => captured = true;
  overlay.hasPointerCapture = () => captured;
  overlay.releasePointerCapture = () => captured = false;
  try {
    await mapperCheck('Drag draws a field rectangle', () => {
      $('clear-all').click(); selectField('f2_12[0]');
      const rectangle = screenBox(fixtureBoxes[selected]);
      pointerOn(overlay, 'pointerdown', rectangle.left, rectangle.top);
      pointerOn(overlay, 'pointermove', rectangle.left + rectangle.width, rectangle.top + rectangle.height);
      pointerOn(overlay, 'pointerup', rectangle.left + rectangle.width, rectangle.top + rectangle.height);
      checkEqual(boxes[selected], fixtureBoxes[selected], 'Drawn rectangle coordinates differ.');
    });

    await mapperCheck('Two clicks draw a rectangle and Escape cancels a pending corner', () => {
      selectField('f2_1[0]'); const rectangle = screenBox(fixtureBoxes[selected]);
      pointerOn(overlay, 'pointerdown', rectangle.left, rectangle.top);
      pointerOn(overlay, 'pointerup', rectangle.left, rectangle.top);
      checkTrue(Boolean(firstCorner), 'First corner was not set.');
      overlay.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
      checkEqual(firstCorner, null, 'Escape did not cancel the corner.');
      pointerOn(overlay, 'pointerdown', rectangle.left, rectangle.top);
      pointerOn(overlay, 'pointerup', rectangle.left, rectangle.top);
      pointerOn(overlay, 'pointerdown', rectangle.left + rectangle.width, rectangle.top + rectangle.height);
      pointerOn(overlay, 'pointerup', rectangle.left + rectangle.width, rectangle.top + rectangle.height);
      checkEqual(boxes[selected], fixtureBoxes[selected], 'Two-corner rectangle coordinates differ.');
    });

    await mapperCheck('Dragging a loaded box moves it', () => {
      selectField('f2_12[0]'); const before = [...boxes[selected]]; const rectangle = screenBox(before);
      const target = overlay.querySelector('[data-box="f2_12[0]"]');
      const x = rectangle.left + rectangle.width / 2; const y = rectangle.top + rectangle.height / 2;
      pointerOn(target, 'pointerdown', x, y); pointerOn(overlay, 'pointermove', x + 12, y + 12); pointerOn(overlay, 'pointerup', x + 12, y + 12);
      checkTrue(boxes[selected][0] > before[0] && boxes[selected][1] < before[1], 'Box did not move.');
    });

    await mapperCheck('Dragging a corner resizes the selected box', () => {
      const before = [...boxes[selected]]; const rectangle = screenBox(before);
      const handle = overlay.querySelector('[data-box="f2_12[0]"] [data-handle="se"]');
      const x = rectangle.left + rectangle.width; const y = rectangle.top + rectangle.height;
      pointerOn(handle, 'pointerdown', x, y); pointerOn(overlay, 'pointermove', x + 12, y + 12); pointerOn(overlay, 'pointerup', x + 12, y + 12);
      checkTrue(boxes[selected][2] - boxes[selected][0] > before[2] - before[0], 'Box width did not increase.');
      checkTrue(boxes[selected][3] - boxes[selected][1] > before[3] - before[1], 'Box height did not increase.');
    });
  } finally {
    [overlay.setPointerCapture, overlay.hasPointerCapture, overlay.releasePointerCapture] = originalCapture;
  }

  await mapperCheck('Next field cycles the selection', () => {
    const prior = selected; $('next-field').click(); checkTrue(selected !== prior, 'Next field failed.');
  });

  await mapperCheck('Previous/next page and direct page number entry', async () => {
    $('next').click(); await waitForCheck(() => pageNumber === 2 && !rendering, 'Next page failed.');
    $('prev').click(); await waitForCheck(() => pageNumber === 1 && !rendering, 'Previous page failed.');
    $('page-number').value = '10'; $('page-number').dispatchEvent(new Event('change'));
    await waitForCheck(() => pageNumber === 10 && !rendering, 'Direct page entry failed.');
    $('page-number').value = '999'; $('page-number').dispatchEvent(new Event('change'));
    checkEqual($('page-number').value, '10', 'Invalid page number was not corrected.');
  });

  await mapperCheck('Zoom in/out and Fit width preserve coordinates', async () => {
    const before = snapshotBoxes(); const initialScale = scale;
    $('zoom-in').click(); await waitForCheck(() => scale > initialScale && !rendering, 'Zoom in failed.');
    const enlarged = scale; $('zoom-out').click(); await waitForCheck(() => scale < enlarged && !rendering, 'Zoom out failed.');
    $('fit').click(); await waitForCheck(() => fitMode && !rendering, 'Fit width failed.');
    checkEqual(snapshotBoxes(), before, 'Zoom changed PDF coordinates.');
  });

  await mapperCheck('Out-of-page imports warn while retaining coordinates', async () => {
    await loadFieldMap(new File(["$fieldBoxes=@{'f2_12[0]'=@(-10,0,50,20)}"], 'outside.ps1'));
    checkTrue($('status').textContent.includes('outside this page'), 'Out-of-page warning missing.');
    checkEqual(boxes['f2_12[0]'], [-10, 0, 50, 20], 'Out-of-page rectangle was changed.');
    await loadFieldMap(new File([fixtureMap], 'restored.ps1'));
  });

  await mapperCheck('Copy block generates the expected text without writing the OS clipboard', async () => {
    const descriptor = Object.getOwnPropertyDescriptor(navigator, 'clipboard');
    let copied = '';
    try {
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async text => copied = text } });
      await $('copy').onclick(); checkEqual(parseFieldMap(copied), boxes, 'Clipboard payload does not match the layout.');
    } finally {
      if (descriptor) Object.defineProperty(navigator, 'clipboard', descriptor); else delete navigator.clipboard;
    }
  });

  await mapperCheck('Clipboard fallback produces copyable text', async () => {
    const descriptor = Object.getOwnPropertyDescriptor(navigator, 'clipboard');
    const originalCommand = document.execCommand; let attempted = false;
    try {
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async () => { throw new Error('Simulated unavailable clipboard'); } } });
      document.execCommand = command => { attempted = command === 'copy'; return true; };
      await $('copy').onclick(); checkTrue(attempted, 'Clipboard fallback was not used.');
      checkEqual(parseFieldMap($('code').value), boxes, 'Fallback text differs.');
    } finally {
      document.execCommand = originalCommand;
      if (descriptor) Object.defineProperty(navigator, 'clipboard', descriptor); else delete navigator.clipboard;
    }
  });

  await mapperCheck('Save .ps1 creates a reloadable file without a real download', async () => {
    const originalUrl = URL.createObjectURL; const originalClick = HTMLAnchorElement.prototype.click;
    const blobs = new Map(); let saved = null; let filename = '';
    try {
      URL.createObjectURL = blob => { const url = originalUrl.call(URL, blob); blobs.set(url, blob); return url; };
      HTMLAnchorElement.prototype.click = function () {
        if (this.download === '1099g-fieldBoxes.ps1') { filename = this.download; saved = blobs.get(this.href); return; }
        return originalClick.call(this);
      };
      $('download').click(); checkEqual(filename, '1099g-fieldBoxes.ps1', 'Download filename changed.');
      checkTrue(Boolean(saved), 'No coordinate Blob was created.');
      const text = await saved.text(); checkEqual(parseFieldMap(text), boxes, 'Saved coordinate text differs.');
      await loadFieldMap(new File([text], 'round-trip.ps1')); checkEqual(boxes, fixtureBoxes, 'Saved file did not reload.');
    } finally { URL.createObjectURL = originalUrl; HTMLAnchorElement.prototype.click = originalClick; }
  });

  await mapperCheck('Invalid PDF errors preserve the layout and allow another PDF', async () => {
    const before = snapshotBoxes();
    await openFile(new File(['This is not a PDF'], 'invalid.pdf', { type: 'application/pdf' }));
    checkTrue($('status').textContent.includes('Could not open the PDF'), 'Invalid PDF error missing.');
    checkEqual(snapshotBoxes(), before, 'Invalid PDF changed the layout.');
    await openFile(fixtureFile('reopened.pdf'));
    checkTrue(pdf?.numPages === 10 && !rendering, 'Viewer did not recover after an invalid PDF.');
    checkEqual(snapshotBoxes(), before, 'Reopening PDF changed the layout.');
  });

  await mapperCheck('PDF drag-and-drop opens another file and preserves the layout', async () => {
    const before = snapshotBoxes(); const transfer = new DataTransfer(); transfer.items.add(fixtureFile('dropped-sample.pdf'));
    document.body.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: transfer }));
    await waitForCheck(() => $('file-name').textContent === 'dropped-sample.pdf' && !rendering, 'PDF drop did not complete.');
    checkEqual(snapshotBoxes(), before, 'PDF drop changed the layout.');
  });

  const failed = checkResults.filter(result => !result.passed).length;
  checkSummary.textContent = `Mapper validation: ${checkResults.length - failed} passed; ${failed} failed. Results are held in this page only.`;
  checkSummary.className = failed ? 'check-fail' : 'check-pass';
  checkButton.disabled = false;
};
checkButton.disabled = false;
