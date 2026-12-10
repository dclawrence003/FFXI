import { execFileSync } from "node:child_process";
import { readFile, mkdir, rename, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { buildReport, CHARACTERS, renderMarkdown } from "./core.mjs";

const directory = path.dirname(fileURLToPath(import.meta.url));
const defaultSettings = path.join(process.env["ProgramFiles(x86)"] || "C:\\Program Files (x86)",
  "Windower", "addons", "ConquestCash", "data");
const options = {
  json: process.argv.includes("--json"),
  inventoryUrl: process.env.INVENTORYCORE_URL || "http://127.0.0.1:8787",
  settingsDir: process.env.CONQUESTCASH_SETTINGS_DIR || defaultSettings,
  stateFile: process.env.CONQUESTCASH_STATUS_STATE
    || path.join(directory, "data", "progress.json"),
};

async function fetchJson(endpoint) {
  const response = await fetch(new URL(endpoint, options.inventoryUrl), {
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`${endpoint}: HTTP ${response.status}`);
  return response.json();
}

function processCounts() {
  const script = "@(Get-Process pol -ErrorAction SilentlyContinue | Select-Object Id,Responding) | ConvertTo-Json -Compress";
  const output = execFileSync("powershell.exe", ["-NoProfile", "-Command", script], {
    encoding: "utf8", timeout: 5000, windowsHide: true,
  }).trim();
  const parsed = output ? JSON.parse(output) : [];
  const processes = Array.isArray(parsed) ? parsed : parsed ? [parsed] : [];
  return { total: processes.length,
    responding: processes.filter((item) => item.Responding === true).length };
}

async function readFloors() {
  const floors = {};
  for (const character of CHARACTERS) {
    const file = path.join(options.settingsDir, `settings_${character.toLowerCase()}.xml`);
    try {
      const xml = await readFile(file, "utf8");
      const value = xml.match(/<ConquestFloor>\s*(\d+)\s*<\/ConquestFloor>/i)?.[1];
      floors[character] = value === undefined ? null : Number(value);
    } catch (error) {
      if (error.code !== "ENOENT") throw error;
      floors[character] = null;
    }
  }
  return floors;
}

async function readHistory() {
  try {
    const history = JSON.parse(await readFile(options.stateFile, "utf8"));
    if (history.version !== 1 || typeof history.samples !== "object") {
      throw new Error("Unsupported progress history format.");
    }
    return history;
  } catch (error) {
    if (error.code === "ENOENT") return { version: 1, samples: {} };
    throw error;
  }
}

async function saveHistory(history) {
  await mkdir(path.dirname(options.stateFile), { recursive: true });
  const temporary = `${options.stateFile}.${process.pid}.tmp`;
  await writeFile(temporary, `${JSON.stringify(history, null, 2)}\n`, { flag: "wx" });
  await rename(temporary, options.stateFile);
}

async function main() {
  const [currency, telemetry, floors, processes, history] = await Promise.all([
    fetchJson("/api/currencies"), fetchJson("/api/status"),
    readFloors(), Promise.resolve().then(processCounts), readHistory(),
  ]);
  const { report, history: updatedHistory } = buildReport({
    now: new Date().toISOString(), currency, telemetry, floors, processes, history,
  });
  await saveHistory(updatedHistory);
  process.stdout.write(options.json
    ? `${JSON.stringify(report, null, 2)}\n` : `${renderMarkdown(report)}\n`);
}

main().catch((error) => {
  process.stderr.write(`ConquestCash status failed: ${error.message}\n`);
  process.exitCode = 1;
});
