import http from 'k6/http';
import { check, Counter, Trend } from 'k6/metrics';

const ACCOUNT_ID = '00000000-0000-0000-0000-000000000001';
const BASE_URL = 'http://localhost:8001/api';

// Cada status tem sua propria serie: 429 nao contamina a latencia de 200/201.
const read200 = new Trend('read_200_ms', true);
const write201 = new Trend('write_201_ms', true);
const shed429 = new Trend('shed_429_ms', true);
const otherErr = new Counter('other_err_count');
const accepted = new Counter('accepted_count');

export const options = {
  stages: [
    { duration: '10s', target: 10 },
    { duration: '20s', target: 100 },
    { duration: '15s', target: 100 },
    { duration: '5s', target: 0 },
  ],
  thresholds: {
    'read_200_ms': ['p(95)<200'],
    'write_201_ms': ['p(95)<600'],
    'other_err_count': ['count==0'],
  },
};

export default function () {
  if (Math.random() < 0.2) {
    const res = http.post(
      `${BASE_URL}/transactions`,
      JSON.stringify({ account_id: ACCOUNT_ID, amount: 10.0 }),
      { headers: { 'Content-Type': 'application/json' }, tags: { op: 'write' } }
    );
    if (res.status === 201) {
      write201.add(res.timings.duration);
      accepted.add(1);
    } else if (res.status === 429) {
      shed429.add(res.timings.duration);
    } else {
      otherErr.add(1);
    }
    check(res, { 'write 201 ou 429': (r) => r.status === 201 || r.status === 429 });
  } else {
    const res = http.get(`${BASE_URL}/accounts/${ACCOUNT_ID}`, { tags: { op: 'read' } });
    if (res.status === 200) {
      read200.add(res.timings.duration);
      accepted.add(1);
    } else if (res.status === 429) {
      shed429.add(res.timings.duration);
    } else {
      otherErr.add(1);
    }
    check(res, { 'read 200 ou 429': (r) => r.status === 200 || r.status === 429 });
  }
}