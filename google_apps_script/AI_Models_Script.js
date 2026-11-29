/**
 * Pi-QBank AI model registry — resilient Google Apps Script endpoint.
 *
 * The script does not depend on fixed column letters. It discovers columns by
 * their header names, so blank spacer columns, reordered columns, and extra
 * columns do not break the app.
 *
 * Supported headers (aliases are accepted):
 *   Model table:    id | provider | type | displayName | description
 *   Provider table: provider | baseUrl
 *   Key table:      provider | apiKey
 *
 * All three tables may share one header row, as in the current sheet:
 * A-E models, F-G providers, H-I API keys.
 */

// Leave empty to use the currently active sheet. If the spreadsheet contains
// several tabs, set this to the exact AI registry tab name, e.g. "AI_Models".
const REGISTRY_SHEET_NAME = "";
const MAX_HEADER_ROWS_TO_SCAN = 20;

const HEADER_ALIASES = {
  id: ["id", "modelid", "model"],
  provider: ["provider", "vendor"],
  type: ["type", "modeltype", "capability", "capabilities"],
  displayName: ["displayname", "display", "modelname", "title"],
  description: ["description", "details", "note", "notes"],
  baseUrl: ["baseurl", "baseendpoint", "endpoint", "url"],
  apiKey: ["apikey", "key", "secret", "token"],
};

function doGet() {
  try {
    const sheet = getRegistrySheet_();
    const layout = detectLayout_(sheet);
    return jsonResponse_(readRegistry_(sheet, layout));
  } catch (error) {
    return jsonResponse_({
      models: [],
      providers: [],
      apiKeys: [],
      warnings: [String(error && error.message ? error.message : error)],
    });
  }
}

function getRegistrySheet_() {
  const spreadsheet = SpreadsheetApp.getActiveSpreadsheet();
  if (REGISTRY_SHEET_NAME) {
    const namedSheet = spreadsheet.getSheetByName(REGISTRY_SHEET_NAME);
    if (!namedSheet) {
      throw new Error(
        'Registry sheet "' + REGISTRY_SHEET_NAME + '" was not found.'
      );
    }
    return namedSheet;
  }
  const activeSheet = spreadsheet.getActiveSheet();
  if (!activeSheet) throw new Error("No active registry sheet was found.");
  return activeSheet;
}

function normaliseHeader_(value) {
  return String(value == null ? "" : value)
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]/g, "");
}

function headerMatches_(header, field) {
  const normalised = normaliseHeader_(header);
  return (HEADER_ALIASES[field] || []).indexOf(normalised) !== -1;
}

function findHeaderRow_(values) {
  let bestRow = -1;
  let bestScore = 0;

  for (let row = 0; row < values.length; row++) {
    let score = 0;
    ["id", "provider", "type", "baseUrl", "apiKey"].forEach(function (field) {
      if (values[row].some(function (cell) {
        return headerMatches_(cell, field);
      })) {
        score++;
      }
    });
    if (score > bestScore) {
      bestScore = score;
      bestRow = row;
    }
  }

  if (bestRow === -1) {
    throw new Error(
      "Could not find a header row. Add headers such as id, provider, type, baseUrl, and apiKey."
    );
  }
  return bestRow;
}

function findColumns_(headers, field) {
  const columns = [];
  for (let column = 0; column < headers.length; column++) {
    if (headerMatches_(headers[column], field)) columns.push(column);
  }
  return columns;
}

function nearestColumnBefore_(columns, target) {
  let selected = -1;
  for (let i = 0; i < columns.length; i++) {
    if (columns[i] < target && columns[i] > selected) selected = columns[i];
  }
  return selected;
}

function detectLayout_(sheet) {
  const lastColumn = Math.max(sheet.getLastColumn(), 1);
  const scanRows = Math.min(
    Math.max(sheet.getLastRow(), 1),
    MAX_HEADER_ROWS_TO_SCAN
  );
  const values = sheet.getRange(1, 1, scanRows, lastColumn).getDisplayValues();
  const headerRow = findHeaderRow_(values);
  const headers = values[headerRow];

  const id = findColumns_(headers, "id")[0];
  const providerColumns = findColumns_(headers, "provider");
  const type = findColumns_(headers, "type")[0];
  const displayName = findColumns_(headers, "displayName")[0];
  const description = findColumns_(headers, "description")[0];
  const baseUrl = findColumns_(headers, "baseUrl")[0];
  const apiKey = findColumns_(headers, "apiKey")[0];

  if (id === undefined) throw new Error('Missing an "id" model column.');
  if (providerColumns.length === 0) {
    throw new Error('Missing at least one "provider" column.');
  }

  // In a side-by-side layout, the provider immediately before baseUrl belongs
  // to the provider table, and the provider immediately before apiKey belongs
  // to the key table. The model provider is the provider before the model type
  // (or the first provider column when type is absent).
  const modelProvider =
    type === undefined
      ? providerColumns[0]
      : nearestColumnBefore_(providerColumns, type) >= 0
      ? nearestColumnBefore_(providerColumns, type)
      : providerColumns[0];
  const providerForBaseUrl =
    baseUrl === undefined
      ? -1
      : nearestColumnBefore_(providerColumns, baseUrl);
  const providerForApiKey =
    apiKey === undefined ? -1 : nearestColumnBefore_(providerColumns, apiKey);

  return {
    headerRow: headerRow,
    id: id,
    modelProvider: modelProvider,
    type: type === undefined ? -1 : type,
    displayName: displayName === undefined ? -1 : displayName,
    description: description === undefined ? -1 : description,
    providerForBaseUrl: providerForBaseUrl,
    baseUrl: baseUrl === undefined ? -1 : baseUrl,
    providerForApiKey: providerForApiKey,
    apiKey: apiKey === undefined ? -1 : apiKey,
  };
}

