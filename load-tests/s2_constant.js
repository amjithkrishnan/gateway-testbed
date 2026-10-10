// S2 - constant load: a fixed arrival rate below every target's capacity, for latency comparison.
// The rate is 60 % of the lowest S1 capacity (decided in the pilot).
//
// Env: RATE (requests/s, required)  DURATION (600s)  WARMUP (60s)  MAX_VUS (500)
// A separate "warmup" scenario runs first at the same rate; only scenario=main is analysed.

import { baseOptions, mixed, trackSubmetrics, writeSummary, PATTERNS } from './lib/common.js';

const RATE = parseInt(__ENV.RATE || '0', 10);
if (!RATE) throw new Error('RATE is required for S2 (e.g. RATE=200)');
const DURATION = __ENV.DURATION || '600s';
const WARMUP = __ENV.WARMUP || '60s';
const MAX_VUS = parseInt(__ENV.MAX_VUS || '500', 10);

const thresholds = {};
trackSubmetrics(thresholds, ['scenario:main']);
trackSubmetrics(thresholds, PATTERNS.map((p) => `scenario:main,pattern:${p}`));

export const options = Object.assign({}, baseOptions, {
  scenarios: {
    warmup: {
      executor: 'constant-arrival-rate',
      rate: RATE, timeUnit: '1s', duration: WARMUP,
      preAllocatedVUs: Math.min(100, MAX_VUS), maxVUs: MAX_VUS,
    },
    main: {
      executor: 'constant-arrival-rate',
      rate: RATE, timeUnit: '1s', duration: DURATION, startTime: WARMUP,
      preAllocatedVUs: Math.min(100, MAX_VUS), maxVUs: MAX_VUS,
    },
  },
  thresholds,
});

export default function () {
  mixed();
}

export function handleSummary(data) {
  return writeSummary(data, 's2_constant', { rate_rps: RATE, duration: DURATION, warmup: WARMUP, max_vus: MAX_VUS });
}
