const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function loadScript(rows) {
  const output = { value: null, mimeType: null };
  const sheet = {
    getLastRow: () => rows.length,
    getLastColumn: () => rows.reduce((max, row) => Math.max(max, row.length), 0),
    getRange: (row, column, rowCount, columnCount) => ({
      getDisplayValues: () => rows
        .slice(row - 1, row - 1 + rowCount)
        .map((source) => Array.from({ length: columnCount }, (_, index) =>
          source[column - 1 + index] ?? '')),
    }),
    getDataRange: () => ({ getDisplayValues: () => rows }),
  };
  const context = vm.createContext({
    SpreadsheetApp: {
      getActiveSpreadsheet: () => ({ getActiveSheet: () => sheet }),
    },
    ContentService: {
      MimeType: { JSON: 'application/json' },
      createTextOutput: (value) => {
        output.value = value;
        return {
          setMimeType: (mimeType) => {
            output.mimeType = mimeType;
            return output;
          },
        };
      },
    },
    JSON,
    String,
  });
  vm.runInContext(
    fs.readFileSync(path.join(__dirname, 'AI_Models_Script.js'), 'utf8'),
    context,
  );
  return { script: context, output };
}

test('reads the compact A-I layout without spacer columns', () => {
  const { script, output } = loadScript([
    ['id', 'provider', 'type', 'displayName', 'description', 'provider', 'baseUrl', 'provider', 'apiKey'],
    ['gemini-2.5-flash-lite', 'google', 'image', 'Gemini Flash-Lite', 'Free vision', 'google', 'https://generativelanguage.googleapis.com/v1beta', 'google', 'test-key'],
    ['', '', '', '', '', 'google', 'https://generativelanguage.googleapis.com/v1beta', 'google', 'test-key'],
  ]);

  script.doGet();
  assert.equal(output.mimeType, 'application/json');
  assert.deepEqual(JSON.parse(output.value), {
    models: [{
      id: 'gemini-2.5-flash-lite',
      provider: 'google',
      type: 'image',
      displayName: 'Gemini Flash-Lite',
      description: 'Free vision',
    }],
    providers: [{
      provider: 'google',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    }],
    apiKeys: [{ provider: 'google', apiKey: 'test-key' }],
    warnings: [],
    detectedHeaderRow: 1,
  });
});

test('finds the registry when columns are reordered and spaced out', () => {
  const { script, output } = loadScript([
    ['', 'description', '', 'provider', 'apiKey', '', 'id', 'type', 'display name', '', 'provider', 'base URL'],
    ['', 'Free vision', '', 'google', 'test-key', '', 'gemini-2.5-flash-lite', 'image', 'Gemini Flash-Lite', '', 'google', 'https://generativelanguage.googleapis.com/v1beta'],
  ]);

  script.doGet();
  const result = JSON.parse(output.value);
  assert.equal(result.models[0].id, 'gemini-2.5-flash-lite');
  assert.equal(result.providers[0].baseUrl, 'https://generativelanguage.googleapis.com/v1beta');
  assert.deepEqual(result.apiKeys, [{ provider: 'google', apiKey: 'test-key' }]);
});

test('expands comma-separated model ids and multimodal capabilities', () => {
  const { script, output } = loadScript([
    ['id', 'provider', 'type', 'provider', 'baseUrl', 'provider', 'apiKey'],
    ['gemini-3.8-flash,gemini-3.1-flash-lite,gemini-2.5-flash', 'google', 'text,image', 'google', 'https://generativelanguage.googleapis.com/v1beta', 'google', 'test-key'],
  ]);

  script.doGet();
  const result = JSON.parse(output.value);
  assert.deepEqual(result.models.map((model) => model.id), [
    'gemini-3.8-flash',
    'gemini-3.1-flash-lite',
    'gemini-2.5-flash',
  ]);
  assert.deepEqual(result.models.map((model) => model.type), [
    'multimodal',
    'multimodal',
    'multimodal',
  ]);
  assert.deepEqual(result.providers, [{
    provider: 'google',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
  }]);
});
