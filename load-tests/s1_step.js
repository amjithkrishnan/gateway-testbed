// S1 - step load: offered rate rises in fixed steps until the target saturates.
// Capacity (analysis) = highest step where p95 < 500 ms and errors < 1 %.
//
// Env: STEP_START (50) STEP_SIZE (50) STEP_MAX (600) STEP_SECONDS (180)
//      MAX_VUS (1000)  WARMUP (60s; a separate scenario at STEP_START that is not analysed,
//      so every gateway - including a freshly restarted JVM - is warm before step 1)
// Every request is tagged step=<n>, so the summary has p50/p95/p99, errors and request count
// per step without exporting raw samples. The test stops early (abortOnFail) once the target
// is clearly overloaded, to save time and money.

import exec from 'k6/execution';
import { baseOptions, mixed, trackSubmetrics, writeSummary } from './lib/common.js';

const START = parseInt(__ENV.STEP_START || '50', 10);
const SIZE = parseInt(__ENV.STEP_SIZE || '50', 10);
const MAX = parseInt(__ENV.STEP_MAX || '600', 10);
const STEP_S = parseInt(__ENV.STEP_SECONDS || '180', 10);
const MAX_VUS = parseInt(__ENV.MAX_VUS || '1000', 10);
const RAMP_S = 5;
const WARMUP_S = parseInt((__ENV.WARMUP || '60s').replace(/s$/, ''), 10);

const rates = [];
for (let r = START; r <= MAX; r += SIZE) rates.push(r);

const stages = [];
rates.forEach((r, i) => {
  if (i === 0) {
    stages.push({ target: r, duration: `${STEP_S}s` });
  } else {
    stages.push({ target: r, duration: `${RAMP_S}s` });
    stages.push({ target: r, duration: `${STEP_S - RAMP_S}s` });
  }
});

const thresholds = {
  // Stop when clearly past saturation (the per-step table decides the capacity, not this).
  'http_req_failed{scenario:main}': [{ threshold: 'rate<0.10', abortOnFail: true, delayAbortEval: '60s' }],
  'http_req_duration{scenario:main}': [{ threshold: 'p(95)<3000', abortOnFail: true, delayAbortEval: '60s' }],
};
trackSubmetrics(thresholds, ['scenario:main'].concat(rates.map((_, i) => `scenario:main,step:${i + 1}`)));

export const options = Object.assign({}, baseOptions, {
  scenarios: Object.assign(WARMUP_S > 0 ? {
    warmup: {  // ramps from 10 % to the first step's rate, then holds it (not analysed)
      executor: 'ramping-arrival-rate',
      startRate: Math.max(1, Math.round(rates[0] / 10)), timeUnit: '1s',
      stages: [
        { target: rates[0], duration: `${Math.floor(WARMUP_S / 2)}s` },
        { target: rates[0], duration: `${WARMUP_S - Math.floor(WARMUP_S / 2)}s` },
      ],
      preAllocatedVUs: Math.min(100, MAX_VUS), maxVUs: MAX_VUS,
    },
  } : {}, {
    main: {
      executor: 'ramping-arrival-rate',
      startTime: `${WARMUP_S}s`,
      startRate: rates[0],
      timeUnit: '1s',
      preAllocatedVUs: Math.min(200, MAX_VUS),
      maxVUs: MAX_VUS,
      stages,
    },
  }),
  thresholds,
});

export default function () {
  if (exec.scenario.name === 'warmup') { mixed(); return; }
  const elapsed = Date.now() - exec.scenario.startTime;
  const step = Math.min(rates.length, Math.floor(elapsed / (STEP_S * 1000)) + 1);
  mixed({ step: String(step) });
}

export function handleSummary(data) {
  return writeSummary(data, 's1_step', {
    rates_rps: rates, step_seconds: STEP_S, max_vus: MAX_VUS, warmup_s: WARMUP_S,
  });
}
