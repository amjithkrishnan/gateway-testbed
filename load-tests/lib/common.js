// Shared pieces for every k6 scenario: target, tokens, request patterns, summary output.
//
// Environment (set by run_one.sh):
//   TARGET        apigw | kong | scg | baseline   (recorded as a tag on every sample)
//   BASE_URL      e.g. https://kong.testbed.internal:8443   (no trailing slash)
//   TOKEN_READER  Cognito access token with items.read   (fetched once per run)
//   TOKEN_WRITER  Cognito access token with items.write  (fetched once per run)
//   RUN_ID        identifier written into the summary
//   SUMMARY_FILE  where handleSummary writes the JSON summary

import http from 'k6/http';
import exec from 'k6/execution';

export const TARGET = __ENV.TARGET || 'baseline';
export const BASE_URL = (__ENV.BASE_URL || '').replace(/\/+$/, '');
export const RUN_ID = __ENV.RUN_ID || 'adhoc';

if (!BASE_URL) {
  throw new Error('BASE_URL is required (e.g. BASE_URL=https://kong.testbed.internal:8443)');
}

const READ_HEADERS = { Authorization: `Bearer ${__ENV.TOKEN_READER || ''}` };
const WRITE_HEADERS = {
  Authorization: `Bearer ${__ENV.TOKEN_WRITER || ''}`,
  'Content-Type': 'application/json',
};

// Options shared by every scenario.
export const baseOptions = {
  insecureSkipTLSVerify: true,   // Kong and SCG use the test-bed's self-signed certificate
  discardResponseBodies: true,   // keeps load-generator CPU low; only status and timings are needed
  userAgent: 'gateway-testbed-k6/1.0',
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max', 'count'],
  tags: { target: TARGET },
  dns: { ttl: '10s', select: 'first' }, // follow Cloud Map changes after a gateway restart
};

export function randInt(min, max) {
  return Math.floor(Math.random() * (max - min + 1)) + min;
}

// ---------------------------------------------------------------- request patterns
// LIST and READ exercise routing with small/medium payloads, COMPUTE adds backend CPU time,
// CREATE adds a request body (and, on hardened gateways, body validation).

export function list(tags) {
  return http.get(`${BASE_URL}/api/items?page=${randInt(0, 49)}&size=20`, {
    headers: READ_HEADERS,
    tags: Object.assign({ pattern: 'LIST', name: 'GET /api/items' }, tags),
  });
}

export function read(tags) {
  return http.get(`${BASE_URL}/api/items/${randInt(1, 1000)}`, {
    headers: READ_HEADERS,
    tags: Object.assign({ pattern: 'READ', name: 'GET /api/items/{id}' }, tags),
  });
}

export function compute(tags) {
  return http.get(`${BASE_URL}/api/compute?iterations=2000`, {
    headers: READ_HEADERS,
    tags: Object.assign({ pattern: 'COMPUTE', name: 'GET /api/compute' }, tags),
  });
}

export function create(tags) {
  const body = JSON.stringify({
    name: `k6-${exec.vu.idInTest}-${exec.vu.iterationInScenario}`,
    description: 'created by k6',
    price: randInt(1, 50000) / 100,
  });
  return http.post(`${BASE_URL}/api/items`, body, {
    headers: WRITE_HEADERS,
    tags: Object.assign({ pattern: 'CREATE', name: 'POST /api/items' }, tags),
  });
}

// 80:20 GET:POST mix -> LIST 30 %, READ 30 %, COMPUTE 20 %, CREATE 20 %.
export function mixed(tags) {
  const r = Math.random();
  if (r < 0.30) return list(tags);
  if (r < 0.60) return read(tags);
  if (r < 0.80) return compute(tags);
  return create(tags);
}

export const PATTERNS = ['LIST', 'READ', 'COMPUTE', 'CREATE'];

// ---------------------------------------------------------------- summary output
// k6 only reports statistics for tagged sub-metrics that appear in thresholds, so every scenario
// registers "always pass" thresholds for the sub-metrics it wants in its summary.

export function trackSubmetrics(thresholds, selectors) {
  for (const sel of selectors) {
    thresholds[`http_req_duration{${sel}}`] = thresholds[`http_req_duration{${sel}}`] || ['max>=0'];
    thresholds[`http_req_failed{${sel}}`] = thresholds[`http_req_failed{${sel}}`] || ['rate>=0'];
    thresholds[`http_reqs{${sel}}`] = thresholds[`http_reqs{${sel}}`] || ['count>=0'];
  }
  return thresholds;
}

function fmt(v) {
  return v === undefined || v === null ? '-' : (Math.round(v * 100) / 100).toString();
}

// Writes the full JSON summary plus run metadata, and prints a compact table to stdout.
export function writeSummary(data, scenarioName, meta) {
  const out = {
    run_id: RUN_ID,
    target: TARGET,
    scenario: scenarioName,
    base_url: BASE_URL,
    k6_version: data.state ? data.state.k6Version || null : null,
    test_run_duration_ms: data.state ? data.state.testRunDurationMs : null,
    meta: meta || {},
    metrics: data.metrics,
  };
  const file = __ENV.SUMMARY_FILE || `summary_${TARGET}_${scenarioName}_${RUN_ID}.json`;

  let text = `\n=== ${scenarioName} | target=${TARGET} | run=${RUN_ID} ===\n`;
  text += 'sub-metric'.padEnd(52) + 'count'.padStart(9) + 'p50'.padStart(9) + 'p95'.padStart(9) +
          'p99'.padStart(9) + 'err%'.padStart(8) + '\n';
  for (const name of Object.keys(data.metrics).sort()) {
    if (!name.startsWith('http_req_duration{')) continue;
    const sel = name.slice('http_req_duration'.length);
    const d = data.metrics[name].values;
    const f = data.metrics[`http_req_failed${sel}`];
    const err = f ? f.values.rate * 100 : null;
    text += sel.padEnd(52) + fmt(d.count).padStart(9) + fmt(d.med).padStart(9) +
            fmt(d['p(95)']).padStart(9) + fmt(d['p(99)']).padStart(9) + fmt(err).padStart(8) + '\n';
  }
  const dropped = data.metrics.dropped_iterations ? data.metrics.dropped_iterations.values.count : 0;
  text += `dropped_iterations: ${dropped}\nsummary: ${file}\n`;

  const result = { stdout: text };
  result[file] = JSON.stringify(out, null, 2);
  return result;
}
