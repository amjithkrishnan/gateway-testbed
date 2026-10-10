// S3 - rate limiting: offered load is twice the configured limit, from a fixed number of VUs
// (client concurrency 1, 10, 50, 100 or 300 - one level per run).
//
// Env: LIMIT (configured limit, req/s, required)  VUS (required)  DURATION (600s)
// 429 is an *expected* status here, so http_req_failed counts only other failures; separate
// counters record allowed (2xx) and limited (429) responses. Requests in the first and last
// 2 minutes are tagged phase=edge and excluded from the analysed "core" sub-metrics.

import http from 'k6/http';
import exec from 'k6/execution';
import { Counter } from 'k6/metrics';
import { baseOptions, read, trackSubmetrics, writeSummary } from './lib/common.js';

const LIMIT = parseInt(__ENV.LIMIT || '0', 10);
const VUS = parseInt(__ENV.VUS || '0', 10);
if (!LIMIT || !VUS) throw new Error('LIMIT and VUS are required for S3 (e.g. LIMIT=100 VUS=10)');
const DURATION_S = parseInt((__ENV.DURATION || '600s').replace(/s$/, ''), 10);
const EDGE_S = parseInt(__ENV.EDGE_SECONDS || '120', 10);

const allowed = new Counter('rl_allowed');
const limited = new Counter('rl_limited');
const other = new Counter('rl_other');

const thresholds = {
  'rl_allowed{phase:core}': ['count>=0'],
  'rl_limited{phase:core}': ['count>=0'],
  'rl_other{phase:core}': ['count>=0'],
  'dropped_iterations': ['count>=0'],
};
trackSubmetrics(thresholds, ['phase:core']);

export const options = Object.assign({}, baseOptions, {
  scenarios: {
    main: {
      executor: 'constant-arrival-rate',
      rate: 2 * LIMIT, timeUnit: '1s', duration: `${DURATION_S}s`,
      preAllocatedVUs: VUS, maxVUs: VUS,   // concurrency is the controlled variable
    },
  },
  thresholds,
});

http.setResponseCallback(http.expectedStatuses({ min: 200, max: 299 }, 429));

export default function () {
  const elapsed = (Date.now() - exec.scenario.startTime) / 1000;
  const phase = elapsed < EDGE_S || elapsed > DURATION_S - EDGE_S ? 'edge' : 'core';
  const res = read({ phase });
  const tags = { phase };
  if (res.status >= 200 && res.status < 300) allowed.add(1, tags);
  else if (res.status === 429) limited.add(1, tags);
  else other.add(1, tags);
}

export function handleSummary(data) {
  const core_s = DURATION_S - 2 * EDGE_S;
  const a = data.metrics['rl_allowed{phase:core}'];
  const allowedCount = a ? a.values.count : 0;
  return writeSummary(data, 's3_ratelimit', {
    limit_rps: LIMIT, offered_rps: 2 * LIMIT, vus: VUS, duration_s: DURATION_S, edge_s: EDGE_S,
    core_seconds: core_s,
    core_allowed_rps: core_s > 0 ? allowedCount / core_s : null,
  });
}
