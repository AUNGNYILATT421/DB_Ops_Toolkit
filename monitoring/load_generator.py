"""Generates unusual database traffic so the monitor has something to detect.

  python -m monitoring.load_generator --mode traffic --threads 8 --seconds 60
  python -m monitoring.load_generator --mode blocking --threads 4 --seconds 30
"""
from __future__ import annotations

import argparse
import random
import threading
import time

from monitoring.db import connect

SEARCH = "EXEC dbo.usp_search_available_rooms @city_id=%s, @check_in=%s, @check_out=%s"


def traffic_worker(stop: float, counter: list) -> None:
    conn = connect("HotelBooking")
    cur = conn.cursor()
    while time.time() < stop:
        day = random.randint(1, 27)
        cur.execute(SEARCH, (random.randint(1, 500), f"2026-03-{day:02d}", f"2026-03-{day + 1:02d}"))
        cur.fetchall()
        counter[0] += 1
    conn.close()


def blocking_demo(threads: int, seconds: int) -> None:
    """One session holds an exclusive lock on a row; the others wait on it (= blocked sessions)."""
    holder = connect("HotelBooking", autocommit=False)
    hcur = holder.cursor()
    hcur.execute("SELECT MIN(hotel_id) FROM dbo.hotels")  # identity values can have gaps; use a real row
    hotel_id = hcur.fetchone()[0]
    hcur.execute("UPDATE dbo.hotels SET star_rating = star_rating WHERE hotel_id = %s", (hotel_id,))
    if hcur.rowcount != 1:
        raise SystemExit("could not lock a hotels row")
    print(f"holding lock on hotels row {hotel_id} for {seconds}s")

    def waiter():
        c = connect("HotelBooking", autocommit=False)
        try:
            c.cursor().execute("SET LOCK_TIMEOUT %d; UPDATE dbo.hotels SET star_rating = star_rating WHERE hotel_id = %d"
                               % ((seconds + 5) * 1000, hotel_id))
            c.rollback()
        except Exception:
            pass
        finally:
            c.close()

    ts = [threading.Thread(target=waiter) for _ in range(threads)]
    for t in ts:
        t.start()
    time.sleep(seconds)
    holder.rollback()
    for t in ts:
        t.join()
    holder.close()
    print("lock released")


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--mode", choices=["traffic", "blocking"], default="traffic")
    p.add_argument("--threads", type=int, default=8)
    p.add_argument("--seconds", type=int, default=60)
    a = p.parse_args()

    if a.mode == "blocking":
        blocking_demo(a.threads, a.seconds)
        return

    stop = time.time() + a.seconds
    counter = [0]
    ts = [threading.Thread(target=traffic_worker, args=(stop, counter)) for _ in range(a.threads)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(f"ran {counter[0]} searches in {a.seconds}s ({counter[0] / a.seconds:.1f}/s)")


if __name__ == "__main__":
    main()
