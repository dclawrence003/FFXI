import assert from "node:assert/strict";
import test from "node:test";
import { buildReport, CHARACTERS, renderMarkdown } from "../core.mjs";

const NOW = "2026-09-20T20:45:00.000Z";
const earlier = (minutes) => new Date(Date.parse(NOW) - minutes * 60_000).toISOString();

function inputs({ cp = 160_000, observed = NOW, history = {},
  floor = 100_000, processes = { total: 6, responding: 6 },
  telemetryAt = NOW } = {}) {
  return {
    now: NOW,
    currency: { rows: CHARACTERS.map((character) => ({
      name: "Conquest Points (San d'Oria)", character, amount: cp,
      observed_at: observed,
    })) },
    telemetry: CHARACTERS.map((character) => ({
      source: `Telemetry:${character}`, ok: 1, updated_at: telemetryAt,
    })),
    floors: Object.fromEntries(CHARACTERS.map((character) => [character, floor])),
    processes,
    history: { version: 1, samples: history },
  };
}

test("first read establishes a baseline without inventing an ETA", () => {
  const { report, history } = buildReport(inputs());
  assert.equal(report.recentCharacters, 6);
  assert.equal(report.totalToSpend, 360_000);
  assert.equal(report.groupEtaSeconds, null);
  assert.equal(report.rows[0].progress, "Establishing baseline");
  assert.equal(history.samples.Dolomedes.length, 1);
});

test("observed CP spending estimates each and overall ETA", () => {
  const prior = Object.fromEntries(CHARACTERS.map((character) =>
    [character, [{ at: earlier(15), cp: 200_000 }]]));
  const { report } = buildReport(inputs({ history: prior }));
  assert.equal(report.recentProgressCharacters, 6);
  assert.equal(report.rows[0].latestDrop, 40_000);
  assert.equal(report.rows[0].ratePerHour, 160_000);
  assert.equal(report.rows[0].etaSeconds, 1350);
  assert.equal(report.groupEtaSeconds, 1350);
  assert.match(renderMarkdown(report), /\*\*23m\*\* ETA to CP floor/);
});

test("group ETA is the longest remaining character ETA", () => {
  const prior = Object.fromEntries(CHARACTERS.map((character) =>
    [character, [{ at: earlier(15), cp: 200_000 }]]));
  const fixture = inputs({ history: prior });
  fixture.currency.rows.find((row) => row.character === "Dolomedes").amount = 180_000;
  const { report } = buildReport(fixture);
  assert.equal(report.rows.find((row) => row.character === "Dolomedes").etaSeconds, 3600);
  assert.equal(report.groupEtaSeconds, 3600);
});

test("a resumed decline excludes the preceding stalled interval", () => {
  const prior = Object.fromEntries(CHARACTERS.map((character) => [character, [
    { at: earlier(60), cp: 200_000 },
    { at: earlier(45), cp: 160_000 },
    { at: earlier(15), cp: 160_000 },
  ]]));
  const { report, history } = buildReport(inputs({ cp: 120_000, history: prior }));
  assert.equal(history.samples.Dolomedes.length, 2);
  assert.equal(history.samples.Dolomedes[0].at, earlier(15));
  assert.equal(report.rows[0].ratePerHour, 160_000);
  assert.equal(report.rows[0].etaSeconds, 450);
});

test("each report replaces the rate with the newest observed interval", () => {
  const prior = Object.fromEntries(CHARACTERS.map((character) => [character, [
    { at: earlier(60), cp: 400_000 },
    { at: earlier(15), cp: 200_000 },
  ]]));
  const { report } = buildReport(inputs({ cp: 160_000, history: prior }));
  assert.equal(report.rows[0].latestDrop, 40_000);
  assert.equal(report.rows[0].ratePerHour, 160_000);
  assert.equal(report.rows[0].etaSeconds, 1350);
});

test("a configured floor and indivisible remainder define spendable CP", () => {
  const { report } = buildReport(inputs({ cp: 103_999 }));
  assert.equal(report.rows[0].toSpend, 0);
  assert.equal(report.rows[0].progress, "CP spending done; sale unverified");
  assert.equal(report.groupEtaSeconds, null);
});

test("stale currency or telemetry and missing processes suppress claims", () => {
  const prior = Object.fromEntries(CHARACTERS.map((character) =>
    [character, [{ at: earlier(15), cp: 200_000 }]]));
  const stale = buildReport(inputs({ history: prior, observed: earlier(11) })).report;
  assert.equal(stale.recentProgressCharacters, 0);
  assert.equal(stale.rows[0].progress, "CP stale/unavailable");
  assert.equal(stale.groupEtaSeconds, null);
  const offline = buildReport(inputs({ history: prior,
    processes: { total: 5, responding: 5 } })).report;
  assert.equal(offline.recentCharacters, 0);
  assert.equal(offline.rows[0].progress, "Online unconfirmed");
  assert.equal(offline.groupEtaSeconds, null);
  const oldSignal = buildReport(inputs({ history: prior,
    telemetryAt: earlier(11) })).report;
  assert.equal(oldSignal.recentCharacters, 0);
  assert.equal(oldSignal.groupEtaSeconds, null);
});

test("no decrease for 30 minutes is reported as stalled, without ETA", () => {
  const prior = Object.fromEntries(CHARACTERS.map((character) =>
    [character, [{ at: earlier(30), cp: 160_000 },
      { at: earlier(15), cp: 160_000 }]]));
  const { report, history } = buildReport(inputs({ history: prior }));
  assert.equal(report.rows[0].progress, "No CP drop in 30m");
  assert.equal(report.rows[0].etaSeconds, null);
  assert.equal(history.samples.Dolomedes.length, 1);
});

test("CP increase resets prior trend", () => {
  const prior = Object.fromEntries(CHARACTERS.map((character) =>
    [character, [{ at: earlier(15), cp: 140_000 }]]));
  const { report, history } = buildReport(inputs({ history: prior }));
  assert.equal(history.samples.Dolomedes.length, 1);
  assert.equal(report.rows[0].progress, "Establishing baseline");
  assert.equal(report.rows[0].etaSeconds, null);
});

test("unknown floor preserves CP visibility but withholds remaining and ETA", () => {
  const { report } = buildReport(inputs({ floor: null }));
  assert.equal(report.rows[0].cp, 160_000);
  assert.equal(report.rows[0].toSpend, null);
  assert.equal(report.groupEtaSeconds, null);
});
