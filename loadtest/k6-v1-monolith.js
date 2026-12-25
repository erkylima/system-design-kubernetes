import http from 'k6/http';
import { check } from 'k6';

const ACCOUNT_ID = '00000000-0000-0000-0000-000000000001';
const BASE_URL = 'http://localhost:8001/api';

export const options = {
  stages: [
    { duration: '10s', target: 10 },
    { duration: '20s', target: 100 },
    { duration: '15s', target: 100 },
    { duration: '5s', target: 0 },
  ],
  thresholds: {
    'http_req_duration{op:read,status:200}': ['p(95)<100'],
    'http_req_duration{op:write}': ['p(95)<500'],
    'http_req_duration': ['p(99)<1500'],
  },
};

export default function () {
  // 20% writes, 80% reads (profile do requisito: leitura 5x escrita)
  if (Math.random() < 0.2) {
    const res = http.post(
      `${BASE_URL}/transactions`,
      JSON.stringify({ account_id: ACCOUNT_ID, amount: 10.0 }),
      { headers: { 'Content-Type': 'application/json' }, tags: { op: 'write' } }
    );
    check(res, { 'write 201 ou 429': (r) => r.status === 201 || r.status === 429 });
  } else {
    const res = http.get(`${BASE_URL}/accounts/${ACCOUNT_ID}`, { tags: { op: 'read' } });
    check(res, { 'read 200 ou 429': (r) => r.status === 200 || r.status === 429 });
  }
}