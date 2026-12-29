// Maintainer-only generator. End users open the generated HTML directly.
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');
const root = path.resolve(__dirname, '..');
let html = fs.readFileSync(path.join(root, 'PDF-Field-Mapper.html'), 'utf8');
const data = {
  pdf: fs.readFileSync(path.join(__dirname, 'fixtures/synthetic-flat.pdf')).toString('base64'),
  map: fs.readFileSync(path.join(__dirname, 'fixtures/custom-layout.ps1'), 'utf8')
};
// The default layout matches the ten-page sample, while custom-layout.ps1 is
// reserved for the exporter tests' differently arranged synthetic forms.
data.map = '# PDF points: Left, Bottom, Right, Top\n# Page size: 612 x 792 points\n' +
  fs.readFileSync(path.join(root, 'Export-1099G.ps1'), 'utf8').match(/\$fieldBoxes = \[ordered\]@\{[\s\S]*?\n\}/)[0] + '\n';
const panel = `<section class="validation-panel"><h1>PDF Field Mapper validation</h1><p>Checks use the embedded fictional PDF and saved coordinates. All processing and results stay inside this page. Clipboard writes and downloads are intercepted during checks.</p><button id="run-mapper-checks" disabled>Run checks</button><p id="mapper-check-summary" role="status">Ready when the viewer has loaded.</p><ol id="mapper-check-results"></ol><details><summary>Validation report</summary><textarea id="mapper-check-report" readonly aria-label="Mapper validation report"></textarea></details></section>`;
html = html.replace('<title>PDF field mapper</title>', '<title>PDF Field Mapper validation</title>')
  .replace('</head>', '<style>.validation-panel{padding:20px;background:#fff;border-bottom:3px solid #087d78}.validation-panel p{margin:10px 0;max-width:850px;line-height:1.5}.validation-panel li{margin:5px 0}.check-pass{color:#087568}.check-fail{color:#a32222}#mapper-check-report{width:100%;height:220px;margin-top:10px;font-family:monospace}</style></head>')
  .replace('<body>', '<body>' + panel);
const moduleStart = html.indexOf('<script type="module">');
const moduleEnd = html.indexOf('</script>', moduleStart);
if (moduleStart < 0 || moduleEnd < 0) throw new Error('Mapper module not found.');
const checks = '\nconst MAPPER_CHECK_DATA = ' + JSON.stringify(data) + ';\n' + fs.readFileSync(path.join(__dirname, 'mapper-checks.js'), 'utf8');
html = html.slice(0, moduleEnd) + checks + html.slice(moduleEnd);
fs.writeFileSync(path.join(__dirname, 'Validate-Mapper.html'), html);
const manifest = { TextNormalization: 'UTF-8 without BOM; CRLF normalized to LF', Files: {} };
const files = ['Export-1099G.ps1', 'PDF-Field-Mapper.html', 'validation/Validate-Mapper.html',
  ...fs.readdirSync(path.join(__dirname, 'fixtures')).filter(name => /\.(pdf|ps1|json)$/.test(name)).map(name => 'validation/fixtures/' + name)];
for (const file of files) {
  const bytes = file.endsWith('.pdf') ? fs.readFileSync(path.join(root, file)) :
    Buffer.from(fs.readFileSync(path.join(root, file), 'utf8').replace(/^\uFEFF+/, '').replaceAll('\r\n', '\n'), 'utf8');
  manifest.Files[file] = createHash('sha256').update(bytes).digest('hex');
}
fs.writeFileSync(path.join(__dirname, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
console.log('Built standalone mapper validation page.');
