export const CHARACTERS = [
  "Dolomedes", "Tackleberry", "Kickpuncher",
  "Barneystinson", "Smalls", "Achoo",
];

const CP_PER_HALBERD = 4000;
const FRESH_MS = 10 * 60_000;
const STALL_MS = 30 * 60_000;
const HISTORY_MS = 60 * 60_000;

function elapsed(nowMs, timestamp) {
  const then = Date.parse(timestamp || "");
  return Number.isFinite(then) && then <= nowMs ? nowMs - then : null;
}

function wholeNumber(value) {
  return Number.isSafeInteger(value) && value >= 0 ? value : null;
}

function cleanSamples(entries, nowMs) {
  if (!Array.isArray(entries)) return [];
  return entries.filter((entry) => wholeNumber(entry?.cp) !== null
    && elapsed(nowMs, entry.at) !== null
    && elapsed(nowMs, entry.at) <= HISTORY_MS)
    .sort((left, right) => Date.parse(left.at) - Date.parse(right.at));
}

function addSample(entries, row, nowMs) {
  let samples = cleanSamples(entries, nowMs);
  if (!row || elapsed(nowMs, row.observed_at) === null) return samples;
  const latest = samples.at(-1);
  const currentTime = Date.parse(row.observed_at);
  if (latest && currentTime <= Date.parse(latest.at)) return samples;
  if (latest && (row.amount > latest.cp
    || currentTime - Date.parse(latest.at) > STALL_MS)) {
    samples = [];
  } else if (latest && row.amount < latest.cp) {
    const previousMovement = trend(samples, currentTime);
    const lastProgressTime = previousMovement.lastDropAt
      ? Date.parse(previousMovement.lastDropAt)
      : Date.parse(samples[0].at);
    if (currentTime - lastProgressTime > STALL_MS) samples = [latest];
  }
  samples.push({ at: row.observed_at, cp: row.amount });
  return samples;
}

function trend(samples, nowMs) {
  let lastDropAt = null;
  for (let index = samples.length - 1; index > 0; index -= 1) {
    if (samples[index].cp < samples[index - 1].cp) {
      lastDropAt = samples[index].at;
      break;
    }
  }
  const first = samples.at(-2);
  const last = samples.at(-1);
  const spanMs = first && last ? Date.parse(last.at) - Date.parse(first.at) : 0;
  const decline = first && last ? Math.max(0, first.cp - last.cp) : 0;
  const ratePerHour = spanMs >= 5 * 60_000 && decline >= CP_PER_HALBERD
    ? decline * 3_600_000 / spanMs : null;
  return {
    ratePerHour,
    lastDropAt,
    lastDropAgeMs: lastDropAt ? elapsed(nowMs, lastDropAt) : null,
    latestDrop: samples.length > 1
      ? Math.max(0, samples.at(-2).cp - samples.at(-1).cp) : 0,
  };
}

export function buildReport({ now, currency, telemetry, floors, processes, history }) {
  const nowMs = Date.parse(now);
  if (!Number.isFinite(nowMs)) throw new Error("Invalid report time.");
  const currencyByName = new Map((currency?.rows || [])
    .filter((row) => row.name === "Conquest Points (San d'Oria)")
    .map((row) => [row.character, row]));
  const telemetryByName = new Map((telemetry || [])
    .filter((row) => typeof row.source === "string" && row.source.startsWith("Telemetry:"))
    .map((row) => [row.source.slice("Telemetry:".length), row]));
  const processHealthy = processes?.total >= CHARACTERS.length
    && processes?.responding >= CHARACTERS.length;
  const nextHistory = { version: 1, samples: {} };
  const rows = CHARACTERS.map((character) => {
    const raw = currencyByName.get(character);
    const cp = wholeNumber(raw?.amount);
    const cpAgeMs = elapsed(nowMs, raw?.observed_at);
    const cpFresh = cp !== null && cpAgeMs !== null && cpAgeMs <= FRESH_MS;
    const signal = telemetryByName.get(character);
    const telemetryAgeMs = elapsed(nowMs, signal?.updated_at);
    const telemetryFresh = signal?.ok === 1 && telemetryAgeMs !== null
      && telemetryAgeMs <= FRESH_MS;
    const online = processHealthy && telemetryFresh ? "Recent" : "Unconfirmed";
    const floor = wholeNumber(floors?.[character]);
    const toSpend = cp !== null && floor !== null
      ? Math.floor(Math.max(0, cp - floor) / CP_PER_HALBERD) * CP_PER_HALBERD : null;
    const previous = history?.samples?.[character];
    const samples = cpFresh ? addSample(previous, raw, nowMs) : cleanSamples(previous, nowMs);
    const movement = trend(samples, nowMs);
    let progress = "Unknown";
    let etaSeconds = null;
    let retainedSamples = samples;
    if (!cpFresh) progress = "CP stale/unavailable";
    else if (toSpend === 0) progress = "CP spending done; sale unverified";
    else if (!telemetryFresh || !processHealthy) progress = "Online unconfirmed";
    else if (movement.lastDropAgeMs !== null && movement.lastDropAgeMs <= STALL_MS) {
      progress = movement.latestDrop > 0 ? "CP falling" : "No new drop; recent progress";
      if (toSpend !== null && movement.ratePerHour > 0) {
        etaSeconds = Math.ceil(toSpend / movement.ratePerHour * 3600);
      }
    } else if (samples.length < 2) progress = "Establishing baseline";
    else {
      const spanMs = Date.parse(samples.at(-1).at) - Date.parse(samples[0].at);
      progress = spanMs >= STALL_MS ? "No CP drop in 30m" : "No CP drop yet";
      if (spanMs >= STALL_MS) retainedSamples = [samples.at(-1)];
    }
    nextHistory.samples[character] = retainedSamples;
    return {
      character, online, telemetryAgeMs, cp, cpAgeMs, floor, toSpend,
      progress, lastDropAgeMs: movement.lastDropAgeMs,
      latestDrop: movement.latestDrop, ratePerHour: movement.ratePerHour,
      etaSeconds,
    };
  });
  const etas = rows.filter((row) => row.toSpend > 0).map((row) => row.etaSeconds);
  const groupEtaSeconds = etas.length > 0 && etas.every((value) => value !== null)
    ? Math.max(...etas) : null;
  return {
    report: {
      checkedAt: now,
      processes,
      recentCharacters: rows.filter((row) => row.online === "Recent").length,
      recentProgressCharacters: rows.filter((row) => row.online === "Recent"
        && row.cpAgeMs !== null && row.cpAgeMs <= FRESH_MS
        && row.lastDropAgeMs !== null && row.lastDropAgeMs <= STALL_MS
        && row.toSpend > 0).length,
      totalToSpend: rows.every((row) => row.toSpend !== null)
        ? rows.reduce((sum, row) => sum + row.toSpend, 0) : null,
      groupEtaSeconds,
      rows,
    },
    history: nextHistory,
  };
}

