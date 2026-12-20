"""Measure /predict latency against a running API (default: the local
Docker container on port 8000). Sequential requests, one client.

Usage: python ml/measure_latency.py [n_requests]
"""

import statistics
import sys
import time

import httpx

URL = "http://127.0.0.1:8000/predict"
PAYLOAD = {
    "category": "Jeans",
    "department": "Women",
    "sale_price": 59.9,
    "product_cost": 25.0,
    "ordered_at": "2026-12-20T10:00:00Z",
}


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 1000
    timings_ms = []

    with httpx.Client(timeout=5.0) as client:
        for _ in range(20):  # warm-up, not measured
            client.post(URL, json=PAYLOAD).raise_for_status()

        for _ in range(n):
            start = time.perf_counter()
            client.post(URL, json=PAYLOAD).raise_for_status()
            timings_ms.append((time.perf_counter() - start) * 1000)

    timings_ms.sort()
    p50 = statistics.median(timings_ms)
    p95 = timings_ms[int(0.95 * n) - 1]
    print(f"Requests: {n} (sequential, after 20 warm-up requests)")
    print(f"p50: {p50:.1f} ms")
    print(f"p95: {p95:.1f} ms")
    print(f"max: {timings_ms[-1]:.1f} ms")


if __name__ == "__main__":
    main()