// k6 V3 — SEM port-forward: usa o NodePort 30080 via bridge na rede platform-lab.
// SCENARIO=hot|dist, BASE_URL=http://localhost:8002 (bridge socat -> NodePort).
import http from 'k6/http';
import { Counter, Trend } from 'k6/metrics';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8002';
const SCENARIO = __ENV.SCENARIO || 'dist';

const accept_202_ms = new Trend('accept_202_ms');
const read_200_ms = new Trend('read_200_ms');
const accepted_count = new Counter('accepted_count');
const other_err_count = new Counter('other_err_count');

export const options = {
  scenarios: {
    load: {
      executor: 'ramping-vus',
      startVUs: 10,
      stages: [
        { duration: '10s', target: 50 },
        { duration: '20s', target: 200 },
        { duration: '30s', target: 200 },
        { duration: '10s', target: 0 },
      ],
    },
  },
  thresholds: {
    accept_202_ms: ['p(95)<500'],
    other_err_count: ['count==0'],
  },
};

export default function () {
  const account_id = SCENARIO === 'hot' ? 'hot-account' : `acct-${(__VU % 1000) + 1}`;
  const body = JSON.stringify({ account_id, amount: 10.5 });
  const res = http.post(`${BASE_URL}/transactions`, body, {
    headers: { 'Content-Type': 'application/json' },
  });
  if (res.status === 202) {
    accepted_count.add(1);
    accept_202_ms.add(res.timings.duration);
  } else {
    other_err_count.add(1);
  }

  // Leitura read-through (cache Redis + fallback) — métrica separada.
  const r = http.get(`${BASE_URL}/accounts/${account_id}`);
  if (r.status === 200) {
    read_200_ms.add(r.timings.duration);
  } else if (r.status !== 200) {
    other_err_count.add(1);
  }
}