function number(value) {
  return value === null || value === undefined ? "—" : value.toLocaleString("en-US");
}

function age(ms) {
  if (ms === null || ms === undefined) return "unknown";
  if (ms < 60_000) return `${Math.floor(ms / 1000)}s`;
  return `${Math.floor(ms / 60_000)}m`;
}

function eta(seconds) {
  if (seconds === null || seconds === undefined) return "—";
  if (seconds < 60) return "<1m";
  const minutes = Math.ceil(seconds / 60);
  const days = Math.floor(minutes / 1440);
  const hours = Math.floor((minutes % 1440) / 60);
  const remainder = minutes % 60;
  return [days && `${days}d`, hours && `${hours}h`, remainder && `${remainder}m`]
    .filter(Boolean).join(" ") || "<1m";
}

export function renderMarkdown(report) {
  const checked = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/New_York", dateStyle: "short", timeStyle: "short",
  }).format(new Date(report.checkedAt));
  const issues = [];
  if (report.processes.responding < report.processes.total
    || report.processes.total < report.rows.length) {
    issues.push(`Only ${report.processes.responding}/${report.rows.length} POL/FFXI processes are responding`);
  }
  for (const row of report.rows) {
    if (row.online !== "Recent") issues.push(`${row.character}'s online signal is unconfirmed`);
    if (row.progress === "CP stale/unavailable") issues.push(`${row.character}'s CP snapshot is stale or missing`);
    if (row.progress === "No CP drop in 30m") issues.push(`${row.character} has no observed CP spend in 30 minutes`);
  }
  const status = report.processes.responding < report.rows.length
    ? "CRITICAL" : issues.length ? "WARNING" : "OK";
  const lines = [
    `ConquestCash · ${checked} ET`,
    `Status: **${status}**`,
    `Party: **${number(report.totalToSpend)}** CP left to spend · **${eta(report.groupEtaSeconds)}** ETA to CP floor`,
    "",
    "| Character | Online | CP | To spend | Progress | ETA |",
    "|---|---|---:|---:|---|---:|",
  ];
  for (const row of report.rows) {
    const cp = row.cp === null ? "—" : `${number(row.cp)} · ${age(row.cpAgeMs)}`;
    const signal = `${row.online} · ${age(row.telemetryAgeMs)}`;
    const progress = row.progress === "CP falling"
      ? `−${number(row.latestDrop)} · ${number(Math.round(row.ratePerHour))}/h`
      : row.progress === "No new drop; recent progress"
        ? `No drop · ${age(row.lastDropAgeMs)}`
        : row.progress === "Establishing baseline" ? "New baseline" : row.progress;
    lines.push(`| ${row.character} | ${signal} | ${cp} | ${number(row.toSpend)} | `
      + `${progress} | ${eta(row.etaSeconds)} |`);
  }
  if (issues.length) lines.push("", ...issues.map((issue) => `- ${issue}`));
  return lines.join("\n");
}
