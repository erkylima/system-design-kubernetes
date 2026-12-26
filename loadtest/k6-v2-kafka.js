import http from 'k6/http';
import { check, Counter, Trend } from 'k6/metrics';

// SCENARIO=hot  -> todas as escrita na mesma conta (row hot no ledger)
// SCENARIO=dist -> 1000 contas distribuídas (sem contenção de row)
const SCENARIO = __ENV.SCENARIO || 'dist';
const BASE_URL = __ENV.BASE_URL || 'http://localhost:8002';

const accepted202 = new Trend('accepted_202_ms', true);
const otherErr = new Counter('other_err_count');

export const options = {
  scenarios: {
    writes: {
      executor: 'ramping-vus',
      startVUs: 10,
      stages: [
        { duration: '10s', target: 50 },
        { duration: '30s', target: 200 },
        { duration: '20s', target: 200 },
        { duration: '5s', target: 0 },
      ],
    },
  },
  thresholds: {
    'accepted_202_ms': ['p(95)<500'],
    'other_err_count': ['count==0'],
  },
};

export default function () {
  const accountId =
    SCENARIO === 'hot' ? 'hot-account' : `acct-${1 + Math.floor(Math.random() * 1000)}`;
  const res = http.post(
    `${BASE_URL}/transactions`,
    JSON.stringify({ account_id: accountId, amount: 10.0 }),
    { headers: { 'Content-Type': 'application/json' } }
  );
  if (res.status === 202) accepted202.add(res.timings.duration);
  else otherErr.add(1);
  check(res, { 'accepted 202': (r) => r.status === 202 });
}