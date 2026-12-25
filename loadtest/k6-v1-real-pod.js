import http from 'k6/http';
import { check } from 'k6';

const ACCOUNT_ID = '00000000-0000-0000-0000-000000000001';
// Pod real: sem gateway limiter, pool 20, notificacao async.
const BASE_URL = 'http://localhost:8002';

export const options = {
  stages: [
    { duration: '10s', target: 10 },
    { duration: '20s', target: 100 },
    { duration: '15s', target: 100 },
    { duration: '5s', target: 0 },
  ],
  thresholds: {
    'http_req_duration{op:write,status:201}': ['p(95)<100'],
    'http_req_duration': ['p(99)<1500'],
  },
};

export default function () {
  if (Math.random() < 0.2) {
    const res = http.post(
      `${BASE_URL}/transactions`,
      JSON.stringify({ account_id: ACCOUNT_ID, amount: 10.0 }),
      { headers: { 'Content-Type': 'application/json' }, tags: { op: 'write' } }
    );
    check(res, { 'write 201': (r) => r.status === 201 });
  } else {
    const res = http.get(`${BASE_URL}/accounts/${ACCOUNT_ID}`, { tags: { op: 'read' } });
    check(res, { 'read 200': (r) => r.status === 200 });
  }
}