function cell_(row, column) {
  if (column < 0 || column >= row.length) return "";
  return String(row[column] == null ? "" : row[column]).trim();
}

function modelType_(id, declaredType) {
  const normalisedId = id.replace(/^models\//, "").toLowerCase();
  const declaredTypes = splitList_(declaredType);
  // Gemini 3.8 Flash is both a text model and a vision model. Mark it as
  // multimodal even if an older sheet row still says only "text".
  if (normalisedId === "gemini-3.8-flash") return "multimodal";
  if (declaredTypes.indexOf("text") >= 0 &&
      (declaredTypes.indexOf("image") >= 0 ||
       declaredTypes.indexOf("vision") >= 0)) {
    return "multimodal";
  }
  return (declaredType || "text").toLowerCase();
}

function splitList_(value) {
  return String(value == null ? "" : value)
    .split(/[,;|\n]+/)
    .map(function (part) { return part.trim(); })
    .filter(function (part) { return part !== ""; });
}

function putUnique_(list, indexes, key, value) {
  const normalisedKey = key.toLowerCase();
  if (indexes[normalisedKey] === undefined) {
    indexes[normalisedKey] = list.length;
    list.push(value);
  } else {
    // The last non-empty registry entry wins, while the response remains
    // unique. This makes fixing a duplicated row predictable.
    list[indexes[normalisedKey]] = value;
  }
}

function readRegistry_(sheet, layout) {
  const data = sheet.getDataRange().getDisplayValues();
  const models = [];
  const providers = [];
  const apiKeys = [];
  const providerIndexes = Object.create(null);
  const apiKeyIndexes = Object.create(null);
  const modelIndexes = Object.create(null);
  const warnings = [];

  for (let rowIndex = layout.headerRow + 1; rowIndex < data.length; rowIndex++) {
    const row = data[rowIndex];
    const id = cell_(row, layout.id);

    if (id) {
      const ids = splitList_(id);
      const declaredTypes = splitList_(cell_(row, layout.type));
      const provider = (cell_(row, layout.modelProvider) || "google")
        .toLowerCase();
      const displayNames = splitList_(cell_(row, layout.displayName));
      const description = cell_(row, layout.description);

      ids.forEach(function (modelId, index) {
        const declaredType = declaredTypes.length === ids.length
          ? declaredTypes[index]
          : declaredTypes.join(",");
        const model = {
          id: modelId.replace(/^models\//, ""),
          provider: provider,
          type: modelType_(modelId, declaredType),
          displayName: displayNames.length === ids.length
            ? displayNames[index]
            : (ids.length === 1 && displayNames.length === 1
              ? displayNames[0]
              : modelId),
          description: description,
        };
        const modelKey = model.id.toLowerCase();
        if (modelIndexes[modelKey] === undefined) {
          modelIndexes[modelKey] = models.length;
          models.push(model);
        } else {
          models[modelIndexes[modelKey]] = model;
        }
      });
    }

    if (layout.baseUrl >= 0 && layout.providerForBaseUrl >= 0) {
      const provider = cell_(row, layout.providerForBaseUrl).toLowerCase();
      const baseUrl = cell_(row, layout.baseUrl);
      if (provider && baseUrl) {
        putUnique_(providers, providerIndexes, provider, {
          provider: provider,
          baseUrl: baseUrl,
        });
      }
    }

    if (layout.apiKey >= 0 && layout.providerForApiKey >= 0) {
      const provider = cell_(row, layout.providerForApiKey).toLowerCase();
      const apiKey = cell_(row, layout.apiKey);
      if (provider && apiKey) {
        putUnique_(apiKeys, apiKeyIndexes, provider, {
          provider: provider,
          apiKey: apiKey,
        });
      }
    }
  }

  if (models.length === 0) warnings.push("No model rows were found.");
  if (providers.length === 0) {
    warnings.push("No provider/baseUrl rows were found.");
  }
  if (apiKeys.length === 0) {
    warnings.push("No shared API-key rows were found.");
  }

  return {
    models: models,
    providers: providers,
    apiKeys: apiKeys,
    warnings: warnings,
    detectedHeaderRow: layout.headerRow + 1,
  };
}

function jsonResponse_(data) {
  return ContentService
    .createTextOutput(JSON.stringify(data))
    .setMimeType(ContentService.MimeType.JSON);
}

function onOpen() {
  SpreadsheetApp.getUi()
    .createMenu("AI Registry")
    .addItem("Validate registry layout", "validateRegistry")
    .addToUi();
}

function validateRegistry() {
  const sheet = getRegistrySheet_();
  const layout = detectLayout_(sheet);
  const result = readRegistry_(sheet, layout);
  const message = [
    "Models: " + result.models.length,
    "Providers: " + result.providers.length,
    "API keys: " + result.apiKeys.length,
    result.warnings.length
      ? "Warnings: " + result.warnings.join(" | ")
      : "Layout OK",
  ].join("\n");
  SpreadsheetApp.getUi().alert(message);
}
